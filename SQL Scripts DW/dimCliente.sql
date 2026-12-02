CREATE TABLE dbo.DimCliente (
    cliente_sk       INT IDENTITY(1,1) NOT NULL,
    customer_id      INT           NOT NULL,   -- llave de negocio (se repite entre versiones)
    nombre_completo  VARCHAR(511)  NOT NULL,   -- "nombre apellidos"
    phone            VARCHAR(25)   NULL,
    email            VARCHAR(255)  NULL,
    street           VARCHAR(255)  NULL,
    city             VARCHAR(50)   NULL,
    state            VARCHAR(25)   NULL,
    zip_code         VARCHAR(5)    NULL,
    fecha_inicio     DATETIME      NOT NULL,
    fecha_fin        DATETIME      NULL,
    es_actual        AS (CAST(CASE WHEN fecha_fin IS NULL THEN 1 ELSE 0 END AS BIT)) PERSISTED,
    CONSTRAINT PK_DimCliente PRIMARY KEY CLUSTERED (cliente_sk)
);
-- Aquí customer_id NO puede ser único (hay varias versiones), pero sí
-- debe existir UNA sola versión vigente por cliente. El índice filtrado
-- lo garantiza y además acelera el Lookup del ETL.
CREATE UNIQUE INDEX UX_DimCliente_vigente
    ON dbo.DimCliente (customer_id) WHERE fecha_fin IS NULL;
-- Índice para buscar la versión correcta por rango de fechas.
CREATE INDEX IX_DimCliente_historia
    ON dbo.DimCliente (customer_id, fecha_inicio, fecha_fin);
GO