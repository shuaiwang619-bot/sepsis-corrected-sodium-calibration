# Sepsis Corrected-Sodium Calibration

Reproducibility code for a two-database calibration study of glucose-corrected sodium during early glycaemic change in adults with hyperglycaemic sepsis.

## Study overview

The study compares no correction, the Katz coefficient (1.6 mmol/L per 100 mg/dL glucose), and the Hillier coefficient (2.4 mmol/L per 100 mg/dL glucose) against sodium measured more than 2 and up to 6 hours after baseline.

- MIMIC-IV version 3.1: 1,539 patients
- eICU Collaborative Research Database version 2.0: 643 patients from 129 hospitals
- Primary metric: paired difference in mean absolute error
- Secondary metrics: bias, root mean square error, and 95% limits of agreement
- Exploratory analyses: glucose-change strata, sodium-category concordance, empirical coefficients, and cross-database transportability
- Bootstrap seed: 2025

## Repository contents

- `sql/`: cohort construction and local export scripts
- `R/`: primary, sensitivity, stratified, and table analyses
- `python/`: figure and DOCX table generation
- `REPRODUCIBILITY.md`: prerequisites and run order
- `EXPECTED_RESULTS.md`: aggregate checkpoints from the frozen analysis
- `DATA_AVAILABILITY.md`: database access conditions
- `SECURITY_AND_PRIVACY.md`: excluded material and safe-use rules

The historical script numbers are retained to preserve traceability to the frozen analysis. The final manuscript figure mapping is documented in `REPRODUCIBILITY.md`.

## Revision analyses

Version 1.1.0 contains the Scientific Reports revision. The initial submission corresponds to commit `b0a9245`. Given the measured follow-up glucose, the analysis estimates sodium at the same draw. All direct comparisons are expressed as Katz minus Hillier MAE.

Start with the cohort construction, primary and sensitivity analyses, and table-generation steps in [the reproducibility guide](REPRODUCIBILITY.md). They produce the frozen event, screening and aggregate inputs under `outputs/`, along with the editable Table 2 and S1–S5 templates. Use the MIMIC-IV 3.1 and eICU-CRD 2.0 schemas specified in the original SQL. Install the Python packages in `requirements.txt` and put `Rscript` on the executable path, or set `RSCRIPT` to its executable. Configure the environment variables `MIMIC_DSN` and `EICU_DSN` locally using the corresponding PostgreSQL service or connection string. The Python launchers bind identifiers in memory and use read-only database transactions.

Run these commands from the repository root, in order, for a fresh revision output directory.

```text
python python/revision/run_revision.py
python python/revision/67_selection_flow.py
python python/revision/paired_supplement.py
python python/revision/followup_ipw.py
python python/revision/sofa_coverage.py
python python/revision/72_revision_tables.py
python python/revision/revision_tables.py
python python/revision/67_flow_figure_upload.py
python python/revision/68_supp_figure_s1_bland_altman_draft.py --final
python python/revision/63_figure2_core_results_draft.py --final
python python/revision/audit_draft.py
```

The first group of aggregates goes to `outputs/revision_analysis_20261130/`. Follow-up weighting, exposure contrasts and revised tables go to its `supplement_20261203/` subdirectory. Final figure files are written beneath `figures/` within the revision output directory. To keep a second run separate, set `SODIUM_OUTPUTS` to a new local outputs root containing the original relative input directories. The original cohort and primary-analysis scripts use the directory conventions in the reproducibility guide.

| Step | Scripts | Manuscript content |
| --- | --- | --- |
| Crisis and treatment ascertainment | `python/revision/run_revision.py`, `sql/revision/59_mimic_v3.sql`, `sql/revision/60_eicu_v3.sql` | Apply the consensus DKA/HHS criteria to the frozen cohorts. Identify documented MIMIC insulin and eICU continuous infusion. |
| Formula and subgroup comparisons | `R/revision/73_revision_analysis.R`, `59_mimic_v3.R`, `60_eicu_v3.R` in the same directory | Check cohort units and formulas. Generate Table 2, strict and broad crisis sensitivities, stratified paired errors, and exposure summaries. The Python launcher calls R. |
| Selection into repeat testing | `python/revision/67_selection_flow.py` | Count sequential exclusions for Figure 1 and calculate signed standardized differences for Table S1. |
| Paired exposure intervals | `python/revision/paired_supplement.py`, `R/revision/exposure_pairs.R` | Assemble all three signed crisis contrasts and calculate MIMIC insulin and isotonic-fluid contrasts for Table S7. |
| Follow-up weighting | `python/revision/followup_ipw.py`, `sql/revision/baseline_mimic.sql`, `sql/revision/baseline_eicu.sql`, `R/revision/followup_ipw.R` | Model eligible repeat testing in the baseline cohorts. The primary model uses information recorded by baseline. The sensitivity model adds first-day SOFA or APACHE IVa. Both examine first-day score balance. Each bootstrap refits the propensity model, stabilization numerator and 1st/99th percentile limits (Table S6A–B). |
| SOFA ascertainment | `python/revision/sofa_coverage.py` | Compare unmeasured SOFA components, observed zeros and scores standardized to common measurement patterns (Table S6C). |
| Tables and local summary | `python/revision/72_revision_tables.py`, `revision_tables.py`, `supplement_report.py` in the same directory | Build the replacement panels, then revised Table 2 and Tables S1–S8. The last module supplies S8 methods and can be run separately to write a local aggregate summary. |
| Figures | `python/revision/67_flow_figure_upload.py`, `68_supp_figure_s1_bland_altman_draft.py`, `63_figure2_core_results_draft.py` in the same directory | Generate final Figure 1, Figure 3 and Supplementary Figure S1, respectively. Figure 2 uses the original script 66. `67_flow_figure.py` optionally renders a working flow diagram. `figure_style.py` provides shared flow labels and font selection. For the submission typography, select Arial and Arial Bold using `SODIUM_FONT_REGULAR` and `SODIUM_FONT_BOLD` if needed. |
| Shared inputs and verification | `python/revision/revision_io.py`, `python/revision/audit_draft.py` | Resolve local paths and database connections. Check the signed intervals against [the manuscript checkpoints](EXPECTED_RESULTS.md). Optionally pass the clean manuscript to verify the reported interval text locally. |

Stochastic comparisons use seed 2025 and 2,000 replicates. Resampling uses patients in MIMIC-IV and hospitals in eICU-CRD. The original `R/69_empirical_coefficient_transportability.R` already refits the coefficient in each derivation resample and independently resamples the receiving cohort. Generated tables, figures, intermediate files and local connection details stay outside the repository history.

## Data availability

No patient-level data are included. MIMIC-IV and eICU-CRD must be obtained independently from PhysioNet by credentialed users who complete the required training and data use agreements.

## Citation

Please cite the associated article and this repository. Citation metadata are provided in `CITATION.cff`.

## License

The code is released under the MIT License. The source databases remain subject to their original PhysioNet data use agreements.
