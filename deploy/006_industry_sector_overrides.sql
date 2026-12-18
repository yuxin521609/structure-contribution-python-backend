-- 139 行表中存在跨父级产业归属的小类，不能由 parent_code 递归继承产业。
BEGIN;
SET search_path TO power_analysis, public;
UPDATE dim_industry
SET sector_code = 'IND_005', updated_at = now()
WHERE industry_code IN ('IND_019', 'IND_020', 'IND_089');
COMMIT;
