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

## Revision checkpoints

These comparisons are reported in the revised manuscript (Table 2A and Supplementary Tables S3, S6 and S7). Each difference is the mean within-patient difference in absolute estimation error, in mmol/L. A negative value favors the first method. Each row includes a percentile 95% bootstrap interval.

| Analysis | Cohort | Contrast | ΔMAE | Lower | Upper |
| --- | --- | --- | ---: | ---: | ---: |
| Overall | MIMIC-IV | Katz − Hillier | −0.044 | −0.088 | −0.001 |
| Overall | eICU-CRD | Katz − Hillier | −0.179 | −0.261 | −0.102 |
| Strict crisis exclusion | MIMIC-IV | Katz − Hillier | −0.047 | −0.088 | −0.002 |
| Strict crisis exclusion | eICU-CRD | Katz − Hillier | −0.179 | −0.261 | −0.102 |
| Broad crisis exclusion | MIMIC-IV | Katz − Hillier | −0.053 | −0.098 | −0.007 |
| Broad crisis exclusion | eICU-CRD | Katz − Hillier | −0.168 | −0.251 | −0.086 |
| Broad crisis exclusion | MIMIC-IV | Katz − no correction | −0.311 | −0.405 | −0.224 |
| Broad crisis exclusion | eICU-CRD | Katz − no correction | −0.181 | −0.326 | −0.014 |
| Baseline-weighted | MIMIC-IV | Katz − Hillier | −0.049 | −0.082 | −0.013 |
| Baseline-weighted | eICU-CRD | Katz − Hillier | −0.132 | −0.199 | −0.063 |
| Baseline-weighted | MIMIC-IV | Katz − no correction | −0.269 | −0.343 | −0.198 |
| Baseline-weighted | eICU-CRD | Katz − no correction | −0.251 | −0.366 | −0.141 |
| Insulin documented | MIMIC-IV | Katz − Hillier | −0.091 | −0.153 | −0.031 |
| No insulin administration record | MIMIC-IV | Katz − Hillier | −0.013 | −0.074 | 0.054 |
| Isotonic fluid ≥1,000 mL | MIMIC-IV | Katz − Hillier | −0.111 | −0.181 | −0.043 |

The broad crisis exclusion removed 450 MIMIC-IV patients and 253 eICU-CRD patients. In eICU-CRD, the absolute standardized difference in baseline sampling time was 0.520 after baseline-only weighting and 0.516 with the first-day score included. Across the same models, the first-day APACHE IVa standardized difference fell from 0.309 to 0.124 (Supplementary Table S6B).

In MIMIC-IV, at least one SOFA component was unmeasured in 32.9% of patients with eligible follow-up and 54.7% of those without it. Among patients with shared measurement patterns, standardization reduced the mean score difference from 1.91 to 0.92 points (Supplementary Table S6C).

Insulin administration was documented between samples in 617 MIMIC-IV patients (40.1%). Continuous insulin infusion was recorded in 75 eICU-CRD patients (11.7%) at 35 of 129 hospitals (Results and Supplementary Tables S7–S8).
