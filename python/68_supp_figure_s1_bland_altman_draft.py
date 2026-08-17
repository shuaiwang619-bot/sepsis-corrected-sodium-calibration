from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import sys

import numpy as np
import pandas as pd
from PIL import Image


SEED = 2025
np.random.seed(SEED)

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "outputs" / "corrected_sodium_figure_drafts_20260805"
FINAL_DIR = ROOT / "outputs" / "corrected_sodium_figures_final_20260805"
PNG_FILE = OUT_DIR / "Supplementary_Figure_S1_Bland_Altman_draft_lowres.png"
SVG_FILE = OUT_DIR / "Supplementary_Figure_S1_Bland_Altman_draft.svg"
TIFF_FILE = FINAL_DIR / "Figure_3_Prediction_Error_final_600dpi.tiff"

SOURCES = {
    "MIMIC-IV": (
        ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "mimic_event_level.csv",
        ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "table_bland_altman_proportional_bias.csv",
        1539,
    ),
    "eICU-CRD": (
        ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "eicu_event_level.csv",
        ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "table_bland_altman_proportional_bias.csv",
        643,
    ),
}

METHODS = {
    "Katz 1.6": ("predicted_followup_na_katz", "#0072B2", "#8BC8E8"),
    "Hillier 2.4": ("predicted_followup_na_hillier", "#D55E00", "#EFB18E"),
}

WIDTH, HEIGHT, PREVIEW_SCALE = 1800, 1480, 0.65
FINAL_WIDTH_MM, FONT_PT, TIFF_DPI = 190, 8, 600
TIFF_SCALE = TIFF_DPI * FINAL_WIDTH_MM / 25.4 / WIDTH
FONT_SIZE = FONT_PT * 25.4 * WIDTH / (72 * FINAL_WIDTH_MM)


def load_inputs():
    loaded = {}
    for database, (event_file, summary_file, expected_n) in SOURCES.items():
        usecols = [
            "followup_na",
            "predicted_followup_na_katz",
            "predicted_followup_na_hillier",
        ]
        if database == "eICU-CRD":
            usecols.append("hospitalid")
        events = pd.read_csv(event_file, usecols=usecols)
        summary = pd.read_csv(summary_file).set_index("formula")
        assert len(events) == expected_n and not events.isna().any().any()
        assert set(METHODS).issubset(summary.index)
        loaded[database] = (events, summary)
    return loaded


def load_canvas_class():
    source = ROOT / "python" / "63_figure2_core_results_draft.py"
    spec = spec_from_file_location("figure2_canvas", source)
    assert spec and spec.loader
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    module.WIDTH = WIDTH
    module.HEIGHT = HEIGHT
    return module.Canvas


def map_x(value, left, right):
    return left + (value - 100) / 80 * (right - left)


def map_y(value, top, bottom):
    return bottom - (value + 30) / 60 * (bottom - top)


def fmt(value, digits=2):
    return f"{value:.{digits}f}".replace("-", "−")


def point(canvas, x, y, svg_color, png_color, radius=2.2):
    canvas.svg.append(
        f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{radius}" '
        f'fill="{svg_color}" fill-opacity="0.24"/>'
    )
    canvas.draw.ellipse(
        [
            (canvas._s(x - radius), canvas._s(y - radius)),
            (canvas._s(x + radius), canvas._s(y + radius)),
        ],
        fill=png_color,
    )


def upper_outlier(canvas, x, top, svg_color, png_color):
    points = [(x, top + 2), (x - 5, top + 11), (x + 5, top + 11)]
    canvas.svg.append(
        '<polygon points="{}" fill="{}"/>'.format(
            " ".join(f"{px:.2f},{py:.2f}" for px, py in points), svg_color
        )
    )
    canvas.draw.polygon(
        [(canvas._s(px), canvas._s(py)) for px, py in points], fill=png_color
    )
    canvas.text(
        x + 8,
        top + 17,
        "one value above axis range",
        FONT_SIZE * 0.72,
        "#555555",
    )


def draw_panel(canvas, panel, database, method, events, summary, bounds):
    left, right, top, bottom = bounds
    plot_left, plot_right = left + 90, right - 20
    plot_top, plot_bottom = top + 96, bottom - 60
    column, color, point_color = METHODS[method]
    measured_value = events["followup_na"]
    difference = events[column] - events["followup_na"]
    row = summary.loc[method]
    bias = float(row["bias"])
    loa_lower = float(row["loa_lower"])
    loa_upper = float(row["loa_upper"])
    bias_ci = (float(row["bias_ci_lower_95"]), float(row["bias_ci_upper_95"]))
    loa_lower_ci = (
        float(row["loa_lower_ci_lower_95"]),
        float(row["loa_lower_ci_upper_95"]),
    )
    loa_upper_ci = (
        float(row["loa_upper_ci_lower_95"]),
        float(row["loa_upper_ci_upper_95"]),
    )
    assert np.isclose(difference.mean(), bias)
    assert np.isclose(bias - 1.96 * difference.std(ddof=1), loa_lower)
    assert np.isclose(bias + 1.96 * difference.std(ddof=1), loa_upper)
    assert measured_value.between(100, 180).all() and difference.between(-30, 40).all()

    canvas.text(left, top + 18, f"{panel}  {database} — {method}", FONT_SIZE, "#222222", bold=True)
    n_text = f"N={len(events):,}" + ("; 129 hospitals" if database == "eICU-CRD" else "")
    canvas.text(
        left,
        top + 48,
        f"{n_text} | Bias {fmt(bias)} ({fmt(bias_ci[0])}, {fmt(bias_ci[1])})",
        FONT_SIZE * 0.78,
        "#444444",
    )
    canvas.text(
        left,
        top + 72,
        f"95% LoA {fmt(loa_lower)} ({fmt(loa_lower_ci[0])}, {fmt(loa_lower_ci[1])}) to "
        f"{fmt(loa_upper)} ({fmt(loa_upper_ci[0])}, {fmt(loa_upper_ci[1])})",
        FONT_SIZE * 0.78,
        "#444444",
    )
    for tick in range(100, 181, 20):
        x = map_x(tick, plot_left, plot_right)
        canvas.line(x, plot_top, x, plot_bottom, "#EBEBEB", 1)
        canvas.text(x, plot_bottom + 28, str(tick), FONT_SIZE * 0.9, "#555555", "middle")
    for tick in range(-30, 31, 10):
        y = map_y(tick, plot_top, plot_bottom)
        canvas.line(plot_left, y, plot_right, y, "#E5E5E5", 1)
        canvas.text(plot_left - 14, y + 7, str(tick), FONT_SIZE * 0.9, "#555555", "end")

    for x_value, y_value in zip(measured_value, difference):
        x = map_x(float(x_value), plot_left, plot_right)
        if y_value > 30:
            upper_outlier(canvas, x, plot_top, color, point_color)
        else:
            point(canvas, x, map_y(float(y_value), plot_top, plot_bottom), color, point_color)

    canvas.line(plot_left, map_y(0, plot_top, plot_bottom), plot_right, map_y(0, plot_top, plot_bottom), "#999999", 1.2, (3, 4))
    canvas.line(plot_left, map_y(bias, plot_top, plot_bottom), plot_right, map_y(bias, plot_top, plot_bottom), "#222222", 1.8)
    for value in (loa_lower, loa_upper):
        canvas.line(plot_left, map_y(value, plot_top, plot_bottom), plot_right, map_y(value, plot_top, plot_bottom), "#555555", 1.5, (8, 5))
    canvas.line(plot_left, plot_top, plot_left, plot_bottom, "#555555", 1.2)
    canvas.line(plot_left, plot_bottom, plot_right, plot_bottom, "#555555", 1.2)


def main():
    data = load_inputs()
    write_final = "--final" in sys.argv[1:]
    assert abs(FONT_SIZE * FINAL_WIDTH_MM / WIDTH / 25.4 * 72 - FONT_PT) < 1e-12
    Canvas = load_canvas_class()
    canvas = Canvas(TIFF_SCALE if write_final else PREVIEW_SCALE)
    canvas.text(
        100,
        52,
        "Prediction-error plots: predicted − measured follow-up sodium (mmol/L)",
        FONT_SIZE,
        "#333333",
        bold=True,
    )
    layouts = [
        ("A", "MIMIC-IV", "Katz 1.6", (100, 860, 85, 650)),
        ("B", "MIMIC-IV", "Hillier 2.4", (950, 1710, 85, 650)),
        ("C", "eICU-CRD", "Katz 1.6", (100, 860, 730, 1295)),
        ("D", "eICU-CRD", "Hillier 2.4", (950, 1710, 730, 1295)),
    ]
    for panel, database, method, bounds in layouts:
        events, summary = data[database]
        draw_panel(canvas, panel, database, method, events, summary, bounds)
    canvas.text(
        WIDTH / 2,
        1350,
        "Subsequently measured sodium (mmol/L)",
        FONT_SIZE,
        "#333333",
        "middle",
    )
    canvas.line(100, 1380, 1710, 1380, "#D8D8D8", 1)
    canvas.text(
        WIDTH / 2,
        1407,
        "Solid line, mean bias; dashed lines, 95% limits of agreement; dotted line, zero error. Triangle marks one value above the axis range.",
        FONT_SIZE * 0.76,
        "#555555",
        "middle",
    )
    canvas.text(
        WIDTH / 2,
        1435,
        "Parentheses are 95% CIs from patient bootstrap (MIMIC-IV) or hospital-cluster bootstrap (eICU-CRD), including LoA CIs (2,000 replicates; seed 2025).",
        FONT_SIZE * 0.72,
        "#555555",
        "middle",
    )
    canvas.text(
        WIDTH / 2,
        1463,
        "The x-axis is measured follow-up sodium, not the mean of predicted and measured values; these are prediction-error plots, not standard Bland-Altman plots.",
        FONT_SIZE * 0.72,
        "#555555",
        "middle",
    )
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    FINAL_DIR.mkdir(parents=True, exist_ok=True)
    SVG_FILE.write_text("\n".join([*canvas.svg, "</svg>"]), encoding="utf-8")
    preview = canvas.image.resize(
        (round(WIDTH * PREVIEW_SCALE), round(HEIGHT * PREVIEW_SCALE)),
        Image.Resampling.LANCZOS,
    )
    preview.save(PNG_FILE, format="PNG", optimize=True)

    assert SVG_FILE.stat().st_size > 100_000
    assert PNG_FILE.stat().st_size > 50_000
    if write_final:
        canvas.image.save(
            TIFF_FILE,
            format="TIFF",
            compression="tiff_lzw",
            dpi=(TIFF_DPI, TIFF_DPI),
        )
        assert TIFF_FILE.stat().st_size > 100_000
        with Image.open(TIFF_FILE) as final_image:
            assert final_image.size == (
                round(WIDTH * TIFF_SCALE),
                round(HEIGHT * TIFF_SCALE),
            )
            assert final_image.mode == "RGB"
            assert all(abs(value - TIFF_DPI) < 1 for value in final_image.info["dpi"])
    print(PNG_FILE)
    print(SVG_FILE)
    if write_final:
        print(TIFF_FILE)


if __name__ == "__main__":
    main()
