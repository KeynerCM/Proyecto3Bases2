/* Prueba SCD2: estado de las versiones del producto 2 y del cliente 1
   y a qué versión del cliente apuntan sus ventas. Se ejecuta antes y
   después de cambiar el origen y correr el Job JOB_ETL_BikeStores. */
USE BikeStoresDW;
GO
SELECT producto_sk, product_id, product_name, list_price, fecha_inicio, fecha_fin, es_actual
FROM dbo.DimProducto WHERE product_id = 2;

SELECT cliente_sk, customer_id, nombre_completo, city, state, fecha_inicio, fecha_fin, es_actual
FROM dbo.DimCliente WHERE customer_id = 1;

SELECT c.cliente_sk, c.city, c.es_actual, COUNT(*) AS lineas
FROM dbo.FactVentas f
JOIN dbo.DimCliente c ON c.cliente_sk = f.cliente_sk
WHERE c.customer_id = 1
GROUP BY c.cliente_sk, c.city, c.es_actual;

-- El inventario de hoy usa la versión vigente del producto 2
SELECT p.producto_sk, p.list_price, p.es_actual, SUM(i.cantidad_inventario) AS unidades
FROM dbo.FactInventario i
JOIN dbo.DimProducto p ON p.producto_sk = i.producto_sk
WHERE p.product_id = 2
GROUP BY p.producto_sk, p.list_price, p.es_actual;
