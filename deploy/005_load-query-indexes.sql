-- Composite covering indexes for period/region/industry load analysis.
-- They keep the 15-minute load table queries index-only for the common
-- analysis dimensions. CREATE INDEX CONCURRENTLY is recommended in production.
CREATE INDEX IF NOT EXISTS ix_load_date_industry_region_value
    ON power_analysis.fact_load_15m (stat_date, industry_code, region_code)
    INCLUDE (value, time_point);

CREATE INDEX IF NOT EXISTS ix_load_date_region_industry_value
    ON power_analysis.fact_load_15m (stat_date, region_code, industry_code)
    INCLUDE (value, time_point);

ANALYZE power_analysis.fact_load_15m;
