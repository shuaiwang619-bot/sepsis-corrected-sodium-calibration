from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import sys
from xml.sax.saxutils import escape

import numpy as np
import pandas as pd
from PIL import Image


SEED = 2025
np.random.seed(SEED)

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "outputs" / "corrected_sodium_figure_drafts_20260805"
FINAL_DIR = ROOT / "outputs" / "corrected_sodium_figures_final_20260805"
PNG_FILE = OUT_DIR / "Figure_1_Cohort_Flow_draft_lowres.png"
SVG_FILE = OUT_DIR / "Figure_1_Cohort_Flow_draft.svg"
TIFF_FILE = FINAL_DIR / "Figure_1_Cohort_Flow_final_600dpi.tiff"

WIDTH, HEIGHT, PREVIEW_SCALE = 1800, 1680, 0.75
FINAL_WIDTH_MM, FONT_PT, TIFF_DPI = 190, 8, 600
TIFF_SCALE = TIFF_DPI * FINAL_WIDTH_MM / 25.4 / WIDTH
FONT_SIZE = FONT_PT * 25.4 * WIDTH / (72 * FINAL_WIDTH_MM)
BOX_HEIGHT = 90
ROW_STEP = 150
Y_POSITIONS = [100 + index * ROW_STEP for index in range(7)]

COHORTS = {
    "MIMIC-IV": {
        "panel": "A",
        "flow": ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "mimic_flow.csv",
        "events": ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "mimic_event_level.csv",
        "selection": ROOT
        / "outputs"
        / "mimic_corrected_sodium_calibration_final_20260730"
        / "table_followup_selection.csv",
        "left": 80,
        "right": 800,
        "stroke": "#1F4E79",
        "fill": "#EAF2F8",
        "labels": [
            ["First adult Sepsis-3 ICU stay", "per patient"],
            ["Valid same-specimen baseline Na + glucose", "within −6 to +6 h of ICU admission"],
            ["Baseline glucose ≥180 mg/dL"],
            ["After excluding DKA/HHS diagnoses"],
            ["After excluding ESRD/chronic dialysis"],
            ["Eligible paired follow-up >2 to ≤6 h"],
            ["Final analysis cohort", "after RRT-window exclusion"],
        ],
    },
    "eICU-CRD": {
        "panel": "B",
        "flow": ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "eicu_flow.csv",
        "events": ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "eicu_event_level.csv",
        "selection": ROOT
        / "outputs"
        / "eicu_corrected_sodium_calibration_20260730"
        / "table_followup_selection.csv",
        "left": 1000,
        "right": 1720,
        "stroke": "#2E7D64",
        "fill": "#EAF5F0",
        "labels": [
            [
                "First qualifying adult ICU stay per patient",
                "operational admission-time sepsis definition",
            ],
            ["Same-offset central-lab baseline Na + glucose", "within −6 to +6 h of ICU admission"],
            ["Baseline glucose ≥180 mg/dL"],
            ["After excluding DKA/HHS diagnoses"],
            ["After excluding ESRD/chronic dialysis"],
            ["Eligible paired follow-up >2 to ≤6 h"],
            ["Final analysis cohort", "after RRT-window exclusion"],
        ],
    },
}

EXCLUSION_REASONS = [
    "no eligible baseline pair",
    "baseline glucose <180 mg/dL",
    "DKA/HHS diagnosis",
    "ESRD/chronic dialysis",
    "no eligible >2 to ≤6 h follow-up",
    "RRT during exclusion window",
]


def load_canvas_class():
    source = ROOT / "python" / "63_figure2_core_results_draft.py"
    spec = spec_from_file_location("figure2_canvas", source)
    assert spec and spec.loader
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    module.WIDTH = WIDTH
    module.HEIGHT = HEIGHT
    return module.Canvas


def rounded_rect(canvas, left, top, right, bottom, fill, stroke, width=1.8, radius=10):
    canvas.svg.append(
        f'<rect x="{left:.2f}" y="{top:.2f}" width="{right-left:.2f}" '
        f'height="{bottom-top:.2f}" rx="{radius}" fill="{fill}" '
        f'stroke="{stroke}" stroke-width="{width}"/>'
    )
    canvas.draw.rounded_rectangle(
        [
            (canvas._s(left), canvas._s(top)),
            (canvas._s(right), canvas._s(bottom)),
        ],
        radius=canvas._s(radius),
        fill=fill,
        outline=stroke,
        width=max(1, canvas._s(width)),
    )


def dashed_rect(canvas, left, top, right, bottom, fill, stroke, width=1.2):
    dash, gap = 8, 6
    canvas.svg.append(
        f'<rect x="{left:.2f}" y="{top:.2f}" width="{right-left:.2f}" '
        f'height="{bottom-top:.2f}" rx="7" fill="{fill}" stroke="{stroke}" '
        f'stroke-width="{width}" stroke-dasharray="{dash} {gap}"/>'
    )
    canvas.draw.rounded_rectangle(
        [
            (canvas._s(left), canvas._s(top)),
            (canvas._s(right), canvas._s(bottom)),
        ],
        radius=canvas._s(7),
        fill=fill,
    )
    line_width = max(1, canvas._s(width))
    for start in np.arange(left + 7, right - 7, dash + gap):
        end = min(start + dash, right - 7)
        canvas.draw.line(
            [(canvas._s(start), canvas._s(top)), (canvas._s(end), canvas._s(top))],
            fill=stroke,
            width=line_width,
        )
        canvas.draw.line(
            [
                (canvas._s(start), canvas._s(bottom)),
                (canvas._s(end), canvas._s(bottom)),
            ],
            fill=stroke,
            width=line_width,
        )
    for start in np.arange(top + 7, bottom - 7, dash + gap):
        end = min(start + dash, bottom - 7)
        canvas.draw.line(
            [(canvas._s(left), canvas._s(start)), (canvas._s(left), canvas._s(end))],
            fill=stroke,
            width=line_width,
        )
        canvas.draw.line(
            [
                (canvas._s(right), canvas._s(start)),
                (canvas._s(right), canvas._s(end)),
            ],
            fill=stroke,
            width=line_width,
        )


def arrow(canvas, x, top, bottom, color="#777777"):
    tip = bottom
    canvas.line(x, top, x, tip - 10, color, 1.6)
    points = [(x, tip), (x - 7, tip - 11), (x + 7, tip - 11)]
    encoded = " ".join(f"{px:.2f},{py:.2f}" for px, py in points)
    canvas.svg.append(f'<polygon points="{encoded}" fill="{color}"/>')
    canvas.draw.polygon(
        [(canvas._s(px), canvas._s(py)) for px, py in points], fill=color
    )


def draw_box(canvas, left, top, right, lines, n_text, stroke, fill="white", final=False):
    rounded_rect(
        canvas,
        left,
        top,
        right,
        top + BOX_HEIGHT,
        fill,
        stroke,
        width=2.4 if final else 1.8,
    )
    content = [*lines, n_text]
    spacing = 28
    first_baseline = top + (BOX_HEIGHT - spacing * (len(content) - 1)) / 2 + 8
    for index, line in enumerate(content):
        canvas.text(
            (left + right) / 2,
            first_baseline + index * spacing,
            line,
            FONT_SIZE,
            "#222222",
            "middle",
            bold=final or index == len(content) - 1,
        )


def read_content(name, config):
    flow = pd.read_csv(config["flow"])
    assert flow["step"].tolist() == list(range(1, 9))
    assert flow.loc[6, "n"] == flow.loc[7, "n"]
    counts = flow.loc[:6, "n"].astype(int).tolist()
    exclusions = [counts[i] - counts[i + 1] for i in range(6)]
    assert all(value >= 0 for value in exclusions)

    event_columns = ["delta_glucose", "hospitalid"] if name == "eICU-CRD" else ["delta_glucose"]
    events = pd.read_csv(config["events"], usecols=event_columns)
    assert len(events) == counts[-1]
    high_change_n = int(events["delta_glucose"].abs().ge(100).sum())
    expected = 318 if name == "MIMIC-IV" else 185
    assert high_change_n == expected

    selection = pd.read_csv(config["selection"]).set_index("group")
    with_followup = selection.loc["eligible_2_to_6h_followup"]
    without_followup = selection.loc["no_eligible_2_to_6h_followup"]
    assert int(with_followup["n"]) == counts[5]
    assert int(without_followup["n"]) == exclusions[4]
    selection_stats = {
        "loss_pct": exclusions[4] / counts[4] * 100,
        "mortality_with": float(with_followup["hospital_death_pct"]) * 100,
        "mortality_without": float(without_followup["hospital_death_pct"]) * 100,
    }
    hospital_n = int(events["hospitalid"].nunique()) if name == "eICU-CRD" else None
    if name == "eICU-CRD":
        assert hospital_n == 129
    return counts, exclusions, high_change_n, selection_stats, hospital_n


def draw_followup_callout(canvas, center, stats, excluded_n):
    top, bottom = 795, 845
    dashed_rect(
        canvas,
        center - 325,
        top,
        center + 325,
        bottom,
        "#FFF9F1",
        "#B58B55",
    )
    note_size = FONT_SIZE * 0.82
    canvas.text(
        center,
        814,
        f'No follow-up pair: n={excluded_n:,} ({stats["loss_pct"]:.1f}%)',
        note_size,
        "#5B4630",
        "middle",
        bold=True,
    )
    canvas.text(
        center,
        835,
        f'Mortality: {stats["mortality_with"]:.1f}% with vs '
        f'{stats["mortality_without"]:.1f}% without follow-up',
        note_size,
        "#5B4630",
        "middle",
    )


def draw_column(canvas, name, config):
    counts, exclusions, high_change_n, selection_stats, hospital_n = read_content(
        name, config
    )
    left, right = config["left"], config["right"]
    center = (left + right) / 2
    stroke, fill = config["stroke"], config["fill"]

    canvas.text(
        left,
        55,
        f'{config["panel"]}  {name}',
        FONT_SIZE,
        stroke,
        bold=True,
    )
    canvas.line(left, 72, right, 72, stroke, 2)

    for index, (top, lines, count) in enumerate(
        zip(Y_POSITIONS, config["labels"], counts)
    ):
        n_text = f"N={count:,}"
        if name == "eICU-CRD" and index == 6:
            n_text = f"N={count:,}; {hospital_n} hospitals"
        draw_box(
            canvas,
            left,
            top,
            right,
            lines,
            n_text,
            stroke,
            fill=fill if index in (0, 6) else "white",
            final=index == 6,
        )
        if index == len(Y_POSITIONS) - 1:
            continue
        next_top = Y_POSITIONS[index + 1]
        arrow(canvas, center, top + BOX_HEIGHT + 4, next_top - 4)
        label_y = (top + BOX_HEIGHT + next_top) / 2
        if index == 4:
            draw_followup_callout(
                canvas, center, selection_stats, exclusions[index]
            )
            continue
        rounded_rect(
            canvas,
            center - 325,
            label_y - 18,
            center + 325,
            label_y + 18,
            "white",
            "white",
            width=0,
            radius=0,
        )
        canvas.text(
            center,
            label_y + 8,
            f"Excluded n={exclusions[index]:,}: {EXCLUSION_REASONS[index]}",
            FONT_SIZE,
            "#555555",
            "middle",
        )

    subgroup_top = 1170
    arrow(canvas, center, Y_POSITIONS[-1] + BOX_HEIGHT + 4, subgroup_top - 4)
    percentage = high_change_n / counts[-1] * 100
    draw_box(
        canvas,
        left + 60,
        subgroup_top,
        right - 60,
        ["High-change subgroup", "|Δ glucose| ≥100 mg/dL"],
        f"N={high_change_n:,} ({percentage:.1f}%)",
        "#C97900",
        fill="#FFF4E5",
        final=True,
    )


def main():
    assert abs(FONT_SIZE * FINAL_WIDTH_MM / WIDTH / 25.4 * 72 - FONT_PT) < 1e-12
    write_final = "--final" in sys.argv[1:]
    Canvas = load_canvas_class()
    canvas = Canvas(TIFF_SCALE if write_final else PREVIEW_SCALE)
    for name, config in COHORTS.items():
        draw_column(canvas, name, config)

    canvas.line(80, 1300, 1720, 1300, "#D8D8D8", 1)
    notes = [
        "Data sources: MIMIC-IV v3.1 and eICU-CRD v2.0.",
        "Baseline window: −6 to +6 h from ICU admission; follow-up pair: >2 to ≤6 h after baseline; RRT window: 24 h before baseline through follow-up.",
        "Primary DKA/HHS exclusions were diagnosis based; laboratory definitions were used only in sensitivity analyses.",
        "Starting denominators are database specific and not directly comparable.",
        "MIMIC-IV used Sepsis-3; eICU-CRD used sepsis/septic shock diagnoses recorded within ±6 h of ICU admission",
        "or a sepsis-related APACHE admission diagnosis; the eICU-CRD definition was not considered equivalent to Sepsis-3.",
        "For eICU-CRD, same-offset central-laboratory pairing was an operational proxy for same-specimen pairing.",
        "Mortality comparisons used pre-RRT-window groups: MIMIC-IV, n=1,607 vs 3,327; eICU-CRD, n=656 vs 3,508.",
        "Group characteristics and best/worst-case bounds are in Supplementary Table S1, Panels A and B, respectively.",
        "Na, sodium; DKA, diabetic ketoacidosis; HHS, hyperosmolar hyperglycemic state; ESRD, end-stage renal disease; RRT, renal replacement therapy.",
    ]
    for y, note in zip((1325, 1357, 1389, 1421, 1453, 1485, 1517, 1549, 1581, 1613), notes):
        canvas.text(WIDTH / 2, y, note, FONT_SIZE, "#555555", "middle")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    FINAL_DIR.mkdir(parents=True, exist_ok=True)
    SVG_FILE.write_text("\n".join([*canvas.svg, "</svg>"]), encoding="utf-8")
    preview = canvas.image.resize(
        (round(WIDTH * PREVIEW_SCALE), round(HEIGHT * PREVIEW_SCALE)),
        Image.Resampling.LANCZOS,
    )
    preview.save(PNG_FILE, format="PNG", optimize=True)
    assert SVG_FILE.stat().st_size > 10_000
    assert PNG_FILE.stat().st_size > 30_000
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
