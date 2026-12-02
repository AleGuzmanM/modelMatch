-- Tablespace del proyecto.
-- La ruta es la carpeta ./tablespaces, montada en el contenedor de postgres.
-- CREATE TABLESPACE no se puede correr dentro de una transaccion (usar Auto-Commit).

CREATE TABLESPACE ts_ai_models
LOCATION '/var/lib/postgresql/tablespaces/ts1';


-- Verificacion: tamano y ruta de cada tablespace
SELECT
    spcname                                     AS tablespace,
    PG_SIZE_PRETTY(PG_TABLESPACE_SIZE(spcname)) AS tamanio,
    PG_TABLESPACE_LOCATION(oid)                 AS ubicacion
FROM pg_tablespace;
