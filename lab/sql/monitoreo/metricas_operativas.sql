-- =====================================================================
-- metricas_operativas.sql
-- Consultas para el dashboard OPERATIVO de Grafana.
-- =====================================================================


-- =====================================================================
-- 1. QUERY RESPONSE TIME
-- =====================================================================

-- O1. Consultas activas y cuanto llevan corriendo (panel: Table)
SELECT
    pid,
    usename                                                         AS usuario,
    application_name                                                AS aplicacion,
    ROUND(EXTRACT(EPOCH FROM (now() - query_start))::numeric, 1)    AS segundos,
    wait_event_type                                                 AS esperando,
    query                                                           AS consulta
FROM pg_stat_activity
WHERE state = 'active'
  AND pid <> pg_backend_pid()
ORDER BY segundos DESC;

-- O2. Consultas que llevan mas de 30 segundos (panel: Stat)
SELECT COUNT(*) AS consultas_lentas
FROM pg_stat_activity
WHERE state = 'active'
  AND pid <> pg_backend_pid()
  AND now() - query_start > interval '30 seconds';


-- =====================================================================
-- 2. CONNECTION POOL USAGE
-- =====================================================================

-- O3. Conexiones por estado (panel: Pie chart)
SELECT COALESCE(state, 'sin estado') AS estado, COUNT(*) AS total
FROM pg_stat_activity
WHERE datname IS NOT NULL
GROUP BY state
ORDER BY total DESC;

-- O4. Porcentaje de uso del maximo de conexiones (panel: Gauge)
SELECT ROUND(100.0 * COUNT(*) / current_setting('max_connections')::int, 2) AS pct_uso
FROM pg_stat_activity;


-- =====================================================================
-- 3. CONNECTIONS
-- =====================================================================

-- O5. Conexiones por usuario y aplicacion (panel: Table)
--     Aqui se distinguen grafana_user, app_user, etl_user y dba_user.
SELECT usename AS usuario, application_name AS aplicacion, COUNT(*) AS conexiones
FROM pg_stat_activity
WHERE datname IS NOT NULL
GROUP BY usename, application_name
ORDER BY conexiones DESC;


-- =====================================================================
-- 4. MEMORY USAGE
-- =====================================================================

-- O6. Cache hit ratio: debe ser mayor a 99% (panel: Gauge)
SELECT ROUND(100.0 * blks_hit / NULLIF(blks_hit + blks_read, 0), 2) AS cache_hit_pct
FROM pg_stat_database
WHERE datname = current_database();

-- O7. Archivos temporales: consultas que no cupieron en memoria (panel: Stat)
SELECT temp_files AS archivos_temporales, temp_bytes AS bytes_temporales
FROM pg_stat_database
WHERE datname = current_database();


-- =====================================================================
-- 5. TRANSACTIONS
-- =====================================================================

-- O8. Commits, rollbacks y porcentaje de rollbacks (panel: Stat)
SELECT
    xact_commit                                                              AS commits,
    xact_rollback                                                            AS rollbacks,
    ROUND(100.0 * xact_rollback / NULLIF(xact_commit + xact_rollback, 0), 2) AS pct_rollback
FROM pg_stat_database
WHERE datname = current_database();


-- =====================================================================
-- 6. LOCKS
-- =====================================================================

-- O9. Deadlocks acumulados (panel: Stat)
SELECT deadlocks
FROM pg_stat_database
WHERE datname = current_database();

-- O10. Consultas bloqueadas y quien las bloquea (panel: Table)
SELECT
    bloqueada.pid     AS pid_bloqueada,
    bloqueada.usename AS usuario_bloqueado,
    bloqueadora.pid   AS pid_bloqueadora,
    bloqueada.query   AS consulta_bloqueada
FROM pg_stat_activity bloqueada
JOIN pg_stat_activity bloqueadora
  ON bloqueadora.pid = ANY(pg_blocking_pids(bloqueada.pid));


-- =====================================================================
-- 7. DISK USAGE
-- =====================================================================

-- O11a. Tamano de la base de datos en bytes (panel: Stat, unidad bytes)
SELECT pg_database_size(current_database()) AS bytes_base;

-- O11b. Las tablas mas grandes (panel: Bar gauge, unidad bytes)
SELECT relname AS tabla, pg_total_relation_size(relid) AS bytes
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size(relid) DESC
LIMIT 10;

-- O12. Espacio que ocupan las tablas de cada tablespace
--      (panel: Bar gauge, unidad bytes)
--      ts_ai_models es el del proyecto. Se suma el tamano de las tablas
--      porque pg_tablespace_size pide permisos sobre el tablespace que
--      dba_user no tiene.
SELECT
    COALESCE(t.spcname, 'pg_default')    AS tablespace,
    SUM(pg_total_relation_size(c.oid))   AS bytes
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
LEFT JOIN pg_tablespace t ON c.reltablespace = t.oid
WHERE c.relkind = 'r'
  AND n.nspname = 'public'
GROUP BY 1
ORDER BY bytes DESC;

-- O13. Tuplas muertas y ultimo autovacuum (panel: Table)
SELECT
    relname         AS tabla,
    n_live_tup      AS tuplas_vivas,
    n_dead_tup      AS tuplas_muertas,
    last_autovacuum AS ultimo_autovacuum
FROM pg_stat_user_tables
ORDER BY n_dead_tup DESC
LIMIT 10;

-- O14. Lecturas completas contra lecturas por indice (panel: Table)
--      Muchos seq_scan en una tabla grande indican que falta un indice.
SELECT
    relname      AS tabla,
    seq_scan     AS lecturas_completas,
    idx_scan     AS lecturas_por_indice,
    seq_tup_read AS filas_leidas_sin_indice
FROM pg_stat_user_tables
ORDER BY seq_tup_read DESC
LIMIT 10;