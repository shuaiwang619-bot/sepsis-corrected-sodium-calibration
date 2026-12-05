-- Read-only revision of SQL 59. One frozen cohort as a bound JSON array.
-- Executed locally using psycopg, with default_transaction_read_only=on.
with c as materialized (
 select * from jsonb_to_recordset(%s::jsonb) as x(
  subject_id int,
  hadm_id int,
  stay_id int,
  baseline_specimen_id int,
  baseline_time timestamp,
  followup_time timestamp,
  baseline_glucose numeric,
  baseline_na numeric,
  baseline_ph numeric,
  baseline_bicarbonate numeric,
  lab_dka boolean,
  lab_hhs boolean,
  isotonic_ml numeric,
  any_mapped_fluid_record boolean,
  strong_sodium_or_osmotic_therapy boolean))

, labs as materialized (
 select c.stay_id,l.itemid,l.charttime,l.labevent_id,l.specimen_id,c.baseline_specimen_id,
 abs(extract(epoch from l.charttime-c.baseline_time)) dist,(l.charttime>c.baseline_time)::int afterbase,
 lower(btrim(coalesce(l.valueuom,''))) unit,l.valuenum as v, lower(btrim(regexp_replace(coalesce(nullif(btrim(l.value),''),l.comments,''),'[.]$','','g'))) as token
 from c join mimiciv_hosp.labevents l on l.subject_id=c.subject_id and l.hadm_id=c.hadm_id
 where l.itemid in (50857,51567,51484,51984,50964,52031,51006,52647) and
 l.charttime between c.baseline_time-interval '6 hours' and c.baseline_time+interval '6 hours'
), u0 as (
 select *, case when token ~ '^(neg(ative)?|none|not detected|trace|tr)([[:space:].]|$)' or token ~ '^(1[+]|[+]1|[+])([[:space:]]|$)' or token~'^0([.]0+)?$' then false
    when token ~ '^([234][+]|[+][234]|[+]{2,4})([[:space:]]|$)' then true
    else null end as utest from labs where itemid in (51484,51984)
 and token<>'' and token!~'^(cancel|unable|insufficien|not performed|not done|specimen|test not|error|qns|void)'
), u as (
 select distinct on(stay_id) stay_id,utest from u0 where utest is not null order by stay_id,dist,afterbase,labevent_id
), candidates as (
 select stay_id,
 bool_or(itemid in (50857,51567) and (v is not null or (token<>'' and token!~'^(cancel|unable|insufficien|not performed|not done|specimen|test not|error|qns|void|pending)'))) blood_result,
 (array_agg(v order by dist,afterbase,labevent_id) filter(where itemid=51567 and unit='mmol/l' and v>=0))[1] bhb,
 bool_or(itemid in (50964,52031) and unit in ('mosm/kg','mosmol/kg','mosm/kg h2o') and v>0) lab_osm,
 (array_agg(v order by labevent_id) filter(where itemid in(51006,52647) and specimen_id=baseline_specimen_id and unit='mg/dl' and v>=0))[1] bun
 from labs group by stay_id
), chart_osm as (
 select distinct c.stay_id from c join mimiciv_icu.chartevents t on t.stay_id=c.stay_id
 where t.itemid=225684 and t.charttime between c.baseline_time-interval '6 hours' and c.baseline_time+interval '6 hours'
 and lower(btrim(t.valueuom)) in ('mosm/kg','mosmol/kg','mosm/kg h2o') and t.valuenum>0 and coalesce(t.warning,0)=0
), dmcode as materialized (
 select distinct a.subject_id,a.hadm_id,a.dischtime from mimiciv_hosp.admissions a join mimiciv_hosp.diagnoses_icd d using(subject_id,hadm_id)
 where a.subject_id in(select subject_id from c) and
 ((d.icd_version=9 and replace(upper(trim(d.icd_code)),'.','')~'^(249|250)') or
 (d.icd_version=10 and replace(upper(trim(d.icd_code)),'.','')~'^E(08|09|10|11|13)'))
), base as (
 select c.*, map.bhb,u.utest,exists(select from u0 x where x.stay_id=c.stay_id) urine_rec,
 coalesce(map.lab_osm,false) or chart_osm.stay_id is not null measured,map.bun,
 case when exists(select from dmcode h where h.subject_id=c.subject_id and h.hadm_id<>c.hadm_id and h.dischtime<=c.baseline_time) then true end dm,
 exists(select from dmcode h where h.subject_id=c.subject_id and h.hadm_id=c.hadm_id) dm_index,
 coalesce(map.blood_result,false) blood_result
 from c left join candidates map using(stay_id) left join u using(stay_id) left join chart_osm using(stay_id)
)
, v as (
 select *, (baseline_glucose>=200 or dm) diabetic,
 CASE when bhb is not null and utest is not null and (bhb>=3)<>utest then null
 else coalesce(bhb>=3,utest) end ket,
 (baseline_ph<7.30 or baseline_bicarbonate<18) acid,
 (baseline_ph>=7.30 and baseline_bicarbonate>=15) noacid,
 (2*baseline_na+baseline_glucose/18.0>300 or 2*baseline_na+baseline_glucose/18.0+bun/2.8>320) hyperosm,
 ((bhb>=3)<>utest) conflict
 from base
), diagnosed as (
 select *, (diabetic and ket and acid) dka_v3,
 (baseline_glucose>=600 and hyperosm and not ket and noacid) hhs_v3,
 (blood_result or urine_rec or bhb is not null or utest is not null) ketone_result
 from v
), flags as (
 select *, (dka_v3 is true or hhs_v3 is true) strict_exclude,
 (baseline_glucose>=200 and acid is true and not ketone_result) possible_dka
 from diagnosed
)
, iv as (
 select c.stay_id,
 bool_or(lower(coalesce(i.ordercategorydescription,'')||' '||coalesce(i.ordercategoryname,''))~'continuous|drip' and i.rate>0) drip,
 bool_or(lower(coalesce(i.ordercategorydescription,'')||' '||coalesce(i.ordercategoryname,''))~'bolus|drug push|iv push') push,
 bool_or(lower(coalesce(i.ordercategorydescription,'')||' '||coalesce(i.ordercategoryname,''))~'non iv|subcutaneous') intermittent
 from c join mimiciv_icu.inputevents i using(stay_id,hadm_id,subject_id)
 where i.itemid in (223257,223258,223259,223260,223261,223262,229299,229619)
 and coalesce(i.statusdescription,'')!~*'rewritten|cancel'
 and i.amount>0 and lower(trim(i.amountuom)) in ('unit','units')
 and ((i.starttime between c.baseline_time and c.followup_time) or
 (i.starttime<c.baseline_time and i.endtime>c.baseline_time and i.rate>0 and lower(coalesce(i.ordercategorydescription,'')||' '||coalesce(i.ordercategoryname,''))~'continuous|drip'))
 group by c.stay_id
), er as materialized (
 select c.stay_id,e.subject_id,e.emar_id,e.emar_seq,lower(trim(e.event_txt)) ev
 from c join mimiciv_hosp.emar e using(subject_id,hadm_id) where e.charttime between c.baseline_time and c.followup_time
 and e.medication~*'(^|[^a-z])(insulin|humulin|novolin|humalog|novolog|lantus|levemir|apidra|glargine|lispro|aspart|detemir|glulisine|degludec|tresiba|toujeo|basaglar|admelog|fiasp|afrezza)([^a-z]|$)' and e.medication!~*'pen needle|syringe only|insulin syringe|pump supply|order set|insulin protocol only|placebo|insulin.like growth|insulin antibody|insulin level|insulin assay'
 and lower(trim(e.event_txt)) in ('administered','given','started','restarted','bolus','infusion started','new bag','confirmed','rate change','delayed administered','infusion rate adjustment','delayed started')
), detail as (
 select er.stay_id,er.ev,er.emar_id,
 bool_or(((case when (ed.dose_given)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (ed.dose_given)::numeric>0 else false end) or (case when (ed.infusion_rate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (ed.infusion_rate)::numeric>0 else false end) or (case when (ed.prior_infusion_rate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (ed.prior_infusion_rate)::numeric>0 else false end) and er.ev='confirmed') and coalesce(ed.complete_dose_not_given,'') !~* '^(yes|y|true)$') pos,
 bool_or(((case when (ed.infusion_rate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (ed.infusion_rate)::numeric>0 else false end) or (case when (ed.prior_infusion_rate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (ed.prior_infusion_rate)::numeric>0 else false end) and er.ev='confirmed') and coalesce(ed.complete_dose_not_given,'') !~* '^(yes|y|true)$') rate,
 bool_or(lower(concat_ws(' ',ed.administration_type,ed.route))~'bolus|iv push|intravenous push') push,
 bool_or(lower(coalesce(ed.route,''))~'subcut|sub-cut|^sc$|^sc[^a-z]|^sq$|^sq[^a-z]') sc
 from er left join mimiciv_hosp.emar_detail ed using(subject_id,emar_id,emar_seq) group by er.stay_id,er.ev,er.emar_id
), ee as (
 select stay_id,bool_or(true) given,
 bool_or(rate or ev in ('started','restarted','infusion started','new bag','delayed started')) drip,
 bool_or(push or ev='bolus') push,bool_or(sc) intermittent
 from detail where pos or ev in('administered','given','started','restarted','bolus','infusion started','new bag','delayed administered','delayed started')
 group by stay_id
)
select f.stay_id, f.bhb,f.utest,f.dm,f.bun,f.ketone_result,f.ket,f.acid,f.hyperosm,
 f.dka_v3,f.hhs_v3,f.strict_exclude,f.possible_dka,
 (f.strict_exclude or f.possible_dka) broad_exclude,
 (iv.stay_id is not null or coalesce(ee.given,false)) as given
 from flags f left join iv using(stay_id) left join ee using(stay_id)
