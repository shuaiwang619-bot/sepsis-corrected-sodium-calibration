"""Summarize the local revision outputs and provide manuscript Table S8 method descriptions."""
from pathlib import Path
import pandas as pd
from revision_io import REV, SUP

# Public method definitions. The infusion counts and percentages are filled from the local analysis.
METHODS = [
    [
        "Release and analytic unit",
        "MIMIC-IV v3.1. First qualifying adult ICU stay per patient, age ≥18 years.",
        "eICU-CRD v2.0. First qualifying adult ICU stay per patient, age ≥18 years."
    ],
    [
        "Sepsis ascertainment",
        "Positive Sepsis-3 indicator in mimiciv_derived.sepsis3. Earliest qualifying stay by ICU admission time and stay identifier.",
        "Sepsis/septic shock in diagnosis or admissiondx within ±6 h of ICU admission, or a matching APACHE admission diagnosis. This is an operational diagnosis-based definition."
    ],
    [
        "Sampling and RRT windows",
        "Baseline ±6 h around ICU admission, closest eligible pair, earlier draw on an equal-distance tie. Glucose ≥180 mg/dL. First new paired specimen >2 to ≤6 h after baseline, through ICU discharge. RRT window (baseline −24 h, follow-up].",
        "Same windows, using a common laboratory offset for a sodium–glucose pair. Eligible follow-up samples were collected at or before the ICU discharge offset. RRT used timestamped treatment records."
    ],
    [
        "Sodium",
        "Central chemistry sodium. Allowed raw itemids 50983 and 52623, 100–200 mmol/L or mEq/L. Frozen baseline matched 50983.",
        "lab, name sodium, 100–200 mmol/L or mEq/L."
    ],
    [
        "Glucose",
        "Central chemistry glucose. Allowed itemids 50931 and 52569, 10–2,000 mg/dL. Frozen baseline matched 50931.",
        "lab, name glucose, 10–2,000 mg/dL."
    ],
    [
        "Duplicate measurements",
        "Earliest chemistry row for a specimen after the validity checks. Ties between follow-up specimens at the same time use specimen identifier. The source query has no additional tie breaker for some identical source times.",
        "Earliest labid per valid analyte and offset after unit/range checks. An equal offset approximates a common specimen. Separate sensitivity analysis required one row per analyte at both offsets."
    ],
    [
        "pH and bicarbonate for crisis classification",
        "Blood-gas pH itemid 50820, range 6.5–8.0. Nearest in ±6 h, earlier side on a tie. Bicarbonate itemid 50882 from the baseline chemistry specimen, mmol/L or mEq/L.",
        "lab names ph (6.5–8.0) and bicarbonate/hco3 (1–60 mmol/L or mEq/L). Nearest valid value within ±360 min, then earlier offset and lowest labid."
    ],
    [
        "Blood and urine ketones",
        "Blood β-hydroxybutyrate 51567, verified mmol/L. Urine ketone itemids 51484/51984, gradable strip results. Blood acetone 50857 only indicates that a nonspecific test was reported.",
        "customlab names b-hydroxybutyrate/b-hydroxybutyratew (verified mmol/L) and urine ketones (strip grade). Generic serum ketones in lab indicate a test result only."
    ],
    [
        "Ketone ascertainment",
        "Nearest valid blood and graded urine result within ±6 h. Opposing gradable results leave ketosis indeterminate. An ungradable or nonspecific result still counts as a recorded result.",
        "Same window and decision rule, with offset and customlab identifier for ties."
    ],
    [
        "Osmolality and BUN",
        "Measured serum osmolality 50964, 52031 or ICU 225684 (compatible mOsm/kg units) was audited for availability. Effective = 2×Na + glucose/18. Calculated total adds BUN/2.8. BUN 51006/52647 from the baseline specimen, mg/dL.",
        "Measured lab name serum osmolality; same-offset bun, mg/dL. Crisis status used calculated effective or total osmolality. Glucose and BUN in mg/dL."
    ],
    [
        "Diabetes history and primary exclusions",
        "Prior diabetes from a previous admission discharged by baseline (ICD-9 249/250 or ICD-10 E08/E09/E10/E11/E13). Index admission crisis codes defined the primary exclusion.",
        "Pre-baseline charted diabetes history/diagnosis. Primary crisis exclusions from diagnosis/admissiondx text or APACHE admission diagnosis."
    ],
    [
        "Crisis sensitivity definitions",
        "DKA required hyperglycemia (≥200 mg/dL) or prior diabetes, significant ketosis (BHB ≥3.0 mmol/L or urine ≥2+), and acidosis (pH <7.30 or bicarbonate <18 mmol/L).",
        "Same for both databases. HHS required glucose ≥600, effective >300 or calculated total >320 mOsm/kg, absent significant ketosis with a gradable test, pH ≥7.30 and bicarbonate ≥15. Broad exclusions additionally required glucose ≥200, acidosis and no ketone result."
    ],
    [
        "Insulin between samples",
        "Documented eMAR/eMAR_detail administration or positive-unit inputevents under itemids 223257–223262, 229299 or 229619. Includes qualifying overlapping infusions. Orders alone do not establish administration.",
        "infusiondrug, insulin generic/brand match with positive drug rate, or positive infusion rate when drug rate is absent."
    ],
    [
        "Fluids and strong sodium/osmotic treatments",
        "Isotonic inputevents 225158/225825/225827/225828. Continuous infusion volumes were prorated by the duration of overlap. Boluses were counted after baseline through follow-up. Categories: no matched record, >0 to <1,000 and ≥1,000 mL. Strong therapy: 225161/228341/227533 or mannitol 227531.",
        "No comparable interval-resolved fluid-volume analysis. Named intake records were previously checked for feasibility only."
    ],
    [
        "Pre-baseline IPW laboratory covariates",
        "Latest eligible value in the six hours through baseline with storetime ≤baseline. pH 50820, bicarbonate 50882, lactate 50813/52442/53154 (mmol/L), creatinine 50912/52546 and BUN 51006/52647 (mg/dL).",
        "lab names ph, bicarbonate/hco3, lactate, creatinine and bun. Sampling and documented revision offset both had to be ≤baseline. A missing documentation offset leaves that candidate unavailable."
    ],
    [
        "Pre-baseline vital signs and vasoactive drugs",
        "Most recent heart rate 220045, MAP 220052/225312/220181, respiratory rate 220210/224690. Pre-baseline charting and storage required. Positive-rate recorded epinephrine, dobutamine, dopamine, phenylephrine, norepinephrine, milrinone or vasopressin.",
        "vitalperiodic heart rate, invasive MAP and respiration, or vitalaperiodic noninvasive MAP. Latest observation, invasive MAP preferred on ties. Positive named infusiondrug rates in the prior six hours. Separate posting times are unavailable for these bedside measurements."
    ],
    [
        "Severity and resampling",
        "The primary model used physiological measurements available by baseline. Only the sensitivity model included the first-day SOFA score. Missing component scores contributed zero to the total. We assessed SOFA balance in both models and resampled patients.",
        "Only the sensitivity model included the first-day APACHE IVa score (valid range 0–300). We assessed APACHE IVa balance in both models and resampled hospitals from the full baseline-eligible cohort. First-day scores could include information recorded after follow-up."
    ]
]


def method_rows():
    coverage = pd.read_csv(REV / "eicu_infusion_coverage.csv").set_index("unit")
    patients = coverage.loc["patients"]
    hospitals = coverage.loc["hospitals"]
    rows = [row.copy() for row in METHODS]
    insulin = next(row for row in rows if row[0] == "Insulin between samples")
    insulin[2] += (
        f" Continuous insulin infusion was documented in {int(patients.with_record)} of "
        f"{int(patients.denominator)} patients ({patients.pct:.1f}%) across "
        f"{int(hospitals.with_record)} of {int(hospitals.denominator)} hospitals."
    )
    return rows


def main():
    items = {
        "Signed formula comparisons": REV / "table2_paired.csv",
        "Crisis sensitivity analyses": SUP / "crisis_contrasts.csv",
        "Inverse probability of follow-up": SUP / "ipw_performance.csv",
        "Covariate balance": SUP / "ipw_balance.csv",
        "SOFA ascertainment": SUP / "sofa_coverage_comparison.csv",
        "Documented treatment": SUP / "treatment_contrasts.csv",
    }
    sections = []
    for title, source in items.items():
        sections.append(f"## {title}\n\n" + pd.read_csv(source).to_string(index=False))
    with (SUP / "revision_summary.md").open("x", encoding="utf-8") as dest:
        dest.write("# Revision analyses\n\n" + "\n\n".join(sections) + "\n")


if __name__ == "__main__":
    main()
