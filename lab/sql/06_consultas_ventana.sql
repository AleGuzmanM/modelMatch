-- =====================================================================
-- 06_consultas_ventana.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. LAG: ¿que modelos cambiaron de precio y cuanto?
--    Compara el precio de entrada de cada semana contra el de la
--    semana anterior registrada del mismo modelo.
-- ---------------------------------------------------------------------
WITH variacion AS (
    SELECT
        model_id,
        week_start,
        input_price_per_1m_tokens AS precio,
        LAG(input_price_per_1m_tokens) OVER (
            PARTITION BY model_id
            ORDER BY week_start
        ) AS precio_anterior,
        LAG(week_start) OVER (
            PARTITION BY model_id
            ORDER BY week_start
        ) AS semana_anterior
    FROM price_history_weekly
)
SELECT
    model_id,
    week_start                                                   AS semana,
    semana_anterior,
    week_start - semana_anterior                                 AS dias_entre_semanas,
    precio_anterior,
    precio,
    precio - precio_anterior                                     AS cambio,
    ROUND(100.0 * (precio - precio_anterior)
          / NULLIF(precio_anterior, 0), 2)                       AS cambio_pct
FROM variacion
WHERE precio <> precio_anterior
ORDER BY week_start DESC, cambio_pct
LIMIT 50;


-- ---------------------------------------------------------------------
-- 2. LAG + agregacion: ¿cuantos modelos bajaron y cuantos subieron
--    de precio cada semana?
-- ---------------------------------------------------------------------
WITH variacion AS (
    SELECT
        week_start,
        input_price_per_1m_tokens AS precio,
        LAG(input_price_per_1m_tokens) OVER (
            PARTITION BY model_id
            ORDER BY week_start
        ) AS precio_anterior
    FROM price_history_weekly
)
SELECT
    week_start                                          AS semana,
    COUNT(*) FILTER (WHERE precio < precio_anterior)    AS modelos_que_bajaron,
    COUNT(*) FILTER (WHERE precio > precio_anterior)    AS modelos_que_subieron
FROM variacion
GROUP BY week_start
ORDER BY week_start;


-- ---------------------------------------------------------------------
-- 3. RANK: ¿cuales son los 3 modelos de chat mas baratos de cada
--    proveedor?
--    Con RANK, los empates comparten lugar.
-- ---------------------------------------------------------------------
WITH ranking AS (
    SELECT
        f.provider_name,
        f.model_id,
        p.input_price_per_1m_tokens AS precio_entrada,
        RANK() OVER (
            PARTITION BY f.provider_name
            ORDER BY p.input_price_per_1m_tokens
        ) AS lugar
    FROM v_models_full f
    JOIN v_current_prices p ON p.model_id = f.model_id
    WHERE f.in_current_catalog
      AND f.mode = 'chat'
      AND p.input_price_per_1m_tokens > 0
)
SELECT provider_name AS proveedor, lugar, model_id, precio_entrada
FROM ranking
WHERE lugar <= 3
ORDER BY provider_name, lugar, model_id;


-- ---------------------------------------------------------------------
-- 4. AVG movil: ¿como evoluciona el precio promedio de entrada,
--    suavizado con un promedio movil de 4 semanas?
-- ---------------------------------------------------------------------
WITH promedio_semanal AS (
    SELECT
        week_start,
        AVG(input_price_per_1m_tokens) AS precio_promedio,
        COUNT(*)                       AS modelos
    FROM price_history_weekly
    WHERE input_price_per_1m_tokens IS NOT NULL
    GROUP BY week_start
)
SELECT
    week_start                  AS semana,
    modelos,
    ROUND(precio_promedio, 4)   AS precio_promedio,
    ROUND(AVG(precio_promedio) OVER (
        ORDER BY week_start
        ROWS BETWEEN 3 PRECEDING AND CURRENT ROW
    ), 4)                       AS promedio_movil_4_semanas
FROM promedio_semanal
ORDER BY week_start;


-- ---------------------------------------------------------------------
-- 5. DENSE_RANK: ¿que desarrolladores tienen mas modelos vigentes?
--    DENSE_RANK no deja huecos cuando hay empates.
-- ---------------------------------------------------------------------
SELECT
    d.developer_name                              AS desarrollador,
    COUNT(*)                                      AS modelos,
    DENSE_RANK() OVER (ORDER BY COUNT(*) DESC)    AS lugar
FROM models m
JOIN developers d ON d.developer_id = m.developer_id
WHERE m.in_current_catalog
GROUP BY d.developer_name
ORDER BY lugar, desarrollador
LIMIT 15;


-- ---------------------------------------------------------------------
-- 6. NTILE: ¿en que cuartil de precio cae cada modelo de chat?
--    Cuartil 1 = el 25% mas barato; cuartil 4 = el 25% mas caro.
-- ---------------------------------------------------------------------
WITH cuartiles AS (
    SELECT
        f.model_id,
        f.developer_name,
        p.input_price_per_1m_tokens AS precio_entrada,
        NTILE(4) OVER (ORDER BY p.input_price_per_1m_tokens) AS cuartil
    FROM v_models_full f
    JOIN v_current_prices p ON p.model_id = f.model_id
    WHERE f.in_current_catalog
      AND f.mode = 'chat'
      AND p.input_price_per_1m_tokens > 0
)
SELECT
    cuartil,
    COUNT(*)                     AS modelos,
    MIN(precio_entrada)          AS precio_minimo,
    MAX(precio_entrada)          AS precio_maximo
FROM cuartiles
GROUP BY cuartil
ORDER BY cuartil;


-- ---------------------------------------------------------------------
-- 7. FIRST_VALUE: ¿cuanto ha cambiado el precio de cada modelo desde
--    su primera semana registrada?
-- ---------------------------------------------------------------------
WITH primer_precio AS (
    SELECT
        model_id,
        week_start,
        input_price_per_1m_tokens AS precio,
        FIRST_VALUE(input_price_per_1m_tokens) OVER (
            PARTITION BY model_id
            ORDER BY week_start
        ) AS precio_inicial,
        ROW_NUMBER() OVER (
            PARTITION BY model_id
            ORDER BY week_start DESC
        ) AS orden
    FROM price_history_weekly
    WHERE input_price_per_1m_tokens IS NOT NULL
)
SELECT
    model_id,
    precio_inicial,
    precio                                             AS precio_ultimo,
    ROUND(100.0 * (precio - precio_inicial)
          / NULLIF(precio_inicial, 0), 2)              AS cambio_pct
FROM primer_precio
WHERE orden = 1
  AND precio <> precio_inicial
ORDER BY cambio_pct
LIMIT 20;


-- ---------------------------------------------------------------------
-- 8. SUM acumulado: ¿como ha crecido el catalogo mes a mes?
-- ---------------------------------------------------------------------
WITH nuevos_por_mes AS (
    SELECT
        DATE_TRUNC('month', first_listed_week)::date AS mes,
        COUNT(*)                                     AS modelos_nuevos
    FROM models
    WHERE in_current_catalog
      AND first_listed_week IS NOT NULL
    GROUP BY 1
)
SELECT
    mes,
    modelos_nuevos,
    SUM(modelos_nuevos) OVER (ORDER BY mes) AS modelos_acumulados
FROM nuevos_por_mes
ORDER BY mes;