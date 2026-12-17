-- 为冀北、蒙东经营区域补充示例城市字典。
BEGIN;
SET search_path TO power_analysis, public;
INSERT INTO dim_region
    (region_code, region_name, short_name, region_type, parent_region_code, admin_code, is_custom, hierarchy_level, sort_order, active, metadata)
VALUES
    ('BIZ-CITY-000001', '唐山', '唐山', 'city', 'BIZ-REG-000001', '130200', TRUE, 2, 101, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000002', '秦皇岛', '秦皇岛', 'city', 'BIZ-REG-000001', '130300', TRUE, 2, 102, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000003', '张家口', '张家口', 'city', 'BIZ-REG-000001', '130700', TRUE, 2, 103, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000004', '承德', '承德', 'city', 'BIZ-REG-000001', '130800', TRUE, 2, 104, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000005', '廊坊', '廊坊', 'city', 'BIZ-REG-000001', '131000', TRUE, 2, 105, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000006', '赤峰', '赤峰', 'city', 'BIZ-REG-000002', '150400', TRUE, 2, 106, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000007', '通辽', '通辽', 'city', 'BIZ-REG-000002', '150500', TRUE, 2, 107, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000008', '呼伦贝尔', '呼伦贝尔', 'city', 'BIZ-REG-000002', '150700', TRUE, 2, 108, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000009', '兴安盟', '兴安盟', 'city', 'BIZ-REG-000002', '152200', TRUE, 2, 109, TRUE, '{"source":"demo"}'),
    ('BIZ-CITY-000010', '锡林郭勒盟', '锡林郭勒盟', 'city', 'BIZ-REG-000002', '152500', TRUE, 2, 110, TRUE, '{"source":"demo"}')
ON CONFLICT (region_code) DO UPDATE SET region_name=EXCLUDED.region_name, parent_region_code=EXCLUDED.parent_region_code, admin_code=EXCLUDED.admin_code, active=TRUE, metadata=EXCLUDED.metadata, updated_at=now();
COMMIT;
