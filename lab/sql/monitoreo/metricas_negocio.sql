-- =====================================================================
-- metricas_negocio.sql
-- Consultas para el dashboard de NEGOCIO de Grafana.
-- =====================================================================


-- ---------------------------------------------------------------------
-- N1. Tamano del catalogo (panel: Stat, 4 valores)
-- ---------------------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM models WHERE in_current_catalog)     AS modelos_vigentes,
    (SELECT COUNT(*) FROM models WHERE NOT in_current_catalog) AS modelos_retirados,
    (SELECT COUNT(*) FROM developers)                          AS desarrolladores,
    (SELECT COUNT(*) FROM providers)                           AS proveedores;


-- ---------------------------------------------------------------------
-- N2. ¿Que desarrolladores tienen mas modelos? (panel: Bar chart)
-- ---------------------------------------------------------------------
SELECT d.developer_name AS desarrollador, COUNT(*) AS modelos
FROM models m
JOIN developers d ON d.developer_id = m.developer_id
WHERE m.in_current_catalog
GROUP BY d.developer_name
ORDER BY modelos DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- N3. ¿Que proveedores ofrecen mas modelos? (panel: Bar chart)
-- ---------------------------------------------------------------------
SELECT p.provider_name AS proveedor, COUNT(*) AS modelos
FROM models m
JOIN providers p ON p.provider_id = m.provider_id
WHERE m.in_current_catalog
GROUP BY p.provider_name
ORDER BY modelos DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- N4. ¿Como se reparte el catalogo por tipo de modelo? (panel: Pie chart)
-- ---------------------------------------------------------------------
SELECT mode AS tipo, COUNT(*) AS modelos
FROM models
WHERE in_current_catalog
GROUP BY mode
ORDER BY modelos DESC;


-- ---------------------------------------------------------------------
-- N5. ¿De que paises son los desarrolladores? (panel: Bar chart)
-- ---------------------------------------------------------------------
SELECT
    COALESCE(d.developer_country, 'Desconocido')                AS pais,
    COUNT(*)                                                    AS modelos,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)          AS pct_del_total
FROM models m
JOIN developers d ON d.developer_id = m.developer_id
WHERE m.in_current_catalog
GROUP BY d.developer_country
ORDER BY modelos DESC;


-- ---------------------------------------------------------------------
-- N6. ¿Que porcentaje de los modelos tiene cada capacidad?
--     (panel: Bar gauge, unidad porcentaje)
-- ---------------------------------------------------------------------
SELECT
    c.capability_name                                           AS capacidad,
    COUNT(mc.model_id)                                          AS modelos,
    ROUND(100.0 * COUNT(mc.model_id)
          / (SELECT COUNT(*) FROM models WHERE in_current_catalog), 2) AS pct_de_modelos
FROM capabilities c
LEFT JOIN model_capabilities mc ON mc.capability_id = c.capability_id
GROUP BY c.capability_name
ORDER BY modelos DESC;


-- ---------------------------------------------------------------------
-- N7. ¿Cuanto cobran los principales desarrolladores por sus modelos
--     de chat? Precio de entrada minimo, promedio y maximo.
--     (panel: Table)
-- ---------------------------------------------------------------------
SELECT
    f.developer_name                              AS desarrollador,
    COUNT(*)                                      AS modelos,
    MIN(p.input_price_per_1m_tokens)              AS precio_minimo,
    ROUND(AVG(p.input_price_per_1m_tokens), 4)    AS precio_promedio,
    MAX(p.input_price_per_1m_tokens)              AS precio_maximo
FROM v_models_full f
JOIN v_current_prices p ON p.model_id = f.model_id
WHERE f.in_current_catalog
  AND f.mode = 'chat'
  AND p.input_price_per_1m_tokens > 0
GROUP BY f.developer_name
HAVING COUNT(*) >= 20
ORDER BY precio_promedio;


-- ---------------------------------------------------------------------
-- N8. ¿Como ha evolucionado el precio promedio de entrada y de salida?
--     (panel: Time series)
-- ---------------------------------------------------------------------
SELECT
    week_start::timestamp                         AS time,
    ROUND(AVG(input_price_per_1m_tokens), 4)      AS precio_promedio_entrada,
    ROUND(AVG(output_price_per_1m_tokens), 4)     AS precio_promedio_salida
FROM price_history_weekly
GROUP BY week_start
ORDER BY week_start;


-- ---------------------------------------------------------------------
-- N9. ¿Cuantos modelos bajaron y cuantos subieron de precio cada
--     semana, contra su semana anterior registrada? (panel: Time series)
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
    week_start::timestamp                               AS time,
    COUNT(*) FILTER (WHERE precio < precio_anterior)    AS modelos_que_bajaron,
    COUNT(*) FILTER (WHERE precio > precio_anterior)    AS modelos_que_subieron
FROM variacion
GROUP BY week_start
ORDER BY week_start;


-- ---------------------------------------------------------------------
-- N10. ¿Cual es el modelo de chat mas barato de cada proveedor?
--      (panel: Table)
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
SELECT provider_name AS proveedor, model_id AS modelo, precio_entrada
FROM ranking
WHERE lugar = 1
ORDER BY precio_entrada
LIMIT 20;


-- ---------------------------------------------------------------------
-- N11. Precio promedio de entrada con promedio movil de 4 semanas
--      (panel: Time series)
-- ---------------------------------------------------------------------
WITH promedio_semanal AS (
    SELECT week_start, AVG(input_price_per_1m_tokens) AS precio_promedio
    FROM price_history_weekly
    WHERE input_price_per_1m_tokens IS NOT NULL
    GROUP BY week_start
)
SELECT
    week_start::timestamp       AS time,
    ROUND(precio_promedio, 4)   AS precio_promedio,
    ROUND(AVG(precio_promedio) OVER (
        ORDER BY week_start
        ROWS BETWEEN 3 PRECEDING AND CURRENT ROW
    ), 4)                       AS promedio_movil_4_semanas
FROM promedio_semanal
ORDER BY week_start;


-- ---------------------------------------------------------------------
-- N12. ¿Cuantos modelos nuevos aparecen cada mes? (panel: Time series
--      en modo de barras)
-- ---------------------------------------------------------------------
SELECT
    DATE_TRUNC('month', first_listed_week)::timestamp AS time,
    COUNT(*)                                          AS modelos_nuevos
FROM models
WHERE in_current_catalog
  AND first_listed_week IS NOT NULL
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- N13. ¿Que desarrolladores han retirado mas modelos? (panel: Bar chart)
-- ---------------------------------------------------------------------
SELECT d.developer_name AS desarrollador, COUNT(*) AS modelos_retirados
FROM models m
JOIN developers d ON d.developer_id = m.developer_id
WHERE NOT m.in_current_catalog
GROUP BY d.developer_name
ORDER BY modelos_retirados DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- N14. Auditoria: precios del catalogo que no coinciden con la ultima
--      semana del historial (panel: Table). Se esperan 3 filas.
-- ---------------------------------------------------------------------
SELECT model_id AS modelo, catalog_input_price AS precio_catalogo,
       history_input_price AS precio_historial, last_week AS ultima_semana
FROM v_price_audit;