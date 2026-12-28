-- 统一行业和居民用电展示名称，保留原有编码和统计口径。
BEGIN;

UPDATE power_analysis.dim_industry
SET industry_name = CASE industry_code
    WHEN 'IND_006' THEN '城乡居民生活用电'
    WHEN 'IND_014' THEN '农、林、牧、渔业'
    WHEN 'IND_021' THEN '工业'
    WHEN 'IND_098' THEN '建筑业'
    WHEN 'IND_103' THEN '交通运输、仓储和邮政业'
    WHEN 'IND_115' THEN '信息传输、软件和信息技术服务业'
    WHEN 'IND_121' THEN '批发和零售业'
    WHEN 'IND_123' THEN '住宿和餐饮业'
    WHEN 'IND_124' THEN '金融业'
    WHEN 'IND_125' THEN '房地产业'
    WHEN 'IND_126' THEN '租赁和商务服务业'
    WHEN 'IND_128' THEN '公共服务及管理组织'
    ELSE industry_name
END,
updated_at = now()
WHERE industry_code IN (
    'IND_006', 'IND_014', 'IND_021', 'IND_098', 'IND_103', 'IND_115',
    'IND_121', 'IND_123', 'IND_124', 'IND_125', 'IND_126', 'IND_128'
);

COMMIT;
