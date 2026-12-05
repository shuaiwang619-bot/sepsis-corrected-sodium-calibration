"""Shared figure labels and font selection for the revision graphics."""
import os
from pathlib import Path

from PIL import ImageFont


def figure_font(bold=False):
    variable = "SODIUM_FONT_BOLD" if bold else "SODIUM_FONT_REGULAR"
    if variable in os.environ:
        return str(Path(os.environ[variable]).resolve(strict=True))
    face = "arialbd.ttf" if bold else "arial.ttf"
    for name in (face, "DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size=12).path
        except OSError:
            continue
    raise FileNotFoundError(f"Set {variable} to a TrueType font file.")


STAGES = {'start': 'Adult ICU stay with sepsis',
 'baseline_pair': 'Eligible baseline sodium–glucose pair',
 'hyperglycaemia': 'Baseline glucose ≥180 mg/dL',
 'diagnosis_crisis': 'After DKA/HHS diagnosis exclusion',
 'chronic_dialysis': 'After ESRD/chronic dialysis exclusion',
 'followup_window': 'Opportunity for >2 h follow-up',
 'followup_pair': 'Eligible follow-up sodium–glucose pair',
 'rrt': 'Final cohort after RRT exclusion'}
REASONS = ['',
 'No eligible baseline pair',
 'Baseline glucose <180 mg/dL',
 'DKA/HHS diagnosis',
 'ESRD or chronic dialysis',
 'No eligible time beyond 2 h',
 'No qualifying pair in available window',
 'RRT in the exclusion window']

def flow_notes(records):
    totals = {(r["database"], r["stage"]): int(r["remaining"]) for r in records}
    counts = []
    for database in ("mimic", "eicu"):
        eligible = totals[database, "chronic_dialysis"]
        paired = totals[database, "followup_pair"]
        counts.append(f"{eligible - paired:,}/{eligible:,}")
    return [
        'Baseline samples were eligible within 6 h before or after ICU admission. Follow-up required a pair >2 to ≤6 h after baseline and before ICU discharge.',
        'MIMIC-IV required a common specimen. eICU-CRD required a common central-laboratory time offset.',
        f"Of all baseline-eligible patients, {counts[0]} (MIMIC-IV) and {counts[1]} (eICU-CRD) had no eligible follow-up pair.",
        'RRT was assessed from 24 h before baseline through the follow-up sample. The primary DKA/HHS exclusions used recorded diagnoses.',
        'See Supplementary Table S1 for characteristics by follow-up availability.',
        'DKA, diabetic ketoacidosis. HHS, hyperosmolar hyperglycemic state. ESRD, end-stage renal disease. RRT, renal replacement therapy.',
    ]
