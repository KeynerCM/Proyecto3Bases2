CREATE TABLE dbo.DimTienda (
    tienda_sk    INT IDENTITY(1,1) NOT NULL,
    store_id     INT           NOT NULL,   -- llave de negocio
    store_name   VARCHAR(255)  NOT NULL,
    phone        VARCHAR(25)   NULL,
    email        VARCHAR(255)  NULL,
    street       VARCHAR(255)  NULL,
    city         VARCHAR(255)  NULL,
    state        VARCHAR(10)   NULL,
    zip_code     VARCHAR(5)    NULL,
    CONSTRAINT PK_DimTienda PRIMARY KEY CLUSTERED (tienda_sk)
);
-- En SCD1 hay UNA sola fila por tienda: la llave de negocio es única.
-- El índice además acelera el Lookup del ETL.
CREATE UNIQUE INDEX UX_DimTienda_store_id ON dbo.DimTienda (store_id);
GO