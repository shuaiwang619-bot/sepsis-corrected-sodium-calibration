-- eICU early real-world calibration of corrected sodium equations.
-- Main unit: one first qualifying adult ICU stay per patient with explicitly
-- documented sepsis at ICU admission (diagnosis/admission diagnosis within
-- +/-6h or APACHE admission diagnosis). This is not a Sepsis-3 denominator.
-- Baseline: closest central-lab sodium+glucose pair in ICU [-6h,+6h].
-- eICU has no specimen_id; equal labresultoffset is an operational proxy.
-- Follow-up: first equal-offset pair >2h and <=6h after baseline.
-- All objects are temporary; CSV files are exported before ROLLBACK.

\set ON_ERROR_STOP on

BEGIN;
SET LOCAL statement_timeout = '0';
SET LOCAL max_parallel_workers_per_gather = 4;

-- 1. All adult ICU stays eligible for admission-sepsis screening.
CREATE TEMP TABLE cs60_patient_base ON COMMIT DROP AS
WITH parsed AS (
    SELECT
        p.*,
        CASE
            WHEN p.age = '> 89' THEN 90
            WHEN p.age ~ '^[0-9]+$' THEN p.age::integer
        END AS age_num
    FROM eicu_crd.patient AS p
)
SELECT *
FROM parsed
WHERE age_num >= 18
  AND NULLIF(trim(uniquepid), '') IS NOT NULL
  AND hospitalid IS NOT NULL
  AND unitdischargeoffset > 0;

CREATE UNIQUE INDEX ON cs60_patient_base (patientunitstayid);
CREATE INDEX ON cs60_patient_base (uniquepid, hospitalid);
ANALYZE cs60_patient_base;

-- 2. Transparent admission-time explicit sepsis labels.
CREATE TEMP TABLE cs60_sepsis_label ON COMMIT DROP AS
SELECT
    p.patientunitstayid,
    'diagnosis'::text AS source_type,
    d.diagnosisoffset AS label_offset,
    d.diagnosisstring::text AS source_label
FROM cs60_patient_base AS p
JOIN eicu_crd.diagnosis AS d USING (patientunitstayid)
WHERE d.diagnosisoffset BETWEEN -360 AND 360
  AND lower(COALESCE(d.diagnosisstring, ''))
      ~ '(sepsis|septic shock)'
UNION ALL
SELECT
    p.patientunitstayid,
    'admissiondx'::text,
    a.admitdxenteredoffset,
    concat_ws(' | ', a.admitdxpath, a.admitdxname, a.admitdxtext)
FROM cs60_patient_base AS p
JOIN eicu_crd.admissiondx AS a USING (patientunitstayid)
WHERE a.admitdxenteredoffset BETWEEN -360 AND 360
  AND lower(
      COALESCE(a.admitdxpath, '') || ' '
      || COALESCE(a.admitdxname, '') || ' '
      || COALESCE(a.admitdxtext, '')
  ) ~ '(sepsis|septic shock)'
UNION ALL
SELECT
    p.patientunitstayid,
    'apache_admission_dx'::text,
    0,
    p.apacheadmissiondx::text
FROM cs60_patient_base AS p
WHERE lower(COALESCE(p.apacheadmissiondx, ''))
      ~ '(sepsis|septic shock)';

CREATE INDEX ON cs60_sepsis_label (patientunitstayid, label_offset);

CREATE TEMP TABLE cs60_cohort ON COMMIT DROP AS
WITH labels AS (
    SELECT
        patientunitstayid,
        MIN(label_offset) AS first_sepsis_label_offset,
        COUNT(*)::integer AS sepsis_label_rows_n,
        string_agg(
            DISTINCT source_type,
            '+' ORDER BY source_type
        ) AS sepsis_source
    FROM cs60_sepsis_label
    GROUP BY patientunitstayid
), ranked AS (
    SELECT
        p.*,
        l.first_sepsis_label_offset,
        l.sepsis_label_rows_n,
        l.sepsis_source,
        ROW_NUMBER() OVER (
            PARTITION BY p.uniquepid
            ORDER BY
                p.patienthealthsystemstayid,
                COALESCE(p.unitvisitnumber, 999999),
                p.patientunitstayid
        ) AS qualifying_stay_rank
    FROM cs60_patient_base AS p
    JOIN labels AS l USING (patientunitstayid)
)
SELECT
    r.patientunitstayid,
    r.uniquepid,
    r.patienthealthsystemstayid,
    r.hospitalid,
    r.age_num AS age,
    r.gender,
    r.unitvisitnumber,
    r.unitdischargeoffset,
    r.unitdischargestatus,
    r.hospitaldischargeoffset,
    r.hospitaldischargestatus,
    r.first_sepsis_label_offset,
    r.sepsis_label_rows_n,
    r.sepsis_source,
    r.qualifying_stay_rank
FROM ranked AS r
WHERE r.qualifying_stay_rank = 1;

CREATE UNIQUE INDEX ON cs60_cohort (patientunitstayid);
CREATE INDEX ON cs60_cohort (hospitalid);
ANALYZE cs60_cohort;

-- 3. Central-lab sodium and glucose. The +12h limit covers a +6h
-- baseline followed for another 6h.
CREATE TEMP TABLE cs60_lab_candidate ON COMMIT DROP AS
SELECT
    c.patientunitstayid,
    c.uniquepid,
    c.hospitalid,
    l.labid,
    l.labresultoffset,
    lower(trim(l.labname)) AS labname,
    l.labresult::numeric AS lab_value,
    COALESCE(NULLIF(trim(l.labmeasurenamesystem), ''), '[NULL/BLANK]')
        AS system_unit,
    COALESCE(NULLIF(trim(l.labmeasurenameinterface), ''), '[NULL/BLANK]')
        AS interface_unit,
    CASE
        WHEN lower(trim(l.labname)) = 'glucose' THEN 'glucose'
        WHEN lower(trim(l.labname)) = 'sodium' THEN 'sodium'
    END AS analyte,
    CASE
        WHEN lower(trim(l.labname)) = 'glucose'
            THEN lower(trim(COALESCE(l.labmeasurenamesystem, '')))
                 = 'mg/dl'
        WHEN lower(trim(l.labname)) = 'sodium'
            THEN lower(trim(COALESCE(l.labmeasurenamesystem, '')))
                 IN ('mmol/l', 'meq/l')
        ELSE FALSE
    END AS unit_ok,
    CASE
        WHEN lower(trim(l.labname)) = 'glucose'
            THEN l.labresult BETWEEN 10 AND 2000
        WHEN lower(trim(l.labname)) = 'sodium'
            THEN l.labresult BETWEEN 100 AND 200
        ELSE FALSE
    END AS value_ok
FROM cs60_cohort AS c
JOIN eicu_crd.lab AS l USING (patientunitstayid)
WHERE lower(trim(l.labname)) IN ('glucose', 'sodium')
  AND l.labresult IS NOT NULL
  AND l.labresultoffset BETWEEN -360 AND 720;

CREATE INDEX ON cs60_lab_candidate
    (patientunitstayid, labresultoffset, analyte);
ANALYZE cs60_lab_candidate;

CREATE TEMP TABLE cs60_unit_audit ON COMMIT DROP AS
SELECT
    analyte,
    labname,
    system_unit,
    interface_unit,
    COUNT(*)::bigint AS rows_n,
    COUNT(DISTINCT patientunitstayid)::bigint AS stays_n,
    COUNT(*) FILTER (WHERE NOT unit_ok)::bigint AS bad_unit_rows_n,
    COUNT(*) FILTER (WHERE NOT value_ok)::bigint AS out_of_range_rows_n,
    MIN(lab_value) AS min_value,
    percentile_cont(0.01) WITHIN GROUP (ORDER BY lab_value) AS p01,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY lab_value) AS median_value,
    percentile_cont(0.99) WITHIN GROUP (ORDER BY lab_value) AS p99,
    MAX(lab_value) AS max_value
FROM cs60_lab_candidate
GROUP BY analyte, labname, system_unit, interface_unit;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cs60_lab_candidate
        WHERE NOT unit_ok
    ) THEN
        RAISE EXCEPTION
            'eICU Na/glucose unit hard gate failed; inspect cs60_unit_audit';
    END IF;
END
$$;

CREATE TEMP TABLE cs60_pair ON COMMIT DROP AS
WITH ranked AS (
    SELECT
        l.*,
        COUNT(*) OVER (
            PARTITION BY patientunitstayid, labresultoffset, analyte
        ) AS analyte_rows_at_offset,
        ROW_NUMBER() OVER (
            PARTITION BY patientunitstayid, labresultoffset, analyte
            ORDER BY labid
        ) AS source_rank
    FROM cs60_lab_candidate AS l
    WHERE unit_ok AND value_ok
), paired AS (
    SELECT
        patientunitstayid,
        uniquepid,
        hospitalid,
        labresultoffset,
        MAX(lab_value) FILTER (
            WHERE analyte = 'sodium' AND source_rank = 1
        ) AS sodium_mmol_l,
        MAX(lab_value) FILTER (
            WHERE analyte = 'glucose' AND source_rank = 1
        ) AS glucose_mg_dl,
        MAX(analyte_rows_at_offset) FILTER (
            WHERE analyte = 'sodium'
        ) AS sodium_rows_at_offset,
        MAX(analyte_rows_at_offset) FILTER (
            WHERE analyte = 'glucose'
        ) AS glucose_rows_at_offset,
        MIN(lab_value) FILTER (
            WHERE analyte = 'sodium'
        ) AS sodium_min_at_offset,
        MAX(lab_value) FILTER (
            WHERE analyte = 'sodium'
        ) AS sodium_max_at_offset,
        MIN(lab_value) FILTER (
            WHERE analyte = 'glucose'
        ) AS glucose_min_at_offset,
        MAX(lab_value) FILTER (
            WHERE analyte = 'glucose'
        ) AS glucose_max_at_offset
    FROM ranked
    GROUP BY
        patientunitstayid, uniquepid, hospitalid, labresultoffset
)
SELECT *
FROM paired
WHERE sodium_mmol_l IS NOT NULL
  AND glucose_mg_dl IS NOT NULL;

CREATE UNIQUE INDEX ON cs60_pair
    (patientunitstayid, labresultoffset);
ANALYZE cs60_pair;

-- 4. Closest baseline pair to ICU admission; ties prefer pre-ICU values.
CREATE TEMP TABLE cs60_baseline ON COMMIT DROP AS
SELECT DISTINCT ON (patientunitstayid)
    *,
    ABS(labresultoffset) AS distance_to_icu_min
FROM cs60_pair
WHERE labresultoffset BETWEEN -360 AND 360
ORDER BY
    patientunitstayid,
    ABS(labresultoffset),
    CASE WHEN labresultoffset <= 0 THEN 0 ELSE 1 END,
    labresultoffset;

CREATE UNIQUE INDEX ON cs60_baseline (patientunitstayid);

-- 5. Diagnosis/history exclusions and lab-defined crisis sensitivity.
CREATE TEMP TABLE cs60_dx_flags ON COMMIT DROP AS
SELECT
    c.patientunitstayid,
    (
        lower(COALESCE(p.apacheadmissiondx, ''))
            ~ '(diabetic ketoacidosis|(^|[^a-z])dka([^a-z]|$))'
        OR EXISTS (
            SELECT 1
            FROM eicu_crd.diagnosis AS d
            WHERE d.patientunitstayid = c.patientunitstayid
              AND lower(COALESCE(d.diagnosisstring, ''))
                  ~ '(diabetic ketoacidosis|(^|[^a-z])dka([^a-z]|$))'
        )
        OR EXISTS (
            SELECT 1
            FROM eicu_crd.admissiondx AS a
            WHERE a.patientunitstayid = c.patientunitstayid
              AND lower(
                  COALESCE(a.admitdxpath, '') || ' '
                  || COALESCE(a.admitdxname, '') || ' '
                  || COALESCE(a.admitdxtext, '')
              ) ~ '(diabetic ketoacidosis|(^|[^a-z])dka([^a-z]|$))'
        )
    ) AS dka_diagnosis,
    (
        lower(COALESCE(p.apacheadmissiondx, ''))
            ~ '(hyperosmolar|nonketotic coma|(^|[^a-z])(hhs|hhns)([^a-z]|$))'
        OR EXISTS (
            SELECT 1
            FROM eicu_crd.diagnosis AS d
            WHERE d.patientunitstayid = c.patientunitstayid
              AND lower(COALESCE(d.diagnosisstring, ''))
                  ~ '(hyperosmolar|nonketotic coma|(^|[^a-z])(hhs|hhns)([^a-z]|$))'
        )
        OR EXISTS (
            SELECT 1
            FROM eicu_crd.admissiondx AS a
            WHERE a.patientunitstayid = c.patientunitstayid
              AND lower(
                  COALESCE(a.admitdxpath, '') || ' '
                  || COALESCE(a.admitdxname, '') || ' '
                  || COALESCE(a.admitdxtext, '')
              ) ~ '(hyperosmolar|nonketotic coma|(^|[^a-z])(hhs|hhns)([^a-z]|$))'
        )
    ) AS hhs_diagnosis,
    (
        EXISTS (
            SELECT 1
            FROM eicu_crd.diagnosis AS d
            WHERE d.patientunitstayid = c.patientunitstayid
              AND lower(COALESCE(d.diagnosisstring, ''))
                  ~ '(end.?stage renal|(^|[^a-z])esrd([^a-z]|$)|chronic dialysis|dialysis dependent)'
        )
        OR EXISTS (
            SELECT 1
            FROM eicu_crd.pasthistory AS h
            WHERE h.patientunitstayid = c.patientunitstayid
              AND lower(
                  COALESCE(h.pasthistorypath, '') || ' '
                  || COALESCE(h.pasthistoryvalue, '') || ' '
                  || COALESCE(h.pasthistoryvaluetext, '')
              ) ~ '(end.?stage renal|(^|[^a-z])esrd([^a-z]|$)|chronic dialysis|dialysis dependent)'
        )
    ) AS esrd_or_chronic_dialysis
FROM cs60_cohort AS c
JOIN eicu_crd.patient AS p USING (patientunitstayid);

CREATE UNIQUE INDEX ON cs60_dx_flags (patientunitstayid);

CREATE TEMP TABLE cs60_crisis_labs ON COMMIT DROP AS
SELECT
    b.patientunitstayid,
    h.labresultoffset AS bicarbonate_offset,
    h.labresult::numeric AS baseline_bicarbonate,
    q.labresultoffset AS ph_offset,
    q.labresult::numeric AS baseline_ph
FROM cs60_baseline AS b
LEFT JOIN LATERAL (
    SELECT l.labresultoffset, l.labresult
    FROM eicu_crd.lab AS l
    WHERE l.patientunitstayid = b.patientunitstayid
      AND lower(trim(l.labname)) IN ('bicarbonate', 'hco3')
      AND lower(trim(COALESCE(l.labmeasurenamesystem, '')))
          IN ('mmol/l', 'meq/l')
      AND l.labresult BETWEEN 1 AND 60
      AND l.labresultoffset BETWEEN b.labresultoffset - 360
                                  AND b.labresultoffset + 360
    ORDER BY
        ABS(l.labresultoffset - b.labresultoffset),
        l.labresultoffset,
        l.labid
    LIMIT 1
) AS h ON TRUE
LEFT JOIN LATERAL (
    SELECT l.labresultoffset, l.labresult
    FROM eicu_crd.lab AS l
    WHERE l.patientunitstayid = b.patientunitstayid
      AND lower(trim(l.labname)) = 'ph'
      AND l.labresult BETWEEN 6.5 AND 8.0
      AND l.labresultoffset BETWEEN b.labresultoffset - 360
                                  AND b.labresultoffset + 360
    ORDER BY
        ABS(l.labresultoffset - b.labresultoffset),
        l.labresultoffset,
        l.labid
    LIMIT 1
) AS q ON TRUE;

CREATE UNIQUE INDEX ON cs60_crisis_labs (patientunitstayid);

CREATE TEMP TABLE cs60_apache ON COMMIT DROP AS
SELECT DISTINCT ON (patientunitstayid)
    patientunitstayid,
    apachescore::numeric AS apache_score
FROM eicu_crd.apachepatientresult
WHERE apacheversion = 'IVa'
  AND apachescore BETWEEN 0 AND 300
ORDER BY patientunitstayid, apachepatientresultsid;

CREATE UNIQUE INDEX ON cs60_apache (patientunitstayid);

CREATE TEMP TABLE cs60_baseline_eligible ON COMMIT DROP AS
SELECT
    c.*,
    b.labresultoffset AS baseline_offset,
    b.distance_to_icu_min,
    b.sodium_rows_at_offset AS baseline_sodium_rows_at_offset,
    b.glucose_rows_at_offset AS baseline_glucose_rows_at_offset,
    b.sodium_max_at_offset - b.sodium_min_at_offset
        AS baseline_sodium_value_range,
    b.glucose_max_at_offset - b.glucose_min_at_offset
        AS baseline_glucose_value_range,
    b.sodium_mmol_l AS baseline_na,
    b.glucose_mg_dl AS baseline_glucose,
    l.baseline_bicarbonate,
    l.baseline_ph,
    2.0 * b.sodium_mmol_l + b.glucose_mg_dl / 18.0
        AS baseline_effective_osmolality,
    (
        l.baseline_bicarbonate IS NOT NULL
        AND l.baseline_ph IS NOT NULL
    ) AS lab_dka_assessable,
    COALESCE((
        b.glucose_mg_dl >= 250
        AND l.baseline_bicarbonate < 18
        AND l.baseline_ph < 7.30
    ), FALSE) AS lab_dka,
    (
        b.glucose_mg_dl >= 600
        AND 2.0 * b.sodium_mmol_l + b.glucose_mg_dl / 18.0 >= 320
    ) AS lab_hhs,
    a.apache_score,
    d.dka_diagnosis,
    d.hhs_diagnosis,
    d.esrd_or_chronic_dialysis
FROM cs60_cohort AS c
JOIN cs60_baseline AS b USING (patientunitstayid)
JOIN cs60_dx_flags AS d USING (patientunitstayid)
LEFT JOIN cs60_crisis_labs AS l USING (patientunitstayid)
LEFT JOIN cs60_apache AS a USING (patientunitstayid)
WHERE b.glucose_mg_dl >= 180;

CREATE UNIQUE INDEX ON cs60_baseline_eligible (patientunitstayid);

CREATE TEMP TABLE cs60_pre_followup ON COMMIT DROP AS
SELECT *
FROM cs60_baseline_eligible
WHERE NOT dka_diagnosis
  AND NOT hhs_diagnosis
  AND NOT esrd_or_chronic_dialysis;

CREATE UNIQUE INDEX ON cs60_pre_followup (patientunitstayid);

-- 6. First eligible follow-up >2h and <=6h after baseline.
CREATE TEMP TABLE cs60_followup ON COMMIT DROP AS
SELECT DISTINCT ON (e.patientunitstayid)
    e.patientunitstayid,
    p.labresultoffset AS followup_offset,
    p.sodium_mmol_l AS followup_na,
    p.glucose_mg_dl AS followup_glucose,
    p.sodium_rows_at_offset AS followup_sodium_rows_at_offset,
    p.glucose_rows_at_offset AS followup_glucose_rows_at_offset,
    p.sodium_max_at_offset - p.sodium_min_at_offset
        AS followup_sodium_value_range,
    p.glucose_max_at_offset - p.glucose_min_at_offset
        AS followup_glucose_value_range,
    (p.labresultoffset - e.baseline_offset) / 60.0
        AS followup_hours
FROM cs60_pre_followup AS e
JOIN cs60_pair AS p
  ON p.patientunitstayid = e.patientunitstayid
 AND p.labresultoffset > e.baseline_offset + 120
 AND p.labresultoffset <= e.baseline_offset + 360
 AND p.labresultoffset <= e.unitdischargeoffset
ORDER BY
    e.patientunitstayid,
    p.labresultoffset;

CREATE UNIQUE INDEX ON cs60_followup (patientunitstayid);

-- 7. Any time-stamped RRT from 24h before baseline through follow-up.
CREATE TEMP TABLE cs60_rrt_flag ON COMMIT DROP AS
SELECT
    e.patientunitstayid,
    EXISTS (
        SELECT 1
        FROM eicu_crd.treatment AS t
        WHERE t.patientunitstayid = e.patientunitstayid
          AND t.treatmentoffset > e.baseline_offset - 1440
          AND t.treatmentoffset <= f.followup_offset
          AND lower(COALESCE(t.treatmentstring, ''))
              ~ '(dialysis|hemodialysis|haemodialysis|renal replacement|crrt|cvvh)'
    ) AS rrt_in_exclusion_window
FROM cs60_pre_followup AS e
JOIN cs60_followup AS f USING (patientunitstayid);

CREATE UNIQUE INDEX ON cs60_rrt_flag (patientunitstayid);

CREATE TEMP TABLE cs60_analysis_base ON COMMIT DROP AS
SELECT
    e.*,
    f.followup_offset,
    f.followup_na,
    f.followup_glucose,
    f.followup_sodium_rows_at_offset,
    f.followup_glucose_rows_at_offset,
    f.followup_sodium_value_range,
    f.followup_glucose_value_range,
    f.followup_hours,
    r.rrt_in_exclusion_window
FROM cs60_pre_followup AS e
JOIN cs60_followup AS f USING (patientunitstayid)
JOIN cs60_rrt_flag AS r USING (patientunitstayid)
WHERE NOT r.rrt_in_exclusion_window;

CREATE UNIQUE INDEX ON cs60_analysis_base (patientunitstayid);

-- 8. Final event-level dataset.
CREATE TEMP TABLE cs60_event ON COMMIT DROP AS
SELECT
    e.*,
    (e.followup_glucose - e.baseline_glucose)::numeric
        AS delta_glucose,
    (e.baseline_glucose - e.followup_glucose)::numeric
        AS glucose_drop,
    (e.followup_na - e.baseline_na)::numeric AS delta_na,
    (
        e.baseline_na
        + 1.6 * (e.baseline_glucose - e.followup_glucose) / 100.0
    )::numeric AS predicted_followup_na_katz,
    (
        e.baseline_na
        + 2.4 * (e.baseline_glucose - e.followup_glucose) / 100.0
    )::numeric AS predicted_followup_na_hillier,
    CASE
        WHEN e.baseline_glucose < 300 THEN '180-299'
        WHEN e.baseline_glucose < 400 THEN '300-399'
        ELSE '>=400'
    END AS baseline_glucose_stratum,
    CASE
        WHEN e.followup_hours <= 4 THEN '>2-4h'
        ELSE '>4-6h'
    END AS interval_stratum,
    CASE
        WHEN e.baseline_na < 135 THEN '<135'
        WHEN e.baseline_na <= 145 THEN '135-145'
        ELSE '>145'
    END AS baseline_na_stratum,
    CASE
        WHEN e.followup_glucose < e.baseline_glucose THEN 'decrease'
        WHEN e.followup_glucose > e.baseline_glucose THEN 'increase'
        ELSE 'unchanged'
    END AS glucose_direction,
    lower(COALESCE(e.hospitaldischargestatus, '')) = 'expired'
        AS hospital_death
FROM cs60_analysis_base AS e;

CREATE UNIQUE INDEX ON cs60_event (patientunitstayid);

CREATE TEMP TABLE cs60_screening ON COMMIT DROP AS
SELECT
    e.*,
    f.followup_offset,
    f.followup_na,
    f.followup_glucose,
    f.followup_sodium_rows_at_offset,
    f.followup_glucose_rows_at_offset,
    f.followup_sodium_value_range,
    f.followup_glucose_value_range,
    f.followup_hours,
    f.patientunitstayid IS NOT NULL AS has_eligible_followup,
    COALESCE(r.rrt_in_exclusion_window, FALSE)
        AS rrt_in_exclusion_window,
    (
        f.patientunitstayid IS NOT NULL
        AND NOT COALESCE(r.rrt_in_exclusion_window, FALSE)
    ) AS in_final_analysis,
    lower(COALESCE(e.hospitaldischargestatus, '')) = 'expired'
        AS hospital_death
FROM cs60_pre_followup AS e
LEFT JOIN cs60_followup AS f USING (patientunitstayid)
LEFT JOIN cs60_rrt_flag AS r USING (patientunitstayid);

CREATE UNIQUE INDEX ON cs60_screening (patientunitstayid);

-- 9. Audit outputs.
CREATE TEMP TABLE cs60_flow ON COMMIT DROP AS
SELECT 1 AS step,
       'first_qualifying_adult_icu_explicit_sepsis_at_admission'::text AS criterion,
       COUNT(*)::bigint AS n
FROM cs60_cohort
UNION ALL
SELECT 2, 'same_offset_central_lab_baseline_minus6_plus6h', COUNT(*)
FROM cs60_baseline
UNION ALL
SELECT 3, 'baseline_glucose_ge_180', COUNT(*)
FROM cs60_baseline_eligible
UNION ALL
SELECT 4, 'exclude_dka_hhs_diagnosis', COUNT(*)
FROM cs60_baseline_eligible
WHERE NOT dka_diagnosis AND NOT hhs_diagnosis
UNION ALL
SELECT 5, 'exclude_esrd_or_chronic_dialysis', COUNT(*)
FROM cs60_pre_followup
UNION ALL
SELECT 6, 'eligible_followup_gt2_to_le6h', COUNT(*)
FROM cs60_followup
UNION ALL
SELECT 7, 'exclude_rrt_baseline_minus24h_through_followup', COUNT(*)
FROM cs60_analysis_base
UNION ALL
SELECT 8, 'final_analysis_cohort', COUNT(*)
FROM cs60_event;

CREATE TEMP TABLE cs60_exclusion_summary ON COMMIT DROP AS
SELECT
    COUNT(*) FILTER (WHERE dka_diagnosis)::bigint AS dka_n,
    COUNT(*) FILTER (WHERE hhs_diagnosis)::bigint AS hhs_n,
    COUNT(*) FILTER (WHERE lab_dka_assessable)::bigint
        AS lab_dka_assessable_n,
    COUNT(*) FILTER (WHERE NOT lab_dka_assessable)::bigint
        AS lab_dka_indeterminate_n,
    COUNT(*) FILTER (WHERE lab_dka)::bigint AS lab_dka_n,
    COUNT(*) FILTER (WHERE lab_hhs)::bigint AS lab_hhs_n,
    COUNT(*) FILTER (
        WHERE (lab_dka OR lab_hhs)
          AND NOT (dka_diagnosis OR hhs_diagnosis)
    )::bigint AS lab_only_dka_hhs_n,
    COUNT(*) FILTER (
        WHERE esrd_or_chronic_dialysis
    )::bigint AS esrd_or_chronic_dialysis_n
FROM cs60_baseline_eligible;

CREATE TEMP TABLE cs60_crisis_lab_audit ON COMMIT DROP AS
SELECT
    COUNT(*)::bigint AS hyperglycemic_baseline_n,
    COUNT(baseline_bicarbonate)::bigint AS bicarbonate_available_n,
    COUNT(baseline_ph)::bigint AS ph_available_n,
    COUNT(*) FILTER (
        WHERE baseline_bicarbonate IS NOT NULL
          AND baseline_ph IS NOT NULL
    )::bigint AS both_available_n,
    MIN(baseline_bicarbonate) AS bicarbonate_min,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_bicarbonate
    ) AS bicarbonate_median,
    MAX(baseline_bicarbonate) AS bicarbonate_max,
    MIN(baseline_ph) AS ph_min,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_ph
    ) AS ph_median,
    MAX(baseline_ph) AS ph_max
FROM cs60_baseline_eligible;

CREATE TEMP TABLE cs60_source_audit ON COMMIT DROP AS
SELECT
    sepsis_source,
    COUNT(*)::bigint AS final_n,
    COUNT(*) FILTER (WHERE hospital_death)::bigint AS hospital_death_n
FROM cs60_event
GROUP BY sepsis_source;

CREATE TEMP TABLE cs60_hospital_audit ON COMMIT DROP AS
SELECT
    hospitalid,
    COUNT(*)::bigint AS final_n,
    COUNT(*) FILTER (WHERE hospital_death)::bigint AS hospital_death_n,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_glucose
    ) AS baseline_glucose_median,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_na
    ) AS baseline_na_median
FROM cs60_event
GROUP BY hospitalid;

CREATE TEMP TABLE cs60_offset_multiplicity_audit ON COMMIT DROP AS
WITH audit_rows AS (
    SELECT
        'all_valid_pair_offsets'::text AS scope,
        sodium_rows_at_offset > 1 AS sodium_multirow,
        glucose_rows_at_offset > 1 AS glucose_multirow,
        sodium_max_at_offset > sodium_min_at_offset AS sodium_discordant,
        glucose_max_at_offset > glucose_min_at_offset AS glucose_discordant
    FROM cs60_pair
    UNION ALL
    SELECT
        'selected_baseline_pairs',
        sodium_rows_at_offset > 1,
        glucose_rows_at_offset > 1,
        sodium_max_at_offset > sodium_min_at_offset,
        glucose_max_at_offset > glucose_min_at_offset
    FROM cs60_baseline
    UNION ALL
    SELECT
        'final_baseline_pairs',
        baseline_sodium_rows_at_offset > 1,
        baseline_glucose_rows_at_offset > 1,
        baseline_sodium_value_range > 0,
        baseline_glucose_value_range > 0
    FROM cs60_event
    UNION ALL
    SELECT
        'final_followup_pairs',
        followup_sodium_rows_at_offset > 1,
        followup_glucose_rows_at_offset > 1,
        followup_sodium_value_range > 0,
        followup_glucose_value_range > 0
    FROM cs60_event
    UNION ALL
    SELECT
        'final_events_either_pair',
        baseline_sodium_rows_at_offset > 1
            OR followup_sodium_rows_at_offset > 1,
        baseline_glucose_rows_at_offset > 1
            OR followup_glucose_rows_at_offset > 1,
        baseline_sodium_value_range > 0
            OR followup_sodium_value_range > 0,
        baseline_glucose_value_range > 0
            OR followup_glucose_value_range > 0
    FROM cs60_event
)
SELECT
    scope,
    COUNT(*)::bigint AS pair_or_event_n,
    COUNT(*) FILTER (WHERE sodium_multirow)::bigint AS sodium_multirow_n,
    COUNT(*) FILTER (WHERE glucose_multirow)::bigint AS glucose_multirow_n,
    COUNT(*) FILTER (
        WHERE sodium_multirow OR glucose_multirow
    )::bigint AS any_multirow_n,
    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE sodium_multirow OR glucose_multirow
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS any_multirow_pct,
    COUNT(*) FILTER (WHERE sodium_discordant)::bigint
        AS sodium_discordant_n,
    COUNT(*) FILTER (WHERE glucose_discordant)::bigint
        AS glucose_discordant_n,
    COUNT(*) FILTER (
        WHERE sodium_discordant OR glucose_discordant
    )::bigint AS any_discordant_n
FROM audit_rows
GROUP BY scope;

CREATE TEMP TABLE cs60_metadata ON COMMIT DROP AS
SELECT
    CURRENT_DATE::text AS run_date,
    current_database()::text AS database_name,
    current_setting('server_version')::text AS postgresql_version,
    'raw eicu_crd diagnosis/admissiondx/APACHE admission diagnosis'::text
        AS sepsis_source,
    'explicit sepsis documented within ICU +/-6h or APACHE admission diagnosis; not Sepsis-3'::text
        AS sepsis_definition,
    'first qualifying adult ICU stay with explicit admission-time sepsis per uniquepid'::text
        AS denominator,
    'closest central-lab sodium+glucose at equal labresultoffset in ICU [-6h,+6h]'::text
        AS baseline_definition,
    'first equal-offset pair >2h and <=6h after baseline'::text
        AS followup_definition,
    'equal offset is a proxy; eICU has no specimen_id; duplicate offsets audited with a single-row sensitivity analysis'::text
        AS pairing_caveat,
    'primary: diagnosis-based DKA/HHS; ESRD/chronic dialysis; time-stamped RRT baseline-24h through follow-up'::text
        AS main_exclusions,
    'multi-database replication; proportional-bias slope is diagnostic only; no fluid analysis'::text
        AS analysis_scope;

-- 10. Executable checks.
CREATE TEMP TABLE cs60_validation ON COMMIT DROP AS
SELECT 'duplicate_cohort_stay'::text AS check_name,
       COUNT(*) - COUNT(DISTINCT patientunitstayid) AS error_n
FROM cs60_cohort
UNION ALL
SELECT 'duplicate_cohort_patient',
       COUNT(*) - COUNT(DISTINCT uniquepid)
FROM cs60_cohort
UNION ALL
SELECT 'duplicate_baseline_stay',
       COUNT(*) - COUNT(DISTINCT patientunitstayid)
FROM cs60_baseline
UNION ALL
SELECT 'duplicate_final_stay',
       COUNT(*) - COUNT(DISTINCT patientunitstayid)
FROM cs60_event
UNION ALL
SELECT 'baseline_glucose_below_180', COUNT(*)
FROM cs60_event
WHERE baseline_glucose < 180
UNION ALL
SELECT 'followup_outside_gt2_to_le6h', COUNT(*)
FROM cs60_event
WHERE followup_hours <= 2 OR followup_hours > 6
UNION ALL
SELECT 'followup_after_icu_discharge', COUNT(*)
FROM cs60_event
WHERE followup_offset > unitdischargeoffset
UNION ALL
SELECT 'excluded_diagnosis_in_final', COUNT(*)
FROM cs60_event
WHERE dka_diagnosis OR hhs_diagnosis OR esrd_or_chronic_dialysis
UNION ALL
SELECT 'rrt_in_final', COUNT(*)
FROM cs60_event
WHERE rrt_in_exclusion_window
UNION ALL
SELECT 'final_missing_core_measurement', COUNT(*)
FROM cs60_event
WHERE baseline_na IS NULL
   OR baseline_glucose IS NULL
   OR followup_na IS NULL
   OR followup_glucose IS NULL
UNION ALL
SELECT 'invalid_lab_crisis_flag', COUNT(*)
FROM cs60_event
WHERE lab_dka_assessable IS NULL
   OR lab_dka IS NULL
   OR lab_hhs IS NULL
UNION ALL
SELECT 'lab_dka_assessability_mismatch', COUNT(*)
FROM cs60_event
WHERE lab_dka_assessable IS DISTINCT FROM (
    baseline_bicarbonate IS NOT NULL AND baseline_ph IS NOT NULL
)
UNION ALL
SELECT 'invalid_pair_multiplicity', COUNT(*)
FROM cs60_event
WHERE baseline_sodium_rows_at_offset < 1
   OR baseline_glucose_rows_at_offset < 1
   OR followup_sodium_rows_at_offset < 1
   OR followup_glucose_rows_at_offset < 1
UNION ALL
SELECT 'no_single_row_offset_sensitivity_records',
       CASE WHEN COUNT(*) = 0 THEN 1 ELSE 0 END
FROM cs60_event
WHERE baseline_sodium_rows_at_offset = 1
  AND baseline_glucose_rows_at_offset = 1
  AND followup_sodium_rows_at_offset = 1
  AND followup_glucose_rows_at_offset = 1;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cs60_validation
        WHERE error_n <> 0
    ) THEN
        RAISE EXCEPTION
            'eICU calibration extraction self-check failed; inspect cs60_validation';
    END IF;
END
$$;

SELECT * FROM cs60_flow ORDER BY step;
SELECT * FROM cs60_exclusion_summary;
SELECT * FROM cs60_offset_multiplicity_audit ORDER BY scope;
SELECT * FROM cs60_validation ORDER BY check_name;

\copy (SELECT * FROM cs60_metadata) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_metadata.csv' CSV HEADER
\copy (SELECT * FROM cs60_unit_audit ORDER BY analyte,system_unit,interface_unit) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_unit_audit.csv' CSV HEADER
\copy (SELECT * FROM cs60_flow ORDER BY step) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_flow.csv' CSV HEADER
\copy (SELECT * FROM cs60_exclusion_summary) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_exclusion_summary.csv' CSV HEADER
\copy (SELECT * FROM cs60_crisis_lab_audit) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_crisis_lab_audit.csv' CSV HEADER
\copy (SELECT * FROM cs60_source_audit ORDER BY final_n DESC,sepsis_source) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_sepsis_source_audit.csv' CSV HEADER
\copy (SELECT * FROM cs60_hospital_audit ORDER BY final_n DESC,hospitalid) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_hospital_audit.csv' CSV HEADER
\copy (SELECT * FROM cs60_offset_multiplicity_audit ORDER BY scope) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_offset_multiplicity_audit.csv' CSV HEADER
\copy (SELECT * FROM cs60_screening ORDER BY uniquepid,patientunitstayid) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_screening_level.csv' CSV HEADER
\copy (SELECT * FROM cs60_event ORDER BY hospitalid,uniquepid,patientunitstayid) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_event_level.csv' CSV HEADER
\copy (SELECT * FROM cs60_validation ORDER BY check_name) TO 'outputs/eicu_corrected_sodium_calibration_20260730/eicu_validation.csv' CSV HEADER

ROLLBACK;
