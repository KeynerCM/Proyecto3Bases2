CREATE TABLE dbo.DimOrden (
    orden_sk            INT IDENTITY(1,1) NOT NULL,
    order_id            INT          NOT NULL,   -- llave de negocio / num de factura
    order_status        TINYINT      NOT NULL,
    estado_descripcion  VARCHAR(20)  NOT NULL,   -- Pending/Processing/Rejected/Completed
    CONSTRAINT PK_DimOrden PRIMARY KEY CLUSTERED (orden_sk)
);
CREATE UNIQUE INDEX UX_DimOrden_order_id ON dbo.DimOrden (order_id);
GO