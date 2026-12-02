CREATE TABLE dbo.FactVentas (
    -- Llaves de fecha (role-playing de DimFecha). La de envío puede ser
    -- 99991231 ("Sin fecha") porque shipped_date es NULL si no se ha enviado.
    fecha_orden_key      INT  NOT NULL,
    fecha_requerida_key  INT  NOT NULL,
    fecha_envio_key      INT  NOT NULL,

    -- Llaves subrogadas a las dimensiones
    producto_sk   INT NOT NULL,
    cliente_sk    INT NOT NULL,
    empleado_sk   INT NOT NULL,
    tienda_sk     INT NOT NULL,
    orden_sk      INT NOT NULL,

    -- Dimensión degenerada (identifica la línea en el origen)
    order_id      INT NOT NULL,
    item_id       INT NOT NULL,

    -- Medidas
    cantidad              INT            NOT NULL,
    precio_unitario       DECIMAL(10,2)  NOT NULL,  -- order_items.list_price (precio AL VENDER)
    porcentaje_descuento  DECIMAL(4,2)   NOT NULL,
    monto_bruto           DECIMAL(18,2)  NOT NULL,
    monto_descuento       DECIMAL(18,2)  NOT NULL,
    monto_neto            DECIMAL(18,2)  NOT NULL,

    -- La PK es la llave de negocio de la línea: impide que el ETL cargue
    -- la misma línea dos veces si el job se re-ejecuta.
    CONSTRAINT PK_FactVentas PRIMARY KEY CLUSTERED (order_id, item_id),

    -- FKs: garantizan integridad (ningún hecho apunta a una dimensión
    -- inexistente). Por eso existe el miembro -1.
    CONSTRAINT FK_FV_FechaOrden     FOREIGN KEY (fecha_orden_key)     REFERENCES dbo.DimFecha(fecha_key),
    CONSTRAINT FK_FV_FechaRequerida FOREIGN KEY (fecha_requerida_key) REFERENCES dbo.DimFecha(fecha_key),
    CONSTRAINT FK_FV_FechaEnvio     FOREIGN KEY (fecha_envio_key)     REFERENCES dbo.DimFecha(fecha_key),
    CONSTRAINT FK_FV_Producto  FOREIGN KEY (producto_sk) REFERENCES dbo.DimProducto(producto_sk),
    CONSTRAINT FK_FV_Cliente   FOREIGN KEY (cliente_sk)  REFERENCES dbo.DimCliente(cliente_sk),
    CONSTRAINT FK_FV_Empleado  FOREIGN KEY (empleado_sk) REFERENCES dbo.DimEmpleado(empleado_sk),
    CONSTRAINT FK_FV_Tienda    FOREIGN KEY (tienda_sk)   REFERENCES dbo.DimTienda(tienda_sk),
    CONSTRAINT FK_FV_Orden     FOREIGN KEY (orden_sk)    REFERENCES dbo.DimOrden(orden_sk)
);
-- SQL Server NO crea índices en las FK automáticamente. Los reportes
-- filtran/agrupan por estas columnas, así que se indexan.
CREATE INDEX IX_FV_FechaOrden ON dbo.FactVentas (fecha_orden_key);
CREATE INDEX IX_FV_Producto   ON dbo.FactVentas (producto_sk);
CREATE INDEX IX_FV_Cliente    ON dbo.FactVentas (cliente_sk);
CREATE INDEX IX_FV_Empleado   ON dbo.FactVentas (empleado_sk);
CREATE INDEX IX_FV_Tienda     ON dbo.FactVentas (tienda_sk);
GO