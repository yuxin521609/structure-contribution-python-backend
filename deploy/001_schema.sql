-- 结构贡献分析数据库初始化脚本
-- 目标数据库：PostgreSQL 14+
-- 说明：本脚本只创建结构和指标字典，不包含服务器账号、密码或连接信息。

BEGIN;

CREATE SCHEMA IF NOT EXISTS power_analysis;
SET search_path TO power_analysis, public;

CREATE TABLE IF NOT EXISTS dim_metric (
    metric_type       VARCHAR(16) PRIMARY KEY,
    metric_name       VARCHAR(64) NOT NULL,
    aggregation_type  VARCHAR(8) NOT NULL CHECK (aggregation_type IN ('SUM', 'MAX', 'AVG')),
    default_unit      VARCHAR(32) NOT NULL,
    requires_time_point BOOLEAN NOT NULL DEFAULT FALSE,
    active            BOOLEAN NOT NULL DEFAULT TRUE,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO dim_metric (metric_type, metric_name, aggregation_type, default_unit, requires_time_point)
VALUES
    ('energy', '用电量', 'SUM', 'kWh', FALSE),
    ('load', '用电负荷', 'AVG', 'MW', TRUE)
ON CONFLICT (metric_type) DO UPDATE SET
    metric_name = EXCLUDED.metric_name,
    aggregation_type = EXCLUDED.aggregation_type,
    default_unit = EXCLUDED.default_unit,
    requires_time_point = EXCLUDED.requires_time_point,
    updated_at = now();

CREATE TABLE IF NOT EXISTS dim_region (
    region_code          VARCHAR(32) PRIMARY KEY,
    region_name          VARCHAR(128) NOT NULL,
    short_name           VARCHAR(64),
    region_type          VARCHAR(32) NOT NULL CHECK (region_type IN ('nation', 'operating_area', 'province', 'city', 'county', 'other')),
    parent_region_code   VARCHAR(32),
    admin_code           VARCHAR(32),
    is_custom            BOOLEAN NOT NULL DEFAULT FALSE,
    hierarchy_level      SMALLINT NOT NULL DEFAULT 0 CHECK (hierarchy_level >= 0),
    sort_order           INTEGER NOT NULL DEFAULT 0,
    active               BOOLEAN NOT NULL DEFAULT TRUE,
    valid_from           DATE,
    valid_to             DATE,
    metadata             JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_region_parent FOREIGN KEY (parent_region_code) REFERENCES dim_region (region_code),
    CONSTRAINT uq_region_admin_code UNIQUE (admin_code),
    CONSTRAINT ck_region_not_self_parent CHECK (parent_region_code IS NULL OR parent_region_code <> region_code),
    CONSTRAINT ck_region_custom_code CHECK (
        (is_custom = FALSE) OR region_code LIKE 'BIZ-REG-%' OR region_code LIKE 'BIZ-CITY-%'
    ),
    CONSTRAINT ck_region_date_range CHECK (valid_to IS NULL OR valid_from IS NULL OR valid_to >= valid_from)
);

CREATE INDEX IF NOT EXISTS ix_region_parent ON dim_region (parent_region_code, sort_order, region_code);
CREATE INDEX IF NOT EXISTS ix_region_type ON dim_region (region_type, active, sort_order);

CREATE TABLE IF NOT EXISTS dim_industry (
    industry_code        VARCHAR(32) PRIMARY KEY,
    source_no            INTEGER UNIQUE,
    industry_group       VARCHAR(32),
    industry_group_code  VARCHAR(16),
    level_type           VARCHAR(16) NOT NULL DEFAULT 'detail' CHECK (level_type IN ('sector', 'major', 'detail', 'summary')),
    sector_code          VARCHAR(32),
    major_code           VARCHAR(32),
    industry_name        VARCHAR(256) NOT NULL,
    node_type            VARCHAR(16) NOT NULL CHECK (node_type IN ('summary', 'category', 'item', 'sub_item')),
    parent_code          VARCHAR(32),
    selectable            BOOLEAN NOT NULL DEFAULT TRUE,
    aggregatable         BOOLEAN NOT NULL DEFAULT TRUE,
    direct_input_allowed BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order           INTEGER NOT NULL DEFAULT 0,
    source_version       VARCHAR(32) NOT NULL DEFAULT '139行业产业表.xlsx',
    active               BOOLEAN NOT NULL DEFAULT TRUE,
    metadata             JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_industry_parent FOREIGN KEY (parent_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT fk_industry_sector FOREIGN KEY (sector_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT fk_industry_major FOREIGN KEY (major_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT ck_industry_not_self_parent CHECK (parent_code IS NULL OR parent_code <> industry_code),
    CONSTRAINT ck_industry_subitem_not_aggregate CHECK (node_type <> 'sub_item' OR aggregatable = FALSE)
);

CREATE INDEX IF NOT EXISTS ix_industry_parent ON dim_industry (parent_code, sort_order, industry_code);
CREATE INDEX IF NOT EXISTS ix_industry_group ON dim_industry (industry_group, active, sort_order);

CREATE TABLE IF NOT EXISTS import_batch (
    batch_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_name         VARCHAR(512) NOT NULL,
    file_sha256       CHAR(64) NOT NULL,
    file_size_bytes   BIGINT,
    template_version  VARCHAR(32) NOT NULL DEFAULT 'v1',
    dictionary_version VARCHAR(128) NOT NULL DEFAULT '139行业产业表.xlsx',
    status            VARCHAR(16) NOT NULL CHECK (status IN ('VALIDATING', 'SUCCEEDED', 'REJECTED')),
    operator_id       VARCHAR(128),
    operator_name     VARCHAR(128),
    total_rows        INTEGER NOT NULL DEFAULT 0 CHECK (total_rows >= 0),
    inserted_rows     INTEGER NOT NULL DEFAULT 0 CHECK (inserted_rows >= 0),
    updated_rows      INTEGER NOT NULL DEFAULT 0 CHECK (updated_rows >= 0),
    error_count       INTEGER NOT NULL DEFAULT 0 CHECK (error_count >= 0),
    error_summary     JSONB,
    source_file_path  TEXT,
    started_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at       TIMESTAMPTZ,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_import_file_sha256 UNIQUE (file_sha256)
);

CREATE INDEX IF NOT EXISTS ix_import_batch_status_time ON import_batch (status, created_at DESC);

CREATE TABLE IF NOT EXISTS import_batch_error (
    error_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_id       BIGINT NOT NULL,
    row_no         INTEGER,
    field_name     VARCHAR(128),
    error_code     VARCHAR(64) NOT NULL,
    message        TEXT NOT NULL,
    raw_data       JSONB,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_import_error_batch FOREIGN KEY (batch_id) REFERENCES import_batch (batch_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ix_import_error_batch ON import_batch_error (batch_id, row_no);

CREATE TABLE IF NOT EXISTS fact_daily_energy (
    record_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stat_date       DATE NOT NULL,
    region_code     VARCHAR(32) NOT NULL,
    industry_code   VARCHAR(32) NOT NULL,
    value           NUMERIC(24, 6) NOT NULL CHECK (value >= 0),
    unit            VARCHAR(32) NOT NULL CHECK (length(trim(unit)) > 0),
    batch_id        BIGINT NOT NULL,
    source_row_no   INTEGER,
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_energy_region FOREIGN KEY (region_code) REFERENCES dim_region (region_code),
    CONSTRAINT fk_energy_industry FOREIGN KEY (industry_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT fk_energy_batch FOREIGN KEY (batch_id) REFERENCES import_batch (batch_id),
    CONSTRAINT ck_energy_unit CHECK (unit = 'kWh'),
    CONSTRAINT uq_energy_business_key UNIQUE (stat_date, region_code, industry_code)
);

CREATE INDEX IF NOT EXISTS ix_energy_date_region ON fact_daily_energy (stat_date, region_code);
CREATE INDEX IF NOT EXISTS ix_energy_date_industry ON fact_daily_energy (stat_date, industry_code);

CREATE TABLE IF NOT EXISTS fact_load_15m (
    record_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stat_date       DATE NOT NULL,
    time_point      TIME WITHOUT TIME ZONE NOT NULL,
    region_code     VARCHAR(32) NOT NULL,
    industry_code   VARCHAR(32) NOT NULL,
    value           NUMERIC(24, 6) NOT NULL CHECK (value >= 0),
    unit            VARCHAR(32) NOT NULL CHECK (length(trim(unit)) > 0),
    batch_id        BIGINT NOT NULL,
    source_row_no   INTEGER,
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_load_region FOREIGN KEY (region_code) REFERENCES dim_region (region_code),
    CONSTRAINT fk_load_industry FOREIGN KEY (industry_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT fk_load_batch FOREIGN KEY (batch_id) REFERENCES import_batch (batch_id),
    CONSTRAINT ck_load_quarter_hour CHECK (
        EXTRACT(MINUTE FROM time_point) IN (0, 15, 30, 45)
        AND EXTRACT(SECOND FROM time_point) = 0
    ),
    CONSTRAINT ck_load_unit CHECK (unit = 'MW'),
    CONSTRAINT uq_load_business_key UNIQUE (stat_date, time_point, region_code, industry_code)
);

CREATE INDEX IF NOT EXISTS ix_load_date_region ON fact_load_15m (stat_date, region_code);
CREATE INDEX IF NOT EXISTS ix_load_date_industry ON fact_load_15m (stat_date, industry_code);



CREATE TABLE IF NOT EXISTS fact_monthly_load (
    record_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stat_month      DATE NOT NULL CHECK (stat_month = date_trunc('month', stat_month)::date),
    region_code     VARCHAR(32) NOT NULL,
    industry_code   VARCHAR(32) NOT NULL,
    value           NUMERIC(24, 6) NOT NULL CHECK (value >= 0),
    unit            VARCHAR(32) NOT NULL CHECK (unit = 'MW'),
    batch_id        BIGINT NOT NULL,
    source_row_no   INTEGER,
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_monthly_load_region FOREIGN KEY (region_code) REFERENCES dim_region (region_code),
    CONSTRAINT fk_monthly_load_industry FOREIGN KEY (industry_code) REFERENCES dim_industry (industry_code),
    CONSTRAINT fk_monthly_load_batch FOREIGN KEY (batch_id) REFERENCES import_batch (batch_id),
    CONSTRAINT uq_monthly_load_business_key UNIQUE (stat_month, region_code, industry_code)
);

CREATE INDEX IF NOT EXISTS ix_monthly_load_month_region ON fact_monthly_load (stat_month, region_code);
CREATE INDEX IF NOT EXISTS ix_monthly_load_month_industry ON fact_monthly_load (stat_month, industry_code);

CREATE TABLE IF NOT EXISTS data_quality_event (
    event_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_id       BIGINT,
    event_type     VARCHAR(32) NOT NULL CHECK (event_type IN ('MISSING_DATA', 'AGGREGATE_MISMATCH', 'OVERWRITE', 'INVALID_PERIOD', 'OTHER')),
    severity       VARCHAR(16) NOT NULL CHECK (severity IN ('INFO', 'WARNING', 'ERROR')),
    region_code    VARCHAR(32),
    industry_code  VARCHAR(32),
    stat_date      DATE,
    message        TEXT NOT NULL,
    details        JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_quality_batch FOREIGN KEY (batch_id) REFERENCES import_batch (batch_id),
    CONSTRAINT fk_quality_region FOREIGN KEY (region_code) REFERENCES dim_region (region_code),
    CONSTRAINT fk_quality_industry FOREIGN KEY (industry_code) REFERENCES dim_industry (industry_code)
);

CREATE INDEX IF NOT EXISTS ix_quality_time ON data_quality_event (created_at DESC, severity);

CREATE OR REPLACE FUNCTION prevent_region_hierarchy_cycle()
RETURNS trigger
LANGUAGE plpgsql
AS $$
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
$$;

DROP TRIGGER IF EXISTS trg_region_hierarchy_cycle ON dim_region;
CREATE TRIGGER trg_region_hierarchy_cycle
BEFORE INSERT OR UPDATE OF region_code, parent_region_code ON dim_region
FOR EACH ROW EXECUTE FUNCTION prevent_region_hierarchy_cycle();

CREATE OR REPLACE FUNCTION prevent_industry_hierarchy_cycle()
RETURNS trigger
LANGUAGE plpgsql
AS $$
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
$$;

DROP TRIGGER IF EXISTS trg_industry_hierarchy_cycle ON dim_industry;
CREATE TRIGGER trg_industry_hierarchy_cycle
BEFORE INSERT OR UPDATE OF industry_code, parent_code ON dim_industry
FOR EACH ROW EXECUTE FUNCTION prevent_industry_hierarchy_cycle();

COMMENT ON TABLE dim_region IS '国家行政区划和自定义经营区域字典；行政编码以字符串保存，避免前导零丢失';
COMMENT ON TABLE dim_industry IS '139行业产业表的层级字典；其中项不得参与父项汇总';
COMMENT ON TABLE fact_daily_energy IS '日用电量事实表，周期用电量使用SUM聚合';
COMMENT ON TABLE fact_load_15m IS '15分钟负荷事实表，每日每个对象应有96个点，周期负荷按逐日范围负荷的日均值聚合';
COMMENT ON TABLE import_batch IS '导入批次；校验失败的批次不允许写入事实表';
COMMENT ON TABLE import_batch_error IS '导入校验错误明细；记录到行和字段级别，但不写入事实表';

COMMIT;
