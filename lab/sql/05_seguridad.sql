-- =====================================================================
-- 05_seguridad.sql
-- Roles y permisos del proyecto, con la estrategia de menor privilegio:
--   1. Hardening: quitar los permisos por defecto de PUBLIC
--   2. Roles por proposito
--   3. Usuarios finales que heredan un rol
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. HARDENING
--    Por defecto cualquier rol puede conectarse a la base y crear
--    objetos en el esquema public. Se quita.
-- ---------------------------------------------------------------------
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON DATABASE db_ai_models FROM PUBLIC;


-- ---------------------------------------------------------------------
-- 2. ROLES POR PROPOSITO
-- ---------------------------------------------------------------------

-- Solo lectura: dashboards, pagina web y lectura desde Spark
CREATE ROLE analista_ro;

-- Lectura y escritura: carga de datos
CREATE ROLE etl_rw;

-- Administracion de la aplicacion
CREATE ROLE dba_admin;


-- ---------------------------------------------------------------------
-- 3. PERMISOS
-- ---------------------------------------------------------------------

-- A. analista_ro: conectarse y consultar
GRANT CONNECT ON DATABASE db_ai_models TO analista_ro;
GRANT USAGE ON SCHEMA public TO analista_ro;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO analista_ro;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO analista_ro;

-- El analista no necesita los datos crudos: se le quitan las tablas stg_
REVOKE SELECT ON stg_ai_models     FROM analista_ro;
REVOKE SELECT ON stg_price_history FROM analista_ro;

-- B. etl_rw: leer y escribir datos, y crear tablas de carga
GRANT CONNECT ON DATABASE db_ai_models TO etl_rw;
GRANT USAGE, CREATE ON SCHEMA public TO etl_rw;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO etl_rw;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO etl_rw;
-- developers y providers tienen llave autoincremental: hace falta la secuencia
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO etl_rw;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE ON SEQUENCES TO etl_rw;

-- C. dba_admin: todo lo anterior mas TRUNCATE y TRIGGER
GRANT CONNECT ON DATABASE db_ai_models TO dba_admin;
GRANT USAGE, CREATE ON SCHEMA public TO dba_admin;
GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER ON ALL TABLES IN SCHEMA public TO dba_admin;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER ON TABLES TO dba_admin;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public TO dba_admin;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO dba_admin;


-- ---------------------------------------------------------------------
-- 4. USUARIOS FINALES
--    Cada usuario solo hereda un rol.
-- ---------------------------------------------------------------------
CREATE USER grafana_user WITH PASSWORD '4usb8ksW';   -- dashboards de negocio
CREATE USER app_user     WITH PASSWORD 'AWp9b2tN';   -- pagina web y Spark
CREATE USER etl_user     WITH PASSWORD 'HCRY83Nx';   -- carga de datos
CREATE USER dba_user     WITH PASSWORD 'YbsE5MQs';   -- administracion

GRANT analista_ro TO grafana_user;
GRANT analista_ro TO app_user;
GRANT etl_rw      TO etl_user;
GRANT dba_admin   TO dba_user;

-- Limite de conexiones para los usuarios de aplicaciones
ALTER ROLE grafana_user CONNECTION LIMIT 10;
ALTER ROLE app_user     CONNECTION LIMIT 20;


-- ---------------------------------------------------------------------
-- 5. VERIFICACION
-- ---------------------------------------------------------------------

-- Permisos por tabla de cada rol
SELECT grantee, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE grantee IN ('analista_ro', 'etl_rw', 'dba_admin')
ORDER BY grantee, table_name, privilege_type;

-- Cuantas tablas puede leer cada rol.
-- analista_ro debe tener 2 menos que los otros (las stg_).
SELECT grantee, COUNT(DISTINCT table_name) AS tablas_con_select
FROM information_schema.role_table_grants
WHERE grantee IN ('analista_ro', 'etl_rw', 'dba_admin')
  AND privilege_type = 'SELECT'
GROUP BY grantee
ORDER BY grantee;

-- En psql tambien se puede revisar con:
--   \du           lista de roles
--   \dp public.*  permisos por tabla


-- =====================================================================
-- 6. PRUEBAS
--    Se corren desde una conexion nueva de DBeaver con cada usuario.
-- =====================================================================

-- Con app_user (analista_ro):
--   SELECT COUNT(*) FROM models;                 -- funciona
--   SELECT * FROM v_price_audit;                 -- funciona
--   SELECT COUNT(*) FROM stg_ai_models;          -- ERROR: permiso denegado
--   DELETE FROM model_prices;                    -- ERROR: permiso denegado
--   CREATE TABLE prueba (id INTEGER);            -- ERROR: permiso denegado

-- Con etl_user (etl_rw):
--   SELECT COUNT(*) FROM stg_ai_models;          -- funciona
--   BEGIN;
--   INSERT INTO providers (provider_name) VALUES ('proveedor_de_prueba');   -- funciona
--   ROLLBACK;
--   TRUNCATE model_prices;                       -- ERROR: permiso denegado

-- Con dba_user (dba_admin):
--   BEGIN;
--   TRUNCATE stg_price_history;                  -- funciona
--   ROLLBACK;
--   DROP TABLE models;                           -- ERROR: solo el dueno puede borrar la tabla