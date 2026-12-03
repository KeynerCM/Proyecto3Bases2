/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Validación del ETL: cuadre ORIGEN vs DW
   ---------------------------------------------------------------------
   Correr después de cada carga (SSIS o la de referencia). Todas las
   filas de la sección 1 deben salir con diferencia = 0.
   Sirve como EVIDENCIA para la documentación (captura de pantalla).
   ===================================================================== */
USE BikeStoresDW;
GO

/* 1. Cuadre de medidas */
WITH origen AS (
    SELECT  COUNT(*)                                        AS lineas,
            SUM(oi.quantity)                                AS unidades,
            COUNT(DISTINCT oi.order_id)                     AS facturas,
            SUM(CAST(oi.quantity * oi.list_price * oi.discount AS DECIMAL(18,2)))       AS descuentos,
            SUM(CAST(oi.quantity * oi.list_price * (1 - oi.discount) AS DECIMAL(18,2))) AS ventas_netas
    FROM BikeStores.sales.order_items oi
)
SELECT 'Lineas de venta' AS medida, o.lineas AS origen, d.l AS dw, o.lineas - d.l AS diferencia
FROM origen o CROSS JOIN (SELECT COUNT(*) l FROM dbo.FactVentas) d
UNION ALL SELECT 'Unidades vendidas', o.unidades, (SELECT SUM(cantidad) FROM dbo.FactVentas),
                 o.unidades - (SELECT SUM(cantidad) FROM dbo.FactVentas) FROM origen o
UNION ALL SELECT 'Facturas', o.facturas, (SELECT COUNT(DISTINCT order_id) FROM dbo.FactVentas),
                 o.facturas - (SELECT COUNT(DISTINCT order_id) FROM dbo.FactVentas) FROM origen o
UNION ALL SELECT 'Total descuentos', o.descuentos, (SELECT SUM(monto_descuento) FROM dbo.FactVentas),
                 o.descuentos - (SELECT SUM(monto_descuento) FROM dbo.FactVentas) FROM origen o
UNION ALL SELECT 'Ventas netas', o.ventas_netas, (SELECT SUM(monto_neto) FROM dbo.FactVentas),
                 o.ventas_netas - (SELECT SUM(monto_neto) FROM dbo.FactVentas) FROM origen o
UNION ALL SELECT 'Unidades en inventario (ultimo snapshot)',
                 (SELECT SUM(ISNULL(quantity,0)) FROM BikeStores.production.stocks),
                 (SELECT SUM(cantidad_inventario) FROM dbo.vw_InventarioActual),
                 (SELECT SUM(ISNULL(quantity,0)) FROM BikeStores.production.stocks)
                 - (SELECT SUM(cantidad_inventario) FROM dbo.vw_InventarioActual);
GO

/* 2. Filas que cayeron en el miembro desconocido (-1). Lo ideal: 0. */
SELECT
    SUM(CASE WHEN producto_sk = -1 THEN 1 ELSE 0 END) AS sin_producto,
    SUM(CASE WHEN cliente_sk  = -1 THEN 1 ELSE 0 END) AS sin_cliente,
    SUM(CASE WHEN empleado_sk = -1 THEN 1 ELSE 0 END) AS sin_empleado,
    SUM(CASE WHEN tienda_sk   = -1 THEN 1 ELSE 0 END) AS sin_tienda,
    SUM(CASE WHEN orden_sk    = -1 THEN 1 ELSE 0 END) AS sin_orden,
    SUM(CASE WHEN fecha_envio_key = 99991231 THEN 1 ELSE 0 END) AS lineas_sin_envio  -- esperado > 0 (órdenes no enviadas)
FROM dbo.FactVentas;
GO

/* 3. Conteo de dimensiones y versiones SCD2 */
SELECT 'DimTienda' AS dim, COUNT(*) AS filas, NULL AS vigentes FROM dbo.DimTienda
UNION ALL SELECT 'DimEmpleado', COUNT(*), NULL FROM dbo.DimEmpleado
UNION ALL SELECT 'DimOrden',    COUNT(*), NULL FROM dbo.DimOrden
UNION ALL SELECT 'DimCliente',  COUNT(*), SUM(CAST(es_actual AS INT)) FROM dbo.DimCliente
UNION ALL SELECT 'DimProducto', COUNT(*), SUM(CAST(es_actual AS INT)) FROM dbo.DimProducto;
GO

/* 4. Bitácora */
SELECT TOP 20 * FROM dbo.etl_log ORDER BY log_id DESC;
GO

/* =====================================================================
   5. PRUEBA SCD2 PARA LA DEMO  (ejecutar paso a paso, NO todo junto)
   ---------------------------------------------------------------------
   -- 5.1 Cambiar datos en el ORIGEN
   UPDATE BikeStores.production.products SET list_price = list_price * 1.10 WHERE product_id = 2;   -- el 1 no tiene ventas; el 2 tiene 77 líneas
   UPDATE BikeStores.sales.customers SET city = 'Houston', state = 'TX' WHERE customer_id = 1;

   -- 5.2 Ejecutar el Job / paquete maestro

   -- 5.3 Ver la historia: debe haber 2 filas, la vieja cerrada (fecha_fin
   --     con valor, es_actual = 0) y la nueva vigente (es_actual = 1)
   SELECT * FROM BikeStoresDW.dbo.DimProducto WHERE product_id = 2;
   SELECT * FROM BikeStoresDW.dbo.DimCliente  WHERE customer_id = 1;

   -- 5.4 Las ventas viejas SIGUEN apuntando a la versión vieja
   --     (el inventario de hoy, en cambio, usa la versión nueva)
   SELECT f.order_id, f.fecha_orden_key, c.cliente_sk, c.city, c.es_actual
   FROM BikeStoresDW.dbo.FactVentas f
   JOIN BikeStoresDW.dbo.DimCliente c ON c.cliente_sk = f.cliente_sk
   WHERE c.customer_id = 1;
   ===================================================================== */
/* -- 5.5 Revertir el origen después de la demo
   UPDATE BikeStores.production.products SET list_price = 749.99 WHERE product_id = 2;
   UPDATE BikeStores.sales.customers SET city = 'Orchard Park', state = 'NY' WHERE customer_id = 1;
*/
