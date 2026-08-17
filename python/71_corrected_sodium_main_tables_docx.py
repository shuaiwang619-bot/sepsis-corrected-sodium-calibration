from __future__ import annotations

from pathlib import Path
from zipfile import ZipFile
import xml.etree.ElementTree as ET

import pandas as pd
from docx import Document
from docx.enum.section import WD_ORIENT
from docx.enum.table import WD_CELL_VERTICAL_ALIGNMENT, WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt


ROOT = Path(__file__).resolve().parents[1]
WORK_DIR = ROOT / "outputs" / "corrected_sodium_tables_work_20260805"
FINAL_DIR = ROOT / "outputs" / "corrected_sodium_tables_final_20260806"
FINAL_DIR.mkdir(parents=True, exist_ok=True)

T1_FILE = FINAL_DIR / "Table_1_Cohort_Characteristics.docx"
T2_FILE = FINAL_DIR / "Table_2_Formula_Performance.docx"
T3_FILE = FINAL_DIR / "Table_3_Sodium_Category_Concordance.docx"

FONT = "Times New Roman"
BODY_SIZE = 10.5
COMPACT_SIZE = 9.5
NOTE_SIZE = 8.5
CELL_MARGINS_DXA = {"top": 70, "bottom": 70, "start": 100, "end": 100}

# compact_reference_guide with a named biomedical-manuscript-table override.
PORTRAIT_WIDTH_DXA = 9360
LANDSCAPE_WIDTH_DXA = 14400
TABLE_INDENT_DXA = 120


def ensure_child(parent, tag: str):
    child = parent.find(qn(tag))
    if child is None:
        child = OxmlElement(tag)
        parent.append(child)
    return child


def set_width(parent, tag: str, width: int) -> None:
    node = ensure_child(parent, tag)
    node.set(qn("w:w"), str(width))
    node.set(qn("w:type"), "dxa")


def set_border(parent, side: str, style: str, size: int = 0) -> None:
    borders_tag = "w:tblBorders" if parent.tag.endswith("tblPr") else "w:tcBorders"
    borders = ensure_child(parent, borders_tag)
    border = ensure_child(borders, f"w:{side}")
    border.set(qn("w:val"), style)
    if style != "nil":
        border.set(qn("w:sz"), str(size))
        border.set(qn("w:space"), "0")
        border.set(qn("w:color"), "000000")


def set_run_font(run, size: float, bold: bool = False, italic: bool = False) -> None:
    run.font.name = FONT
    run._element.get_or_add_rPr().get_or_add_rFonts().set(qn("w:ascii"), FONT)
    run._element.get_or_add_rPr().get_or_add_rFonts().set(qn("w:hAnsi"), FONT)
    run._element.get_or_add_rPr().get_or_add_rFonts().set(qn("w:eastAsia"), FONT)
    run.font.size = Pt(size)
    run.bold = bold
    run.italic = italic


def configure_document(doc: Document, *, landscape: bool, body_size: float) -> None:
    section = doc.sections[0]
    section.top_margin = Inches(0.5 if landscape else 0.75)
    section.bottom_margin = Inches(0.5 if landscape else 0.75)
    section.left_margin = Inches(0.5 if landscape else 1.0)
    section.right_margin = Inches(0.5 if landscape else 1.0)
    section.header_distance = Inches(0.3)
    section.footer_distance = Inches(0.3)
    if landscape:
        section.orientation = WD_ORIENT.LANDSCAPE
        section.page_width = Inches(11)
        section.page_height = Inches(8.5)
    else:
        section.page_width = Inches(8.5)
        section.page_height = Inches(11)

    normal = doc.styles["Normal"]
    normal.font.name = FONT
    normal._element.rPr.rFonts.set(qn("w:ascii"), FONT)
    normal._element.rPr.rFonts.set(qn("w:hAnsi"), FONT)
    normal._element.rPr.rFonts.set(qn("w:eastAsia"), FONT)
    normal.font.size = Pt(body_size)
    normal.paragraph_format.space_before = Pt(0)
    normal.paragraph_format.space_after = Pt(0)
    normal.paragraph_format.line_spacing = 1.0
    doc.core_properties.author = ""
    doc.core_properties.last_modified_by = ""


def add_title(doc: Document, text: str) -> None:
    paragraph = doc.add_paragraph()
    paragraph.paragraph_format.space_after = Pt(5)
    paragraph.paragraph_format.keep_with_next = True
    run = paragraph.add_run(text)
    set_run_font(run, 11, bold=True)


def add_panel_heading(doc: Document, text: str) -> None:
    paragraph = doc.add_paragraph()
    paragraph.paragraph_format.space_before = Pt(3)
    paragraph.paragraph_format.space_after = Pt(3)
    paragraph.paragraph_format.keep_with_next = True
    run = paragraph.add_run(text)
    set_run_font(run, 10, bold=True)


def add_note(doc: Document, text: str) -> None:
    paragraph = doc.add_paragraph()
    paragraph.paragraph_format.space_before = Pt(2)
    paragraph.paragraph_format.space_after = Pt(0)
    paragraph.paragraph_format.line_spacing = 1.0
    run = paragraph.add_run(text)
    set_run_font(run, NOTE_SIZE)


def set_cell_text(
    cell,
    text: str,
    *,
    size: float,
    bold: bool = False,
    alignment: WD_ALIGN_PARAGRAPH = WD_ALIGN_PARAGRAPH.CENTER,
) -> None:
    cell.text = ""
    paragraph = cell.paragraphs[0]
    paragraph.alignment = alignment
    paragraph.paragraph_format.space_before = Pt(0)
    paragraph.paragraph_format.space_after = Pt(0)
    paragraph.paragraph_format.line_spacing = 1.0
    run = paragraph.add_run(str(text))
    set_run_font(run, size, bold=bold)
    cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER


def set_repeat_header(row) -> None:
    tr_pr = row._tr.get_or_add_trPr()
    header = OxmlElement("w:tblHeader")
    header.set(qn("w:val"), "true")
    tr_pr.append(header)


def prevent_row_split(row) -> None:
    tr_pr = row._tr.get_or_add_trPr()
    tr_pr.append(OxmlElement("w:cantSplit"))


def apply_table_geometry(table, widths: list[int]) -> None:
    total = sum(widths)
    table.alignment = WD_TABLE_ALIGNMENT.LEFT
    table.autofit = False
    table_pr = table._tbl.tblPr
    set_width(table_pr, "w:tblW", total)
    indent = ensure_child(table_pr, "w:tblInd")
    indent.set(qn("w:w"), str(TABLE_INDENT_DXA))
    indent.set(qn("w:type"), "dxa")
    layout = ensure_child(table_pr, "w:tblLayout")
    layout.set(qn("w:type"), "fixed")

    grid = table._tbl.tblGrid
    for child in list(grid):
        grid.remove(child)
    for width in widths:
        col = OxmlElement("w:gridCol")
        col.set(qn("w:w"), str(width))
        grid.append(col)

    for row in table.rows:
        prevent_row_split(row)
        for index, cell in enumerate(row.cells):
            cell_pr = cell._tc.get_or_add_tcPr()
            set_width(cell_pr, "w:tcW", widths[index])
            margins = ensure_child(cell_pr, "w:tcMar")
            for side, value in CELL_MARGINS_DXA.items():
                margin = ensure_child(margins, f"w:{side}")
                margin.set(qn("w:w"), str(value))
                margin.set(qn("w:type"), "dxa")


def apply_three_line_borders(table, separator_rows: list[int] | None = None) -> None:
    table_pr = table._tbl.tblPr
    for side in ("top", "left", "bottom", "right", "insideH", "insideV"):
        set_border(table_pr, side, "nil")
    set_border(table_pr, "top", "single", 10)
    set_border(table_pr, "bottom", "single", 10)
    for cell in table.rows[0].cells:
        set_border(cell._tc.get_or_add_tcPr(), "bottom", "single", 8)
    for row_index in separator_rows or []:
        for cell in table.rows[row_index].cells:
            set_border(cell._tc.get_or_add_tcPr(), "top", "single", 6)


def add_table(
    doc: Document,
    headers: list[str],
    rows: list[list[str]],
    widths: list[int],
    *,
    size: float,
    left_columns: set[int],
    separator_rows: list[int] | None = None,
):
    assert len(headers) == len(widths)
    assert all(len(row) == len(headers) for row in rows)
    table = doc.add_table(rows=1, cols=len(headers))
    for index, header in enumerate(headers):
        set_cell_text(
            table.rows[0].cells[index],
            header,
            size=size,
            bold=True,
            alignment=(
                WD_ALIGN_PARAGRAPH.LEFT
                if index in left_columns
                else WD_ALIGN_PARAGRAPH.CENTER
            ),
        )
    set_repeat_header(table.rows[0])
    for values in rows:
        row = table.add_row()
        for index, value in enumerate(values):
            set_cell_text(
                row.cells[index],
                value,
                size=size,
                alignment=(
                    WD_ALIGN_PARAGRAPH.LEFT
                    if index in left_columns
                    else WD_ALIGN_PARAGRAPH.CENTER
                ),
            )
    apply_table_geometry(table, widths)
    apply_three_line_borders(table, separator_rows)
    return table


def fmt_ci(estimate: float, lower: float, upper: float, digits: int = 2) -> str:
    return f"{estimate:.{digits}f} ({lower:.{digits}f} to {upper:.{digits}f})"


def fmt_pct_ci(estimate: float, lower: float, upper: float) -> str:
    return f"{100 * estimate:.1f} ({100 * lower:.1f} to {100 * upper:.1f})"


def fmt_pp_difference(estimate: float, lower: float, upper: float) -> str:
    return (
        f"{100 * estimate:+.1f} "
        f"({100 * lower:+.1f} to {100 * upper:+.1f})"
    )


def build_table1() -> None:
    data = pd.read_csv(WORK_DIR / "table1_cohort_characteristics.csv")
    assert len(data) == 19
    doc = Document()
    configure_document(doc, landscape=False, body_size=BODY_SIZE)
    doc.core_properties.title = "Table 1. Characteristics of the final analysis cohorts"
    add_title(doc, doc.core_properties.title)
    rows = data.iloc[:, 1:].astype(str).values.tolist()
    add_table(
        doc,
        ["Characteristic", "MIMIC-IV\n(N=1,539)", "eICU-CRD\n(N=643; 129 hospitals)"],
        rows,
        [4600, 2380, 2380],
        size=BODY_SIZE,
        left_columns={0},
    )
    add_note(
        doc,
        "Data are median [IQR] or n (%). Available-case denominators are shown when smaller than the cohort total.",
    )
    add_note(
        doc,
        "SOFA was available in MIMIC-IV and APACHE IVa in eICU-CRD; these severity scores are not interchangeable. No between-database P values were calculated.",
    )
    add_note(
        doc,
        "APACHE IVa, Acute Physiology and Chronic Health Evaluation IVa; IQR, interquartile range; SOFA, Sequential Organ Failure Assessment.",
    )
    doc.save(T1_FILE)


def build_table2() -> None:
    core = pd.read_csv(WORK_DIR / "table2_core_formula_performance.csv")
    threshold = pd.read_csv(WORK_DIR / "table2_threshold_performance.csv")
    threshold_paired = pd.read_csv(
        WORK_DIR / "table2_threshold_paired_differences.csv"
    )
    high_change = pd.read_csv(WORK_DIR / "table2_high_change_mae.csv")
    assert (
        len(core) == 6
        and len(threshold) == 48
        and len(threshold_paired) == 8
        and len(high_change) == 6
    )
    database_order = ["MIMIC-IV", "eICU-CRD"]
    method_order = ["No correction", "Katz 1.6", "Hillier 2.4"]

    core_rows: list[list[str]] = []
    threshold_rows: list[list[str]] = []
    high_change_rows: list[list[str]] = []
    for database in database_order:
        for method in method_order:
            row = core[(core.database == database) & (core.formula == method)].iloc[0]
            delta = (
                "Reference"
                if method == "No correction"
                else fmt_ci(
                    row.delta_mae_vs_no_correction,
                    row.delta_mae_ci_lower_95,
                    row.delta_mae_ci_upper_95,
                )
            )
            core_rows.append(
                [
                    database,
                    method,
                    f"{int(row.n):,}",
                    fmt_ci(row.bias, row.bias_ci_lower_95, row.bias_ci_upper_95),
                    fmt_ci(row.mae, row.mae_ci_lower_95, row.mae_ci_upper_95),
                    delta,
                    fmt_ci(row.rmse, row.rmse_ci_lower_95, row.rmse_ci_upper_95),
                    f"{row.loa_lower:.2f} to {row.loa_upper:.2f}",
                ]
            )
            subset = threshold[
                (threshold.database == database)
                & (threshold.analysis_set == "overall")
                & (threshold.formula == method)
            ].set_index("metric")
            threshold_delta = "Reference"
            if method != "No correction":
                paired_row = threshold_paired[
                    (threshold_paired.database == database)
                    & (threshold_paired.analysis_set == "overall")
                    & (threshold_paired.comparator == method)
                ].iloc[0]
                threshold_delta = fmt_pp_difference(
                    paired_row.difference,
                    paired_row.ci_lower_95,
                    paired_row.ci_upper_95,
                )
            threshold_rows.append(
                [
                    database,
                    method,
                    fmt_pct_ci(*subset.loc["within_2_5", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                    threshold_delta,
                    fmt_pct_ci(*subset.loc["within_2", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                    fmt_pct_ci(*subset.loc["over_5", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                    fmt_pct_ci(*subset.loc["over_8", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                ]
            )

            high_row = high_change[
                (high_change.database == database)
                & (high_change.formula == method)
            ].iloc[0]
            high_subset = threshold[
                (threshold.database == database)
                & (threshold.analysis_set == "abs_delta_glucose_ge_100")
                & (threshold.formula == method)
            ].set_index("metric")
            if method == "No correction":
                high_mae_delta = "Reference"
                high_threshold_delta = "Reference"
            else:
                high_mae_delta = fmt_ci(
                    high_row.delta_mae_vs_no_correction,
                    high_row.delta_mae_ci_lower_95,
                    high_row.delta_mae_ci_upper_95,
                )
                high_paired_row = threshold_paired[
                    (threshold_paired.database == database)
                    & (
                        threshold_paired.analysis_set
                        == "abs_delta_glucose_ge_100"
                    )
                    & (threshold_paired.comparator == method)
                ].iloc[0]
                high_threshold_delta = fmt_pp_difference(
                    high_paired_row.difference,
                    high_paired_row.ci_lower_95,
                    high_paired_row.ci_upper_95,
                )
            high_change_rows.append(
                [
                    database,
                    method,
                    f"{int(high_row.n):,}",
                    f"{high_row.mae:.2f}",
                    high_mae_delta,
                    fmt_pct_ci(*high_subset.loc["within_2_5", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                    high_threshold_delta,
                    fmt_pct_ci(*high_subset.loc["over_5", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                    fmt_pct_ci(*high_subset.loc["over_8", [
                        "estimate", "ci_lower_95", "ci_upper_95"
                    ]]),
                ]
            )

    doc = Document()
    configure_document(doc, landscape=True, body_size=COMPACT_SIZE)
    doc.core_properties.title = (
        "Table 2. Formula performance for predicting sodium measured >2 to ≤6 hours later"
    )
    add_title(doc, doc.core_properties.title)
    add_panel_heading(doc, "Panel A. Overall continuous error metrics, mmol/L")
    add_table(
        doc,
        [
            "Database", "Method", "N", "Bias (95% CI)", "MAE (95% CI)",
            "ΔMAE vs no correction (95% CI)", "RMSE (95% CI)", "95% LoA",
        ],
        core_rows,
        [1150, 1250, 650, 2300, 2300, 2500, 2300, 1950],
        size=COMPACT_SIZE,
        left_columns={0, 1},
        separator_rows=[4],
    )
    add_panel_heading(doc, "Panel B. Overall threshold-based error metrics, % (95% CI)")
    add_table(
        doc,
        [
            "Database", "Method", "Absolute error <2.5 mmol/L",
            "Δ<2.5 vs no correction, percentage points",
            "Absolute error ≤2 mmol/L",
            "Absolute error >5 mmol/L", "Absolute error >8 mmol/L",
        ],
        threshold_rows,
        [1450, 1300, 2150, 2500, 2150, 2400, 2450],
        size=9.0,
        left_columns={0, 1},
        separator_rows=[4],
    )
    add_panel_heading(
        doc,
        "Panel C. Subgroup with absolute glucose change ≥100 mg/dL",
    )
    add_table(
        doc,
        [
            "Database", "Method", "N", "MAE", "ΔMAE vs no correction (95% CI)",
            "Absolute error <2.5 mmol/L, % (95% CI)",
            "Δ<2.5 vs no correction, percentage points",
            "Absolute error >5 mmol/L, % (95% CI)",
            "Absolute error >8 mmol/L, % (95% CI)",
        ],
        high_change_rows,
        [1050, 1150, 550, 900, 1950, 1900, 2400, 2250, 2250],
        size=8.5,
        left_columns={0, 1},
        separator_rows=[4],
    )
    add_note(
        doc,
        "Prediction error was predicted minus subsequently measured sodium. No correction used baseline sodium; Katz and Hillier used coefficients of 1.6 and 2.4 mmol/L per 100 mg/dL glucose change, respectively.",
    )
    add_note(
        doc,
        "Paired differences compare each correction method with no correction in the same patients. Differences were calculated from unrounded patient-level values and may differ by 0.01 mmol/L from subtraction of the displayed rounded MAEs. The <2.5 mmol/L threshold is rounding-aware for integer-reported sodium; conventional ≤2 mmol/L is retained for comparability but is limited by integer quantization. Panel C MAE values are point estimates; subgroup inference is based on paired ΔMAE with bootstrap 95% confidence intervals. Confidence intervals used 2,000 bootstrap replications (MIMIC-IV: patient level; eICU-CRD: hospital cluster; seed 2025).",
    )
    add_note(
        doc,
        "CI, confidence interval; LoA, limits of agreement; MAE, mean absolute error; RMSE, root mean square error.",
    )
    doc.save(T2_FILE)


def build_table3() -> None:
    data = pd.read_csv(WORK_DIR / "table3_category_concordance_summary.csv")
    assert len(data) == 24
    database_order = ["MIMIC-IV", "eICU-CRD"]
    set_order = ["Overall", "Absolute glucose change >=100 mg/dL"]
    method_order = ["No correction", "Katz 1.6", "Hillier 2.4"]
    def rows_for_rule(rounding_rule: str) -> list[list[str]]:
        rows: list[list[str]] = []
        for database in database_order:
            for analysis_set in set_order:
                for method in method_order:
                    row = data[
                        (data.database == database)
                        & (data.analysis_set == analysis_set)
                        & (data.rounding_rule == rounding_rule)
                        & (data.formula == method)
                    ].iloc[0]
                    shown_set = (
                        "Overall"
                        if analysis_set == "Overall"
                        else "|Δ glucose| ≥100 mg/dL"
                    )
                    exact_delta = "Reference"
                    if method != "No correction":
                        exact_delta = fmt_pp_difference(
                            row.exact_difference_vs_no_correction,
                            row.exact_difference_ci_lower_95,
                            row.exact_difference_ci_upper_95,
                        )
                    rows.append(
                        [
                            database,
                            shown_set,
                            method,
                            f"{int(row.n):,}",
                            f"{int(row.exact_n):,} ({row.exact_pct:.1f})",
                            exact_delta,
                            (
                                f"{int(row.predicted_lower_n):,} "
                                f"({row.predicted_lower_pct:.1f})"
                            ),
                            (
                                f"{int(row.predicted_higher_n):,} "
                                f"({row.predicted_higher_pct:.1f})"
                            ),
                            fmt_ci(
                                row.weighted_kappa_linear,
                                row.weighted_kappa_linear_ci_lower_95,
                                row.weighted_kappa_linear_ci_upper_95,
                                digits=3,
                            ),
                        ]
                    )
        return rows

    headers = [
        "Database", "Analysis set", "Method", "N", "Exact category, n (%)",
        "Δ exact vs no correction, percentage points (95% CI)",
        "Predicted lower category, n (%)", "Predicted higher category, n (%)",
        "Linearly weighted κ (95% CI)",
    ]
    widths = [1100, 2050, 1250, 700, 1300, 2050, 1750, 1750, 2450]

    doc = Document()
    configure_document(doc, landscape=True, body_size=COMPACT_SIZE)
    doc.core_properties.title = (
        "Table 3. Concordance between predicted and subsequently measured sodium categories"
    )
    add_title(doc, doc.core_properties.title)
    add_panel_heading(doc, "Panel A. Rounding-aligned category concordance")
    add_table(
        doc,
        headers,
        rows_for_rule("Prediction rounded to nearest integer"),
        widths,
        size=8.5,
        left_columns={0, 1, 2},
        separator_rows=[4, 7, 10],
    )
    doc.add_page_break()
    add_panel_heading(
        doc,
        "Panel B. Sensitivity analysis using unrounded predictions",
    )
    add_table(
        doc,
        headers,
        rows_for_rule("Continuous prediction"),
        widths,
        size=8.5,
        left_columns={0, 1, 2},
        separator_rows=[4, 7, 10],
    )
    add_note(
        doc,
        "Sodium categories were <135, 135-145, and >145 mmol/L. Exact, lower, and higher refer to the predicted category relative to the category of sodium measured >2 to ≤6 hours later.",
    )
    add_note(
        doc,
        "No correction used baseline sodium as the prediction. Katz and Hillier predictions used baseline sodium plus 1.6 or 2.4 times (baseline glucose - follow-up glucose)/100, respectively.",
    )
    add_note(
        doc,
        "This was a post hoc exploratory analysis. Paired differences compare exact-category agreement with no correction. Weighted κ used linear weights and is descriptive; separate κ confidence intervals were not used as formal paired tests.",
    )
    add_note(
        doc,
        "In Panel A, predicted sodium was rounded to the nearest integer using half-up rounding before category assignment; Panel B used unrounded predictions. No-correction predictions are integer-reported baseline sodium by construction and are therefore identical between panels. Follow-up sodium was 135-145 mmol/L in 66.9% of MIMIC-IV patients and 59.7% of eICU-CRD patients, which structurally contributed to high overall exact agreement. Confidence intervals used 2,000 bootstrap replications (MIMIC-IV: patient level; eICU-CRD: hospital cluster; seed 2025). Full 3 × 3 matrices are retained in the reproducibility output.",
    )
    doc.save(T3_FILE)


def validate_docx(path: Path, expected_tables: int, expected_widths: list[list[int]]) -> None:
    assert path.exists() and path.stat().st_size > 20_000
    doc = Document(path)
    assert len(doc.tables) == expected_tables
    text = "\n".join(p.text for p in doc.paragraphs)
    text += "\n" + "\n".join(
        cell.text for table in doc.tables for row in table.rows for cell in row.cells
    )
    assert "??" not in text and "nan" not in text.lower()
    with ZipFile(path) as archive:
        root = ET.fromstring(archive.read("word/document.xml"))
    ns = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
    attr = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}w"
    xml_tables = root.findall(".//w:tbl", ns)
    assert len(xml_tables) == expected_tables
    for xml_table, widths in zip(xml_tables, expected_widths):
        width = int(xml_table.find("w:tblPr/w:tblW", ns).get(attr))
        grid = [int(node.get(attr)) for node in xml_table.findall("w:tblGrid/w:gridCol", ns)]
        assert width == sum(widths)
        assert grid == widths
        assert xml_table.find(".//w:tblHeader", ns) is not None


def main() -> None:
    build_table1()
    build_table2()
    build_table3()
    validate_docx(T1_FILE, 1, [[4600, 2380, 2380]])
    validate_docx(
        T2_FILE,
        3,
        [
            [1150, 1250, 650, 2300, 2300, 2500, 2300, 1950],
            [1450, 1300, 2150, 2500, 2150, 2400, 2450],
            [1050, 1150, 550, 900, 1950, 1900, 2400, 2250, 2250],
        ],
    )
    validate_docx(
        T3_FILE,
        2,
        [
            [1100, 2050, 1250, 700, 1300, 2050, 1750, 1750, 2450],
            [1100, 2050, 1250, 700, 1300, 2050, 1750, 1750, 2450],
        ],
    )
    for path in (T1_FILE, T2_FILE, T3_FILE):
        print(path)


if __name__ == "__main__":
    main()
