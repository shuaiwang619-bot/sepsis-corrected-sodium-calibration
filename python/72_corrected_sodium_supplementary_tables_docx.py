from __future__ import annotations

import importlib.util
from pathlib import Path

import pandas as pd
from docx import Document


ROOT = Path(__file__).resolve().parents[1]
WORK_DIR = ROOT / "outputs" / "corrected_sodium_supplementary_tables_work_20260806"
WORK_DIR.mkdir(parents=True, exist_ok=True)
OUTPUT_FILE = WORK_DIR / "Supplementary_Tables_S1-S5_candidate.docx"


def load_table_style():
    path = ROOT / "python" / "71_corrected_sodium_main_tables_docx.py"
    spec = importlib.util.spec_from_file_location("corrected_sodium_table_style", path)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


STYLE = load_table_style()
TABLE_WIDTHS: list[list[int]] = []


def read_csv(path: Path) -> pd.DataFrame:
    assert path.exists(), path
    data = pd.read_csv(path)
    assert not data.empty, path
    return data


def pct(value: float) -> str:
    return f"{100 * value:.1f}"


def n_pct(count: int, proportion: float) -> str:
    return f"{int(count):,} ({100 * proportion:.1f}%)"


def value_ci(value: float, lower: float, upper: float, digits: int = 2) -> str:
    return f"{value:.{digits}f} ({lower:.{digits}f} to {upper:.{digits}f})"


def pp_ci(value: float, lower: float, upper: float) -> str:
    return f"{100 * value:+.1f} ({100 * lower:+.1f} to {100 * upper:+.1f})"


def add_table(doc, headers, rows, widths, *, size=8.5, left_columns=None,
              separator_rows=None):
    TABLE_WIDTHS.append(widths)
    return STYLE.add_table(
        doc,
        headers,
        rows,
        widths,
        size=size,
        left_columns=left_columns or set(),
        separator_rows=separator_rows,
    )


def build_s1(doc: Document) -> None:
    mimic_dir = ROOT / "outputs" / "mimic_corrected_sodium_calibration_final_20260730"
    eicu_dir = ROOT / "outputs" / "eicu_corrected_sodium_calibration_20260730"
    threshold_path = (
        ROOT / "outputs" / "corrected_sodium_tables_work_20260805"
        / "table2_threshold_performance.csv"
    )
    mimic = read_csv(mimic_dir / "table_followup_selection.csv").set_index("group")
    eicu = read_csv(eicu_dir / "table_followup_selection.csv").set_index("group")
    threshold = read_csv(threshold_path)

    with_group = "eligible_2_to_6h_followup"
    without_group = "no_eligible_2_to_6h_followup"
    assert int(mimic.loc[with_group, "n"] + mimic.loc[without_group, "n"]) == 4934
    assert int(eicu.loc[with_group, "n"] + eicu.loc[without_group, "n"]) == 4164

    def shown(row, field, kind="median"):
        value = row[field]
        return f"{int(value):,}" if kind == "median" else f"{100 * value:.1f}"

    panel_a = [
        ["Patients, n", shown(mimic.loc[with_group], "n"),
         shown(mimic.loc[without_group], "n"), shown(eicu.loc[with_group], "n"),
         shown(eicu.loc[without_group], "n")],
        ["Age, years", shown(mimic.loc[with_group], "age_median"),
         shown(mimic.loc[without_group], "age_median"),
         shown(eicu.loc[with_group], "age_median"),
         shown(eicu.loc[without_group], "age_median")],
        ["Male, %", shown(mimic.loc[with_group], "male_pct", "pct"),
         shown(mimic.loc[without_group], "male_pct", "pct"),
         shown(eicu.loc[with_group], "male_pct", "pct"),
         shown(eicu.loc[without_group], "male_pct", "pct")],
        ["Baseline sodium, mmol/L", shown(mimic.loc[with_group], "baseline_na_median"),
         shown(mimic.loc[without_group], "baseline_na_median"),
         shown(eicu.loc[with_group], "baseline_na_median"),
         shown(eicu.loc[without_group], "baseline_na_median")],
        ["Baseline glucose, mg/dL", shown(mimic.loc[with_group], "baseline_glucose_median"),
         shown(mimic.loc[without_group], "baseline_glucose_median"),
         shown(eicu.loc[with_group], "baseline_glucose_median"),
         shown(eicu.loc[without_group], "baseline_glucose_median")],
        ["Severity score", shown(mimic.loc[with_group], "first_day_sofa_median"),
         shown(mimic.loc[without_group], "first_day_sofa_median"),
         shown(eicu.loc[with_group], "apache_score_median"),
         shown(eicu.loc[without_group], "apache_score_median")],
        ["In-hospital mortality, %",
         shown(mimic.loc[with_group], "hospital_death_pct", "pct"),
         shown(mimic.loc[without_group], "hospital_death_pct", "pct"),
         shown(eicu.loc[with_group], "hospital_death_pct", "pct"),
         shown(eicu.loc[without_group], "hospital_death_pct", "pct")],
    ]

    STYLE.add_title(
        doc,
        "Supplementary Table S1. Follow-up evaluability and extreme-case bounds",
    )
    STYLE.add_panel_heading(doc, "Panel A. Characteristics by availability of eligible 2- to 6-hour follow-up testing")
    add_table(
        doc,
        ["Characteristic", "MIMIC-IV\nWith follow-up", "MIMIC-IV\nWithout follow-up",
         "eICU-CRD\nWith follow-up", "eICU-CRD\nWithout follow-up"],
        panel_a,
        [3000, 2550, 2550, 2550, 2550],
        size=9.0,
        left_columns={0},
    )
    STYLE.add_note(
        doc,
        "Values are medians or percentages. MIMIC-IV severity is first-day SOFA; eICU-CRD severity is APACHE IVa. These scores are not interchangeable, and no between-database tests were performed.",
    )
    STYLE.add_note(
        doc,
        "The with-follow-up columns are defined before the renal-replacement-therapy exclusion and therefore include 68 MIMIC-IV and 13 eICU-CRD patients later excluded; the final analysis cohorts contained 1,539 and 643 patients, respectively.",
    )

    eligible = {"MIMIC-IV": 4934, "eICU-CRD": 4164}
    final_n = {"MIMIC-IV": 1539, "eICU-CRD": 643}
    methods = ["No correction", "Katz 1.6", "Hillier 2.4"]
    panel_b = []
    for database in ["MIMIC-IV", "eICU-CRD"]:
        for method in methods:
            row = threshold[
                (threshold.database == database)
                & (threshold.analysis_set == "overall")
                & (threshold.formula == method)
                & (threshold.metric == "within_2_5")
            ].iloc[0]
            observed_hits_float = float(row.estimate) * final_n[database]
            observed_hits = int(round(observed_hits_float))
            assert abs(observed_hits - observed_hits_float) < 0.01
            missing_or_excluded = eligible[database] - final_n[database]
            worst = observed_hits / eligible[database]
            best = (observed_hits + missing_or_excluded) / eligible[database]
            panel_b.append([
                database,
                method,
                f"{eligible[database]:,}",
                f"{final_n[database]:,}",
                f"{missing_or_excluded:,}",
                f"{100 * row.estimate:.1f}",
                f"{100 * worst:.1f}",
                f"{100 * best:.1f}",
            ])

    STYLE.add_panel_heading(doc, "Panel B. Extreme-case bounds for absolute prediction error <2.5 mmol/L")
    add_table(
        doc,
        ["Database", "Method", "Baseline-eligible N", "Observed final N",
         "Unavailable or excluded N", "Observed, %", "Worst case, %", "Best case, %"],
        panel_b,
        [1300, 1450, 1550, 1450, 2050, 1450, 1450, 1450],
        size=8.5,
        left_columns={0, 1},
        separator_rows=[4],
    )
    STYLE.add_note(
        doc,
        "Bounds use the rounding-aware endpoint (absolute error <2.5 mmol/L). The worst case treats every patient unavailable or excluded after baseline eligibility as a failure; the best case treats every such patient as a success. Because all methods share the same denominator and the same unavailable count, these transformations preserve method ranking by construction and are not evidence of robustness or bias correction.",
    )
    STYLE.add_note(
        doc,
        "The primary contrast is the within-patient paired ΔMAE. Loss of a complete follow-up pair threatens the generalizability of absolute performance more directly than the same-patient method contrast, although selection bias remains possible if comparative formula performance differs in non-evaluable patients.",
    )
    STYLE.add_note(
        doc,
        "APACHE IVa, Acute Physiology and Chronic Health Evaluation IVa; SOFA, Sequential Organ Failure Assessment.",
    )


def build_s2(doc: Document) -> None:
    source_dir = ROOT / "outputs" / "corrected_sodium_coefficient_transportability_20260805"
    coefficients = read_csv(source_dir / "table_empirical_coefficients.csv")
    mae_transport = read_csv(source_dir / "table_cross_database_transportability.csv")
    mse_transport = read_csv(source_dir / "table_cross_database_mse_sensitivity.csv")
    assert len(coefficients) == 4 and len(mae_transport) == 4 and len(mse_transport) == 4
    assert set(coefficients.bootstrap_replicates) == {2000}

    STYLE.add_title(
        doc,
        "Supplementary Table S2. Empirical coefficients and cross-database transportability",
    )
    panel_a = []
    for _, row in coefficients.iterrows():
        objective = "MAE, mmol/L" if row.optimization_target == "MAE" else "MSE, (mmol/L)²"
        panel_a.append([
            row.database,
            objective,
            f"{int(row.n):,}",
            f"{row.k:.3f} ({row.k_ci_lower_95:.3f} to {row.k_ci_upper_95:.3f})",
            f"{row.training_objective_at_k:.3f}",
            f"{row.training_objective_at_katz_1_6:.3f}",
            f"{row.in_sample_improvement_vs_katz:.3f}",
        ])
    STYLE.add_panel_heading(doc, "Panel A. Empirically optimized coefficients within each database")
    add_table(
        doc,
        ["Database", "Optimization target", "N", "Empirical k (95% CI)",
         "Objective at empirical k", "Objective at Katz 1.6", "In-sample improvement"],
        panel_a,
        [1300, 2000, 700, 2400, 2200, 2100, 1900],
        size=8.5,
        left_columns={0, 1},
        separator_rows=[3],
    )
    STYLE.add_note(
        doc,
        "The empirical coefficient k multiplies (baseline glucose − follow-up glucose)/100 in the constrained prediction equation, with no freely estimated intercept. It is therefore not the same estimand as a proportional-bias regression slope from a model that includes an intercept. In-sample improvement is the Katz objective minus the optimized objective; positive values favor the empirical coefficient.",
    )

    set_labels = {
        "overall": "Overall",
        "abs_delta_glucose_ge_100": "|Δ glucose| ≥100 mg/dL",
    }
    panel_b = []
    for _, row in mae_transport.iterrows():
        panel_b.append([
            f"{row.derivation_database} → {row.validation_database}",
            set_labels[row.analysis_set],
            f"{int(row.validation_n):,}",
            f"{row.derived_k_mae:.3f}",
            f"{row.adaptive_mae:.3f}",
            f"{row.katz_mae:.3f}",
            f"{row.hillier_mae:.3f}",
            value_ci(
                row.delta_mae_adaptive_minus_katz,
                row.delta_mae_ci_lower_95,
                row.delta_mae_ci_upper_95,
                3,
            ),
        ])
    STYLE.add_panel_heading(doc, "Panel B. Transportability of MAE-optimized coefficients")
    add_table(
        doc,
        ["Derivation → validation", "Validation set", "N", "Derived k",
         "Adaptive MAE", "Katz MAE", "Hillier MAE", "ΔMAE, adaptive − Katz (95% CI)"],
        panel_b,
        [2250, 2250, 650, 1100, 1350, 1250, 1350, 3100],
        size=8.5,
        left_columns={0, 1},
        separator_rows=[3],
    )
    STYLE.add_note(
        doc,
        "Positive ΔMAE means that the database-adaptive coefficient performed worse than Katz 1.6 in the other database.",
    )

    panel_c = []
    for _, row in mse_transport.iterrows():
        panel_c.append([
            f"{row.derivation_database} → {row.validation_database}",
            set_labels[row.analysis_set],
            f"{int(row.validation_n):,}",
            f"{row.derived_k_mse:.3f}",
            f"{row.adaptive_rmse:.3f}",
            f"{row.katz_rmse:.3f}",
            f"{row.hillier_rmse:.3f}",
            value_ci(
                row.delta_rmse_adaptive_minus_katz,
                row.delta_rmse_ci_lower_95,
                row.delta_rmse_ci_upper_95,
                3,
            ),
        ])
    STYLE.add_panel_heading(doc, "Panel C. MSE-optimized coefficient transportability (sensitivity analysis)")
    add_table(
        doc,
        ["Derivation → validation", "Validation set", "N", "Derived k",
         "Adaptive RMSE", "Katz RMSE", "Hillier RMSE", "ΔRMSE, adaptive − Katz (95% CI)"],
        panel_c,
        [2250, 2250, 650, 1100, 1350, 1250, 1350, 3100],
        size=8.5,
        left_columns={0, 1},
        separator_rows=[3],
    )
    STYLE.add_note(
        doc,
        "Positive ΔRMSE means that the database-adaptive coefficient performed worse than Katz 1.6 in the other database. Empirical coefficient analyses were exploratory and did not replace the primary prespecified comparisons of the Katz and Hillier formulas.",
    )
    STYLE.add_note(
        doc,
        "In the eICU-CRD-derived to MIMIC-IV validation subgroup with |Δ glucose| ≥100 mg/dL, Hillier had a slightly lower RMSE than Katz (4.228 vs 4.315 mmol/L), despite Katz performing better on MAE-based comparisons.",
    )
    STYLE.add_note(
        doc,
        "Confidence intervals used 2,000 bootstrap replications (MIMIC-IV: patient level; eICU-CRD: hospital cluster; seed 2025). CI, confidence interval; MAE, mean absolute error; MSE, mean square error; RMSE, root mean square error.",
    )


def build_s3(doc: Document) -> None:
    round_dir = ROOT / "outputs" / "corrected_sodium_rounding_tail_sensitivity_20260801"
    quant = read_csv(round_dir / "table_sodium_quantization_audit.csv")
    metrics = read_csv(round_dir / "table_threshold_tail_metrics.csv")
    differences = read_csv(round_dir / "table_threshold_tail_paired_differences.csv")
    mimic_lab = read_csv(
        ROOT / "outputs" / "mimic_corrected_sodium_calibration_final_20260730"
        / "table_lab_crisis_sensitivity.csv"
    ).assign(database="MIMIC-IV")
    eicu_dir = ROOT / "outputs" / "eicu_corrected_sodium_calibration_20260730"
    eicu_lab = read_csv(eicu_dir / "table_lab_crisis_sensitivity.csv").assign(database="eICU-CRD")
    supplement_dir = ROOT / "outputs" / "corrected_sodium_supplementary_sensitivity_20260806"
    lab_paired = read_csv(supplement_dir / "table_lab_crisis_paired_delta_mae.csv")
    lab_availability = read_csv(supplement_dir / "table_lab_crisis_availability.csv")
    assert len(lab_paired) == 12 and len(lab_availability) == 2
    offset = read_csv(eicu_dir / "table_single_row_offset_sensitivity.csv")
    offset_pair = read_csv(eicu_dir / "table_single_row_offset_paired_comparison.csv")

    STYLE.add_title(doc, "Supplementary Table S3. Quantization and sensitivity analyses")
    audit_labels = [
        ("baseline_na_whole_number", "Baseline sodium reported as a whole number"),
        ("followup_na_whole_number", "Follow-up sodium reported as a whole number"),
        ("katz_prediction_whole_number", "Katz prediction is a whole number"),
        ("hillier_prediction_whole_number", "Hillier prediction is a whole number"),
        ("no_correction_abs_error_exact_0", "No-correction absolute error = 0 mmol/L"),
        ("no_correction_abs_error_exact_1", "No-correction absolute error = 1 mmol/L"),
        ("no_correction_abs_error_exact_2", "No-correction absolute error = 2 mmol/L"),
        ("no_correction_abs_error_exact_3", "No-correction absolute error = 3 mmol/L"),
        ("no_correction_abs_error_over_3", "No-correction absolute error >3 mmol/L"),
    ]
    panel_a = []
    for key, label in audit_labels:
        cells = [label]
        for database in ["MIMIC-IV", "eICU-CRD"]:
            row = quant[(quant.database == database) & (quant.audit_item == key)].iloc[0]
            cells.append(n_pct(row["count"], row.proportion))
        panel_a.append(cells)
    for database in ["MIMIC-IV", "eICU-CRD"]:
        subset = quant[
            (quant.database == database)
            & quant.audit_item.str.startswith("no_correction_abs_error_")
        ]
        assert int(subset["count"].sum()) == int(subset.denominator_n.iloc[0])
    STYLE.add_panel_heading(doc, "Panel A. Sodium reporting and no-correction error quantization")
    add_table(
        doc,
        ["Audit item", "MIMIC-IV (N=1,539)", "eICU-CRD (N=643)"],
        panel_a,
        [6400, 2800, 2800],
        size=9.0,
        left_columns={0},
    )
    STYLE.add_note(
        doc,
        "No-correction absolute error was exactly 2 mmol/L in 301/1,539 (19.6%) MIMIC-IV and 143/643 (22.2%) eICU-CRD patients. These observations are counted as successes by the conventional ≤2 mmol/L endpoint, directly illustrating its quantization advantage for integer-valued no-correction predictions.",
    )

    set_labels = {
        "overall": "Overall",
        "abs_delta_glucose_ge_100": "|Δ glucose| ≥100 mg/dL",
    }
    panel_b = []
    for database in ["MIMIC-IV", "eICU-CRD"]:
        for analysis_set in ["overall", "abs_delta_glucose_ge_100"]:
            for method in ["No correction", "Katz 1.6", "Hillier 2.4"]:
                row = metrics[
                    (metrics.database == database)
                    & (metrics.analysis_set == analysis_set)
                    & (metrics.metric == "within_3")
                    & (metrics.formula == method)
                ].iloc[0]
                paired = "Reference"
                if method != "No correction":
                    d = differences[
                        (differences.database == database)
                        & (differences.analysis_set == analysis_set)
                        & (differences.metric == "within_3")
                        & (differences.reference == "No correction")
                        & (differences.comparator == method)
                    ].iloc[0]
                    paired = pp_ci(d.difference, d.ci_lower_95, d.ci_upper_95)
                panel_b.append([
                    database,
                    set_labels[analysis_set],
                    method,
                    f"{int(row.n):,}",
                    f"{100 * row.estimate:.1f} ({100 * row.ci_lower_95:.1f} to {100 * row.ci_upper_95:.1f})",
                    paired,
                ])
    STYLE.add_panel_heading(doc, "Panel B. Alternative wider threshold: absolute error <3 mmol/L")
    add_table(
        doc,
        ["Database", "Analysis set", "Method", "N", "Absolute error <3 mmol/L, % (95% CI)",
         "Paired difference vs no correction, percentage points (95% CI)"],
        panel_b,
        [1200, 2200, 1300, 650, 3000, 3600],
        size=8.3,
        left_columns={0, 1, 2},
        separator_rows=[4, 7, 10],
    )
    STYLE.add_note(
        doc,
        "The <3 mmol/L threshold is a wider-threshold sensitivity analysis and, unlike <2.5 mmol/L, is not equivalent to rounding the prediction and then applying an absolute-error ≤2 mmol/L rule. Because no-correction errors are integer-valued, its proportions for <3 and ≤2 mmol/L are identical; continuous Katz and Hillier predictions are not similarly constrained.",
    )

    doc.add_page_break()
    lab = pd.concat([mimic_lab, eicu_lab], ignore_index=True)
    definition_labels = {
        "definite_lab_dka_hhs_excluded": "Definite laboratory DKA/HHS excluded",
        "complete_case_lab_dka_hhs_excluded": "Complete-case laboratory DKA/HHS excluded",
    }
    panel_c = []
    for database in ["MIMIC-IV", "eICU-CRD"]:
        for definition in definition_labels:
            for method in ["No correction", "Katz 1.6", "Hillier 2.4"]:
                row = lab[
                    (lab.database == database)
                    & (lab.sensitivity_definition == definition)
                    & (lab.formula == method)
                ].iloc[0]
                delta = "Reference"
                if method != "No correction":
                    paired = lab_paired[
                        (lab_paired.database == database)
                        & (lab_paired.sensitivity_definition == definition)
                        & (lab_paired.reference == "No correction")
                        & (lab_paired.comparator == method)
                    ].iloc[0]
                    assert int(paired.n) == int(row.n)
                    delta = value_ci(
                        paired.mean_difference,
                        paired.ci_lower_95,
                        paired.ci_upper_95,
                    )
                panel_c.append([
                    database,
                    definition_labels[definition],
                    method,
                    f"{int(row.n):,}",
                    value_ci(row.bias, row.bias_ci_lower, row.bias_ci_upper),
                    value_ci(row.mae, row.mae_ci_lower, row.mae_ci_upper),
                    delta,
                    value_ci(row.rmse, row.rmse_ci_lower, row.rmse_ci_upper),
                ])
    STYLE.add_panel_heading(doc, "Panel C. Exclusion of laboratory-defined diabetic crises")
    add_table(
        doc,
        ["Database", "Sensitivity set", "Method", "N", "Bias (95% CI)",
         "MAE (95% CI)", "ΔMAE vs no correction (95% CI)", "RMSE (95% CI)"],
        panel_c,
        [1100, 2250, 1150, 600, 1850, 1850, 2500, 1850],
        size=7.8,
        left_columns={0, 1, 2},
        separator_rows=[4, 7, 10],
    )
    STYLE.add_note(
        doc,
        "Laboratory DKA was defined as glucose ≥250 mg/dL, bicarbonate <18 mmol/L, and pH <7.30. Laboratory HHS was defined as glucose ≥600 mg/dL and effective osmolality ≥320 mOsm/kg, where effective osmolality = 2 × sodium + glucose/18. The definite-exclusion set retained patients with indeterminate DKA status; the complete-case set additionally required available bicarbonate and pH.",
    )
    mimic_available = lab_availability[lab_availability.database == "MIMIC-IV"].iloc[0]
    eicu_available = lab_availability[lab_availability.database == "eICU-CRD"].iloc[0]
    STYLE.add_note(
        doc,
        f"Baseline pH was available in {int(mimic_available.ph_available_n):,}/{int(mimic_available.n):,} ({100 * mimic_available.ph_available_pct:.1f}%) MIMIC-IV and {int(eicu_available.ph_available_n):,}/{int(eicu_available.n):,} ({100 * eicu_available.ph_available_pct:.1f}%) eICU-CRD patients. The complete-case sensitivity sets retained {int(mimic_available.complete_case_exclusion_n):,}/{int(mimic_available.n):,} ({100 * mimic_available.complete_case_exclusion_n / mimic_available.n:.1f}%) and {int(eicu_available.complete_case_exclusion_n):,}/{int(eicu_available.n):,} ({100 * eicu_available.complete_case_exclusion_n / eicu_available.n:.1f}%), respectively, so the eICU-CRD analysis is more selected and less precise.",
    )

    panel_d = []
    for method in ["No correction", "Katz 1.6", "Hillier 2.4"]:
        row = offset[offset.formula == method].iloc[0]
        delta = "Reference"
        if method != "No correction":
            paired_row = offset_pair[
                offset_pair.contrast.str.startswith(method)
                & offset_pair.contrast.str.contains("No correction")
            ].iloc[0]
            delta = value_ci(
                paired_row.mean_difference,
                paired_row.ci_lower_95,
                paired_row.ci_upper_95,
            )
        panel_d.append([
            method,
            f"{int(row.n):,}",
            value_ci(row.bias, row.bias_ci_lower, row.bias_ci_upper),
            value_ci(row.mae, row.mae_ci_lower, row.mae_ci_upper),
            delta,
            value_ci(row.rmse, row.rmse_ci_lower, row.rmse_ci_upper),
        ])
    STYLE.add_panel_heading(doc, "Panel D. eICU-CRD single-row laboratory-offset sensitivity analysis")
    add_table(
        doc,
        ["Method", "N", "Bias (95% CI)", "MAE (95% CI)",
         "ΔMAE vs no correction (95% CI)", "RMSE (95% CI)"],
        panel_d,
        [1500, 700, 2350, 2350, 3000, 2350],
        size=8.5,
        left_columns={0},
    )
    hillier_katz = offset_pair[offset_pair.contrast.str.startswith("Hillier 2.4 MAE minus Katz")].iloc[0]
    STYLE.add_note(
        doc,
        "This sensitivity analysis retained offsets with exactly one sodium and one glucose row at both baseline and follow-up (N=628). Hillier minus Katz ΔMAE was "
        + value_ci(hillier_katz.mean_difference, hillier_katz.ci_lower_95, hillier_katz.ci_upper_95)
        + " mmol/L. Confidence intervals used 2,000 bootstrap replications (MIMIC-IV: patient level; eICU-CRD: hospital cluster; seed 2025).",
    )
    STYLE.add_note(
        doc,
        "CI, confidence interval; DKA, diabetic ketoacidosis; HHS, hyperosmolar hyperglycemic state; MAE, mean absolute error; RMSE, root mean square error.",
    )


def build_s4(doc: Document) -> None:
    path = (
        ROOT / "outputs" / "corrected_sodium_tables_work_20260805"
        / "table3_category_concordance_3x3.csv"
    )
    data = read_csv(path)
    assert len(data) == 216
    databases = ["MIMIC-IV", "eICU-CRD"]
    methods = ["No correction", "Katz 1.6", "Hillier 2.4"]
    categories = ["<135", "135-145", ">145"]
    rules_and_sets = [
        ("Prediction rounded to nearest integer", "Overall", "Panel A. Rounded predictions, overall cohort"),
        ("Prediction rounded to nearest integer", "Absolute glucose change >=100 mg/dL", "Panel B. Rounded predictions, |Δ glucose| ≥100 mg/dL"),
        ("Continuous prediction", "Overall", "Panel C. Unrounded predictions, overall cohort"),
        ("Continuous prediction", "Absolute glucose change >=100 mg/dL", "Panel D. Unrounded predictions, |Δ glucose| ≥100 mg/dL"),
    ]

    rounded_null = data[
        (data.rounding_rule == "Prediction rounded to nearest integer")
        & (data.formula == "No correction")
    ].sort_values(["database", "analysis_set", "predicted_category", "observed_category"])
    continuous_null = data[
        (data.rounding_rule == "Continuous prediction")
        & (data.formula == "No correction")
    ].sort_values(["database", "analysis_set", "predicted_category", "observed_category"])
    assert rounded_null.n.tolist() == continuous_null.n.tolist()

    STYLE.add_title(doc, "Supplementary Table S4. Full 3 × 3 sodium-category concordance matrices")
    for panel_index, (rule, analysis_set, heading) in enumerate(rules_and_sets):
        if panel_index:
            doc.add_page_break()
        rows = []
        for database in databases:
            expected_n = None
            observed_totals = None
            for method in methods:
                subset = data[
                    (data.database == database)
                    & (data.analysis_set == analysis_set)
                    & (data.rounding_rule == rule)
                    & (data.formula == method)
                ]
                assert len(subset) == 9
                total_n = int(subset.n.sum())
                expected_n = total_n if expected_n is None else expected_n
                assert total_n == expected_n
                current_observed_totals = [
                    int(subset.loc[subset.observed_category == category, "n"].sum())
                    for category in categories
                ]
                if observed_totals is None:
                    observed_totals = current_observed_totals
                else:
                    assert current_observed_totals == observed_totals
                for predicted_index, predicted in enumerate(categories):
                    row_data = subset[subset.predicted_category == predicted].set_index("observed_category")
                    row_total = int(row_data.n.sum())
                    assert row_total > 0
                    assert abs(float(row_data.row_percent.sum()) - 100) < 0.05
                    rows.append([
                        database if method == methods[0] and predicted_index == 0 else "",
                        method if predicted_index == 0 else "",
                        predicted,
                        *[
                            f"{int(row_data.loc[category, 'n']):,} ({row_data.loc[category, 'row_percent']:.1f}%)"
                            for category in categories
                        ],
                        f"{row_total:,}",
                    ])
        STYLE.add_panel_heading(doc, heading)
        add_table(
            doc,
            ["Database", "Method", "Predicted category", "Observed <135, n (row %)",
             "Observed 135-145, n (row %)", "Observed >145, n (row %)", "Row total"],
            rows,
            [1200, 1400, 1650, 2400, 2500, 2400, 1200],
            size=7.6,
            left_columns={0, 1, 2},
            separator_rows=[4, 7, 10, 13, 16],
        )
        STYLE.add_note(
            doc,
            "Cells are n (row %). Predicted categories are based on no correction, Katz 1.6, or Hillier 2.4; observed categories use sodium measured >2 to ≤6 hours later. Categories were <135, 135-145, and >145 mmol/L.",
        )
    STYLE.add_note(
        doc,
        "Rounded panels used half-up rounding to the nearest integer before category assignment. Unrounded panels retained continuous predictions. No-correction predictions equal integer-reported baseline sodium by construction, so their matrices are identical between rounded and unrounded panels. This post hoc exploratory analysis describes classification concordance and does not redefine the primary continuous-error endpoint.",
    )


def build_s5(doc: Document) -> None:
    strata = read_csv(
        ROOT / "outputs" / "corrected_sodium_figure_drafts_20260805"
        / "Figure_3_glucose_change_strata_data.csv"
    )
    round_dir = ROOT / "outputs" / "corrected_sodium_rounding_tail_sensitivity_20260801"
    metrics = read_csv(round_dir / "table_threshold_tail_metrics.csv")
    differences = read_csv(round_dir / "table_threshold_tail_paired_differences.csv")

    databases = ["MIMIC-IV", "eICU-CRD"]
    stratum_order = ["<25", "25-99", ">=100"]
    assert len(strata) == 12
    panel_a = []
    for database in databases:
        for stratum in stratum_order:
            subset = strata[(strata.database == database) & (strata.stratum == stratum)].set_index("formula")
            assert set(subset.index) == {"Katz 1.6", "Hillier 2.4"}
            assert subset.n.nunique() == subset.no_correction_mae.nunique() == 1
            n = int(subset.n.iloc[0])
            units = int(subset.n_bootstrap_units.iloc[0])
            sample = f"{n:,}" if database == "MIMIC-IV" else f"{n:,} ({units} hospitals)"
            panel_a.append([
                database,
                stratum.replace(">=100", "≥100"),
                sample,
                f"{float(subset.no_correction_mae.iloc[0]):.3f}",
                value_ci(*subset.loc["Katz 1.6", ["delta_mae", "ci_lower_95", "ci_upper_95"]], digits=3),
                value_ci(*subset.loc["Hillier 2.4", ["delta_mae", "ci_lower_95", "ci_upper_95"]], digits=3),
            ])

    STYLE.add_title(
        doc,
        "Supplementary Table S5. Complete glucose-change-stratum estimates and paired tail-probability contrasts",
    )
    STYLE.add_panel_heading(doc, "Panel A. Paired ΔMAE across mutually exclusive absolute glucose-change strata")
    add_table(
        doc,
        ["Database", "|Δ glucose|, mg/dL", "Patients, n (hospitals)",
         "No-correction MAE", "Katz ΔMAE (95% CI)", "Hillier ΔMAE (95% CI)"],
        panel_a,
        [1350, 1450, 1900, 1850, 2850, 2850],
        size=8.3,
        left_columns={0, 1},
    )
    STYLE.add_note(
        doc,
        "ΔMAE is formula minus no correction; negative values favor correction. Confidence intervals used 2,000 bootstrap replications (MIMIC-IV: patient; eICU-CRD: hospital cluster; seed 2025). MIMIC-IV represents one health system; eICU hospitals may contribute patients to more than one stratum.",
    )

    metrics = metrics[
        (metrics.analysis_set == "abs_delta_glucose_ge_100")
        & metrics.metric.isin(["over_5", "over_8"])
    ]
    differences = differences[
        (differences.analysis_set == "abs_delta_glucose_ge_100")
        & differences.metric.isin(["over_5", "over_8"])
        & (differences.reference == "No correction")
    ]
    assert len(metrics) == 12 and len(differences) == 8
    panel_b = []
    for database in databases:
        for metric, threshold in [("over_5", ">5"), ("over_8", ">8")]:
            metric_rows = metrics[(metrics.database == database) & (metrics.metric == metric)].set_index("formula")
            diff_rows = differences[(differences.database == database) & (differences.metric == metric)].set_index("comparator")
            assert set(metric_rows.index) == {"No correction", "Katz 1.6", "Hillier 2.4"}
            assert set(diff_rows.index) == {"Katz 1.6", "Hillier 2.4"}
            n = int(metric_rows.n.iloc[0])
            units = int(metric_rows.n_bootstrap_units.iloc[0])
            sample = f"{n:,}" if database == "MIMIC-IV" else f"{n:,} ({units} hospitals)"
            panel_b.append([
                database,
                threshold,
                sample,
                f"{100 * float(metric_rows.loc['No correction', 'estimate']):.1f}",
                f"{100 * float(metric_rows.loc['Katz 1.6', 'estimate']):.1f}",
                pp_ci(*diff_rows.loc["Katz 1.6", ["difference", "ci_lower_95", "ci_upper_95"]]),
                f"{100 * float(metric_rows.loc['Hillier 2.4', 'estimate']):.1f}",
                pp_ci(*diff_rows.loc["Hillier 2.4", ["difference", "ci_lower_95", "ci_upper_95"]]),
            ])

    STYLE.add_panel_heading(doc, "Panel B. High-change subgroup: paired differences in tail-error probabilities")
    add_table(
        doc,
        ["Database", "|Error|, mmol/L", "Patients, n (hospitals)",
         "No correction, %", "Katz, %", "Katz Δ, pp (95% CI)",
         "Hillier, %", "Hillier Δ, pp (95% CI)"],
        panel_b,
        [1200, 1250, 1800, 1500, 1250, 2250, 1250, 2250],
        size=8.1,
        left_columns={0, 1},
    )
    STYLE.add_note(
        doc,
        "The high-change subgroup was defined post hoc as |Δ glucose| ≥100 mg/dL. Δ is formula minus no correction in percentage points; negative values favor the formula because lower tail-error probability is preferable. Confidence intervals used the same bootstrap units and 2,000 replications as Panel A.",
    )


def main() -> None:
    doc = Document()
    STYLE.configure_document(doc, landscape=True, body_size=9.0)
    doc.core_properties.title = "Supplementary Tables S1-S5"
    build_s1(doc)
    doc.add_page_break()
    build_s2(doc)
    doc.add_page_break()
    build_s3(doc)
    doc.add_page_break()
    build_s4(doc)
    doc.add_page_break()
    build_s5(doc)
    doc.save(OUTPUT_FILE)
    STYLE.validate_docx(OUTPUT_FILE, len(TABLE_WIDTHS), TABLE_WIDTHS)
    assert len(TABLE_WIDTHS) == 15
    print(OUTPUT_FILE)


if __name__ == "__main__":
    main()
