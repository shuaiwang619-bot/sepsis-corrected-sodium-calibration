-- For machine-recorded vitals and bedside infusions eICU supplies an observation offset, without a separate posting offset.
with c as materialized (select * from jsonb_to_recordset(%s::jsonb) as z(k int,anchor int)),
v as (
 select c.k,p.observationoffset tm,p.vitalperiodicid id,a.kind,a.val,0 priority
 from c join eicu_crd.vitalperiodic p on p.patientunitstayid=c.k and p.observationoffset between c.anchor-360 and c.anchor
 cross join lateral (values ('hr',p.heartrate),('map',p.systemicmean),('rr',p.respiration)) a(kind,val)
 where a.val>0 and a.val<case when a.kind='rr' then 70 else 300 end
 union all
 select c.k,p.observationoffset,p.vitalaperiodicid,'map',p.noninvasivemean,1
 from c join eicu_crd.vitalaperiodic p on p.patientunitstayid=c.k and p.observationoffset between c.anchor-360 and c.anchor
 where p.noninvasivemean>0 and p.noninvasivemean<300
), pick as (
 select distinct on(k,kind) k,kind,val from v order by k,kind,tm desc,priority,id
), drug as (
 select distinct c.k from c join eicu_crd.infusiondrug x on x.patientunitstayid=c.k
 where x.infusionoffset between c.anchor-360 and c.anchor
 and x.drugname ~* '(^|[^a-z])(norepinephrine|noradrenaline|levophed|epinephrine|adrenaline|adrenalin|dopamine|intropin|phenylephrine|neo[- ]?synephrine|vasopressin|pitressin|dobutamine|dobutrex|milrinone|primacor)([^a-z]|$)'
 and x.drugname !~* 'volume|carrier|flush|diluent|placebo'
 and case when trim(x.drugrate)~'^[0-9]+([.][0-9]+)?$' then trim(x.drugrate)::numeric>0
 when nullif(trim(x.drugrate),'') is null and trim(x.infusionrate)~'^[0-9]+([.][0-9]+)?$' then trim(x.infusionrate)::numeric>0 else false end
)
select c.k, max(val) filter(where kind='hr') hr, max(val) filter(where kind='map') map,
 max(val) filter(where kind='rr') rr, (drug.k is not null)::int vaso
from c left join pick using(k) left join drug using(k) group by c.k,drug.k
