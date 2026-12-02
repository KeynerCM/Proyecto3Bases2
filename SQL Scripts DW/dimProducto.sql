CREATE TABLE dbo.DimProducto (
    producto_sk      INT IDENTITY(1,1) NOT NULL,
    product_id       INT            NOT NULL,  -- llave de negocio
    product_name     VARCHAR(255)   NOT NULL,
    marca            VARCHAR(255)   NOT NULL,  -- brands.brand_name
    categoria        VARCHAR(255)   NOT NULL,  -- categories.category_name
    model_year       SMALLINT       NULL,
    list_price       DECIMAL(10,2)  NULL,
    fecha_inicio     DATETIME       NOT NULL,
    fecha_fin        DATETIME       NULL,
    es_actual        AS (CAST(CASE WHEN fecha_fin IS NULL THEN 1 ELSE 0 END AS BIT)) PERSISTED,
    CONSTRAINT PK_DimProducto PRIMARY KEY CLUSTERED (producto_sk)
);
CREATE UNIQUE INDEX UX_DimProducto_vigente
    ON dbo.DimProducto (product_id) WHERE fecha_fin IS NULL;
CREATE INDEX IX_DimProducto_historia
    ON dbo.DimProducto (product_id, fecha_inicio, fecha_fin);
GO