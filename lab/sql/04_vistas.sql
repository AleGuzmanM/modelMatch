-- =====================================================================
-- 04_vistas.sql
-- Vistas para las consultas del dia a dia.
-- Es re-ejecutable: borra y vuelve a crear las vistas.
-- =====================================================================

DROP VIEW IF EXISTS v_price_audit;
DROP VIEW IF EXISTS v_latest_history;
DROP VIEW IF EXISTS v_current_prices;
DROP VIEW IF EXISTS v_models_full;


-- ---------------------------------------------------------------------
-- 1. v_models_full
--    Cada modelo con el nombre de su desarrollador y de su proveedor.
-- ---------------------------------------------------------------------
CREATE VIEW v_models_full AS
SELECT
    m.model_id,
    m.model_name,
    d.developer_name,
    d.developer_country,
    p.provider_name,
    m.mode,
    m.in_current_catalog,
    m.max_input_tokens,
    m.max_output_tokens,
    m.deprecation_date,
    m.first_listed_week,
    m.source_url
FROM models m
JOIN developers d ON d.developer_id = m.developer_id
JOIN providers  p ON p.provider_id  = m.provider_id;


-- ---------------------------------------------------------------------
-- 2. v_current_prices
--    Precio actual en columnas: una fila por modelo.
--    Solo aparecen los modelos que tienen al menos un precio.
-- ---------------------------------------------------------------------
CREATE VIEW v_current_prices AS
SELECT
    mp.model_id,
    MAX(CASE WHEN pt.price_name = 'input'             THEN mp.amount_usd END) AS input_price_per_1m_tokens,
    MAX(CASE WHEN pt.price_name = 'output'            THEN mp.amount_usd END) AS output_price_per_1m_tokens,
    MAX(CASE WHEN pt.price_name = 'cached_input'      THEN mp.amount_usd END) AS cached_input_price_per_1m_tokens,
    MAX(CASE WHEN pt.price_name = 'batch_input'       THEN mp.amount_usd END) AS batch_input_price_per_1m_tokens,
    MAX(CASE WHEN pt.price_name = 'batch_output'      THEN mp.amount_usd END) AS batch_output_price_per_1m_tokens,
    MAX(CASE WHEN pt.price_name = 'image'             THEN mp.amount_usd END) AS price_per_image,
    MAX(CASE WHEN pt.price_name = 'input_per_second'  THEN mp.amount_usd END) AS input_price_per_second,
    MAX(CASE WHEN pt.price_name = 'output_per_second' THEN mp.amount_usd END) AS output_price_per_second
FROM model_prices mp
JOIN price_types pt ON pt.price_type_id = mp.price_type_id
GROUP BY mp.model_id;


-- ---------------------------------------------------------------------
-- 3. v_latest_history
--    Ultima semana registrada de cada modelo.
-- ---------------------------------------------------------------------
CREATE VIEW v_latest_history AS
WITH historial_ordenado AS (
    SELECT
        h.model_id,
        h.week_start,
        h.input_price_per_1m_tokens,
        h.output_price_per_1m_tokens,
        h.max_input_tokens,
        ROW_NUMBER() OVER (
            PARTITION BY h.model_id
            ORDER BY h.week_start DESC
        ) AS row_num
    FROM price_history_weekly h
)
SELECT
    model_id,
    week_start AS last_week,
    input_price_per_1m_tokens,
    output_price_per_1m_tokens,
    max_input_tokens
FROM historial_ordenado
WHERE row_num = 1;


-- ---------------------------------------------------------------------
-- 4. v_price_audit
--    Modelos cuyo precio actual de entrada (catalogo) es distinto del
--    de su ultima semana en el historial. Se esperan 3 filas.
--    Regla: para el precio actual manda model_prices.
-- ---------------------------------------------------------------------
CREATE VIEW v_price_audit AS
SELECT
    c.model_id,
    c.input_price_per_1m_tokens AS catalog_input_price,
    l.input_price_per_1m_tokens AS history_input_price,
    l.last_week
FROM v_current_prices c
JOIN v_latest_history l ON l.model_id = c.model_id
WHERE c.input_price_per_1m_tokens IS NOT NULL
  AND l.input_price_per_1m_tokens IS NOT NULL
  AND c.input_price_per_1m_tokens <> l.input_price_per_1m_tokens;


-- ---------------------------------------------------------------------
-- Pruebas rapidas
-- ---------------------------------------------------------------------
SELECT * FROM v_models_full    WHERE model_id = 'gpt-4o';
SELECT * FROM v_current_prices WHERE model_id = 'gpt-4o';
SELECT * FROM v_latest_history WHERE model_id = 'gpt-4o';
SELECT * FROM v_price_audit;
