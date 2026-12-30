-- Add a separate fact table for monthly load values.
BEGIN;

CREATE TABLE IF NOT EXISTS power_analysis.fact_monthly_load (
    record_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stat_month      DATE NOT NULL CHECK (stat_month = date_trunc('month', stat_month)::date),
    region_code     VARCHAR(32) NOT NULL,
    industry_code   VARCHAR(32) NOT NULL,
    value           NUMERIC(24, 6) NOT NULL CHECK (value >= 0),
    unit            VARCHAR(32) NOT NULL CHECK (unit = 'MW'),
    batch_id        BIGINT NOT NULL,
    source_row_no   INTEGER,
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_monthly_load_region FOREIGN KEY (region_code) REFERENCES power_analysis.dim_region (region_code),
    CONSTRAINT fk_monthly_load_industry FOREIGN KEY (industry_code) REFERENCES power_analysis.dim_industry (industry_code),
    CONSTRAINT fk_monthly_load_batch FOREIGN KEY (batch_id) REFERENCES power_analysis.import_batch (batch_id),
    CONSTRAINT uq_monthly_load_business_key UNIQUE (stat_month, region_code, industry_code)
);

CREATE INDEX IF NOT EXISTS ix_monthly_load_month_region ON power_analysis.fact_monthly_load (stat_month, region_code);
CREATE INDEX IF NOT EXISTS ix_monthly_load_month_industry ON power_analysis.fact_monthly_load (stat_month, industry_code);
COMMENT ON TABLE power_analysis.fact_monthly_load IS 'Monthly maximum load facts; monthly values are not copied to daily rows';
GRANT SELECT, INSERT, UPDATE, DELETE ON power_analysis.fact_monthly_load TO structure_contribution_app;
GRANT USAGE, SELECT, UPDATE ON SEQUENCE power_analysis.fact_monthly_load_record_id_seq TO structure_contribution_app;

COMMIT;
