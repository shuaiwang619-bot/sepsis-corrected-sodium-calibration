from html import escape
from math import hypot
from pathlib import Path
import sys

import numpy as np
import pandas as pd
from PIL import Image, ImageDraw, ImageFont


SEED = 2025
np.random.seed(SEED)

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "outputs" / "corrected_sodium_figure_drafts_20260801"
OUT_DIR.mkdir(parents=True, exist_ok=True)
FINAL_DIR = ROOT / "outputs" / "corrected_sodium_figures_final_20260805"
FINAL_DIR.mkdir(parents=True, exist_ok=True)

COHORTS = {
    "MIMIC-IV": (
        ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "mimic_event_level.csv",
        1539,
    ),
    "eICU-CRD": (
        ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "eicu_event_level.csv",
        643,
    ),
}
METHODS = {
    "No correction": "baseline_na",
    "Katz 1.6": "predicted_followup_na_katz",
    "Hillier 2.4": "predicted_followup_na_hillier",
}
METHOD_COLORS = {
    "No correction": "#6E6E6E",
    "Katz 1.6": "#0072B2",
    "Hillier 2.4": "#D55E00",
}
WIDTH, HEIGHT, PNG_SCALE = 1600, 970, 0.80
TIFF_DPI, FINAL_WIDTH_MM = 600, 190
TIFF_SCALE = TIFF_DPI * FINAL_WIDTH_MM / 25.4 / WIDTH
FONT_PT = 8
FONT_SIZE = FONT_PT * 25.4 * WIDTH / (72 * FINAL_WIDTH_MM)
FONT_REGULAR = "DejaVuSans.ttf"
FONT_BOLD = "DejaVuSans-Bold.ttf"


class Canvas:
    def __init__(self, raster_scale: float = PNG_SCALE) -> None:
        self.raster_scale = raster_scale
        self.svg: list[str] = [
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{WIDTH}" height="{HEIGHT}" '
            f'viewBox="0 0 {WIDTH} {HEIGHT}">',
            f'<rect width="{WIDTH}" height="{HEIGHT}" fill="white"/>',
        ]
        self.image = Image.new(
            "RGB",
            (round(WIDTH * self.raster_scale), round(HEIGHT * self.raster_scale)),
            "white",
        )
        self.draw = ImageDraw.Draw(self.image)

    def _s(self, value: float) -> int:
        return round(value * self.raster_scale)

    def _font(self, size: float, bold: bool = False) -> ImageFont.FreeTypeFont:
        path = FONT_BOLD if bold else FONT_REGULAR
        return ImageFont.truetype(
            str(path), max(8, round(size * self.raster_scale))
        )

    def line(
        self,
        x1: float,
        y1: float,
        x2: float,
        y2: float,
        color: str,
        width: float = 1,
        dash: tuple[int, int] | None = None,
    ) -> None:
        dash_attr = f' stroke-dasharray="{dash[0]} {dash[1]}"' if dash else ""
        self.svg.append(
            f'<line x1="{x1:.2f}" y1="{y1:.2f}" x2="{x2:.2f}" y2="{y2:.2f}" '
            f'stroke="{color}" stroke-width="{width}"{dash_attr}/>'
        )
        if not dash:
            self.draw.line(
                [(self._s(x1), self._s(y1)), (self._s(x2), self._s(y2))],
                fill=color,
                width=max(1, self._s(width)),
            )
            return
        length = hypot(x2 - x1, y2 - y1)
        if length == 0:
            return
        dx, dy = (x2 - x1) / length, (y2 - y1) / length
        step = dash[0] + dash[1]
        for start in np.arange(0, length, step):
            end = min(start + dash[0], length)
            self.draw.line(
                [
                    (self._s(x1 + dx * start), self._s(y1 + dy * start)),
                    (self._s(x1 + dx * end), self._s(y1 + dy * end)),
                ],
                fill=color,
                width=max(1, self._s(width)),
            )

    def polyline(self, points: list[tuple[float, float]], color: str, width: float) -> None:
        encoded = " ".join(f"{x:.2f},{y:.2f}" for x, y in points)
        self.svg.append(
            f'<polyline points="{encoded}" fill="none" stroke="{color}" '
            f'stroke-width="{width}" stroke-linejoin="round"/>'
        )
        self.draw.line(
            [(self._s(x), self._s(y)) for x, y in points],
            fill=color,
            width=max(1, self._s(width)),
            joint="curve",
        )

    def text(
        self,
        x: float,
        y: float,
        value: str,
        size: float = FONT_SIZE,
        color: str = "#111111",
        anchor: str = "start",
        bold: bool = False,
    ) -> None:
        weight = "700" if bold else "400"
        self.svg.append(
            f'<text x="{x:.2f}" y="{y:.2f}" fill="{color}" font-family="Arial, Helvetica, sans-serif" '
            f'font-size="{size}" font-weight="{weight}" text-anchor="{anchor}">{escape(value)}</text>'
        )
        pillow_anchor = {"start": "ls", "middle": "ms", "end": "rs"}[anchor]
        self.draw.text(
            (self._s(x), self._s(y)),
            value,
            fill=color,
            font=self._font(size, bold),
            anchor=pillow_anchor,
        )

    def marker(self, x: float, y: float, color: str, shape: str, radius: float = 6) -> None:
        if shape == "circle":
            self.svg.append(
                f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{radius}" fill="{color}"/>'
            )
            self.draw.ellipse(
                [
                    (self._s(x - radius), self._s(y - radius)),
                    (self._s(x + radius), self._s(y + radius)),
                ],
                fill=color,
            )
        else:
            self.svg.append(
                f'<rect x="{x-radius:.2f}" y="{y-radius:.2f}" width="{2*radius}" '
                f'height="{2*radius}" fill="{color}"/>'
            )
            self.draw.rectangle(
                [
                    (self._s(x - radius), self._s(y - radius)),
                    (self._s(x + radius), self._s(y + radius)),
                ],
                fill=color,
            )

    def save(
        self, svg_path: Path, png_path: Path, tiff_path: Path | None = None
    ) -> None:
        svg_path.write_text("\n".join([*self.svg, "</svg>"]), encoding="utf-8")
        preview = self.image.resize(
            (round(WIDTH * PNG_SCALE), round(HEIGHT * PNG_SCALE)),
            Image.Resampling.LANCZOS,
        )
        preview.save(png_path, format="PNG", optimize=True)
        if tiff_path is not None:
            self.image.save(
                tiff_path,
                format="TIFF",
                compression="tiff_lzw",
                dpi=(TIFF_DPI, TIFF_DPI),
            )


def read_cohort(path: Path, expected_n: int) -> pd.DataFrame:
    data = pd.read_csv(path)
    required = {"baseline_na", "followup_na", *METHODS.values()}
    assert not required.difference(data.columns), f"Missing core columns in {path.name}"
    assert len(data) == expected_n, f"Unexpected N in {path.name}: {len(data)}"
    assert data[list(required)].notna().all().all(), f"Missing core values in {path.name}"
    return data


def absolute_errors(data: pd.DataFrame) -> dict[str, np.ndarray]:
    observed = data["followup_na"].to_numpy()
    return {
        method: np.abs(data[column].to_numpy() - observed)
        for method, column in METHODS.items()
    }


def map_x(value: float, left: float, right: float, low: float, high: float) -> float:
    return left + (value - low) / (high - low) * (right - left)


def map_y(value: float, top: float, bottom: float, low: float, high: float) -> float:
    return bottom - (value - low) / (high - low) * (bottom - top)


def draw_ecdf(
    canvas: Canvas,
    data: pd.DataFrame,
    panel: str,
    cohort: str,
    left: float,
    right: float,
    show_y_labels: bool,
) -> None:
    top, bottom = 205, 590
    canvas.text(left, 55, f"{panel}  {cohort}", FONT_SIZE, bold=True)
    canvas.text(
        left,
        100,
        f"|Δ glucose| ≥100 mg/dL (N={len(data):,})",
        FONT_SIZE,
        "#555555",
    )
    for tick in range(0, 101, 20):
        y = map_y(tick, top, bottom, 0, 100)
        canvas.line(left, y, right, y, "#E5E5E5", 1)
        if show_y_labels:
            canvas.text(left - 12, y + 10, str(tick), FONT_SIZE, "#333333", "end")
    for tick in (0, 2.5, 5, 8, 12, 16):
        x = map_x(tick, left, right, 0, 16)
        canvas.line(x, bottom, x, bottom + 7, "#222222", 1)
        canvas.text(x, bottom + 40, str(tick), FONT_SIZE, "#333333", "middle")
    for threshold in (2.5, 5, 8):
        x = map_x(threshold, left, right, 0, 16)
        canvas.line(x, top, x, bottom, "#B8B8B8", 1, (5, 5))
    canvas.line(left, top, left, bottom, "#222222", 1.2)
    canvas.line(left, bottom, right, bottom, "#222222", 1.2)
    canvas.text(
        (left + right) / 2,
        685,
        "Absolute prediction error (mmol/L)",
        FONT_SIZE,
        anchor="middle",
    )

    errors_by_method = absolute_errors(data)
    for method, values in errors_by_method.items():
        x_values = np.sort(values)
        shown = x_values[x_values <= 16]
        points = [(left, bottom)]
        previous = 0.0
        for index, value in enumerate(shown, start=1):
            current = index / len(x_values) * 100
            x = map_x(float(value), left, right, 0, 16)
            points.extend(
                [(x, map_y(previous, top, bottom, 0, 100)), (x, map_y(current, top, bottom, 0, 100))]
            )
            previous = current
        points.append((right, map_y(previous, top, bottom, 0, 100)))
        canvas.polyline(points, METHOD_COLORS[method], 2.6)

    threshold_columns = [(5, left + 390), (8, left + 550)]
    canvas.text(
        left, 735, "Tail probability (%)", FONT_SIZE, "#333333", bold=True
    )
    for threshold, x in threshold_columns:
        canvas.text(
            x,
            735,
            f"|error| > {threshold}",
            FONT_SIZE,
            "#333333",
            "middle",
            bold=True,
        )
    canvas.line(left, 750, right, 750, "#D8D8D8", 1)
    for method, y in zip(METHODS, (790, 835, 880)):
        canvas.text(left, y, method, FONT_SIZE, METHOD_COLORS[method])
        for threshold, x in threshold_columns:
            estimate = np.mean(errors_by_method[method] > threshold) * 100
            canvas.text(x, y, f"{estimate:.1f}%", FONT_SIZE, "#333333", "middle")


def main() -> None:
    cohorts = {
        name: read_cohort(path, expected_n) for name, (path, expected_n) in COHORTS.items()
    }
    canvas = Canvas(TIFF_SCALE)

    large_change = {
        name: data.loc[data["delta_glucose"].abs().ge(100)].copy()
        for name, data in cohorts.items()
    }
    assert len(large_change["MIMIC-IV"]) == 318
    assert len(large_change["eICU-CRD"]) == 185

    draw_ecdf(canvas, large_change["MIMIC-IV"], "A", "MIMIC-IV", 80, 710, True)
    draw_ecdf(canvas, large_change["eICU-CRD"], "B", "eICU-CRD", 850, 1480, True)
    canvas.text(80, 190, "Cumulative proportion (%)", FONT_SIZE, "#333333")

    legend_y = 145
    for index, method in enumerate(METHODS):
        x = 380 + index * 300
        canvas.line(x, legend_y, x + 40, legend_y, METHOD_COLORS[method], 3)
        canvas.text(x + 55, legend_y + 10, method, FONT_SIZE)

    canvas.line(80, 910, 1480, 910, "#D8D8D8", 1)
    canvas.text(
        WIDTH / 2,
        945,
        "The coarser step pattern for no correction reflects integer-reported baseline sodium; corrected predictions are continuous.",
        FONT_SIZE * 0.82,
        "#555555",
        "middle",
    )

    svg_path = OUT_DIR / "Figure_2_Core_Results_draft.svg"
    png_path = OUT_DIR / "Figure_2_Core_Results_draft_lowres.png"
    tiff_path = (
        FINAL_DIR / "Supplementary_Figure_S1_Error_Distributions_final_600dpi.tiff"
        if "--final" in sys.argv[1:]
        else None
    )
    canvas.save(svg_path, png_path, tiff_path)
    assert svg_path.stat().st_size > 10_000
    assert png_path.stat().st_size > 10_000
    if tiff_path is not None:
        assert tiff_path.stat().st_size > 100_000
        with Image.open(tiff_path) as final_image:
            assert final_image.size == (
                round(WIDTH * TIFF_SCALE),
                round(HEIGHT * TIFF_SCALE),
            )
            assert final_image.mode == "RGB"
            assert all(abs(value - TIFF_DPI) < 1 for value in final_image.info["dpi"])
    print(svg_path)
    print(png_path)
    if tiff_path is not None:
        print(tiff_path)


if __name__ == "__main__":
    main()
