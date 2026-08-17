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
FINAL_DIR.mkdir(parents=True, exist_ok=True)
DATA_FILE = OUT_DIR / "Figure_3_glucose_change_strata_data.csv"
PNG_FILE = OUT_DIR / "Figure_3_Glucose_Change_Strata_draft_lowres.png"
SVG_FILE = OUT_DIR / "Figure_3_Glucose_Change_Strata_draft.svg"
TIFF_FILE = FINAL_DIR / "Figure_2_Glucose_Change_Strata_final_600dpi.tiff"

WIDTH, HEIGHT, PREVIEW_SCALE = 1800, 990, 0.85
FINAL_WIDTH_MM, FONT_PT, TIFF_DPI = 190, 8, 600
TIFF_SCALE = TIFF_DPI * FINAL_WIDTH_MM / 25.4 / WIDTH
FONT_SIZE = FONT_PT * 25.4 * WIDTH / (72 * FINAL_WIDTH_MM)
DATABASES = ["MIMIC-IV", "eICU-CRD"]
STRATA = ["<25", "25-99", ">=100"]
METHODS = {
    "Katz 1.6": {"color": "#0072B2", "shape": "circle", "offset": -10},
    "Hillier 2.4": {"color": "#D55E00", "shape": "square", "offset": 10},
}


def load_canvas_class():
    source = ROOT / "python" / "63_figure2_core_results_draft.py"
    spec = spec_from_file_location("figure2_canvas", source)
    assert spec and spec.loader
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    module.WIDTH = WIDTH
    module.HEIGHT = HEIGHT
    return module.Canvas


def read_results() -> pd.DataFrame:
    data = pd.read_csv(DATA_FILE)
    required = {
        "database",
        "stratum",
        "formula",
        "n",
        "bootstrap_unit",
        "n_bootstrap_units",
        "bootstrap_replicates",
        "no_correction_mae",
        "delta_mae",
        "ci_lower_95",
        "ci_upper_95",
    }
    assert not required.difference(data.columns)
    assert len(data) == len(DATABASES) * len(STRATA) * len(METHODS)
    assert set(data["database"]) == set(DATABASES)
    assert set(data["stratum"]) == set(STRATA)
    assert set(data["formula"]) == set(METHODS)
    assert (data["bootstrap_replicates"] == 2000).all()
    assert (data["ci_lower_95"] <= data["delta_mae"]).all()
    assert (data["delta_mae"] <= data["ci_upper_95"]).all()
    assert (
        data.groupby(["database", "stratum"])["no_correction_mae"].nunique()
        == 1
    ).all()
    return data


def map_y(value: float, top: float, bottom: float) -> float:
    low, high = -2.1, 0.8
    return bottom - (value - low) / (high - low) * (bottom - top)


def draw_panel(
    canvas,
    data: pd.DataFrame,
    database: str,
    panel: str,
    left: int,
    right: int,
) -> None:
    top, bottom = 220, 600
    panel_data = data.loc[data["database"].eq(database)].copy()
    x_positions = np.linspace(left + 140, right - 140, len(STRATA))

    canvas.text(left, 55, f"{panel}  {database}", FONT_SIZE, bold=True)
    subtitle = f"N={int(panel_data['n'].drop_duplicates().sum()):,}"
    if database == "eICU-CRD":
        subtitle += "; 129 hospitals"
    canvas.text(left, 95, subtitle, FONT_SIZE, "#555555")

    for tick in np.arange(-2.0, 0.51, 0.5):
        y = map_y(float(tick), top, bottom)
        canvas.line(left, y, right, y, "#E5E5E5", 1)
        canvas.text(left - 14, y + 8, f"{tick:g}", FONT_SIZE, "#333333", "end")
    zero_y = map_y(0, top, bottom)
    canvas.line(left, zero_y, right, zero_y, "#6E6E6E", 1.5, (6, 5))
    canvas.line(left, top, left, bottom, "#222222", 1.2)
    canvas.line(left, bottom, right, bottom, "#222222", 1.2)

    for method, style in METHODS.items():
        subset = (
            panel_data.loc[panel_data["formula"].eq(method)]
            .set_index("stratum")
            .loc[STRATA]
        )
        for x, (_, row) in zip(x_positions + style["offset"], subset.iterrows()):
            estimate = float(row["delta_mae"])
            lower_y = map_y(float(row["ci_lower_95"]), top, bottom)
            upper_y = map_y(float(row["ci_upper_95"]), top, bottom)
            y = map_y(estimate, top, bottom)
            canvas.line(x, lower_y, x, upper_y, style["color"], 2)
            canvas.line(x - 7, lower_y, x + 7, lower_y, style["color"], 1.6)
            canvas.line(x - 7, upper_y, x + 7, upper_y, style["color"], 1.6)
            canvas.marker(x, y, style["color"], style["shape"], 6.5)

    no_correction = (
        panel_data.drop_duplicates("stratum")
        .set_index("stratum")
        .loc[STRATA, "no_correction_mae"]
    )
    for x, stratum in zip(x_positions, STRATA):
        row = panel_data.loc[panel_data["stratum"].eq(stratum)].iloc[0]
        shown = stratum.replace("25-99", "25–99").replace(">=100", "≥100")
        canvas.line(x, bottom, x, bottom + 7, "#222222", 1)
        canvas.text(x, bottom + 36, shown, FONT_SIZE, "#333333", "middle")
        if database == "MIMIC-IV":
            sample_text = f"n={int(row['n']):,}"
        else:
            sample_text = f"n={int(row['n']):,}; H={int(row['n_bootstrap_units'])}"
        canvas.text(x, bottom + 70, sample_text, FONT_SIZE, "#555555", "middle")
        canvas.text(
            x,
            800,
            f"{float(no_correction.loc[stratum]):.2f}",
            FONT_SIZE,
            "#333333",
            "middle",
        )

    canvas.text(
        (left + right) / 2,
        715,
        "Absolute glucose change, |Δ glucose| (mg/dL)",
        FONT_SIZE,
        "#333333",
        "middle",
    )
    canvas.line(left, 738, right, 738, "#D8D8D8", 1)
    canvas.text(
        (left + right) / 2,
        765,
        "No-correction MAE (mmol/L)",
        FONT_SIZE,
        "#333333",
        "middle",
        bold=True,
    )


def main() -> None:
    assert abs(FONT_SIZE * FINAL_WIDTH_MM / WIDTH / 25.4 * 72 - FONT_PT) < 1e-12
    write_final = "--final" in sys.argv[1:]
    data = read_results()
    Canvas = load_canvas_class()
    canvas = Canvas(TIFF_SCALE if write_final else PREVIEW_SCALE)

    canvas.text(
        WIDTH / 2,
        135,
        "Paired ΔMAE (formula − no correction), mmol/L; negative values favor correction",
        FONT_SIZE,
        "#333333",
        "middle",
    )
    legend_y = 175
    canvas.line(410, legend_y, 455, legend_y, "#6E6E6E", 1.8, (6, 5))
    canvas.text(470, legend_y + 8, "No correction", FONT_SIZE)
    canvas.line(800, legend_y, 845, legend_y, METHODS["Katz 1.6"]["color"], 3)
    canvas.marker(823, legend_y, METHODS["Katz 1.6"]["color"], "circle", 5.5)
    canvas.text(860, legend_y + 8, "Katz 1.6", FONT_SIZE)
    canvas.line(1080, legend_y, 1125, legend_y, METHODS["Hillier 2.4"]["color"], 3)
    canvas.marker(1103, legend_y, METHODS["Hillier 2.4"]["color"], "square", 5.5)
    canvas.text(1140, legend_y + 8, "Hillier 2.4", FONT_SIZE)
    draw_panel(canvas, data, "MIMIC-IV", "A", 100, 830)
    draw_panel(canvas, data, "eICU-CRD", "B", 970, 1700)
    canvas.line(100, 824, 1700, 824, "#D8D8D8", 1)
    notes = [
        "95% CIs: 2,000 bootstrap replications (MIMIC-IV: patient; eICU-CRD: hospital cluster; seed 2025).",
        "Mutually exclusive strata; no interpolation. In the <25-mg/dL stratum, estimates and 95% CIs were near zero because the correction term was small.",
        "MIMIC-IV represents one health system; eICU hospitals may span strata.",
    ]
    for y, note in zip((860, 900, 940), notes):
        canvas.text(WIDTH / 2, y, note, FONT_SIZE, "#555555", "middle")

    SVG_FILE.write_text("\n".join([*canvas.svg, "</svg>"]), encoding="utf-8")
    preview = canvas.image.resize(
        (round(WIDTH * PREVIEW_SCALE), round(HEIGHT * PREVIEW_SCALE)),
        Image.Resampling.LANCZOS,
    )
    preview.save(PNG_FILE, format="PNG", optimize=True)
    assert SVG_FILE.stat().st_size > 10_000
    assert PNG_FILE.stat().st_size > 20_000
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
