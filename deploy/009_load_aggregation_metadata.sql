-- Keep load aggregation metadata aligned with the analysis service.
BEGIN;

ALTER TABLE power_analysis.dim_metric
    DROP CONSTRAINT IF EXISTS dim_metric_aggregation_type_check;
ALTER TABLE power_analysis.dim_metric
    ADD CONSTRAINT dim_metric_aggregation_type_check
    CHECK (aggregation_type IN ('SUM', 'MAX', 'AVG'));

UPDATE power_analysis.dim_metric
SET aggregation_type = 'AVG', updated_at = now()
WHERE metric_type = 'load';

COMMENT ON TABLE power_analysis.fact_load_15m IS '15-minute load facts with daily-average period aggregation';

COMMIT;
