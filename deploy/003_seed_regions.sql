-- 基础地区字典。事实数据通过 /api/dataset/import 导入，不在建库脚本中写入模拟数据。
BEGIN;
SET search_path TO power_analysis, public;

INSERT INTO dim_region
    (region_code, region_name, short_name, region_type, parent_region_code, admin_code, is_custom, hierarchy_level, sort_order, active, metadata)
VALUES
    ('NATIONAL', '国网经营区', '国网', 'nation', NULL, NULL, FALSE, 0, 0, TRUE, '{"source":"内网基础字典"}'),
    ('110000', '北京', '北京', 'province', 'NATIONAL', '110000', FALSE, 1, 1, TRUE, '{"source":"国家行政区划"}'),
    ('120000', '天津', '天津', 'province', 'NATIONAL', '120000', FALSE, 1, 2, TRUE, '{"source":"国家行政区划"}'),
    ('130000', '河北', '河北', 'province', 'NATIONAL', '130000', FALSE, 1, 3, TRUE, '{"source":"国家行政区划"}'),
    ('BIZ-REG-000001', '冀北', '冀北', 'operating_area', 'NATIONAL', NULL, TRUE, 1, 4, TRUE, '{"source":"经营区域字典"}'),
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
    ('BIZ-REG-000002', '蒙东', '蒙东', 'operating_area', 'NATIONAL', NULL, TRUE, 1, 21, TRUE, '{"source":"经营区域字典"}'),
    ('610000', '陕西', '陕西', 'province', 'NATIONAL', '610000', FALSE, 1, 22, TRUE, '{"source":"国家行政区划"}'),
    ('620000', '甘肃', '甘肃', 'province', 'NATIONAL', '620000', FALSE, 1, 23, TRUE, '{"source":"国家行政区划"}'),
    ('630000', '青海', '青海', 'province', 'NATIONAL', '630000', FALSE, 1, 24, TRUE, '{"source":"国家行政区划"}'),
    ('640000', '宁夏', '宁夏', 'province', 'NATIONAL', '640000', FALSE, 1, 25, TRUE, '{"source":"国家行政区划"}'),
    ('650000', '新疆', '新疆', 'province', 'NATIONAL', '650000', FALSE, 1, 26, TRUE, '{"source":"国家行政区划"}'),
    ('540000', '西藏', '西藏', 'province', 'NATIONAL', '540000', FALSE, 1, 27, TRUE, '{"source":"国家行政区划"}')
ON CONFLICT (region_code) DO UPDATE SET
    region_name=EXCLUDED.region_name, short_name=EXCLUDED.short_name,
    region_type=EXCLUDED.region_type, parent_region_code=EXCLUDED.parent_region_code,
    admin_code=EXCLUDED.admin_code, is_custom=EXCLUDED.is_custom,
    hierarchy_level=EXCLUDED.hierarchy_level, sort_order=EXCLUDED.sort_order,
    active=TRUE, metadata=EXCLUDED.metadata, updated_at=now();

COMMIT;
