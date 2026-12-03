/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Fase 3: Consultas y expresiones para los paquetes SSIS
   ---------------------------------------------------------------------
   Cada bloque corresponde a UN paquete. Las consultas de origen se
   pegan en el "OLE DB Source" (modo SQL command) y están probadas
   contra BikeStores. Las expresiones van en "Derived Column".

   Connection managers (a nivel de PROYECTO):
     OLE_BikeStores   -> servidor\instancia, BD BikeStores   (origen)
     OLE_BikeStoresDW -> servidor\instancia, BD BikeStoresDW (destino)

   ¡OJO con los tipos en SSIS!
   - En una expresión, los literales "..." son DT_WSTR (Unicode). Al
     concatenar first_name + " " + last_name el resultado sale DT_WSTR
     y el DW usa VARCHAR (DT_STR). Por eso TODAS las columnas de texto
     derivadas se castean: (DT_STR, <largo>, 1252)( ... ).
     1252 = code page de la collation Modern_Spanish_CI_AS.
   - Las medidas monetarias se castean a (DT_NUMERIC,18,2) para que
     coincidan con DECIMAL(18,2) del DW.
   ===================================================================== */

USE BikeStores;
GO

/* =====================================================================
   1) Dim_Fecha.dtsx
   Solo un Execute SQL Task (conexión OLE_BikeStoresDW):
       EXEC dbo.usp_LlenarDimFecha;
   (El SP es idempotente: solo inserta los días que falten.)
   ===================================================================== */


/* =====================================================================
   2) Dim_Tienda.dtsx  (SCD1)
   OLE DB Source -> Slowly Changing Dimension -> (salidas del wizard)
   Wizard SCD:
     Tabla: dbo.DimTienda
     Business key: store_id
     Changing attribute: store_name, phone, email, street, city, state, zip_code
     Inferred members: NO
   ===================================================================== */
SELECT store_id, store_name, phone, email, street, city, state, zip_code
FROM sales.stores;
GO


/* =====================================================================
   3) Dim_Empleado.dtsx  (SCD1)
   OLE DB Source -> Derived Column -> Slowly Changing Dimension
   Derived Column (reemplazar / agregar como nueva columna):
     nombre_completo = (DT_STR,101,1252)(TRIM(first_name) + " " + TRIM(last_name))
     nombre_gerente  = ISNULL(gerente_nombre) ? NULL(DT_STR,101,1252)
                       : (DT_STR,101,1252)(TRIM(gerente_nombre) + " " + TRIM(gerente_apellido))
     activo          = (DT_STR,10,1252)(active == 1 ? "Activo" : "Inactivo")
   Wizard SCD:
     Tabla: dbo.DimEmpleado   Business key: staff_id
     Changing attribute: nombre_completo, email, phone, activo, tienda, nombre_gerente
   ===================================================================== */
SELECT  s.staff_id,
        s.first_name,
        s.last_name,
        s.email,
        s.phone,
        s.active,
        st.store_name   AS tienda,
        m.first_name    AS gerente_nombre,
        m.last_name     AS gerente_apellido
FROM sales.staffs s
JOIN sales.stores st      ON st.store_id = s.store_id
LEFT JOIN sales.staffs m  ON m.staff_id  = s.manager_id;   -- LEFT: la jefa general no tiene gerente
GO


/* =====================================================================
   4) Dim_Cliente.dtsx  (SCD2)
   OLE DB Source -> Derived Column -> Slowly Changing Dimension
   Derived Column:
     nombre_completo = (DT_STR,511,1252)(TRIM(first_name) + " " + TRIM(last_name))
   Wizard SCD:
     Tabla: dbo.DimCliente   Business key: customer_id
     Historical attribute : street, city, state, zip_code   (se muda -> nueva versión)
     Changing attribute   : nombre_completo, phone, email   (corrección -> sobrescribe)
     Historical options   : "Use start and end dates to identify current and expired records"
                            Start date column = fecha_inicio
                            End date column   = fecha_fin
                            Variable          = System::StartTime
     Changing attributes  : marcar "Change all the matching records, including outdated records"
     Inferred members     : NO
   Después del Data Flow (o en el maestro): Execute SQL Task
       EXEC dbo.usp_AjustarInicioSCD2;
   ===================================================================== */
SELECT customer_id, first_name, last_name, phone, email, street, city, state, zip_code
FROM sales.customers;
GO


/* =====================================================================
   5) Dim_Producto.dtsx  (SCD2)
   OLE DB Source -> Slowly Changing Dimension
   (La marca y la categoría se "aplanan" con JOIN en la consulta.)
   Wizard SCD:
     Tabla: dbo.DimProducto   Business key: product_id
     Historical attribute : list_price, marca, categoria
     Changing attribute   : product_name, model_year
     Fechas: fecha_inicio / fecha_fin con System::StartTime (igual que Cliente)
   ===================================================================== */
SELECT  p.product_id,
        p.product_name,
        b.brand_name     AS marca,
        c.category_name  AS categoria,
        p.model_year,
        p.list_price
FROM production.products p
JOIN production.brands b      ON b.brand_id    = p.brand_id
JOIN production.categories c  ON c.category_id = p.category_id;
GO


/* =====================================================================
   6) Dim_Orden.dtsx  (SCD1)
   OLE DB Source -> Derived Column -> Slowly Changing Dimension
   Derived Column:
     estado_descripcion = (DT_STR,20,1252)(order_status == 1 ? "Pending"
                           : order_status == 2 ? "Processing"
                           : order_status == 3 ? "Rejected"
                           : order_status == 4 ? "Completed" : "Desconocido")
   Wizard SCD:
     Tabla: dbo.DimOrden   Business key: order_id
     Changing attribute: order_status, estado_descripcion
   ===================================================================== */
SELECT order_id, order_status
FROM sales.orders;
GO


/* =====================================================================
   7) Fact_Ventas.dtsx
   Control Flow:
     [Execute SQL] TRUNCATE TABLE dbo.FactVentas;   (recarga completa: son
                   ~4,700 filas y así una orden que se envía después
                   actualiza su fecha_envio_key; la PK evita duplicados)
     [Data Flow]
       OLE DB Source (consulta de abajo)
       -> Derived Column:
            fecha_orden_key     = YEAR(order_date)*10000 + MONTH(order_date)*100 + DAY(order_date)
            fecha_requerida_key = YEAR(required_date)*10000 + MONTH(required_date)*100 + DAY(required_date)
            fecha_envio_key     = ISNULL(shipped_date) ? 99991231
                                  : YEAR(shipped_date)*10000 + MONTH(shipped_date)*100 + DAY(shipped_date)
            monto_bruto         = (DT_NUMERIC,18,2)(quantity * list_price)
            monto_descuento     = (DT_NUMERIC,18,2)ROUND(quantity * list_price * discount, 2)
          (discount ya viene en decimal: 0.07 = 7 %, NO se divide entre 100)
       -> Derived Column 2 (un Derived Column no puede usar columnas que él
          mismo crea, por eso va en un segundo componente):
            monto_neto          = monto_bruto - monto_descuento
          Así neto + descuento = bruto en cada línea y los totales cuadran
          al centavo con 04_Validacion_ETL.sql (ventas netas 7,689,109.71).
       -> Lookup DimTienda   (Full cache)  query LKP_Tienda,   join store_id    -> tienda_sk
       -> Lookup DimEmpleado (Full cache)  query LKP_Empleado, join staff_id    -> empleado_sk
       -> Lookup DimOrden    (Full cache)  query LKP_Orden,    join order_id    -> orden_sk
       -> Lookup DimCliente  (SCD2, rango de fechas, ver abajo)                 -> cliente_sk
       -> Lookup DimProducto (SCD2, rango de fechas, ver abajo)                 -> producto_sk
          En TODOS los Lookup: "Specify how to handle rows with no matching
          entries" = Redirect rows to no match output -> Derived Column que
          pone el sk en -1 -> Union All con la salida Match.
          (Más simple: "Ignore failure" y luego un Derived Column final
           xxx_sk = ISNULL(xxx_sk) ? -1 : xxx_sk)
       -> Row Count (User::FilasCargadas)
       -> OLE DB Destination dbo.FactVentas (Table or view - fast load)
          precio_unitario <- list_price, porcentaje_descuento <- discount,
          cantidad <- quantity
   ===================================================================== */
SELECT  oi.order_id,
        oi.item_id,
        oi.product_id,
        o.customer_id,
        o.staff_id,
        o.store_id,
        o.order_date,
        o.required_date,
        o.shipped_date,                                  -- puede ser NULL
        CAST(o.order_date AS DATETIME) AS order_datetime, -- mismo tipo que fecha_inicio (para el Lookup SCD2)
        oi.quantity,
        oi.list_price,                                   -- precio AL VENDER (no el de products)
        oi.discount
FROM sales.order_items oi
JOIN sales.orders o ON o.order_id = oi.order_id;
GO

/* ---- Consultas de los Lookup (conexión OLE_BikeStoresDW) ---------- */
-- LKP_Tienda
--   SELECT tienda_sk, store_id FROM dbo.DimTienda;
-- LKP_Empleado
--   SELECT empleado_sk, staff_id FROM dbo.DimEmpleado;
-- LKP_Orden
--   SELECT orden_sk, order_id FROM dbo.DimOrden;

/* ---- Lookup SCD2 por RANGO DE FECHAS (la versión "correcta") ------
   ¿Por qué? Si usamos "es_actual = 1", cuando un cliente se muda TODAS
   sus ventas viejas pasarían a la versión nueva (con la ciudad nueva) y
   el SCD2 no serviría de nada. Hay que buscar la versión que estaba
   vigente EN LA FECHA DE LA ORDEN.

   Configuración del Lookup DimCliente:
     General    : Cache mode = No cache   (o Partial cache)
     Connection : Use results of an SQL query:
                    SELECT cliente_sk, customer_id, fecha_inicio, fecha_fin FROM dbo.DimCliente
     Columns    : customer_id -> customer_id
                  order_datetime -> fecha_inicio
                  Salida: cliente_sk
     Advanced   : [x] Modify the SQL statement:
                    SELECT * FROM (SELECT cliente_sk, customer_id, fecha_inicio, fecha_fin
                                   FROM dbo.DimCliente) AS refTable
                    WHERE refTable.customer_id = ?
                      AND refTable.fecha_inicio = (SELECT MAX(x.fecha_inicio)
                                                   FROM dbo.DimCliente x
                                                   WHERE x.customer_id = refTable.customer_id
                                                     AND x.fecha_inicio <= ?)
                  Parameters: Parameter0 = customer_id
                              Parameter1 = order_datetime
     (Las versiones son contiguas: el wizard cierra la vieja con fecha_fin =
      StartTime y abre la nueva con fecha_inicio = StartTime. Por eso la
      versión vigente en la fecha D es la de MAYOR fecha_inicio <= D.)
   Lookup DimProducto: igual, cambiando cliente/customer por producto/product.

   Plan B si se complica: Full cache con
       SELECT cliente_sk, customer_id FROM dbo.DimCliente WHERE es_actual = 1
   y documentar la limitación (las ventas viejas toman la versión actual).
   --------------------------------------------------------------------- */


/* =====================================================================
   8) Fact_Inventario.dtsx   (snapshot diario)
   Control Flow:
     [Execute SQL] EXEC dbo.usp_ETL_PrepararFactInventario ?   (System::StartTime)
     [Data Flow]
       OLE DB Source (consulta de abajo)
       -> Derived Column:
            fecha_key        = YEAR(@[System::StartTime])*10000
                               + MONTH(@[System::StartTime])*100 + DAY(@[System::StartTime])
            valor_inventario = (DT_NUMERIC,18,2)(cantidad_inventario * list_price)
       -> Lookup DimProducto (Full cache):
            SELECT producto_sk, product_id FROM dbo.DimProducto WHERE es_actual = 1
          (aquí SÍ va la versión actual: la foto es de HOY)
       -> Lookup DimTienda (Full cache)
       -> Row Count -> OLE DB Destination dbo.FactInventario
   ===================================================================== */
SELECT  s.store_id,
        s.product_id,
        ISNULL(s.quantity, 0) AS cantidad_inventario,   -- stocks.quantity admite NULL
        p.list_price
FROM production.stocks s
JOIN production.products p ON p.product_id = s.product_id;
GO
