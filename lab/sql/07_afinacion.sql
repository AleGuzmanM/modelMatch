-- =====================================================================
-- 07_afinacion.sql
-- =====================================================================

-- =====================================================================
-- PARTE 0. Punto de partida: indices que ya existen
-- Las llaves primarias y los UNIQUE ya crearon su indice.
-- =====================================================================
-- relkind = 'i' filtra los indices dentro de pg_class
SELECT
    i.relname                                     AS indice,
    PG_SIZE_PRETTY(PG_TOTAL_RELATION_SIZE(i.oid)) AS tamanio
FROM pg_class i
JOIN pg_namespace n ON n.oid = i.relnamespace
WHERE i.relkind = 'i'
  AND n.nspname = 'public'
ORDER BY i.relname;

-- Para que se pueda repetir la practica desde cero
DROP INDEX IF EXISTS idx_price_history_week_start;
DROP INDEX IF EXISTS idx_models_developer_id;
DROP INDEX IF EXISTS idx_models_provider_id;
DROP INDEX IF EXISTS idx_model_capabilities_capability;
DROP INDEX IF EXISTS idx_models_catalog_mode;


-- =====================================================================
-- PARTE 1. ANTES: las consultas sin indices nuevos
-- =====================================================================

-- Consulta 1. Precios de una semana.
-- La llave primaria empieza por model_id, asi que no ayuda a filtrar
-- solo por fecha.
EXPLAIN ANALYZE
SELECT h.model_id, h.input_price_per_1m_tokens, h.output_price_per_1m_tokens
FROM price_history_weekly h
WHERE h.week_start = '2026-09-28';

-- Consulta 2. Precio promedio por semana en un rango de fechas.
EXPLAIN ANALYZE
SELECT h.week_start, AVG(h.input_price_per_1m_tokens) AS precio_promedio
FROM price_history_weekly h
WHERE h.week_start >= '2026-07-01'
  AND h.week_start <  '2026-10-01'
GROUP BY h.week_start
ORDER BY h.week_start;

-- Consulta 3. Modelos de un desarrollador con su precio actual.
EXPLAIN ANALYZE
SELECT m.model_id, mp.amount_usd
FROM developers d
JOIN models m        ON m.developer_id = d.developer_id
JOIN model_prices mp ON mp.model_id = m.model_id
WHERE d.developer_name = 'Mistral AI'
  AND mp.price_type_id = 1;

-- Consulta 4. Modelos por proveedor.
EXPLAIN ANALYZE
SELECT p.provider_name, COUNT(*) AS modelos
FROM providers p
JOIN models m ON m.provider_id = p.provider_id
WHERE p.provider_name = 'fireworks_ai'
GROUP BY p.provider_name;

-- Consulta 5. Modelos que tienen una capacidad (busqueda por igualdad).
-- La llave primaria empieza por model_id, no por capability_id.
EXPLAIN ANALYZE
SELECT mc.model_id
FROM model_capabilities mc
WHERE mc.capability_id = 11;

-- Consulta 6. Modelos vigentes de un tipo poco comun.
-- Es el filtro que usa la pagina web: solo modelos del catalogo actual.
EXPLAIN ANALYZE
SELECT m.model_id, m.max_input_tokens
FROM models m
WHERE m.in_current_catalog
  AND m.mode = 'rerank';

-- Consulta 7. Historial de un modelo.
-- Esta ya debe usar el indice de la llave primaria (model_id, week_start):
-- no necesita un indice nuevo.
EXPLAIN ANALYZE
SELECT h.week_start, h.input_price_per_1m_tokens
FROM price_history_weekly h
WHERE h.model_id = 'gpt-4o'
ORDER BY h.week_start;


-- =====================================================================
-- PARTE 2. INDICES
-- =====================================================================

-- B-TREE (el tipo por defecto): sirve para igualdad, rangos y ORDER BY.
-- Consultas 1 y 2.
CREATE INDEX idx_price_history_week_start ON price_history_weekly (week_start);

-- B-TREE sobre las llaves foraneas de models. Consultas 3 y 4.
CREATE INDEX idx_models_developer_id ON models (developer_id);
CREATE INDEX idx_models_provider_id  ON models (provider_id);

-- HASH: solo sirve para igualdad, que es como siempre se busca
-- una capacidad. Consulta 5.
CREATE INDEX idx_model_capabilities_capability ON model_capabilities USING HASH (capability_id);

-- Indice parcial: es un B-TREE normal con un WHERE. Solo guarda las
-- filas de los modelos vigentes, asi que es mas chico y solo se usa
-- cuando la consulta tambien filtra por in_current_catalog. Consulta 6.
CREATE INDEX idx_models_catalog_mode ON models (mode) WHERE in_current_catalog;

-- Actualizar las estadisticas del planner despues de crear indices
ANALYZE price_history_weekly;
ANALYZE models;
ANALYZE model_capabilities;


-- =====================================================================
-- PARTE 3. DESPUES: las mismas consultas
-- =====================================================================

-- Consulta 1
EXPLAIN ANALYZE
SELECT h.model_id, h.input_price_per_1m_tokens, h.output_price_per_1m_tokens
FROM price_history_weekly h
WHERE h.week_start = '2026-09-28';

-- Consulta 2
EXPLAIN ANALYZE
SELECT h.week_start, AVG(h.input_price_per_1m_tokens) AS precio_promedio
FROM price_history_weekly h
WHERE h.week_start >= '2026-07-01'
  AND h.week_start <  '2026-10-01'
GROUP BY h.week_start
ORDER BY h.week_start;

-- Consulta 3
EXPLAIN ANALYZE
SELECT m.model_id, mp.amount_usd
FROM developers d
JOIN models m        ON m.developer_id = d.developer_id
JOIN model_prices mp ON mp.model_id = m.model_id
WHERE d.developer_name = 'Mistral AI'
  AND mp.price_type_id = 1;

-- Consulta 4
EXPLAIN ANALYZE
SELECT p.provider_name, COUNT(*) AS modelos
FROM providers p
JOIN models m ON m.provider_id = p.provider_id
WHERE p.provider_name = 'fireworks_ai'
GROUP BY p.provider_name;

-- Consulta 5
EXPLAIN ANALYZE
SELECT mc.model_id
FROM model_capabilities mc
WHERE mc.capability_id = 11;

-- Consulta 6
EXPLAIN ANALYZE
SELECT m.model_id, m.max_input_tokens
FROM models m
WHERE m.in_current_catalog
  AND m.mode = 'rerank';

-- Consulta 6b. La misma sin el filtro de catalogo: el indice parcial
-- NO se puede usar, porque la consulta pide filas que el indice no tiene.
EXPLAIN ANALYZE
SELECT m.model_id, m.max_input_tokens
FROM models m
WHERE m.mode = 'rerank';


-- =====================================================================
-- PARTE 4. Ejemplo de consulta mal escrita
-- Aplicar una funcion a la columna impide usar su indice.
-- =====================================================================

-- Sin optimizar: la funcion sobre week_start impide buscar por rango en el
-- indice. Medido: usa el indice recorriendolo completo y aplica la funcion
-- con un Filter a cada entrada (22.790 ms; con el rango son 8.643 ms)
EXPLAIN ANALYZE
SELECT COUNT(*)
FROM price_history_weekly
WHERE EXTRACT(YEAR FROM week_start) = 2026;

-- Optimizada: rango sobre la columna sin funcion
EXPLAIN ANALYZE
SELECT COUNT(*)
FROM price_history_weekly
WHERE week_start >= '2026-01-01'
  AND week_start <  '2027-01-01';


-- =====================================================================
-- PARTE 5. Mantenimiento
-- =====================================================================

-- Tuplas vivas y muertas, y ultimo vacuum y analyze de cada tabla
SELECT relname AS tabla, n_live_tup, n_dead_tup, last_vacuum, last_autovacuum, last_analyze
FROM pg_stat_user_tables
ORDER BY n_dead_tup DESC;

-- Limpia el espacio muerto y actualiza estadisticas. No bloquea a los usuarios.
VACUUM ANALYZE price_history_weekly;
VACUUM ANALYZE models;
VACUUM ANALYZE model_prices;
VACUUM ANALYZE model_capabilities;

-- Uso real de los indices: cuantas veces se leyo cada tabla completa
-- y cuantas por indice
SELECT relname AS tabla, seq_scan, idx_scan
FROM pg_stat_user_tables
ORDER BY relname;

-- Tamano de los indices nuevos: no son gratis
SELECT
    i.relname                                     AS indice,
    PG_SIZE_PRETTY(PG_TOTAL_RELATION_SIZE(i.oid)) AS tamanio
FROM pg_class i
WHERE i.relkind = 'i'
  AND i.relname LIKE 'idx_%'
ORDER BY PG_TOTAL_RELATION_SIZE(i.oid) DESC;