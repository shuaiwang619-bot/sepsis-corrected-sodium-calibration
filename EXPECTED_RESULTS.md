# Expected Aggregate Results

These checkpoints describe the frozen analysis and are provided for verification only.

## Cohorts

- MIMIC-IV: 1,539 patients
- eICU-CRD: 643 patients from 129 hospitals
- Absolute glucose change of at least 100 mg/dL: 318 MIMIC-IV patients and 185 eICU-CRD patients

## Primary paired MAE comparisons

Katz 1.6 versus no correction:

- MIMIC-IV overall: -0.339 mmol/L (95% CI, -0.430 to -0.254)
- MIMIC-IV high-change subgroup: -1.443 mmol/L (95% CI, -1.831 to -1.068)
- eICU-CRD overall: -0.303 mmol/L (95% CI, -0.449 to -0.158)
- eICU-CRD high-change subgroup: -0.652 mmol/L (95% CI, -1.116 to -0.164)

Hillier 2.4 versus no correction in eICU-CRD:

- Overall: -0.124 mmol/L (95% CI, -0.316 to 0.089)
- High-change subgroup: 0.002 mmol/L (95% CI, -0.646 to 0.657)

## Empirical coefficients

- MAE-optimal coefficient, MIMIC-IV: 1.833 (95% CI, 1.628 to 2.051)
- MAE-optimal coefficient, eICU-CRD: 1.384 (95% CI, 1.136 to 1.681)
- Improvement over Katz within each database: approximately 0.007 to 0.008 mmol/L
- MSE-optimal coefficient, MIMIC-IV: 2.027 (95% CI, 1.763 to 2.269)
- MSE-optimal coefficient, eICU-CRD: 1.073 (95% CI, 0.571 to 1.557)
- The confidence intervals for the MSE-optimal coefficients do not overlap.

All four cross-database MSE transport comparisons yielded higher RMSE than Katz, with 95% confidence intervals excluding zero.
