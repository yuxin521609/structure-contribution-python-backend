-- 为差异模块补齐上期数据：9 月用于 10 月的上期比较，11 月用于 12 月的上期比较。
-- 仅为本地/验收模拟数据，不代表正式统计数据。
BEGIN;

WITH batch AS (
    INSERT INTO power_analysis.import_batch (file_name, file_sha256, status, dictionary_version)
    VALUES ('seed-diff-periods-20261218.sql', repeat('e', 64), 'SUCCEEDED', '139行业产业表.xlsx')
    ON CONFLICT (file_sha256) DO UPDATE SET status='SUCCEEDED', finished_at=now()
    RETURNING batch_id
), b AS (
    SELECT batch_id FROM batch
    UNION ALL
    SELECT batch_id FROM power_analysis.import_batch WHERE file_sha256=repeat('e', 64)
    LIMIT 1
), regions AS (
    SELECT region_code, sort_order FROM power_analysis.dim_region WHERE hierarchy_level=1 AND active
), industries AS (
    SELECT * FROM (VALUES
        ('IND_003', 0.70::numeric, 1.02::numeric), ('IND_004', 5.10::numeric, 1.075::numeric),
        ('IND_005', 2.20::numeric, 1.055::numeric), ('IND_006', 2.00::numeric, 1.045::numeric),
        ('IND_014', 0.70::numeric, 1.02::numeric), ('IND_021', 4.20::numeric, 1.08::numeric),
        ('IND_098', 0.90::numeric, 1.01::numeric), ('IND_103', 0.75::numeric, 1.065::numeric),
        ('IND_115', 1.00::numeric, 1.09::numeric), ('IND_121', 0.65::numeric, 1.055::numeric),
        ('IND_123', 0.35::numeric, 1.045::numeric), ('IND_124', 0.45::numeric, 1.035::numeric),
        ('IND_125', 0.35::numeric, 0.98::numeric), ('IND_126', 0.55::numeric, 1.06::numeric),
        ('IND_128', 0.80::numeric, 1.05::numeric)
    ) AS t(industry_code, factor, growth)
), dates AS (
    SELECT d::date AS stat_date, 0 AS month_offset FROM generate_series('2025-09-01'::date, '2025-09-30'::date, interval '1 day') d
    UNION ALL
    SELECT d::date, 1 FROM generate_series('2026-09-01'::date, '2026-09-30'::date, interval '1 day') d
    UNION ALL
    SELECT d::date, 0 FROM generate_series('2025-11-01'::date, '2025-11-30'::date, interval '1 day') d
    UNION ALL
    SELECT d::date, 1 FROM generate_series('2026-11-01'::date, '2026-11-30'::date, interval '1 day') d
)
INSERT INTO power_analysis.fact_daily_energy(stat_date, region_code, industry_code, value, unit, batch_id)
SELECT d.stat_date, r.region_code, i.industry_code,
       round((100000 * (1 + r.sort_order / 100.0) * i.factor * CASE WHEN d.month_offset=1 THEN i.growth ELSE 1 END)::numeric, 6),
       'kWh', b.batch_id
FROM dates d CROSS JOIN regions r CROSS JOIN industries i CROSS JOIN b
ON CONFLICT (stat_date, region_code, industry_code, unit) DO UPDATE SET value=EXCLUDED.value, batch_id=EXCLUDED.batch_id, imported_at=now();

WITH batch AS (
    SELECT batch_id FROM power_analysis.import_batch WHERE file_sha256=repeat('e', 64)
), regions AS (
    SELECT region_code, sort_order FROM power_analysis.dim_region WHERE hierarchy_level=1 AND active
), industries AS (
    SELECT * FROM (VALUES
        ('IND_003', 0.70::numeric, 1.02::numeric), ('IND_004', 5.10::numeric, 1.075::numeric),
        ('IND_005', 2.20::numeric, 1.055::numeric), ('IND_006', 2.00::numeric, 1.045::numeric),
        ('IND_014', 0.70::numeric, 1.02::numeric), ('IND_021', 4.20::numeric, 1.08::numeric),
        ('IND_098', 0.90::numeric, 1.01::numeric), ('IND_103', 0.75::numeric, 1.065::numeric),
        ('IND_115', 1.00::numeric, 1.09::numeric), ('IND_121', 0.65::numeric, 1.055::numeric),
        ('IND_123', 0.35::numeric, 1.045::numeric), ('IND_124', 0.45::numeric, 1.035::numeric),
        ('IND_125', 0.35::numeric, 0.98::numeric), ('IND_126', 0.55::numeric, 1.06::numeric),
        ('IND_128', 0.80::numeric, 1.05::numeric)
    ) AS t(industry_code, factor, growth)
), dates AS (
    SELECT d::date AS stat_date, 0 AS month_offset FROM generate_series('2025-09-01'::date, '2025-09-30'::date, interval '1 day') d
    UNION ALL SELECT d::date, 1 FROM generate_series('2026-09-01'::date, '2026-09-30'::date, interval '1 day') d
    UNION ALL SELECT d::date, 0 FROM generate_series('2025-11-01'::date, '2025-11-30'::date, interval '1 day') d
    UNION ALL SELECT d::date, 1 FROM generate_series('2026-11-01'::date, '2026-11-30'::date, interval '1 day') d
), points AS (SELECT generate_series(0, 95) AS point_index)
INSERT INTO power_analysis.fact_load_15m(stat_date, time_point, region_code, industry_code, value, unit, batch_id)
SELECT d.stat_date, (p.point_index * interval '15 minutes')::time, r.region_code, i.industry_code,
       round((1000 * (1 + r.sort_order / 100.0) * i.factor * CASE WHEN d.month_offset=1 THEN i.growth ELSE 1 END + sin(p.point_index * 6.283185307179586 / 96.0) * 80)::numeric, 6),
       'MW', b.batch_id
FROM dates d CROSS JOIN points p CROSS JOIN regions r CROSS JOIN industries i CROSS JOIN batch b
ON CONFLICT (stat_date, time_point, region_code, industry_code, unit) DO UPDATE SET value=EXCLUDED.value, batch_id=EXCLUDED.batch_id, imported_at=now();

UPDATE power_analysis.import_batch b SET total_rows=(SELECT count(*) FROM power_analysis.fact_daily_energy WHERE batch_id=b.batch_id)+(SELECT count(*) FROM power_analysis.fact_load_15m WHERE batch_id=b.batch_id), inserted_rows=(SELECT count(*) FROM power_analysis.fact_daily_energy WHERE batch_id=b.batch_id)+(SELECT count(*) FROM power_analysis.fact_load_15m WHERE batch_id=b.batch_id), finished_at=now() WHERE file_sha256=repeat('e', 64);
COMMIT;
