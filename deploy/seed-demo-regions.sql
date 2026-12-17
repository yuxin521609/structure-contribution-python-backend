-- 27 个国网经营区域和一版可联调的模拟事实数据。
-- 仅用于开发/验收联调，不代表真实业务数据。
-- 目标库：structure_contribution

BEGIN;
SET search_path TO power_analysis, public;

INSERT INTO dim_region
    (region_code, region_name, short_name, region_type, parent_region_code, admin_code, is_custom, hierarchy_level, sort_order, active, metadata)
VALUES
    ('NATIONAL', '国网经营区', '国网', 'nation', NULL, NULL, FALSE, 0, 0, TRUE, '{"source":"demo"}'),
    ('110000', '北京', '北京', 'province', 'NATIONAL', '110000', FALSE, 1, 1, TRUE, '{"source":"国家行政区划"}'),
    ('120000', '天津', '天津', 'province', 'NATIONAL', '120000', FALSE, 1, 2, TRUE, '{"source":"国家行政区划"}'),
    ('130000', '河北', '河北', 'province', 'NATIONAL', '130000', FALSE, 1, 3, TRUE, '{"source":"国家行政区划"}'),
    ('BIZ-REG-000001', '冀北', '冀北', 'operating_area', 'NATIONAL', NULL, TRUE, 1, 4, TRUE, '{"source":"demo","note":"经营区域自定义编码"}'),
    ('140000', '山西', '山西', 'province', 'NATIONAL', '140000', FALSE, 1, 5, TRUE, '{"source":"国家行政区划"}'),
    ('370000', '山东', '山东', 'province', 'NATIONAL', '370000', FALSE, 1, 6, TRUE, '{"source":"国家行政区划"}'),
    ('310000', '上海', '上海', 'province', 'NATIONAL', '310000', FALSE, 1, 7, TRUE, '{"source":"国家行政区划"}'),
    ('320000', '江苏', '江苏', 'province', 'NATIONAL', '320000', FALSE, 1, 8, TRUE, '{"source":"国家行政区划"}'),
    ('330000', '浙江', '浙江', 'province', 'NATIONAL', '330000', FALSE, 1, 9, TRUE, '{"source":"国家行政区划"}'),
    ('340000', '安徽', '安徽', 'province', 'NATIONAL', '340000', FALSE, 1, 10, TRUE, '{"source":"国家行政区划"}'),
    ('350000', '福建', '福建', 'province', 'NATIONAL', '350000', FALSE, 1, 11, TRUE, '{"source":"国家行政区划"}'),
    ('420000', '湖北', '湖北', 'province', 'NATIONAL', '420000', FALSE, 1, 12, TRUE, '{"source":"国家行政区划"}'),
    ('430000', '湖南', '湖南', 'province', 'NATIONAL', '430000', FALSE, 1, 13, TRUE, '{"source":"国家行政区划"}'),
    ('410000', '河南', '河南', 'province', 'NATIONAL', '410000', FALSE, 1, 14, TRUE, '{"source":"国家行政区划"}'),
    ('360000', '江西', '江西', 'province', 'NATIONAL', '360000', FALSE, 1, 15, TRUE, '{"source":"国家行政区划"}'),
    ('510000', '四川', '四川', 'province', 'NATIONAL', '510000', FALSE, 1, 16, TRUE, '{"source":"国家行政区划"}'),
    ('500000', '重庆', '重庆', 'province', 'NATIONAL', '500000', FALSE, 1, 17, TRUE, '{"source":"国家行政区划"}'),
    ('210000', '辽宁', '辽宁', 'province', 'NATIONAL', '210000', FALSE, 1, 18, TRUE, '{"source":"国家行政区划"}'),
    ('220000', '吉林', '吉林', 'province', 'NATIONAL', '220000', FALSE, 1, 19, TRUE, '{"source":"国家行政区划"}'),
    ('230000', '黑龙江', '黑龙江', 'province', 'NATIONAL', '230000', FALSE, 1, 20, TRUE, '{"source":"国家行政区划"}'),
    ('BIZ-REG-000002', '蒙东', '蒙东', 'operating_area', 'NATIONAL', NULL, TRUE, 1, 21, TRUE, '{"source":"demo","note":"经营区域自定义编码"}'),
    ('610000', '陕西', '陕西', 'province', 'NATIONAL', '610000', FALSE, 1, 22, TRUE, '{"source":"国家行政区划"}'),
    ('620000', '甘肃', '甘肃', 'province', 'NATIONAL', '620000', FALSE, 1, 23, TRUE, '{"source":"国家行政区划"}'),
    ('630000', '青海', '青海', 'province', 'NATIONAL', '630000', FALSE, 1, 24, TRUE, '{"source":"国家行政区划"}'),
    ('640000', '宁夏', '宁夏', 'province', 'NATIONAL', '640000', FALSE, 1, 25, TRUE, '{"source":"国家行政区划"}'),
    ('650000', '新疆', '新疆', 'province', 'NATIONAL', '650000', FALSE, 1, 26, TRUE, '{"source":"国家行政区划"}'),
    ('540000', '西藏', '西藏', 'province', 'NATIONAL', '540000', FALSE, 1, 27, TRUE, '{"source":"国家行政区划"}'),
    ('BIZ-CITY-000001', '唐山', '唐山', 'city', 'BIZ-REG-000001', '130200', TRUE, 2, 101, TRUE, '{"source":"demo","note":"冀北经营区域示例城市"}'),
    ('BIZ-CITY-000002', '秦皇岛', '秦皇岛', 'city', 'BIZ-REG-000001', '130300', TRUE, 2, 102, TRUE, '{"source":"demo","note":"冀北经营区域示例城市"}'),
    ('BIZ-CITY-000003', '张家口', '张家口', 'city', 'BIZ-REG-000001', '130700', TRUE, 2, 103, TRUE, '{"source":"demo","note":"冀北经营区域示例城市"}'),
    ('BIZ-CITY-000004', '承德', '承德', 'city', 'BIZ-REG-000001', '130800', TRUE, 2, 104, TRUE, '{"source":"demo","note":"冀北经营区域示例城市"}'),
    ('BIZ-CITY-000005', '廊坊', '廊坊', 'city', 'BIZ-REG-000001', '131000', TRUE, 2, 105, TRUE, '{"source":"demo","note":"冀北经营区域示例城市"}'),
    ('BIZ-CITY-000006', '赤峰', '赤峰', 'city', 'BIZ-REG-000002', '150400', TRUE, 2, 106, TRUE, '{"source":"demo","note":"蒙东经营区域示例城市"}'),
    ('BIZ-CITY-000007', '通辽', '通辽', 'city', 'BIZ-REG-000002', '150500', TRUE, 2, 107, TRUE, '{"source":"demo","note":"蒙东经营区域示例城市"}'),
    ('BIZ-CITY-000008', '呼伦贝尔', '呼伦贝尔', 'city', 'BIZ-REG-000002', '150700', TRUE, 2, 108, TRUE, '{"source":"demo","note":"蒙东经营区域示例城市"}'),
    ('BIZ-CITY-000009', '兴安盟', '兴安盟', 'city', 'BIZ-REG-000002', '152200', TRUE, 2, 109, TRUE, '{"source":"demo","note":"蒙东经营区域示例城市"}'),
    ('BIZ-CITY-000010', '锡林郭勒盟', '锡林郭勒盟', 'city', 'BIZ-REG-000002', '152500', TRUE, 2, 110, TRUE, '{"source":"demo","note":"蒙东经营区域示例城市"}')
ON CONFLICT (region_code) DO UPDATE SET
    region_name=EXCLUDED.region_name, short_name=EXCLUDED.short_name,
    region_type=EXCLUDED.region_type, parent_region_code=EXCLUDED.parent_region_code,
    admin_code=EXCLUDED.admin_code, is_custom=EXCLUDED.is_custom,
    hierarchy_level=EXCLUDED.hierarchy_level, sort_order=EXCLUDED.sort_order,
    active=TRUE, metadata=EXCLUDED.metadata, updated_at=now();

INSERT INTO import_batch (file_name, file_sha256, status, dictionary_version)
VALUES ('seed-demo-regions-energy-load-20261217.sql', repeat('d', 64), 'SUCCEEDED', '139行业产业表.xlsx')
ON CONFLICT (file_sha256) DO UPDATE SET status='SUCCEEDED', finished_at=now()
RETURNING batch_id;

WITH batch AS (
    SELECT batch_id FROM import_batch WHERE file_sha256=repeat('d', 64)
), regions AS (
    SELECT region_code, sort_order FROM dim_region WHERE hierarchy_level=1 AND active
), industries AS (
    SELECT * FROM (VALUES
        ('IND_003', 0.70::numeric), ('IND_004', 5.10::numeric),
        ('IND_005', 2.20::numeric), ('IND_006', 2.00::numeric),
        ('IND_014', 0.70::numeric), ('IND_021', 4.20::numeric),
        ('IND_098', 0.90::numeric), ('IND_103', 0.75::numeric),
        ('IND_115', 1.00::numeric), ('IND_121', 0.65::numeric),
        ('IND_123', 0.35::numeric), ('IND_124', 0.45::numeric),
        ('IND_125', 0.35::numeric), ('IND_126', 0.55::numeric),
        ('IND_128', 0.80::numeric)
    ) AS t(industry_code, factor)
), dates AS (
    SELECT d::date AS stat_date FROM generate_series('2025-10-01'::date, '2025-10-31'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2026-10-01'::date, '2026-10-31'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2025-12-01'::date, '2025-12-16'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2026-12-01'::date, '2026-12-16'::date, interval '1 day') d
)
INSERT INTO fact_daily_energy(stat_date, region_code, industry_code, value, unit, batch_id)
SELECT d.stat_date, r.region_code, i.industry_code,
       round((100000 * (1 + r.sort_order / 100.0) * i.factor *
              CASE WHEN extract(year FROM d.stat_date)=2026 THEN 1.06 ELSE 1 END)::numeric, 6),
       'kWh', b.batch_id
FROM dates d CROSS JOIN regions r CROSS JOIN industries i CROSS JOIN batch b
ON CONFLICT (stat_date, region_code, industry_code, unit) DO UPDATE SET
    value=EXCLUDED.value, batch_id=EXCLUDED.batch_id, imported_at=now();

WITH batch AS (
    SELECT batch_id FROM import_batch WHERE file_sha256=repeat('d', 64)
), regions AS (
    SELECT region_code, sort_order FROM dim_region WHERE hierarchy_level=1 AND active
), industries AS (
    SELECT * FROM (VALUES
        ('IND_003', 0.70::numeric), ('IND_004', 5.10::numeric),
        ('IND_005', 2.20::numeric), ('IND_006', 2.00::numeric),
        ('IND_014', 0.70::numeric), ('IND_021', 4.20::numeric),
        ('IND_098', 0.90::numeric), ('IND_103', 0.75::numeric),
        ('IND_115', 1.00::numeric), ('IND_121', 0.65::numeric),
        ('IND_123', 0.35::numeric), ('IND_124', 0.45::numeric),
        ('IND_125', 0.35::numeric), ('IND_126', 0.55::numeric),
        ('IND_128', 0.80::numeric)
    ) AS t(industry_code, factor)
), dates AS (
    SELECT d::date AS stat_date FROM generate_series('2025-10-01'::date, '2025-10-31'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2026-10-01'::date, '2026-10-31'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2025-12-01'::date, '2025-12-16'::date, interval '1 day') d
    UNION ALL
    SELECT d::date FROM generate_series('2026-12-01'::date, '2026-12-16'::date, interval '1 day') d
), points AS (
    SELECT generate_series(0, 95) AS point_index
)
INSERT INTO fact_load_15m(stat_date, time_point, region_code, industry_code, value, unit, batch_id)
SELECT d.stat_date, (p.point_index * interval '15 minutes')::time, r.region_code, i.industry_code,
       round((1000 * (1 + r.sort_order / 100.0) * i.factor *
              CASE WHEN extract(year FROM d.stat_date)=2026 THEN 1.05 ELSE 1 END +
              sin(p.point_index * 6.283185307179586 / 96.0) * 80)::numeric, 6),
       'MW', b.batch_id
FROM dates d CROSS JOIN points p CROSS JOIN regions r CROSS JOIN industries i CROSS JOIN batch b
ON CONFLICT (stat_date, time_point, region_code, industry_code, unit) DO UPDATE SET
    value=EXCLUDED.value, batch_id=EXCLUDED.batch_id, imported_at=now();

UPDATE import_batch b SET
    total_rows=(SELECT count(*) FROM fact_daily_energy WHERE batch_id=b.batch_id) + (SELECT count(*) FROM fact_load_15m WHERE batch_id=b.batch_id),
    inserted_rows=(SELECT count(*) FROM fact_daily_energy WHERE batch_id=b.batch_id) + (SELECT count(*) FROM fact_load_15m WHERE batch_id=b.batch_id),
    finished_at=now()
WHERE b.file_sha256=repeat('d', 64);

COMMIT;
