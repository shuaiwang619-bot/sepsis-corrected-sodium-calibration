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

## Data availability

No patient-level data are included. MIMIC-IV and eICU-CRD must be obtained independently from PhysioNet by credentialed users who complete the required training and data use agreements.

## Citation

Please cite the associated article and this repository. Citation metadata are provided in `CITATION.cff`.

## License

The code is released under the MIT License. The source databases remain subject to their original PhysioNet data use agreements.
