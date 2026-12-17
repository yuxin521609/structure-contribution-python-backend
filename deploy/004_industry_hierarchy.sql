-- 将 139 行行业字典标准化为：4 个产业 -> 11 个行业大类 -> 行业小类。
BEGIN;
SET search_path TO power_analysis, public;
ALTER TABLE dim_industry ADD COLUMN IF NOT EXISTS level_type VARCHAR(16) NOT NULL DEFAULT 'detail';
ALTER TABLE dim_industry ADD COLUMN IF NOT EXISTS sector_code VARCHAR(32);
ALTER TABLE dim_industry ADD COLUMN IF NOT EXISTS major_code VARCHAR(32);

UPDATE dim_industry SET level_type = CASE
    WHEN industry_code IN ('IND_003','IND_004','IND_005','IND_006') THEN 'sector'
    WHEN industry_code IN ('IND_014','IND_021','IND_098','IND_103','IND_115','IND_121','IND_123','IND_124','IND_125','IND_126','IND_128') THEN 'major'
    WHEN node_type = 'summary' THEN 'summary'
    ELSE 'detail'
END;

UPDATE dim_industry SET sector_code = industry_code
WHERE industry_code IN ('IND_003','IND_004','IND_005','IND_006');

UPDATE dim_industry SET major_code = industry_code, sector_code = CASE
    WHEN industry_code = 'IND_014' THEN 'IND_003'
    WHEN industry_code IN ('IND_021','IND_098') THEN 'IND_004'
    ELSE 'IND_005'
END
WHERE industry_code IN ('IND_014','IND_021','IND_098','IND_103','IND_115','IND_121','IND_123','IND_124','IND_125','IND_126','IND_128');

WITH RECURSIVE hierarchy AS (
    SELECT industry_code, industry_code AS major_code,
           CASE WHEN industry_code = 'IND_014' THEN 'IND_003' WHEN industry_code IN ('IND_021','IND_098') THEN 'IND_004' ELSE 'IND_005' END AS sector_code
    FROM dim_industry
    WHERE industry_code IN ('IND_014','IND_021','IND_098','IND_103','IND_115','IND_121','IND_123','IND_124','IND_125','IND_126','IND_128')
    UNION ALL
    SELECT child.industry_code, hierarchy.major_code, hierarchy.sector_code
    FROM dim_industry child JOIN hierarchy ON child.parent_code = hierarchy.industry_code
)
UPDATE dim_industry d
SET major_code = hierarchy.major_code, sector_code = hierarchy.sector_code
FROM hierarchy
WHERE d.industry_code = hierarchy.industry_code AND d.major_code IS NULL;

UPDATE dim_industry SET sector_code='IND_006'
WHERE industry_code IN ('IND_007','IND_008','IND_009','IND_010','IND_011','IND_012');

COMMIT;
