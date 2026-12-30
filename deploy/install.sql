-- 结构贡献分析内网初始化脚本
-- 使用方式：psql -v ON_ERROR_STOP=1 -U structure_contribution_app -d structure_contribution -f install.sql
-- 该脚本只创建结构和字典，不写入模拟事实数据。
SET client_encoding = 'UTF8';
SET timezone = 'Asia/Shanghai';

-- ===== 001_schema.sql =====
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

-- ===== 002_seed_industry.sql =====
-- 由 docs/industry_dictionary.csv 生成。
-- 执行前请先执行 001_schema.sql。
BEGIN;
SET search_path TO power_analysis, public;

INSERT INTO dim_industry
    (source_no, industry_code, industry_group, industry_group_code, industry_name, node_type, parent_code, selectable, aggregatable, direct_input_allowed, sort_order, source_version)
VALUES
    (1, 'IND_001', NULL, NULL, '全社会用电总计', 'summary', NULL, TRUE, TRUE, TRUE, 1, '139行业产业表.xlsx'),
    (2, 'IND_002', NULL, NULL, 'A、全行业用电合计', 'summary', NULL, TRUE, TRUE, TRUE, 2, '139行业产业表.xlsx'),
    (3, 'IND_003', NULL, NULL, '第一产业', 'category', 'IND_002', TRUE, TRUE, TRUE, 3, '139行业产业表.xlsx'),
    (4, 'IND_004', NULL, NULL, '第二产业', 'category', 'IND_002', TRUE, TRUE, TRUE, 4, '139行业产业表.xlsx'),
    (5, 'IND_005', NULL, NULL, '第三产业', 'category', 'IND_002', TRUE, TRUE, TRUE, 5, '139行业产业表.xlsx'),
    (6, 'IND_006', NULL, NULL, '城乡居民生活用电', 'summary', NULL, TRUE, TRUE, TRUE, 6, '139行业产业表.xlsx'),
    (7, 'IND_007', NULL, NULL, '城镇居民', 'item', 'IND_006', TRUE, TRUE, TRUE, 7, '139行业产业表.xlsx'),
    (8, 'IND_008', NULL, NULL, '居住区充换电设施用电', 'item', 'IND_007', TRUE, TRUE, TRUE, 8, '139行业产业表.xlsx'),
    (9, 'IND_009', NULL, NULL, '其中：居民自有充换电设施', 'sub_item', 'IND_008', FALSE, FALSE, TRUE, 9, '139行业产业表.xlsx'),
    (10, 'IND_010', NULL, NULL, '乡村居民', 'item', 'IND_006', TRUE, TRUE, TRUE, 10, '139行业产业表.xlsx'),
    (11, 'IND_011', NULL, NULL, '居住区充换电设施用电', 'item', 'IND_010', TRUE, TRUE, TRUE, 11, '139行业产业表.xlsx'),
    (12, 'IND_012', NULL, NULL, '其中：居民自有充换电设施', 'sub_item', 'IND_011', FALSE, FALSE, TRUE, 12, '139行业产业表.xlsx'),
    (13, 'IND_013', NULL, NULL, '全行业用电分类', 'summary', NULL, TRUE, TRUE, TRUE, 13, '139行业产业表.xlsx'),
    (14, 'IND_014', '一产', 'PRIMARY', '农、林、牧、渔业', 'category', 'IND_013', TRUE, TRUE, TRUE, 14, '139行业产业表.xlsx'),
    (15, 'IND_015', '一产', 'PRIMARY', '1.农业', 'category', 'IND_014', TRUE, TRUE, TRUE, 15, '139行业产业表.xlsx'),
    (16, 'IND_016', '一产', 'PRIMARY', '2.林业', 'category', 'IND_014', TRUE, TRUE, TRUE, 16, '139行业产业表.xlsx'),
    (17, 'IND_017', '一产', 'PRIMARY', '3.畜牧业', 'category', 'IND_014', TRUE, TRUE, TRUE, 17, '139行业产业表.xlsx'),
    (18, 'IND_018', '一产', 'PRIMARY', '4.渔业', 'category', 'IND_014', TRUE, TRUE, TRUE, 18, '139行业产业表.xlsx'),
    (19, 'IND_019', '三产', 'TERTIARY', '5.农、林、牧、渔专业及辅助性活动', 'category', 'IND_014', TRUE, TRUE, TRUE, 19, '139行业产业表.xlsx'),
    (20, 'IND_020', '三产', 'TERTIARY', '其中：排灌', 'sub_item', 'IND_019', FALSE, FALSE, TRUE, 20, '139行业产业表.xlsx'),
    (21, 'IND_021', '二产', 'SECONDARY', '工业', 'category', 'IND_013', TRUE, TRUE, TRUE, 21, '139行业产业表.xlsx'),
    (22, 'IND_022', '二产', 'SECONDARY', '（一）采矿业', 'category', 'IND_021', TRUE, TRUE, TRUE, 22, '139行业产业表.xlsx'),
    (23, 'IND_023', '二产', 'SECONDARY', '1.煤炭开采和洗选业', 'category', 'IND_022', TRUE, TRUE, TRUE, 23, '139行业产业表.xlsx'),
    (24, 'IND_024', '二产', 'SECONDARY', '2.石油和天然气开采业', 'category', 'IND_022', TRUE, TRUE, TRUE, 24, '139行业产业表.xlsx'),
    (25, 'IND_025', '二产', 'SECONDARY', '3.黑色金属矿采选业', 'category', 'IND_022', TRUE, TRUE, TRUE, 25, '139行业产业表.xlsx'),
    (26, 'IND_026', '二产', 'SECONDARY', '4.有色金属矿采选业', 'category', 'IND_022', TRUE, TRUE, TRUE, 26, '139行业产业表.xlsx'),
    (27, 'IND_027', '二产', 'SECONDARY', '5.非金属矿采选业', 'category', 'IND_022', TRUE, TRUE, TRUE, 27, '139行业产业表.xlsx'),
    (28, 'IND_028', '二产', 'SECONDARY', '6.其他采矿业', 'category', 'IND_022', TRUE, TRUE, TRUE, 28, '139行业产业表.xlsx'),
    (29, 'IND_029', '二产', 'SECONDARY', '（二）制造业', 'category', 'IND_021', TRUE, TRUE, TRUE, 29, '139行业产业表.xlsx'),
    (30, 'IND_030', '二产', 'SECONDARY', '1.农副食品加工业', 'category', 'IND_029', TRUE, TRUE, TRUE, 30, '139行业产业表.xlsx'),
    (31, 'IND_031', '二产', 'SECONDARY', '2.食品制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 31, '139行业产业表.xlsx'),
    (32, 'IND_032', '二产', 'SECONDARY', '3.酒、饮料及精制茶制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 32, '139行业产业表.xlsx'),
    (33, 'IND_033', '二产', 'SECONDARY', '4.烟草制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 33, '139行业产业表.xlsx'),
    (34, 'IND_034', '二产', 'SECONDARY', '5.纺织业', 'category', 'IND_029', TRUE, TRUE, TRUE, 34, '139行业产业表.xlsx'),
    (35, 'IND_035', '二产', 'SECONDARY', '6.纺织服装、服饰业', 'category', 'IND_029', TRUE, TRUE, TRUE, 35, '139行业产业表.xlsx'),
    (36, 'IND_036', '二产', 'SECONDARY', '7.皮革、毛皮、羽毛及其制品和制鞋业', 'category', 'IND_029', TRUE, TRUE, TRUE, 36, '139行业产业表.xlsx'),
    (37, 'IND_037', '二产', 'SECONDARY', '8.木材加工和木、竹、藤、棕、草制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 37, '139行业产业表.xlsx'),
    (38, 'IND_038', '二产', 'SECONDARY', '9.家具制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 38, '139行业产业表.xlsx'),
    (39, 'IND_039', '二产', 'SECONDARY', '10.造纸和纸制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 39, '139行业产业表.xlsx'),
    (40, 'IND_040', '二产', 'SECONDARY', '11.印刷和记录媒介复制业', 'category', 'IND_029', TRUE, TRUE, TRUE, 40, '139行业产业表.xlsx'),
    (41, 'IND_041', '二产', 'SECONDARY', '12.文教、工美、体育和娱乐用品制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 41, '139行业产业表.xlsx'),
    (42, 'IND_042', '二产', 'SECONDARY', '其中：体育用品制造', 'sub_item', 'IND_041', FALSE, FALSE, TRUE, 42, '139行业产业表.xlsx'),
    (43, 'IND_043', '二产', 'SECONDARY', '13.石油、煤炭及其他燃料加工业', 'category', 'IND_029', TRUE, TRUE, TRUE, 43, '139行业产业表.xlsx'),
    (44, 'IND_044', '二产', 'SECONDARY', '其中：煤化工', 'sub_item', 'IND_043', FALSE, FALSE, TRUE, 44, '139行业产业表.xlsx'),
    (45, 'IND_045', '二产', 'SECONDARY', '14.化学原料和化学制品制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 45, '139行业产业表.xlsx'),
    (46, 'IND_046', '二产', 'SECONDARY', '其中：氯碱', 'sub_item', 'IND_045', FALSE, FALSE, TRUE, 46, '139行业产业表.xlsx'),
    (47, 'IND_047', '二产', 'SECONDARY', '电石', 'category', 'IND_045', TRUE, TRUE, TRUE, 47, '139行业产业表.xlsx'),
    (48, 'IND_048', '二产', 'SECONDARY', '黄磷', 'category', 'IND_045', TRUE, TRUE, TRUE, 48, '139行业产业表.xlsx'),
    (49, 'IND_049', '二产', 'SECONDARY', '其中：肥料制造', 'sub_item', 'IND_045', FALSE, FALSE, TRUE, 49, '139行业产业表.xlsx'),
    (50, 'IND_050', '二产', 'SECONDARY', '15.医药制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 50, '139行业产业表.xlsx'),
    (51, 'IND_051', '二产', 'SECONDARY', '其中：中成药生产', 'sub_item', 'IND_050', FALSE, FALSE, TRUE, 51, '139行业产业表.xlsx'),
    (52, 'IND_052', '二产', 'SECONDARY', '生物药品制品制造', 'category', 'IND_050', TRUE, TRUE, TRUE, 52, '139行业产业表.xlsx'),
    (53, 'IND_053', '二产', 'SECONDARY', '16.化学纤维制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 53, '139行业产业表.xlsx'),
    (54, 'IND_054', '二产', 'SECONDARY', '17.橡胶和塑料制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 54, '139行业产业表.xlsx'),
    (55, 'IND_055', '二产', 'SECONDARY', '其中：橡胶制品业', 'sub_item', 'IND_054', FALSE, FALSE, TRUE, 55, '139行业产业表.xlsx'),
    (56, 'IND_056', '二产', 'SECONDARY', '塑料制品业', 'category', 'IND_054', TRUE, TRUE, TRUE, 56, '139行业产业表.xlsx'),
    (57, 'IND_057', '二产', 'SECONDARY', '18.非金属矿物制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 57, '139行业产业表.xlsx'),
    (58, 'IND_058', '二产', 'SECONDARY', '其中：水泥制造', 'sub_item', 'IND_057', FALSE, FALSE, TRUE, 58, '139行业产业表.xlsx'),
    (59, 'IND_059', '二产', 'SECONDARY', '玻璃制造', 'category', 'IND_058', TRUE, TRUE, TRUE, 59, '139行业产业表.xlsx'),
    (60, 'IND_060', '二产', 'SECONDARY', '陶瓷制品制造', 'category', 'IND_057', TRUE, TRUE, TRUE, 60, '139行业产业表.xlsx'),
    (61, 'IND_061', '二产', 'SECONDARY', '其中：碳化硅', 'sub_item', 'IND_057', FALSE, FALSE, TRUE, 61, '139行业产业表.xlsx'),
    (62, 'IND_062', '二产', 'SECONDARY', '19.黑色金属冶炼和压延加工业', 'category', 'IND_029', TRUE, TRUE, TRUE, 62, '139行业产业表.xlsx'),
    (63, 'IND_063', '二产', 'SECONDARY', '其中：钢铁', 'sub_item', 'IND_062', FALSE, FALSE, TRUE, 63, '139行业产业表.xlsx'),
    (64, 'IND_064', '二产', 'SECONDARY', '铁合金冶炼', 'category', 'IND_062', TRUE, TRUE, TRUE, 64, '139行业产业表.xlsx'),
    (65, 'IND_065', '二产', 'SECONDARY', '20.有色金属冶炼和压延加工业', 'category', 'IND_029', TRUE, TRUE, TRUE, 65, '139行业产业表.xlsx'),
    (66, 'IND_066', '二产', 'SECONDARY', '其中：铝冶炼', 'sub_item', 'IND_065', FALSE, FALSE, TRUE, 66, '139行业产业表.xlsx'),
    (67, 'IND_067', '二产', 'SECONDARY', '铅锌冶炼', 'category', 'IND_065', TRUE, TRUE, TRUE, 67, '139行业产业表.xlsx'),
    (68, 'IND_068', '二产', 'SECONDARY', '稀有稀土金属冶炼', 'category', 'IND_065', TRUE, TRUE, TRUE, 68, '139行业产业表.xlsx'),
    (69, 'IND_069', '二产', 'SECONDARY', '21.金属制品业', 'category', 'IND_029', TRUE, TRUE, TRUE, 69, '139行业产业表.xlsx'),
    (70, 'IND_070', '二产', 'SECONDARY', '其中：结构性金属制品制造', 'sub_item', 'IND_069', FALSE, FALSE, TRUE, 70, '139行业产业表.xlsx'),
    (71, 'IND_071', '二产', 'SECONDARY', '22.通用设备制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 71, '139行业产业表.xlsx'),
    (72, 'IND_072', '二产', 'SECONDARY', '其中：风能原动设备制造', 'sub_item', 'IND_071', FALSE, FALSE, TRUE, 72, '139行业产业表.xlsx'),
    (73, 'IND_073', '二产', 'SECONDARY', '23.专用设备制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 73, '139行业产业表.xlsx'),
    (74, 'IND_074', '二产', 'SECONDARY', '其中：医疗仪器设备及器械制造', 'sub_item', 'IND_073', FALSE, FALSE, TRUE, 74, '139行业产业表.xlsx'),
    (75, 'IND_075', '二产', 'SECONDARY', '24.汽车制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 75, '139行业产业表.xlsx'),
    (76, 'IND_076', '二产', 'SECONDARY', '其中：新能源车整车制造', 'sub_item', 'IND_075', FALSE, FALSE, TRUE, 76, '139行业产业表.xlsx'),
    (77, 'IND_077', '二产', 'SECONDARY', '25.铁路、船舶、航空航天和其他运输设备制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 77, '139行业产业表.xlsx'),
    (78, 'IND_078', '二产', 'SECONDARY', '其中：铁路运输设备制造', 'sub_item', 'IND_077', FALSE, FALSE, TRUE, 78, '139行业产业表.xlsx'),
    (79, 'IND_079', '二产', 'SECONDARY', '城市轨道交通设备制造', 'category', 'IND_077', TRUE, TRUE, TRUE, 79, '139行业产业表.xlsx'),
    (80, 'IND_080', '二产', 'SECONDARY', '航空、航天器及设备制造', 'category', 'IND_077', TRUE, TRUE, TRUE, 80, '139行业产业表.xlsx'),
    (81, 'IND_081', '二产', 'SECONDARY', '26.电气机械和器材制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 81, '139行业产业表.xlsx'),
    (82, 'IND_082', '二产', 'SECONDARY', '其中：光伏设备及元器件制造', 'sub_item', 'IND_081', FALSE, FALSE, TRUE, 82, '139行业产业表.xlsx'),
    (83, 'IND_083', '二产', 'SECONDARY', '27.计算机、通信和其他电子设备制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 83, '139行业产业表.xlsx'),
    (84, 'IND_084', '二产', 'SECONDARY', '其中：计算机制造', 'sub_item', 'IND_083', FALSE, FALSE, TRUE, 84, '139行业产业表.xlsx'),
    (85, 'IND_085', '二产', 'SECONDARY', '通信设备制造', 'category', 'IND_083', TRUE, TRUE, TRUE, 85, '139行业产业表.xlsx'),
    (86, 'IND_086', '二产', 'SECONDARY', '28.仪器仪表制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 86, '139行业产业表.xlsx'),
    (87, 'IND_087', '二产', 'SECONDARY', '29.其他制造业', 'category', 'IND_029', TRUE, TRUE, TRUE, 87, '139行业产业表.xlsx'),
    (88, 'IND_088', '二产', 'SECONDARY', '30.废弃资源综合利用业', 'category', 'IND_029', TRUE, TRUE, TRUE, 88, '139行业产业表.xlsx'),
    (89, 'IND_089', '三产', 'TERTIARY', '31.金属制品、机械和设备修理业', 'category', 'IND_029', TRUE, TRUE, TRUE, 89, '139行业产业表.xlsx'),
    (90, 'IND_090', '二产', 'SECONDARY', '（三）电力、热力、燃气及水生产和供应业', 'category', 'IND_021', TRUE, TRUE, TRUE, 90, '139行业产业表.xlsx'),
    (91, 'IND_091', '二产', 'SECONDARY', '1.电力、热力生产和供应业', 'category', 'IND_090', TRUE, TRUE, TRUE, 91, '139行业产业表.xlsx'),
    (92, 'IND_092', '二产', 'SECONDARY', '其中：电厂生产全部耗用电量', 'sub_item', 'IND_091', FALSE, FALSE, TRUE, 92, '139行业产业表.xlsx'),
    (93, 'IND_093', '二产', 'SECONDARY', '线路损失电量', 'category', 'IND_091', TRUE, TRUE, TRUE, 93, '139行业产业表.xlsx'),
    (94, 'IND_094', '二产', 'SECONDARY', '抽水蓄能抽水耗用电量', 'category', 'IND_091', TRUE, TRUE, TRUE, 94, '139行业产业表.xlsx'),
    (95, 'IND_095', '二产', 'SECONDARY', '储能电站耗用电量', 'category', 'IND_091', TRUE, TRUE, TRUE, 95, '139行业产业表.xlsx'),
    (96, 'IND_096', '二产', 'SECONDARY', '2.燃气生产和供应业', 'category', 'IND_090', TRUE, TRUE, TRUE, 96, '139行业产业表.xlsx'),
    (97, 'IND_097', '二产', 'SECONDARY', '3.水的生产和供应业', 'category', 'IND_090', TRUE, TRUE, TRUE, 97, '139行业产业表.xlsx'),
    (98, 'IND_098', '二产', 'SECONDARY', '建筑业', 'category', NULL, TRUE, TRUE, TRUE, 98, '139行业产业表.xlsx'),
    (99, 'IND_099', '二产', 'SECONDARY', '1.房屋建筑业', 'category', 'IND_098', TRUE, TRUE, TRUE, 99, '139行业产业表.xlsx'),
    (100, 'IND_100', '二产', 'SECONDARY', '2.土木工程建筑业', 'category', 'IND_098', TRUE, TRUE, TRUE, 100, '139行业产业表.xlsx'),
    (101, 'IND_101', '二产', 'SECONDARY', '3.建筑安装业', 'category', 'IND_098', TRUE, TRUE, TRUE, 101, '139行业产业表.xlsx'),
    (102, 'IND_102', '二产', 'SECONDARY', '4.建筑装饰、装修和其他建筑业', 'category', 'IND_098', TRUE, TRUE, TRUE, 102, '139行业产业表.xlsx'),
    (103, 'IND_103', '三产', 'TERTIARY', '交通运输、仓储和邮政业', 'category', NULL, TRUE, TRUE, TRUE, 103, '139行业产业表.xlsx'),
    (104, 'IND_104', '三产', 'TERTIARY', '1.铁路运输业', 'category', 'IND_103', TRUE, TRUE, TRUE, 104, '139行业产业表.xlsx'),
    (105, 'IND_105', '三产', 'TERTIARY', '其中：电气化铁路', 'sub_item', 'IND_104', FALSE, FALSE, TRUE, 105, '139行业产业表.xlsx'),
    (106, 'IND_106', '三产', 'TERTIARY', '2.道路运输业', 'category', 'IND_103', TRUE, TRUE, TRUE, 106, '139行业产业表.xlsx'),
    (107, 'IND_107', '三产', 'TERTIARY', '其中：城市公共交通运输', 'sub_item', 'IND_106', FALSE, FALSE, TRUE, 107, '139行业产业表.xlsx'),
    (108, 'IND_108', '三产', 'TERTIARY', '3.水上运输业', 'category', 'IND_103', TRUE, TRUE, TRUE, 108, '139行业产业表.xlsx'),
    (109, 'IND_109', '三产', 'TERTIARY', '其中：港口岸电', 'sub_item', 'IND_108', FALSE, FALSE, TRUE, 109, '139行业产业表.xlsx'),
    (110, 'IND_110', '三产', 'TERTIARY', '4.航空运输业', 'category', 'IND_103', TRUE, TRUE, TRUE, 110, '139行业产业表.xlsx'),
    (111, 'IND_111', '三产', 'TERTIARY', '5.管道运输业', 'category', 'IND_103', TRUE, TRUE, TRUE, 111, '139行业产业表.xlsx'),
    (112, 'IND_112', '三产', 'TERTIARY', '6.多式联运和运输代理业', 'category', 'IND_103', TRUE, TRUE, TRUE, 112, '139行业产业表.xlsx'),
    (113, 'IND_113', '三产', 'TERTIARY', '7.装卸搬运和仓储业', 'category', 'IND_103', TRUE, TRUE, TRUE, 113, '139行业产业表.xlsx'),
    (114, 'IND_114', '三产', 'TERTIARY', '8.邮政业', 'category', 'IND_103', TRUE, TRUE, TRUE, 114, '139行业产业表.xlsx'),
    (115, 'IND_115', '三产', 'TERTIARY', '信息传输、软件和信息技术服务业', 'category', NULL, TRUE, TRUE, TRUE, 115, '139行业产业表.xlsx'),
    (116, 'IND_116', '三产', 'TERTIARY', '1.电信、广播电视和卫星传输服务', 'category', 'IND_115', TRUE, TRUE, TRUE, 116, '139行业产业表.xlsx'),
    (117, 'IND_117', '三产', 'TERTIARY', '2.互联网和相关服务', 'category', 'IND_115', TRUE, TRUE, TRUE, 117, '139行业产业表.xlsx'),
    (118, 'IND_118', '三产', 'TERTIARY', '其中：互联网数据服务', 'sub_item', 'IND_117', FALSE, FALSE, TRUE, 118, '139行业产业表.xlsx'),
    (119, 'IND_119', '三产', 'TERTIARY', '算力中心', 'category', 'IND_118', TRUE, TRUE, TRUE, 119, '139行业产业表.xlsx'),
    (120, 'IND_120', '三产', 'TERTIARY', '3.软件和信息技术服务业', 'category', 'IND_115', TRUE, TRUE, TRUE, 120, '139行业产业表.xlsx'),
    (121, 'IND_121', '三产', 'TERTIARY', '批发和零售业', 'category', NULL, TRUE, TRUE, TRUE, 121, '139行业产业表.xlsx'),
    (122, 'IND_122', '三产', 'TERTIARY', '其中：充换电服务业', 'sub_item', 'IND_121', FALSE, FALSE, TRUE, 122, '139行业产业表.xlsx'),
    (123, 'IND_123', '三产', 'TERTIARY', '住宿和餐饮业', 'category', NULL, TRUE, TRUE, TRUE, 123, '139行业产业表.xlsx'),
    (124, 'IND_124', '三产', 'TERTIARY', '金融业', 'category', NULL, TRUE, TRUE, TRUE, 124, '139行业产业表.xlsx'),
    (125, 'IND_125', '三产', 'TERTIARY', '房地产业', 'category', NULL, TRUE, TRUE, TRUE, 125, '139行业产业表.xlsx'),
    (126, 'IND_126', '三产', 'TERTIARY', '租赁和商务服务业', 'category', NULL, TRUE, TRUE, TRUE, 126, '139行业产业表.xlsx'),
    (127, 'IND_127', '三产', 'TERTIARY', '其中：租赁业', 'sub_item', 'IND_126', FALSE, FALSE, TRUE, 127, '139行业产业表.xlsx'),
    (128, 'IND_128', '三产', 'TERTIARY', '公共服务及管理组织', 'category', NULL, TRUE, TRUE, TRUE, 128, '139行业产业表.xlsx'),
    (129, 'IND_129', '三产', 'TERTIARY', '1.科学研究和技术服务业', 'category', 'IND_128', TRUE, TRUE, TRUE, 129, '139行业产业表.xlsx'),
    (130, 'IND_130', '三产', 'TERTIARY', '其中：地质勘查', 'sub_item', 'IND_129', FALSE, FALSE, TRUE, 130, '139行业产业表.xlsx'),
    (131, 'IND_131', '三产', 'TERTIARY', '其中：科技推广和应用服务业', 'sub_item', 'IND_129', FALSE, FALSE, TRUE, 131, '139行业产业表.xlsx'),
    (132, 'IND_132', '三产', 'TERTIARY', '2.水利、环境和公共设施管理业', 'category', 'IND_128', TRUE, TRUE, TRUE, 132, '139行业产业表.xlsx'),
    (133, 'IND_133', '三产', 'TERTIARY', '其中：水利管理业', 'sub_item', 'IND_132', FALSE, FALSE, TRUE, 133, '139行业产业表.xlsx'),
    (134, 'IND_134', '三产', 'TERTIARY', '其中：公共照明', 'sub_item', 'IND_132', FALSE, FALSE, TRUE, 134, '139行业产业表.xlsx'),
    (135, 'IND_135', '三产', 'TERTIARY', '3.居民服务、修理和其他服务业', 'category', 'IND_128', TRUE, TRUE, TRUE, 135, '139行业产业表.xlsx'),
    (136, 'IND_136', '三产', 'TERTIARY', '4.教育、文化、体育和娱乐业', 'category', 'IND_128', TRUE, TRUE, TRUE, 136, '139行业产业表.xlsx'),
    (137, 'IND_137', '三产', 'TERTIARY', '其中：教育', 'sub_item', 'IND_136', FALSE, FALSE, TRUE, 137, '139行业产业表.xlsx'),
    (138, 'IND_138', '三产', 'TERTIARY', '5.卫生和社会工作', 'category', 'IND_128', TRUE, TRUE, TRUE, 138, '139行业产业表.xlsx'),
    (139, 'IND_139', '三产', 'TERTIARY', '6.公共管理和社会组织、国际组织', 'category', 'IND_128', TRUE, TRUE, TRUE, 139, '139行业产业表.xlsx')
ON CONFLICT (industry_code) DO UPDATE SET source_no=EXCLUDED.source_no, industry_group=EXCLUDED.industry_group, industry_group_code=EXCLUDED.industry_group_code, industry_name=EXCLUDED.industry_name, node_type=EXCLUDED.node_type, parent_code=EXCLUDED.parent_code, selectable=EXCLUDED.selectable, aggregatable=EXCLUDED.aggregatable, direct_input_allowed=EXCLUDED.direct_input_allowed, sort_order=EXCLUDED.sort_order, source_version=EXCLUDED.source_version, updated_at=now();

COMMIT;


-- ===== 004_industry_hierarchy.sql =====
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

-- ===== 006_industry_sector_overrides.sql =====
-- 139 行表中存在跨父级产业归属的小类，不能由 parent_code 递归继承产业。
BEGIN;
SET search_path TO power_analysis, public;
UPDATE dim_industry
SET sector_code = 'IND_005', updated_at = now()
WHERE industry_code IN ('IND_019', 'IND_020', 'IND_089');
COMMIT;

-- ===== 003_seed_regions.sql =====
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

-- ===== seed-prototype-cities.sql =====
-- 从结构贡献分解工具_单文件版.html 的 CITY_MAP 整理出的固定市级字典。
-- 原型未提供市级行政编码，先使用稳定的 BIZ-CITY 编码，待正式编码确认后替换。
BEGIN;
SET search_path TO power_analysis, public;
INSERT INTO dim_region (region_code,region_name,short_name,region_type,parent_region_code,admin_code,is_custom,hierarchy_level,sort_order,active,metadata)
VALUES
    ('BIZ-CITY-000011', '朝阳', '朝阳', 'city', '110000', NULL, TRUE, 2, 1000, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000012', '海淀', '海淀', 'city', '110000', NULL, TRUE, 2, 1001, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000013', '丰台', '丰台', 'city', '110000', NULL, TRUE, 2, 1002, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000014', '东城', '东城', 'city', '110000', NULL, TRUE, 2, 1003, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000015', '西城', '西城', 'city', '110000', NULL, TRUE, 2, 1004, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000016', '通州', '通州', 'city', '110000', NULL, TRUE, 2, 1005, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000017', '昌平', '昌平', 'city', '110000', NULL, TRUE, 2, 1006, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000018', '大兴', '大兴', 'city', '110000', NULL, TRUE, 2, 1007, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000019', '顺义', '顺义', 'city', '110000', NULL, TRUE, 2, 1008, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000020', '房山', '房山', 'city', '110000', NULL, TRUE, 2, 1009, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000021', '滨海新区', '滨海新区', 'city', '120000', NULL, TRUE, 2, 1010, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000022', '和平', '和平', 'city', '120000', NULL, TRUE, 2, 1011, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000023', '河西', '河西', 'city', '120000', NULL, TRUE, 2, 1012, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000024', '南开', '南开', 'city', '120000', NULL, TRUE, 2, 1013, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000025', '东丽', '东丽', 'city', '120000', NULL, TRUE, 2, 1014, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000026', '西青', '西青', 'city', '120000', NULL, TRUE, 2, 1015, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000027', '津南', '津南', 'city', '120000', NULL, TRUE, 2, 1016, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000028', '北辰', '北辰', 'city', '120000', NULL, TRUE, 2, 1017, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000029', '武清', '武清', 'city', '120000', NULL, TRUE, 2, 1018, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000030', '宝坻', '宝坻', 'city', '120000', NULL, TRUE, 2, 1019, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000031', '石家庄', '石家庄', 'city', '130000', NULL, TRUE, 2, 1020, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000032', '保定', '保定', 'city', '130000', NULL, TRUE, 2, 1021, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000033', '邯郸', '邯郸', 'city', '130000', NULL, TRUE, 2, 1022, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000034', '邢台', '邢台', 'city', '130000', NULL, TRUE, 2, 1023, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000035', '沧州', '沧州', 'city', '130000', NULL, TRUE, 2, 1024, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000036', '衡水', '衡水', 'city', '130000', NULL, TRUE, 2, 1025, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000001', '唐山', '唐山', 'city', 'BIZ-REG-000001', NULL, TRUE, 2, 1026, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000003', '张家口', '张家口', 'city', 'BIZ-REG-000001', NULL, TRUE, 2, 1027, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000004', '承德', '承德', 'city', 'BIZ-REG-000001', NULL, TRUE, 2, 1028, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000002', '秦皇岛', '秦皇岛', 'city', 'BIZ-REG-000001', NULL, TRUE, 2, 1029, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000005', '廊坊', '廊坊', 'city', 'BIZ-REG-000001', NULL, TRUE, 2, 1030, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000037', '太原', '太原', 'city', '140000', NULL, TRUE, 2, 1031, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000038', '大同', '大同', 'city', '140000', NULL, TRUE, 2, 1032, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000039', '朔州', '朔州', 'city', '140000', NULL, TRUE, 2, 1033, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000040', '忻州', '忻州', 'city', '140000', NULL, TRUE, 2, 1034, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000041', '阳泉', '阳泉', 'city', '140000', NULL, TRUE, 2, 1035, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000042', '吕梁', '吕梁', 'city', '140000', NULL, TRUE, 2, 1036, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000043', '晋中', '晋中', 'city', '140000', NULL, TRUE, 2, 1037, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000044', '长治', '长治', 'city', '140000', NULL, TRUE, 2, 1038, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000045', '晋城', '晋城', 'city', '140000', NULL, TRUE, 2, 1039, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000046', '临汾', '临汾', 'city', '140000', NULL, TRUE, 2, 1040, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000047', '运城', '运城', 'city', '140000', NULL, TRUE, 2, 1041, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000048', '济南', '济南', 'city', '370000', NULL, TRUE, 2, 1042, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000049', '青岛', '青岛', 'city', '370000', NULL, TRUE, 2, 1043, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000050', '淄博', '淄博', 'city', '370000', NULL, TRUE, 2, 1044, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000051', '枣庄', '枣庄', 'city', '370000', NULL, TRUE, 2, 1045, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000052', '东营', '东营', 'city', '370000', NULL, TRUE, 2, 1046, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000053', '烟台', '烟台', 'city', '370000', NULL, TRUE, 2, 1047, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000054', '潍坊', '潍坊', 'city', '370000', NULL, TRUE, 2, 1048, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000055', '济宁', '济宁', 'city', '370000', NULL, TRUE, 2, 1049, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000056', '泰安', '泰安', 'city', '370000', NULL, TRUE, 2, 1050, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000057', '威海', '威海', 'city', '370000', NULL, TRUE, 2, 1051, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000058', '日照', '日照', 'city', '370000', NULL, TRUE, 2, 1052, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000059', '临沂', '临沂', 'city', '370000', NULL, TRUE, 2, 1053, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000060', '德州', '德州', 'city', '370000', NULL, TRUE, 2, 1054, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000061', '聊城', '聊城', 'city', '370000', NULL, TRUE, 2, 1055, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000062', '滨州', '滨州', 'city', '370000', NULL, TRUE, 2, 1056, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000063', '菏泽', '菏泽', 'city', '370000', NULL, TRUE, 2, 1057, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000064', '浦东', '浦东', 'city', '310000', NULL, TRUE, 2, 1058, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000065', '市区', '市区', 'city', '310000', NULL, TRUE, 2, 1059, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000066', '奉贤', '奉贤', 'city', '310000', NULL, TRUE, 2, 1060, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000067', '嘉定', '嘉定', 'city', '310000', NULL, TRUE, 2, 1061, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000068', '青浦', '青浦', 'city', '310000', NULL, TRUE, 2, 1062, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000069', '松江', '松江', 'city', '310000', NULL, TRUE, 2, 1063, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000070', '金山', '金山', 'city', '310000', NULL, TRUE, 2, 1064, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000071', '崇明', '崇明', 'city', '310000', NULL, TRUE, 2, 1065, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000072', '苏州', '苏州', 'city', '320000', NULL, TRUE, 2, 1066, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000073', '南京', '南京', 'city', '320000', NULL, TRUE, 2, 1067, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000074', '无锡', '无锡', 'city', '320000', NULL, TRUE, 2, 1068, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000075', '徐州', '徐州', 'city', '320000', NULL, TRUE, 2, 1069, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000076', '常州', '常州', 'city', '320000', NULL, TRUE, 2, 1070, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000077', '南通', '南通', 'city', '320000', NULL, TRUE, 2, 1071, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000078', '连云港', '连云港', 'city', '320000', NULL, TRUE, 2, 1072, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000079', '淮安', '淮安', 'city', '320000', NULL, TRUE, 2, 1073, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000080', '盐城', '盐城', 'city', '320000', NULL, TRUE, 2, 1074, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000081', '扬州', '扬州', 'city', '320000', NULL, TRUE, 2, 1075, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000082', '镇江', '镇江', 'city', '320000', NULL, TRUE, 2, 1076, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000083', '泰州', '泰州', 'city', '320000', NULL, TRUE, 2, 1077, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000084', '宿迁', '宿迁', 'city', '320000', NULL, TRUE, 2, 1078, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000085', '杭州', '杭州', 'city', '330000', NULL, TRUE, 2, 1079, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000086', '宁波', '宁波', 'city', '330000', NULL, TRUE, 2, 1080, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000087', '温州', '温州', 'city', '330000', NULL, TRUE, 2, 1081, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000088', '嘉兴', '嘉兴', 'city', '330000', NULL, TRUE, 2, 1082, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000089', '湖州', '湖州', 'city', '330000', NULL, TRUE, 2, 1083, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000090', '绍兴', '绍兴', 'city', '330000', NULL, TRUE, 2, 1084, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000091', '金华', '金华', 'city', '330000', NULL, TRUE, 2, 1085, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000092', '衢州', '衢州', 'city', '330000', NULL, TRUE, 2, 1086, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000093', '舟山', '舟山', 'city', '330000', NULL, TRUE, 2, 1087, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000094', '台州', '台州', 'city', '330000', NULL, TRUE, 2, 1088, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000095', '丽水', '丽水', 'city', '330000', NULL, TRUE, 2, 1089, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000096', '合肥', '合肥', 'city', '340000', NULL, TRUE, 2, 1090, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000097', '芜湖', '芜湖', 'city', '340000', NULL, TRUE, 2, 1091, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000098', '蚌埠', '蚌埠', 'city', '340000', NULL, TRUE, 2, 1092, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000099', '淮南', '淮南', 'city', '340000', NULL, TRUE, 2, 1093, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000100', '马鞍山', '马鞍山', 'city', '340000', NULL, TRUE, 2, 1094, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000101', '淮北', '淮北', 'city', '340000', NULL, TRUE, 2, 1095, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000102', '铜陵', '铜陵', 'city', '340000', NULL, TRUE, 2, 1096, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000103', '安庆', '安庆', 'city', '340000', NULL, TRUE, 2, 1097, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000104', '黄山', '黄山', 'city', '340000', NULL, TRUE, 2, 1098, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000105', '滁州', '滁州', 'city', '340000', NULL, TRUE, 2, 1099, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000106', '阜阳', '阜阳', 'city', '340000', NULL, TRUE, 2, 1100, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000107', '宿州', '宿州', 'city', '340000', NULL, TRUE, 2, 1101, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000108', '六安', '六安', 'city', '340000', NULL, TRUE, 2, 1102, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000109', '亳州', '亳州', 'city', '340000', NULL, TRUE, 2, 1103, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000110', '池州', '池州', 'city', '340000', NULL, TRUE, 2, 1104, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000111', '宣城', '宣城', 'city', '340000', NULL, TRUE, 2, 1105, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000112', '福州', '福州', 'city', '350000', NULL, TRUE, 2, 1106, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000113', '厦门', '厦门', 'city', '350000', NULL, TRUE, 2, 1107, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000114', '泉州', '泉州', 'city', '350000', NULL, TRUE, 2, 1108, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000115', '莆田', '莆田', 'city', '350000', NULL, TRUE, 2, 1109, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000116', '三明', '三明', 'city', '350000', NULL, TRUE, 2, 1110, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000117', '漳州', '漳州', 'city', '350000', NULL, TRUE, 2, 1111, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000118', '南平', '南平', 'city', '350000', NULL, TRUE, 2, 1112, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000119', '龙岩', '龙岩', 'city', '350000', NULL, TRUE, 2, 1113, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000120', '宁德', '宁德', 'city', '350000', NULL, TRUE, 2, 1114, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000121', '武汉', '武汉', 'city', '420000', NULL, TRUE, 2, 1115, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000122', '宜昌', '宜昌', 'city', '420000', NULL, TRUE, 2, 1116, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000123', '襄阳', '襄阳', 'city', '420000', NULL, TRUE, 2, 1117, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000124', '黄石', '黄石', 'city', '420000', NULL, TRUE, 2, 1118, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000125', '十堰', '十堰', 'city', '420000', NULL, TRUE, 2, 1119, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000126', '鄂州', '鄂州', 'city', '420000', NULL, TRUE, 2, 1120, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000127', '荆门', '荆门', 'city', '420000', NULL, TRUE, 2, 1121, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000128', '孝感', '孝感', 'city', '420000', NULL, TRUE, 2, 1122, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000129', '荆州', '荆州', 'city', '420000', NULL, TRUE, 2, 1123, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000130', '黄冈', '黄冈', 'city', '420000', NULL, TRUE, 2, 1124, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000131', '咸宁', '咸宁', 'city', '420000', NULL, TRUE, 2, 1125, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000132', '随州', '随州', 'city', '420000', NULL, TRUE, 2, 1126, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000133', '恩施', '恩施', 'city', '420000', NULL, TRUE, 2, 1127, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000134', '长沙', '长沙', 'city', '430000', NULL, TRUE, 2, 1128, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000135', '株洲', '株洲', 'city', '430000', NULL, TRUE, 2, 1129, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000136', '湘潭', '湘潭', 'city', '430000', NULL, TRUE, 2, 1130, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000137', '衡阳', '衡阳', 'city', '430000', NULL, TRUE, 2, 1131, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000138', '邵阳', '邵阳', 'city', '430000', NULL, TRUE, 2, 1132, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000139', '岳阳', '岳阳', 'city', '430000', NULL, TRUE, 2, 1133, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000140', '常德', '常德', 'city', '430000', NULL, TRUE, 2, 1134, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000141', '张家界', '张家界', 'city', '430000', NULL, TRUE, 2, 1135, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000142', '益阳', '益阳', 'city', '430000', NULL, TRUE, 2, 1136, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000143', '郴州', '郴州', 'city', '430000', NULL, TRUE, 2, 1137, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000144', '永州', '永州', 'city', '430000', NULL, TRUE, 2, 1138, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000145', '怀化', '怀化', 'city', '430000', NULL, TRUE, 2, 1139, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000146', '娄底', '娄底', 'city', '430000', NULL, TRUE, 2, 1140, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000147', '湘西', '湘西', 'city', '430000', NULL, TRUE, 2, 1141, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000148', '郑州', '郑州', 'city', '410000', NULL, TRUE, 2, 1142, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000149', '洛阳', '洛阳', 'city', '410000', NULL, TRUE, 2, 1143, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000150', '开封', '开封', 'city', '410000', NULL, TRUE, 2, 1144, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000151', '平顶山', '平顶山', 'city', '410000', NULL, TRUE, 2, 1145, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000152', '安阳', '安阳', 'city', '410000', NULL, TRUE, 2, 1146, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000153', '鹤壁', '鹤壁', 'city', '410000', NULL, TRUE, 2, 1147, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000154', '新乡', '新乡', 'city', '410000', NULL, TRUE, 2, 1148, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000155', '焦作', '焦作', 'city', '410000', NULL, TRUE, 2, 1149, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000156', '濮阳', '濮阳', 'city', '410000', NULL, TRUE, 2, 1150, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000157', '许昌', '许昌', 'city', '410000', NULL, TRUE, 2, 1151, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000158', '漯河', '漯河', 'city', '410000', NULL, TRUE, 2, 1152, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000159', '三门峡', '三门峡', 'city', '410000', NULL, TRUE, 2, 1153, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000160', '南阳', '南阳', 'city', '410000', NULL, TRUE, 2, 1154, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000161', '商丘', '商丘', 'city', '410000', NULL, TRUE, 2, 1155, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000162', '信阳', '信阳', 'city', '410000', NULL, TRUE, 2, 1156, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000163', '周口', '周口', 'city', '410000', NULL, TRUE, 2, 1157, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000164', '驻马店', '驻马店', 'city', '410000', NULL, TRUE, 2, 1158, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000165', '南昌', '南昌', 'city', '360000', NULL, TRUE, 2, 1159, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000166', '赣州', '赣州', 'city', '360000', NULL, TRUE, 2, 1160, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000167', '九江', '九江', 'city', '360000', NULL, TRUE, 2, 1161, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000168', '景德镇', '景德镇', 'city', '360000', NULL, TRUE, 2, 1162, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000169', '萍乡', '萍乡', 'city', '360000', NULL, TRUE, 2, 1163, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000170', '新余', '新余', 'city', '360000', NULL, TRUE, 2, 1164, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000171', '鹰潭', '鹰潭', 'city', '360000', NULL, TRUE, 2, 1165, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000172', '吉安', '吉安', 'city', '360000', NULL, TRUE, 2, 1166, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000173', '宜春', '宜春', 'city', '360000', NULL, TRUE, 2, 1167, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000174', '抚州', '抚州', 'city', '360000', NULL, TRUE, 2, 1168, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000175', '上饶', '上饶', 'city', '360000', NULL, TRUE, 2, 1169, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000176', '成都', '成都', 'city', '510000', NULL, TRUE, 2, 1170, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000177', '绵阳', '绵阳', 'city', '510000', NULL, TRUE, 2, 1171, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000178', '德阳', '德阳', 'city', '510000', NULL, TRUE, 2, 1172, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000179', '自贡', '自贡', 'city', '510000', NULL, TRUE, 2, 1173, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000180', '攀枝花', '攀枝花', 'city', '510000', NULL, TRUE, 2, 1174, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000181', '泸州', '泸州', 'city', '510000', NULL, TRUE, 2, 1175, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000182', '广元', '广元', 'city', '510000', NULL, TRUE, 2, 1176, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000183', '遂宁', '遂宁', 'city', '510000', NULL, TRUE, 2, 1177, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000184', '内江', '内江', 'city', '510000', NULL, TRUE, 2, 1178, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000185', '乐山', '乐山', 'city', '510000', NULL, TRUE, 2, 1179, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000186', '南充', '南充', 'city', '510000', NULL, TRUE, 2, 1180, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000187', '眉山', '眉山', 'city', '510000', NULL, TRUE, 2, 1181, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000188', '宜宾', '宜宾', 'city', '510000', NULL, TRUE, 2, 1182, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000189', '广安', '广安', 'city', '510000', NULL, TRUE, 2, 1183, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000190', '达州', '达州', 'city', '510000', NULL, TRUE, 2, 1184, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000191', '雅安', '雅安', 'city', '510000', NULL, TRUE, 2, 1185, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000192', '巴中', '巴中', 'city', '510000', NULL, TRUE, 2, 1186, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000193', '资阳', '资阳', 'city', '510000', NULL, TRUE, 2, 1187, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000194', '渝北', '渝北', 'city', '500000', NULL, TRUE, 2, 1188, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000195', '江北', '江北', 'city', '500000', NULL, TRUE, 2, 1189, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000196', '渝中', '渝中', 'city', '500000', NULL, TRUE, 2, 1190, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000197', '沙坪坝', '沙坪坝', 'city', '500000', NULL, TRUE, 2, 1191, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000198', '九龙坡', '九龙坡', 'city', '500000', NULL, TRUE, 2, 1192, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000199', '南岸', '南岸', 'city', '500000', NULL, TRUE, 2, 1193, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000200', '巴南', '巴南', 'city', '500000', NULL, TRUE, 2, 1194, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000201', '万州', '万州', 'city', '500000', NULL, TRUE, 2, 1195, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000202', '涪陵', '涪陵', 'city', '500000', NULL, TRUE, 2, 1196, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000203', '永川', '永川', 'city', '500000', NULL, TRUE, 2, 1197, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000204', '沈阳', '沈阳', 'city', '210000', NULL, TRUE, 2, 1198, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000205', '大连', '大连', 'city', '210000', NULL, TRUE, 2, 1199, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000206', '鞍山', '鞍山', 'city', '210000', NULL, TRUE, 2, 1200, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000207', '抚顺', '抚顺', 'city', '210000', NULL, TRUE, 2, 1201, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000208', '本溪', '本溪', 'city', '210000', NULL, TRUE, 2, 1202, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000209', '丹东', '丹东', 'city', '210000', NULL, TRUE, 2, 1203, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000210', '锦州', '锦州', 'city', '210000', NULL, TRUE, 2, 1204, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000211', '营口', '营口', 'city', '210000', NULL, TRUE, 2, 1205, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000212', '阜新', '阜新', 'city', '210000', NULL, TRUE, 2, 1206, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000213', '辽阳', '辽阳', 'city', '210000', NULL, TRUE, 2, 1207, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000214', '盘锦', '盘锦', 'city', '210000', NULL, TRUE, 2, 1208, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000215', '铁岭', '铁岭', 'city', '210000', NULL, TRUE, 2, 1209, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000216', '朝阳', '朝阳', 'city', '210000', NULL, TRUE, 2, 1210, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000217', '葫芦岛', '葫芦岛', 'city', '210000', NULL, TRUE, 2, 1211, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000218', '长春', '长春', 'city', '220000', NULL, TRUE, 2, 1212, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000219', '吉林', '吉林', 'city', '220000', NULL, TRUE, 2, 1213, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000220', '四平', '四平', 'city', '220000', NULL, TRUE, 2, 1214, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000221', '辽源', '辽源', 'city', '220000', NULL, TRUE, 2, 1215, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000222', '通化', '通化', 'city', '220000', NULL, TRUE, 2, 1216, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000223', '白山', '白山', 'city', '220000', NULL, TRUE, 2, 1217, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000224', '松原', '松原', 'city', '220000', NULL, TRUE, 2, 1218, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000225', '白城', '白城', 'city', '220000', NULL, TRUE, 2, 1219, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000226', '延边', '延边', 'city', '220000', NULL, TRUE, 2, 1220, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000227', '哈尔滨', '哈尔滨', 'city', '230000', NULL, TRUE, 2, 1221, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000228', '大庆', '大庆', 'city', '230000', NULL, TRUE, 2, 1222, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000229', '齐齐哈尔', '齐齐哈尔', 'city', '230000', NULL, TRUE, 2, 1223, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000230', '鸡西', '鸡西', 'city', '230000', NULL, TRUE, 2, 1224, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000231', '鹤岗', '鹤岗', 'city', '230000', NULL, TRUE, 2, 1225, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000232', '双鸭山', '双鸭山', 'city', '230000', NULL, TRUE, 2, 1226, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000233', '伊春', '伊春', 'city', '230000', NULL, TRUE, 2, 1227, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000234', '佳木斯', '佳木斯', 'city', '230000', NULL, TRUE, 2, 1228, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000235', '七台河', '七台河', 'city', '230000', NULL, TRUE, 2, 1229, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000236', '牡丹江', '牡丹江', 'city', '230000', NULL, TRUE, 2, 1230, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000237', '黑河', '黑河', 'city', '230000', NULL, TRUE, 2, 1231, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000238', '绥化', '绥化', 'city', '230000', NULL, TRUE, 2, 1232, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000006', '赤峰', '赤峰', 'city', 'BIZ-REG-000002', NULL, TRUE, 2, 1233, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000007', '通辽', '通辽', 'city', 'BIZ-REG-000002', NULL, TRUE, 2, 1234, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000008', '呼伦贝尔', '呼伦贝尔', 'city', 'BIZ-REG-000002', NULL, TRUE, 2, 1235, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000009', '兴安盟', '兴安盟', 'city', 'BIZ-REG-000002', NULL, TRUE, 2, 1236, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000010', '锡林郭勒', '锡林郭勒', 'city', 'BIZ-REG-000002', NULL, TRUE, 2, 1237, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000239', '西安', '西安', 'city', '610000', NULL, TRUE, 2, 1238, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000240', '榆林', '榆林', 'city', '610000', NULL, TRUE, 2, 1239, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000241', '咸阳', '咸阳', 'city', '610000', NULL, TRUE, 2, 1240, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000242', '宝鸡', '宝鸡', 'city', '610000', NULL, TRUE, 2, 1241, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000243', '渭南', '渭南', 'city', '610000', NULL, TRUE, 2, 1242, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000244', '延安', '延安', 'city', '610000', NULL, TRUE, 2, 1243, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000245', '铜川', '铜川', 'city', '610000', NULL, TRUE, 2, 1244, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000246', '汉中', '汉中', 'city', '610000', NULL, TRUE, 2, 1245, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000247', '安康', '安康', 'city', '610000', NULL, TRUE, 2, 1246, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000248', '商洛', '商洛', 'city', '610000', NULL, TRUE, 2, 1247, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000249', '兰州', '兰州', 'city', '620000', NULL, TRUE, 2, 1248, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000250', '酒泉', '酒泉', 'city', '620000', NULL, TRUE, 2, 1249, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000251', '嘉峪关', '嘉峪关', 'city', '620000', NULL, TRUE, 2, 1250, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000252', '金昌', '金昌', 'city', '620000', NULL, TRUE, 2, 1251, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000253', '白银', '白银', 'city', '620000', NULL, TRUE, 2, 1252, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000254', '天水', '天水', 'city', '620000', NULL, TRUE, 2, 1253, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000255', '武威', '武威', 'city', '620000', NULL, TRUE, 2, 1254, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000256', '张掖', '张掖', 'city', '620000', NULL, TRUE, 2, 1255, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000257', '平凉', '平凉', 'city', '620000', NULL, TRUE, 2, 1256, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000258', '庆阳', '庆阳', 'city', '620000', NULL, TRUE, 2, 1257, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000259', '定西', '定西', 'city', '620000', NULL, TRUE, 2, 1258, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000260', '陇南', '陇南', 'city', '620000', NULL, TRUE, 2, 1259, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000261', '西宁', '西宁', 'city', '630000', NULL, TRUE, 2, 1260, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000262', '海东', '海东', 'city', '630000', NULL, TRUE, 2, 1261, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000263', '海西', '海西', 'city', '630000', NULL, TRUE, 2, 1262, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000264', '海南', '海南', 'city', '630000', NULL, TRUE, 2, 1263, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000265', '海北', '海北', 'city', '630000', NULL, TRUE, 2, 1264, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000266', '黄南', '黄南', 'city', '630000', NULL, TRUE, 2, 1265, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000267', '果洛', '果洛', 'city', '630000', NULL, TRUE, 2, 1266, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000268', '玉树', '玉树', 'city', '630000', NULL, TRUE, 2, 1267, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000269', '银川', '银川', 'city', '640000', NULL, TRUE, 2, 1268, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000270', '石嘴山', '石嘴山', 'city', '640000', NULL, TRUE, 2, 1269, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000271', '吴忠', '吴忠', 'city', '640000', NULL, TRUE, 2, 1270, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000272', '固原', '固原', 'city', '640000', NULL, TRUE, 2, 1271, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000273', '中卫', '中卫', 'city', '640000', NULL, TRUE, 2, 1272, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000274', '乌鲁木齐', '乌鲁木齐', 'city', '650000', NULL, TRUE, 2, 1273, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000275', '昌吉', '昌吉', 'city', '650000', NULL, TRUE, 2, 1274, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000276', '哈密', '哈密', 'city', '650000', NULL, TRUE, 2, 1275, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000277', '克拉玛依', '克拉玛依', 'city', '650000', NULL, TRUE, 2, 1276, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000278', '吐鲁番', '吐鲁番', 'city', '650000', NULL, TRUE, 2, 1277, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000279', '伊犁', '伊犁', 'city', '650000', NULL, TRUE, 2, 1278, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000280', '阿克苏', '阿克苏', 'city', '650000', NULL, TRUE, 2, 1279, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000281', '喀什', '喀什', 'city', '650000', NULL, TRUE, 2, 1280, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000282', '巴州', '巴州', 'city', '650000', NULL, TRUE, 2, 1281, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000283', '和田', '和田', 'city', '650000', NULL, TRUE, 2, 1282, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000284', '拉萨', '拉萨', 'city', '540000', NULL, TRUE, 2, 1283, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000285', '日喀则', '日喀则', 'city', '540000', NULL, TRUE, 2, 1284, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000286', '昌都', '昌都', 'city', '540000', NULL, TRUE, 2, 1285, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000287', '林芝', '林芝', 'city', '540000', NULL, TRUE, 2, 1286, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000288', '山南', '山南', 'city', '540000', NULL, TRUE, 2, 1287, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000289', '那曲', '那曲', 'city', '540000', NULL, TRUE, 2, 1288, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}'),
    ('BIZ-CITY-000290', '阿里', '阿里', 'city', '540000', NULL, TRUE, 2, 1289, TRUE, '{"source":"prototype","note":"原型固定市级字典，待正式行政编码确认后映射"}')
ON CONFLICT (region_code) DO UPDATE SET region_name=EXCLUDED.region_name,short_name=EXCLUDED.short_name,parent_region_code=EXCLUDED.parent_region_code,hierarchy_level=2,sort_order=EXCLUDED.sort_order,active=TRUE,metadata=EXCLUDED.metadata,updated_at=now();
COMMIT;

-- ===== 005_load-query-indexes.sql =====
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

-- ===== 007_integrity_upgrade.sql =====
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

-- ===== 003_grants.sql =====
-- 连接到 structure_contribution 后执行。
-- structure_contribution_app 是部署账号，也是 install.sql 的执行账号。
GRANT USAGE ON SCHEMA power_analysis TO structure_contribution_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA power_analysis TO structure_contribution_app;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA power_analysis TO structure_contribution_app;
ALTER DEFAULT PRIVILEGES FOR ROLE structure_contribution_app IN SCHEMA power_analysis
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO structure_contribution_app;
ALTER DEFAULT PRIVILEGES FOR ROLE structure_contribution_app IN SCHEMA power_analysis
    GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO structure_contribution_app;
