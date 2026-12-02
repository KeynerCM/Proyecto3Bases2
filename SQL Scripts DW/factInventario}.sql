CREATE TABLE dbo.FactInventario (
    fecha_key            INT  NOT NULL,   -- fecha en que se tomó la foto
    producto_sk          INT  NOT NULL,
    tienda_sk            INT  NOT NULL,
    cantidad_inventario  INT            NOT NULL,   -- stocks.quantity
    valor_inventario     DECIMAL(18,2)  NOT NULL,   -- quantity * products.list_price
    CONSTRAINT PK_FactInventario PRIMARY KEY CLUSTERED (fecha_key, producto_sk, tienda_sk),
    CONSTRAINT FK_FI_Fecha    FOREIGN KEY (fecha_key)   REFERENCES dbo.DimFecha(fecha_key),
    CONSTRAINT FK_FI_Producto FOREIGN KEY (producto_sk) REFERENCES dbo.DimProducto(producto_sk),
    CONSTRAINT FK_FI_Tienda   FOREIGN KEY (tienda_sk)   REFERENCES dbo.DimTienda(tienda_sk)
);
CREATE INDEX IX_FI_Producto ON dbo.FactInventario (producto_sk);
CREATE INDEX IX_FI_Tienda   ON dbo.FactInventario (tienda_sk);
GO