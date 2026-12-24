-- 为已有数据库补齐事实表唯一键、单位约束和层级循环保护。
-- 先检查历史数据，发现不一致时整批回滚，避免静默删改数据。
BEGIN;
SET search_path TO power_analysis, public;

DO $do$
BEGIN
    IF EXISTS (SELECT 1 FROM fact_daily_energy WHERE unit <> 'kWh') THEN
        RAISE EXCEPTION 'fact_daily_energy contains units other than kWh';
    END IF;
    IF EXISTS (SELECT 1 FROM fact_load_15m WHERE unit <> 'MW') THEN
        RAISE EXCEPTION 'fact_load_15m contains units other than MW';
    END IF;
END;
$do$;

ALTER TABLE fact_daily_energy DROP CONSTRAINT IF EXISTS uq_energy_business_key;
ALTER TABLE fact_load_15m DROP CONSTRAINT IF EXISTS uq_load_business_key;

DO $do$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_energy_unit') THEN
        ALTER TABLE fact_daily_energy ADD CONSTRAINT ck_energy_unit CHECK (unit = 'kWh');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_load_unit') THEN
        ALTER TABLE fact_load_15m ADD CONSTRAINT ck_load_unit CHECK (unit = 'MW');
    END IF;
END;
$do$;

ALTER TABLE fact_daily_energy
    ADD CONSTRAINT uq_energy_business_key UNIQUE (stat_date, region_code, industry_code);
ALTER TABLE fact_load_15m
    ADD CONSTRAINT uq_load_business_key UNIQUE (stat_date, time_point, region_code, industry_code);

ALTER TABLE dim_region DROP CONSTRAINT IF EXISTS ck_region_not_self_parent;
ALTER TABLE dim_region
    ADD CONSTRAINT ck_region_not_self_parent
    CHECK (parent_region_code IS NULL OR parent_region_code <> region_code);

CREATE OR REPLACE FUNCTION prevent_region_hierarchy_cycle()
RETURNS trigger
LANGUAGE plpgsql
AS $fn$
DECLARE
    current_code VARCHAR(32) := NEW.parent_region_code;
BEGIN
    WHILE current_code IS NOT NULL LOOP
        IF current_code = NEW.region_code THEN
            RAISE EXCEPTION 'region hierarchy cycle detected for %', NEW.region_code;
        END IF;
        SELECT parent_region_code INTO current_code
        FROM dim_region
        WHERE region_code = current_code;
    END LOOP;
    RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_region_hierarchy_cycle ON dim_region;
CREATE TRIGGER trg_region_hierarchy_cycle
BEFORE INSERT OR UPDATE OF region_code, parent_region_code ON dim_region
FOR EACH ROW EXECUTE FUNCTION prevent_region_hierarchy_cycle();

CREATE OR REPLACE FUNCTION prevent_industry_hierarchy_cycle()
RETURNS trigger
LANGUAGE plpgsql
AS $fn$
DECLARE
    current_code VARCHAR(32) := NEW.parent_code;
BEGIN
    WHILE current_code IS NOT NULL LOOP
        IF current_code = NEW.industry_code THEN
            RAISE EXCEPTION 'industry hierarchy cycle detected for %', NEW.industry_code;
        END IF;
        SELECT parent_code INTO current_code
        FROM dim_industry
        WHERE industry_code = current_code;
    END LOOP;
    RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_industry_hierarchy_cycle ON dim_industry;
CREATE TRIGGER trg_industry_hierarchy_cycle
BEFORE INSERT OR UPDATE OF industry_code, parent_code ON dim_industry
FOR EACH ROW EXECUTE FUNCTION prevent_industry_hierarchy_cycle();

COMMIT;
