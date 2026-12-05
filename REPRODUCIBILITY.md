# Reproducibility Guide

## Prerequisites

- PostgreSQL with MIMIC-IV v3.1 and the MIMIC-IV derived concepts, or eICU-CRD v2.0
- R 4.3 or later; the analysis scripts use base R
- Python 3.10 or later with the packages in `requirements.txt`
- Credentialed access to the source databases under the applicable PhysioNet data use agreements

Run all commands from the repository root. Create the following local directories before running the SQL scripts:

```text
outputs/mimic_corrected_sodium_calibration_final_20260730/
outputs/eicu_corrected_sodium_calibration_20260730/
```

The steps below reproduce the initial submission. Once the inputs have been generated, follow [Revision analyses](README.md#revision-analyses) for version 1.1.0.

## Run order

### 1. Construct the two cohorts

```text
psql -d <mimic_database> -f sql/59_mimic_early_corrected_sodium_calibration.sql
psql -d <eicu_database> -f sql/60_eicu_early_corrected_sodium_calibration.sql
```

The SQL scripts export local patient-level analysis files. These files are protected by `.gitignore` and must not be committed or redistributed.

### 2. Run the primary analyses

```text
Rscript R/59_mimic_early_corrected_sodium_calibration.R
Rscript R/60_eicu_early_corrected_sodium_calibration.R
```

### 3. Run sensitivity and exploratory analyses

```text
Rscript R/64_corrected_sodium_rounding_tail_sensitivity.R
Rscript R/65_corrected_sodium_glucose_change_strata.R
Rscript R/69_empirical_coefficient_transportability.R
Rscript R/73_corrected_sodium_lab_crisis_paired_sensitivity.R
Rscript R/70_corrected_sodium_main_tables.R
```

### 4. Generate figures

```text
python python/67_figure1_cohort_flow_draft.py
python python/66_figure3_glucose_change_strata_draft.py
python python/68_supp_figure_s1_bland_altman_draft.py
python python/63_figure2_core_results_draft.py
```

Historical filenames differ from the final manuscript numbering:

- `67_figure1_cohort_flow_draft.py` generates Figure 1.
- `66_figure3_glucose_change_strata_draft.py` generates Figure 2.
- `68_supp_figure_s1_bland_altman_draft.py` generates Figure 3.
- `63_figure2_core_results_draft.py` generates Supplementary Figure S1 and supplies shared drawing utilities.

### 5. Generate Word tables

```text
python python/71_corrected_sodium_main_tables_docx.py
python python/72_corrected_sodium_supplementary_tables_docx.py
```

## Bootstrap design

All stochastic analyses use seed 2025 and 2,000 bootstrap replications. MIMIC-IV uses patient-level resampling. eICU-CRD uses hospital-cluster resampling.

## Verification

Compare the generated aggregate results with `EXPECTED_RESULTS.md`. Small differences in displayed values may arise when rounded table values are subtracted instead of using the unrounded paired estimates.
