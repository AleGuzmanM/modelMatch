-- =====================================================================
-- 03_carga_normalizada.sql
-- Puebla las 8 tablas del esquema final a partir de las tablas stg_.
--
-- Todo va en UNA transaccion: o se cargan las 8 tablas o ninguna.
-- Despues de cada grupo hay una consulta de verificacion y un SAVEPOINT.
-- Si un conteo no coincide con el esperado, se corre ROLLBACK en vez
-- de COMMIT y la base queda como estaba.
--
-- Antes hay que correr: el notebook 01 y los scripts 01 y 02.
-- Las tablas deben estar vacias (02_esquema_normalizado.sql las recrea).
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1. CATALOGOS
-- ---------------------------------------------------------------------

-- developers: una fila por empresa. El pais pasa de texto a codigo ISO.
INSERT INTO developers (developer_name, developer_country)
SELECT
    developer,
    CASE developer_country
        WHEN 'USA'         THEN 'US'
        WHEN 'China'       THEN 'CN'
        WHEN 'France'      THEN 'FR'
        WHEN 'Canada'      THEN 'CA'
        WHEN 'UK'          THEN 'GB'
        WHEN 'Germany'     THEN 'DE'
        WHEN 'Israel'      THEN 'IL'
        WHEN 'Japan'       THEN 'JP'
        WHEN 'Russia'      THEN 'RU'
        WHEN 'South Korea' THEN 'KR'
        WHEN 'Switzerland' THEN 'CH'
        WHEN 'Unknown'     THEN NULL
    END
FROM stg_ai_models
GROUP BY developer, developer_country
ORDER BY developer;

-- providers: union de los proveedores de los dos CSV
-- (5 solo aparecen en el historial).
INSERT INTO providers (provider_name)
SELECT provider
FROM (
    SELECT provider FROM stg_ai_models
    UNION
    SELECT provider FROM stg_price_history
) todos
ORDER BY provider;

-- capabilities: las 12 columnas supports_* sin el prefijo.
INSERT INTO capabilities (capability_id, capability_name) VALUES
    (1,  'vision'),
    (2,  'function_calling'),
    (3,  'reasoning'),
    (4,  'prompt_caching'),
    (5,  'pdf_input'),
    (6,  'web_search'),
    (7,  'audio_input'),
    (8,  'audio_output'),
    (9,  'video_input'),
    (10, 'response_schema'),
    (11, 'computer_use'),
    (12, 'system_messages');

-- price_types: los 8 tipos de precio con su unidad.
INSERT INTO price_types (price_type_id, price_name, unit_of_measure) VALUES
    (1, 'input',             'per_1m_tokens'),
    (2, 'output',            'per_1m_tokens'),
    (3, 'cached_input',      'per_1m_tokens'),
    (4, 'batch_input',       'per_1m_tokens'),
    (5, 'batch_output',      'per_1m_tokens'),
    (6, 'image',             'per_image'),
    (7, 'input_per_second',  'per_second'),
    (8, 'output_per_second', 'per_second');

-- Verificacion de catalogos
SELECT 'developers' AS tabla, COUNT(*) AS filas, 51 AS esperado FROM developers
UNION ALL
SELECT 'providers', COUNT(*), 138 FROM providers
UNION ALL
SELECT 'capabilities', COUNT(*), 12 FROM capabilities
UNION ALL
SELECT 'price_types', COUNT(*), 8 FROM price_types
UNION ALL
SELECT 'developers sin pais (solo Other)', COUNT(*), 1 FROM developers WHERE developer_country IS NULL;

SAVEPOINT catalogos_cargados;


-- ---------------------------------------------------------------------
-- 2. TABLA CENTRAL: models
-- ---------------------------------------------------------------------

-- 2.1 Los 4,403 modelos del catalogo actual.
INSERT INTO models (model_id, model_name, developer_id, provider_id, mode,
                    in_current_catalog, max_input_tokens, max_output_tokens,
                    deprecation_date, first_listed_week, source_url)
SELECT
    s.model_id,
    s.model_name,
    d.developer_id,
    p.provider_id,
    s.mode,
    TRUE,
    s.max_input_tokens::integer,
    s.max_output_tokens::integer,
    s.deprecation_date::date,
    s.first_listed_week::date,
    s.source_url
FROM stg_ai_models s
JOIN developers d ON d.developer_name = s.developer
JOIN providers  p ON p.provider_name  = s.provider;

-- 2.2 Los 762 modelos retirados: estan en el historial y no en el catalogo.
--     Se toman los datos de su ultima semana (ROW_NUMBER = 1).
WITH ultima_semana AS (
    SELECT
        h.model_id,
        h.model_name,
        h.developer,
        h.provider,
        h.mode,
        ROW_NUMBER() OVER (
            PARTITION BY h.model_id
            ORDER BY h.week_start::date DESC
        ) AS orden
    FROM stg_price_history h
    WHERE NOT EXISTS (
        SELECT 1 FROM stg_ai_models s WHERE s.model_id = h.model_id
    )
)
INSERT INTO models (model_id, model_name, developer_id, provider_id, mode, in_current_catalog)
SELECT
    u.model_id,
    u.model_name,
    d.developer_id,
    p.provider_id,
    u.mode,
    FALSE
FROM ultima_semana u
JOIN developers d ON d.developer_name = u.developer
JOIN providers  p ON p.provider_name  = u.provider
WHERE u.orden = 1;

-- Verificacion de models
SELECT 'models del catalogo' AS tabla, COUNT(*) AS filas, 4403 AS esperado
FROM models WHERE in_current_catalog
UNION ALL
SELECT 'models retirados', COUNT(*), 762
FROM models WHERE NOT in_current_catalog
UNION ALL
SELECT 'models total', COUNT(*), 5165
FROM models;

SAVEPOINT modelos_cargados;


-- ---------------------------------------------------------------------
-- 3. RELACIONES Y HECHOS
-- ---------------------------------------------------------------------

-- 3.1 model_capabilities: cada modelo se cruza con las 12 capacidades
--     y solo se queda la fila si la columna supports_* vale 'True'.
INSERT INTO model_capabilities (model_id, capability_id)
SELECT s.model_id, c.capability_id
FROM stg_ai_models s
CROSS JOIN capabilities c
WHERE CASE c.capability_name
          WHEN 'vision'           THEN s.supports_vision
          WHEN 'function_calling' THEN s.supports_function_calling
          WHEN 'reasoning'        THEN s.supports_reasoning
          WHEN 'prompt_caching'   THEN s.supports_prompt_caching
          WHEN 'pdf_input'        THEN s.supports_pdf_input
          WHEN 'web_search'       THEN s.supports_web_search
          WHEN 'audio_input'      THEN s.supports_audio_input
          WHEN 'audio_output'     THEN s.supports_audio_output
          WHEN 'video_input'      THEN s.supports_video_input
          WHEN 'response_schema'  THEN s.supports_response_schema
          WHEN 'computer_use'     THEN s.supports_computer_use
          WHEN 'system_messages'  THEN s.supports_system_messages
      END = 'True';

-- 3.2 model_prices: cada modelo se cruza con los 8 tipos de precio
--     y solo se guarda el precio si la celda no esta vacia.
--     El texto se convierte directo a numeric, sin pasar por float.
INSERT INTO model_prices (model_id, price_type_id, amount_usd)
SELECT precios.model_id, precios.price_type_id, precios.amount_text::numeric(24,18)
FROM (
    SELECT
        s.model_id,
        t.price_type_id,
        CASE t.price_name
            WHEN 'input'             THEN s.input_price_per_1m_tokens
            WHEN 'output'            THEN s.output_price_per_1m_tokens
            WHEN 'cached_input'      THEN s.cached_input_price_per_1m_tokens
            WHEN 'batch_input'       THEN s.batch_input_price_per_1m_tokens
            WHEN 'batch_output'      THEN s.batch_output_price_per_1m_tokens
            WHEN 'image'             THEN s.price_per_image
            WHEN 'input_per_second'  THEN s.input_price_per_second
            WHEN 'output_per_second' THEN s.output_price_per_second
        END AS amount_text
    FROM stg_ai_models s
    CROSS JOIN price_types t
) precios
WHERE precios.amount_text IS NOT NULL;

-- 3.3 price_history_weekly: solo lo que cambia por semana.
INSERT INTO price_history_weekly (model_id, week_start, input_price_per_1m_tokens,
                                  output_price_per_1m_tokens, max_input_tokens)
SELECT
    h.model_id,
    h.week_start::date,
    h.input_price_per_1m_tokens::numeric(24,18),
    h.output_price_per_1m_tokens::numeric(24,18),
    h.max_input_tokens::integer
FROM stg_price_history h;


-- ---------------------------------------------------------------------
-- 4. VERIFICACION FINAL
--    Las columnas filas y esperado deben ser iguales en todos los renglones.
-- ---------------------------------------------------------------------
SELECT 'developers' AS tabla, COUNT(*) AS filas, 51 AS esperado FROM developers
UNION ALL
SELECT 'providers', COUNT(*), 138 FROM providers
UNION ALL
SELECT 'capabilities', COUNT(*), 12 FROM capabilities
UNION ALL
SELECT 'price_types', COUNT(*), 8 FROM price_types
UNION ALL
SELECT 'models', COUNT(*), 5165 FROM models
UNION ALL
SELECT 'model_capabilities', COUNT(*), 11836 FROM model_capabilities
UNION ALL
SELECT 'model_prices', COUNT(*), 10159 FROM model_prices
UNION ALL
SELECT 'price_history_weekly', COUNT(*), 167787 FROM price_history_weekly;

-- Si todos los conteos coinciden:
COMMIT;

-- Si alguno NO coincide, en lugar del COMMIT se corre:
-- ROLLBACK;


-- =====================================================================
-- DEMOSTRACION DE SAVEPOINT Y ROLLBACK TO
-- Se corre sentencia por sentencia, despues de la carga.
-- Intenta guardar un precio negativo, que viola el CHECK de model_prices.
-- =====================================================================

BEGIN;

SAVEPOINT antes_de_la_prueba;

-- Esta sentencia falla: chk_model_prices_amount no acepta negativos.
INSERT INTO model_prices (model_id, price_type_id, amount_usd)
VALUES ('gpt-4o', 6, -1);

-- Despues del error la transaccion queda abortada.
-- Con ROLLBACK TO se regresa al punto guardado sin perder la transaccion.
ROLLBACK TO antes_de_la_prueba;

-- La tabla sigue con sus 10,159 filas.
SELECT COUNT(*) AS filas FROM model_prices;

COMMIT;
