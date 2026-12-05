"""Check the revision's signed manuscript intervals against locally generated aggregates."""
import argparse
from pathlib import Path

import numpy as np
import pandas as pd

from revision_io import ROOT, REV, SUP


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manuscript", type=Path, help="optional clean manuscript DOCX")
    args = parser.parse_args()
    checkpoints = (ROOT / "EXPECTED_RESULTS.md").read_text(encoding="utf-8").split("## Revision checkpoints", 1)[1]
    inputs = {
        "Overall": pd.read_csv(REV / "table2_paired.csv"),
        "Crisis": pd.read_csv(SUP / "crisis_contrasts.csv"),
        "Baseline-weighted": pd.read_csv(SUP / "ipw_performance.csv"),
        "Treatment": pd.read_csv(SUP / "treatment_contrasts.csv"),
    }
    levels = {
        "Insulin documented": "insulin_documented",
        "No insulin administration record": "insulin_no_record",
        "Isotonic fluid ≥1,000 mL": "fluid_1000_plus",
    }
    manuscript = None
    if args.manuscript:
        from docx import Document

        manuscript = " ".join(p.text for p in Document(args.manuscript).paragraphs)
    verified = set()
    for line in checkpoints.splitlines():
        if not line.startswith("| ") or "| MIMIC-IV |" not in line and "| eICU-CRD |" not in line:
            continue
        analysis, cohort, contrast, value, low, high = [v.strip() for v in line.strip("|").split("|")]
        db = {"MIMIC-IV": "mimic", "eICU-CRD": "eicu"}[cohort]
        label = {"Katz − Hillier": "Katz-Hillier", "Katz − no correction": "Katz-Uncorrected"}[contrast]
        if analysis.endswith("crisis exclusion"):
            table = inputs["Crisis"]
            subset = table[(table.scenario == analysis.split()[0].lower()) & (table.contrast == label)]
        elif analysis in levels:
            table = inputs["Treatment"]
            subset = table[(table.level == levels[analysis]) & (table.contrast == label)]
        elif analysis == "Baseline-weighted":
            table = inputs[analysis]
            subset = table[(table.model == "strict") & (table.estimand == label)]
        elif analysis == "Overall":
            table = inputs[analysis]
            subset = table[table.contrast == label]
        else:
            raise ValueError(f"Unknown manuscript checkpoint: {analysis}")
        match = subset.loc[subset.database == db, ["estimate", "lower", "upper"]]
        key = (analysis, cohort, contrast)
        if len(match) != 1 or key in verified:
            raise ValueError(f"Nonunique manuscript checkpoint: {key}")
        expected = np.array([float(s.replace("−", "-")) for s in (value, low, high)])
        # Selected local summaries are saved to four decimals; the manuscript reports three.
        if not np.allclose(match.iloc[0].to_numpy(dtype=float), expected, atol=0.00055, rtol=0):
            raise ValueError(f"Aggregate mismatch: {key}")
        if manuscript is not None and f"{value} ({low} to {high})" not in manuscript:
            raise ValueError(f"Interval missing from the supplied manuscript: {key}")
        verified.add(key)
    if not verified or not all(any(key[0] == a for key in verified)
                               for a in ("Overall", "Strict crisis exclusion", "Broad crisis exclusion",
                                         "Baseline-weighted", *levels)):
        raise ValueError("Missing analysis in the revision checkpoint table.")
    print(f"Verified {len(verified)} manuscript comparisons.")


if __name__ == "__main__":
    main()
