/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Carga de REFERENCIA en T-SQL (NO reemplaza a SSIS)
   ---------------------------------------------------------------------
   Para qué sirve:
     1. Validar las cifras que debe dar el ETL de SSIS (mismos totales).
     2. Llenar el DW YA, para empezar los dashboards de Power BI en
        paralelo mientras se terminan los paquetes SSIS.
     3. Plan B si algún paquete SSIS se traba el día de la entrega.

   Replica la misma lógica que los paquetes SSIS:
     - SCD1 (Tienda, Empleado, Orden): sobrescribe.
     - SCD2 (Cliente, Producto): igual que el wizard SCD de SSIS con
       fechas inicio/fin: cierra la versión vigente (fecha_fin = @ahora)
       e inserta una nueva (fecha_inicio = @ahora, fecha_fin = NULL).
     - FactVentas: recarga completa, lookup SCD2 por rango de fechas.
     - FactInventario: snapshot del día.

   Antes de cargar con SSIS, reiniciar el DW con 01_Crear_BikeStoresDW.sql
   para que las llaves subrogadas queden limpias.
   Uso:  EXEC BikeStoresDW.dbo.usp_ETL_CargaReferencia;
   ===================================================================== */
USE BikeStoresDW;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.usp_ETL_CargaReferencia
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @ahora DATETIME = GETDATE();
    DECLARE @hoy_key INT = CONVERT(INT, CONVERT(CHAR(8), @ahora, 112));
    DECLARE @log_id INT, @filas INT;

    INSERT INTO dbo.etl_log (paquete) VALUES ('usp_ETL_CargaReferencia');
    SET @log_id = SCOPE_IDENTITY();

    BEGIN TRY
        BEGIN TRAN;

        /* ---------------- DimFecha ---------------- */
        EXEC dbo.usp_LlenarDimFecha;

        /* ---------------- DimTienda (SCD1) ---------------- */
        MERGE dbo.DimTienda AS d
        USING (SELECT store_id, store_name, phone, email, street, city, state, zip_code
               FROM BikeStores.sales.stores) AS s
           ON d.store_id = s.store_id
        WHEN MATCHED AND EXISTS (SELECT d.store_name, d.phone, d.email, d.street, d.city, d.state, d.zip_code
                                 EXCEPT
                                 SELECT s.store_name, s.phone, s.email, s.street, s.city, s.state, s.zip_code)
            THEN UPDATE SET store_name = s.store_name, phone = s.phone, email = s.email,
                            street = s.street, city = s.city, state = s.state, zip_code = s.zip_code
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (store_id, store_name, phone, email, street, city, state, zip_code)
                 VALUES (s.store_id, s.store_name, s.phone, s.email, s.street, s.city, s.state, s.zip_code);

        /* ---------------- DimEmpleado (SCD1) ---------------- */
        MERGE dbo.DimEmpleado AS d
        USING (SELECT  e.staff_id,
                       CAST(LTRIM(RTRIM(e.first_name)) + ' ' + LTRIM(RTRIM(e.last_name)) AS VARCHAR(101)) AS nombre_completo,
                       e.email, e.phone,
                       CAST(CASE WHEN e.active = 1 THEN 'Activo' ELSE 'Inactivo' END AS VARCHAR(10)) AS activo,
                       st.store_name AS tienda,
                       CAST(LTRIM(RTRIM(m.first_name)) + ' ' + LTRIM(RTRIM(m.last_name)) AS VARCHAR(101)) AS nombre_gerente
               FROM BikeStores.sales.staffs e
               JOIN BikeStores.sales.stores st     ON st.store_id = e.store_id
               LEFT JOIN BikeStores.sales.staffs m ON m.staff_id  = e.manager_id) AS s
           ON d.staff_id = s.staff_id
        WHEN MATCHED AND EXISTS (SELECT d.nombre_completo, d.email, d.phone, d.activo, d.tienda, d.nombre_gerente
                                 EXCEPT
                                 SELECT s.nombre_completo, s.email, s.phone, s.activo, s.tienda, s.nombre_gerente)
            THEN UPDATE SET nombre_completo = s.nombre_completo, email = s.email, phone = s.phone,
                            activo = s.activo, tienda = s.tienda, nombre_gerente = s.nombre_gerente
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (staff_id, nombre_completo, email, phone, activo, tienda, nombre_gerente)
                 VALUES (s.staff_id, s.nombre_completo, s.email, s.phone, s.activo, s.tienda, s.nombre_gerente);

        /* ---------------- DimOrden (SCD1) ---------------- */
        MERGE dbo.DimOrden AS d
        USING (SELECT order_id, order_status,
                      CAST(CASE order_status WHEN 1 THEN 'Pending' WHEN 2 THEN 'Processing'
                                             WHEN 3 THEN 'Rejected' WHEN 4 THEN 'Completed'
                                             ELSE 'Desconocido' END AS VARCHAR(20)) AS estado_descripcion
               FROM BikeStores.sales.orders) AS s
           ON d.order_id = s.order_id
        WHEN MATCHED AND d.order_status <> s.order_status
            THEN UPDATE SET order_status = s.order_status, estado_descripcion = s.estado_descripcion
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (order_id, order_status, estado_descripcion)
                 VALUES (s.order_id, s.order_status, s.estado_descripcion);

        /* ---------------- DimCliente (SCD2) ---------------- */
        SELECT  customer_id,
                CAST(LTRIM(RTRIM(first_name)) + ' ' + LTRIM(RTRIM(last_name)) AS VARCHAR(511)) AS nombre_completo,
                phone, email, street, city, state, zip_code
        INTO #cli
        FROM BikeStores.sales.customers;

        -- (a) Atributos "changing": se sobrescriben en TODAS las versiones
        UPDATE d SET nombre_completo = s.nombre_completo, phone = s.phone, email = s.email
        FROM dbo.DimCliente d
        JOIN #cli s ON s.customer_id = d.customer_id
        WHERE EXISTS (SELECT d.nombre_completo, d.phone, d.email
                      EXCEPT SELECT s.nombre_completo, s.phone, s.email);

        -- (b) Atributos "historical": cerrar la versión vigente si cambió algo
        SELECT s.* INTO #cli_cambio
        FROM #cli s
        JOIN dbo.DimCliente d ON d.customer_id = s.customer_id AND d.fecha_fin IS NULL
        WHERE EXISTS (SELECT d.street, d.city, d.state, d.zip_code
                      EXCEPT SELECT s.street, s.city, s.state, s.zip_code);

        UPDATE d SET fecha_fin = @ahora
        FROM dbo.DimCliente d
        JOIN #cli_cambio c ON c.customer_id = d.customer_id
        WHERE d.fecha_fin IS NULL;

        -- (c) Insertar versión nueva (cambiados) + clientes nuevos
        INSERT INTO dbo.DimCliente (customer_id, nombre_completo, phone, email, street, city, state, zip_code, fecha_inicio, fecha_fin)
        SELECT customer_id, nombre_completo, phone, email, street, city, state, zip_code, @ahora, NULL
        FROM #cli_cambio
        UNION ALL
        SELECT s.customer_id, s.nombre_completo, s.phone, s.email, s.street, s.city, s.state, s.zip_code, @ahora, NULL
        FROM #cli s
        WHERE NOT EXISTS (SELECT 1 FROM dbo.DimCliente d WHERE d.customer_id = s.customer_id);

        /* ---------------- DimProducto (SCD2) ---------------- */
        SELECT  p.product_id, p.product_name, b.brand_name AS marca, c.category_name AS categoria,
                p.model_year, p.list_price
        INTO #prod
        FROM BikeStores.production.products p
        JOIN BikeStores.production.brands b     ON b.brand_id    = p.brand_id
        JOIN BikeStores.production.categories c ON c.category_id = p.category_id;

        UPDATE d SET product_name = s.product_name, model_year = s.model_year
        FROM dbo.DimProducto d
        JOIN #prod s ON s.product_id = d.product_id
        WHERE EXISTS (SELECT d.product_name, d.model_year EXCEPT SELECT s.product_name, s.model_year);

        SELECT s.* INTO #prod_cambio
        FROM #prod s
        JOIN dbo.DimProducto d ON d.product_id = s.product_id AND d.fecha_fin IS NULL
        WHERE EXISTS (SELECT d.list_price, d.marca, d.categoria
                      EXCEPT SELECT s.list_price, s.marca, s.categoria);

        UPDATE d SET fecha_fin = @ahora
        FROM dbo.DimProducto d
        JOIN #prod_cambio c ON c.product_id = d.product_id
        WHERE d.fecha_fin IS NULL;

        INSERT INTO dbo.DimProducto (product_id, product_name, marca, categoria, model_year, list_price, fecha_inicio, fecha_fin)
        SELECT product_id, product_name, marca, categoria, model_year, list_price, @ahora, NULL FROM #prod_cambio
        UNION ALL
        SELECT s.product_id, s.product_name, s.marca, s.categoria, s.model_year, s.list_price, @ahora, NULL
        FROM #prod s
        WHERE NOT EXISTS (SELECT 1 FROM dbo.DimProducto d WHERE d.product_id = s.product_id);

        /* La primera versión de cada cliente/producto vale "desde siempre" */
        EXEC dbo.usp_AjustarInicioSCD2;

        /* ---------------- FactVentas (recarga completa) ---------------- */
        TRUNCATE TABLE dbo.FactVentas;

        INSERT INTO dbo.FactVentas (fecha_orden_key, fecha_requerida_key, fecha_envio_key,
                                    producto_sk, cliente_sk, empleado_sk, tienda_sk, orden_sk,
                                    order_id, item_id, cantidad, precio_unitario, porcentaje_descuento,
                                    monto_bruto, monto_descuento, monto_neto)
        SELECT  CONVERT(INT, CONVERT(CHAR(8), o.order_date, 112)),
                CONVERT(INT, CONVERT(CHAR(8), o.required_date, 112)),
                ISNULL(CONVERT(INT, CONVERT(CHAR(8), o.shipped_date, 112)), 99991231),
                ISNULL(dp.producto_sk, -1),
                ISNULL(dc.cliente_sk, -1),
                ISNULL(de.empleado_sk, -1),
                ISNULL(dt.tienda_sk, -1),
                ISNULL(dor.orden_sk, -1),
                oi.order_id, oi.item_id,
                oi.quantity, oi.list_price, oi.discount,
                CAST(oi.quantity * oi.list_price AS DECIMAL(18,2)),
                CAST(oi.quantity * oi.list_price * oi.discount AS DECIMAL(18,2)),
                CAST(oi.quantity * oi.list_price * (1 - oi.discount) AS DECIMAL(18,2))
        FROM BikeStores.sales.order_items oi
        JOIN BikeStores.sales.orders o ON o.order_id = oi.order_id
        LEFT JOIN dbo.DimTienda   dt  ON dt.store_id  = o.store_id
        LEFT JOIN dbo.DimEmpleado de  ON de.staff_id  = o.staff_id
        LEFT JOIN dbo.DimOrden    dor ON dor.order_id = o.order_id
        -- SCD2: versión vigente EN LA FECHA DE LA ORDEN (misma lógica que el Lookup SSIS)
        OUTER APPLY (SELECT TOP 1 c.cliente_sk FROM dbo.DimCliente c
                     WHERE c.customer_id = o.customer_id
                       AND c.fecha_inicio <= CAST(o.order_date AS DATETIME)
                     ORDER BY c.fecha_inicio DESC) dc
        OUTER APPLY (SELECT TOP 1 p.producto_sk FROM dbo.DimProducto p
                     WHERE p.product_id = oi.product_id
                       AND p.fecha_inicio <= CAST(o.order_date AS DATETIME)
                     ORDER BY p.fecha_inicio DESC) dp;
        SET @filas = @@ROWCOUNT;

        /* ---------------- FactInventario (snapshot de hoy) ---------------- */
        EXEC dbo.usp_ETL_PrepararFactInventario @ahora;

        INSERT INTO dbo.FactInventario (fecha_key, producto_sk, tienda_sk, cantidad_inventario, valor_inventario)
        SELECT  @hoy_key,
                ISNULL(dp.producto_sk, -1),
                ISNULL(dt.tienda_sk, -1),
                ISNULL(s.quantity, 0),
                CAST(ISNULL(s.quantity, 0) * p.list_price AS DECIMAL(18,2))
        FROM BikeStores.production.stocks s
        JOIN BikeStores.production.products p ON p.product_id = s.product_id
        LEFT JOIN dbo.DimProducto dp ON dp.product_id = s.product_id AND dp.es_actual = 1
        LEFT JOIN dbo.DimTienda   dt ON dt.store_id   = s.store_id;
        SET @filas += @@ROWCOUNT;

        COMMIT;
        EXEC dbo.usp_ETL_LogFin @log_id, @filas, 'Exitoso';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg VARCHAR(4000) = ERROR_MESSAGE();
        EXEC dbo.usp_ETL_LogFin @log_id, NULL, 'Error', @msg;
        THROW;
    END CATCH
END
GO
