-- 原型固定市级字典对应的模拟事实数据，仅用于联调。
BEGIN;
SET search_path TO power_analysis, public;
WITH batch AS (SELECT batch_id FROM import_batch WHERE file_sha256=repeat('d',64)), cities AS (SELECT region_code, sort_order FROM dim_region WHERE hierarchy_level=2 AND active), industries AS (SELECT * FROM (VALUES
        ('IND_003', 0.70::numeric),
        ('IND_004', 5.10::numeric),
        ('IND_005', 2.20::numeric),
        ('IND_006', 2.00::numeric),
        ('IND_014', 0.70::numeric),
        ('IND_021', 4.20::numeric),
        ('IND_098', 0.90::numeric),
        ('IND_103', 0.75::numeric),
        ('IND_115', 1.00::numeric),
        ('IND_121', 0.65::numeric),
        ('IND_123', 0.35::numeric),
        ('IND_124', 0.45::numeric),
        ('IND_125', 0.35::numeric),
        ('IND_126', 0.55::numeric),
        ('IND_128', 0.80::numeric)
) AS t(industry_code,factor)), dates AS (
 SELECT d::date AS stat_date FROM generate_series('2025-10-01'::date,'2025-10-31'::date,interval '1 day') d UNION ALL
 SELECT d::date FROM generate_series('2026-10-01'::date,'2026-10-31'::date,interval '1 day') d UNION ALL
 SELECT d::date FROM generate_series('2025-12-01'::date,'2025-12-16'::date,interval '1 day') d UNION ALL
 SELECT d::date FROM generate_series('2026-12-01'::date,'2026-12-16'::date,interval '1 day') d
)
INSERT INTO fact_daily_energy(stat_date,region_code,industry_code,value,unit,batch_id)
SELECT d.stat_date,c.region_code,i.industry_code,round((100000*(1+(c.sort_order%100)/1000.0)*i.factor*CASE WHEN extract(year FROM d.stat_date)=2026 THEN 1.06 ELSE 1 END)::numeric,6),'kWh',b.batch_id
FROM dates d CROSS JOIN cities c CROSS JOIN industries i CROSS JOIN batch b
ON CONFLICT(stat_date,region_code,industry_code,unit) DO UPDATE SET value=EXCLUDED.value,batch_id=EXCLUDED.batch_id,imported_at=now();
WITH batch AS (SELECT batch_id FROM import_batch WHERE file_sha256=repeat('d',64)), cities AS (SELECT region_code,sort_order FROM dim_region WHERE hierarchy_level=2 AND active), industries AS (SELECT * FROM (VALUES
        ('IND_003',0.70::numeric),('IND_004',5.10::numeric),('IND_005',2.20::numeric),('IND_006',2.00::numeric)
) AS t(industry_code,factor)), dates AS (
 SELECT d::date AS stat_date FROM generate_series('2025-12-01'::date,'2025-12-16'::date,interval '1 day') d UNION ALL
 SELECT d::date FROM generate_series('2026-12-01'::date,'2026-12-16'::date,interval '1 day') d
), points AS (SELECT generate_series(0,95) AS point_index)
INSERT INTO fact_load_15m(stat_date,time_point,region_code,industry_code,value,unit,batch_id)
SELECT d.stat_date,(p.point_index*interval '15 minutes')::time,c.region_code,i.industry_code,round((1000*(1+(c.sort_order%100)/1000.0)*i.factor*CASE WHEN extract(year FROM d.stat_date)=2026 THEN 1.05 ELSE 1 END+sin(p.point_index*6.283185307179586/96.0)*80)::numeric,6),'MW',b.batch_id
FROM dates d CROSS JOIN points p CROSS JOIN cities c CROSS JOIN industries i CROSS JOIN batch b
ON CONFLICT(stat_date,time_point,region_code,industry_code,unit) DO UPDATE SET value=EXCLUDED.value,batch_id=EXCLUDED.batch_id,imported_at=now();
UPDATE import_batch b SET total_rows=(SELECT count(*) FROM fact_daily_energy WHERE batch_id=b.batch_id)+(SELECT count(*) FROM fact_load_15m WHERE batch_id=b.batch_id),inserted_rows=(SELECT count(*) FROM fact_daily_energy WHERE batch_id=b.batch_id)+(SELECT count(*) FROM fact_load_15m WHERE batch_id=b.batch_id),finished_at=now() WHERE b.file_sha256=repeat('d',64);
COMMIT;
