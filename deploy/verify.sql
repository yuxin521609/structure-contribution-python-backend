-- 建库或数据导入后执行的只读检查。
SET search_path TO power_analysis, public;

SELECT 'dim_metric' AS object_name, count(*) AS row_count FROM dim_metric
UNION ALL SELECT 'dim_region', count(*) FROM dim_region
UNION ALL SELECT 'dim_industry', count(*) FROM dim_industry
UNION ALL SELECT 'fact_daily_energy', count(*) FROM fact_daily_energy
UNION ALL SELECT 'fact_load_15m', count(*) FROM fact_load_15m
UNION ALL SELECT 'fact_monthly_load', count(*) FROM fact_monthly_load
UNION ALL SELECT 'import_batch', count(*) FROM import_batch;

SELECT industry_code, parent_code
FROM dim_industry child
WHERE parent_code IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM dim_industry parent WHERE parent.industry_code = child.parent_code);

SELECT region_code, parent_region_code
FROM dim_region child
WHERE parent_region_code IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM dim_region parent WHERE parent.region_code = child.parent_region_code);

SELECT stat_date, region_code, industry_code, unit, count(*) AS point_count
FROM fact_load_15m
GROUP BY stat_date, region_code, industry_code, unit
HAVING count(*) <> 96;
