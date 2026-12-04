/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Fase 3: Consultas y expresiones de los paquetes SSIS (BikeStoresETL)
   ---------------------------------------------------------------------
   Documenta lo que hay dentro de cada paquete del proyecto: consulta de
   origen (OLE DB Source, modo SQL command), expresiones de los Derived
   Column, condiciones del Conditional Split y configuración de Lookups.
   Las consultas están probadas contra BikeStores.

   Connection managers (a nivel de PROYECTO):
     OLE_BikeStores   -> BD BikeStores   (origen)
     OLE_BikeStoresDW -> BD BikeStoresDW (destino)
     El servidor sale del parámetro de proyecto ServidorSQL.

   Estructura común de cada paquete (Control Flow):
     Registrar inicio  -> EXEC dbo.usp_ETL_LogInicio ?   (System::PackageName -> User::LogId)
     ... tareas del paquete ...
     Registrar fin     -> EXEC dbo.usp_ETL_LogFin ?, ?, 'Exitoso'
     OnError (event handler) -> EXEC dbo.usp_ETL_LogFin ?, ?, 'Error', ?
   User::FilasCargadas lo llena el Row Count de cada Data Flow.

   Tipos en SSIS:
   - Los literales "..." de una expresión son DT_WSTR (Unicode). Al
     concatenar first_name + " " + last_name el resultado es DT_WSTR y el
     DW usa VARCHAR (DT_STR), por eso las columnas de texto derivadas se
     castean: (DT_STR, <largo>, 1252)( ... ). 1252 = code page de la
     collation Modern_Spanish_CI_AS.
   - En el operador condicional ( ? : ) un NULL de texto también se
     castea: (DT_STR,101,1252)NULL(DT_STR,101,1252).
   - Las medidas monetarias se castean a (DT_NUMERIC,18,2) = DECIMAL(18,2).
   ===================================================================== */

USE BikeStores;
GO

/* =====================================================================
   PATRÓN DE LOS PAQUETES DE DIMENSIÓN (SCD1 y SCD2)
   ---------------------------------------------------------------------
   Control Flow:
     Registrar inicio
     Limpiar staging   -> EXEC dbo.usp_ETL_LimpiarStaging '<Dim>'
     Cargar <Dim>      -> Data Flow (abajo)
     Aplicar cambios   -> EXEC dbo.usp_ETL_Aplicar<Dim>      (SCD1)
                          EXEC dbo.usp_ETL_Aplicar<Dim> ?    (SCD2, System::StartTime)
     Registrar fin

   Data Flow:
     Origen  ->  [Calcular columnas: Derived Column]  ->  Contar filas: Row Count
       ->  Buscar en <Dim>: Lookup (Full cache) por la llave de negocio,
           devuelve los atributos actuales como dw_<atributo>
           (SCD2: solo la versión vigente, WHERE fecha_fin IS NULL)
             No Match  -> Insertar nuevos en <Dim>   (OLE DB Destination)
             Match     -> Detectar cambios: Conditional Split
                            SCD1: "Con cambios"      -> stg.<Dim>_Cambios
                            SCD2: "Cambio historico" -> stg.<Dim>_Historico
                                  "Cambio tipo 1"    -> stg.<Dim>_Tipo1
                            Sin cambios              -> (se descarta)

   Condición de cambio, nula-segura, por atributo:
     REPLACENULL((DT_WSTR,600)[col],"") != REPLACENULL((DT_WSTR,600)[dw_col],"")
   unidas con ||. En SCD2 "Cambio historico" se evalúa primero.

   ¿Por qué staging + procedimiento y no OLE DB Command? El OLE DB Command
   ejecuta un UPDATE por fila; el procedimiento aplica todos los cambios
   en una sola operación (set-based), dentro de una transacción.
   Los procedimientos están en 05_Staging_SCD.sql.
   ===================================================================== */


/* =====================================================================
   1) Dim_Fecha.dtsx
   Solo un Execute SQL Task "Llenar DimFecha" (OLE_BikeStoresDW):
       EXEC dbo.usp_LlenarDimFecha;
       SELECT COUNT(*) AS filas FROM dbo.DimFecha;   -> User::FilasCargadas
   (El SP es idempotente: solo inserta los días que falten.)
   ===================================================================== */


/* =====================================================================
   2) Dim_Tienda.dtsx  (SCD1)
   Origen stores -> Contar filas -> Buscar en DimTienda (store_id)
   Atributos tipo 1: store_name, phone, email, street, city, state, zip_code
   ===================================================================== */
SELECT store_id, store_name, phone, email, street, city, state, zip_code
FROM sales.stores;
GO


/* =====================================================================
   3) Dim_Empleado.dtsx  (SCD1)
   Origen staffs -> Calcular columnas -> Contar filas -> Buscar en DimEmpleado (staff_id)
   Calcular columnas (Derived Column):
     nombre_completo = (DT_STR,101,1252)(TRIM(first_name) + " " + TRIM(last_name))
     nombre_gerente  = ISNULL(gerente_nombre) ? (DT_STR,101,1252)NULL(DT_STR,101,1252)
                       : (DT_STR,101,1252)(TRIM(gerente_nombre) + " " + TRIM(gerente_apellido))
     activo          = (DT_STR,10,1252)(active == 1 ? "Activo" : "Inactivo")
   Atributos tipo 1: nombre_completo, email, phone, activo, tienda, nombre_gerente
   ===================================================================== */
SELECT  s.staff_id, s.first_name, s.last_name, s.email, s.phone, s.active,
        st.store_name AS tienda,
        m.first_name  AS gerente_nombre,
        m.last_name   AS gerente_apellido
FROM sales.staffs s
JOIN sales.stores st     ON st.store_id = s.store_id
LEFT JOIN sales.staffs m ON m.staff_id  = s.manager_id;   -- LEFT: la jefa general no tiene gerente
GO


/* =====================================================================
   4) Dim_Cliente.dtsx  (SCD2)
   Origen customers -> Calcular columnas -> Contar filas -> Buscar en DimCliente (customer_id, vigente)
   Calcular columnas (Derived Column):
     nombre_completo = (DT_STR,511,1252)(TRIM(first_name) + " " + TRIM(last_name))
     fecha_inicio    = (DT_DBTIMESTAMP)@[System::StartTime]
   Atributos históricos (nueva versión): street, city, state, zip_code
   Atributos tipo 1 (se sobrescriben en todas las versiones): nombre_completo, phone, email
   ===================================================================== */
SELECT customer_id, first_name, last_name, phone, email, street, city, state, zip_code
FROM sales.customers;
GO


/* =====================================================================
   5) Dim_Producto.dtsx  (SCD2)
   Origen products -> Calcular columnas -> Contar filas -> Buscar en DimProducto (product_id, vigente)
   (Marca y categoría se "aplanan" con JOIN en la consulta.)
   Calcular columnas: fecha_inicio = (DT_DBTIMESTAMP)@[System::StartTime]
   Atributos históricos: list_price, marca, categoria
   Atributos tipo 1: product_name, model_year
   ===================================================================== */
SELECT  p.product_id, p.product_name,
        b.brand_name    AS marca,
        c.category_name AS categoria,
        p.model_year, p.list_price
FROM production.products p
JOIN production.brands b     ON b.brand_id    = p.brand_id
JOIN production.categories c ON c.category_id = p.category_id;
GO


/* =====================================================================
   6) Dim_Orden.dtsx  (SCD1)
   Origen orders -> Calcular columnas -> Contar filas -> Buscar en DimOrden (order_id)
   Calcular columnas (Derived Column):
     estado_descripcion = (DT_STR,20,1252)(order_status == 1 ? "Pending"
                           : order_status == 2 ? "Processing"
                           : order_status == 3 ? "Rejected"
                           : order_status == 4 ? "Completed" : "Desconocido")
   Atributos tipo 1: order_status, estado_descripcion
   ===================================================================== */
SELECT order_id, order_status
FROM sales.orders;
GO


/* =====================================================================
   7) Fact_Ventas.dtsx
   Control Flow:
     Registrar inicio
     Vaciar FactVentas -> TRUNCATE TABLE dbo.FactVentas;
         (recarga completa: ~4,700 filas; así una orden que se envía
          después actualiza su fecha_envio_key, y la PK evita duplicados)
     Cargar FactVentas -> Data Flow
     Registrar fin

   Data Flow:
     Origen ventas (consulta de abajo)
     -> Calcular llaves y montos (Derived Column):
          fecha_orden_key     = YEAR(order_date)*10000 + MONTH(order_date)*100 + DAY(order_date)
          fecha_requerida_key = YEAR(required_date)*10000 + MONTH(required_date)*100 + DAY(required_date)
          fecha_envio_key     = ISNULL(shipped_date) ? 99991231
                                : YEAR(shipped_date)*10000 + MONTH(shipped_date)*100 + DAY(shipped_date)
          monto_bruto         = (DT_NUMERIC,18,2)(quantity * list_price)
          monto_descuento     = (DT_NUMERIC,18,2)ROUND(quantity * list_price * discount, 2)
        (discount ya viene en decimal: 0.07 = 7 %, NO se divide entre 100)
     -> Calcular monto neto (Derived Column; un Derived Column no puede usar
        columnas que él mismo crea, por eso es un segundo componente):
          monto_neto = (DT_NUMERIC,18,2)(monto_bruto - monto_descuento)
        Así neto + descuento = bruto en cada línea y los totales cuadran al
        centavo con 04_Validacion_ETL.sql.
     -> Buscar tienda    (Full cache) SELECT tienda_sk, store_id FROM dbo.DimTienda
     -> Buscar empleado  (Full cache) SELECT empleado_sk, staff_id FROM dbo.DimEmpleado
     -> Buscar orden     (Full cache) SELECT orden_sk, order_id FROM dbo.DimOrden
     -> Buscar cliente vigente  (SCD2, por rango de fechas, ver abajo)
     -> Buscar producto vigente (SCD2, por rango de fechas, ver abajo)
        En los Lookup de hechos, las filas sin coincidencia siguen con el
        sk en NULL ("Ignore failure") ...
     -> Asignar miembro desconocido (Derived Column):
          xxx_sk = REPLACENULL(lkp_xxx_sk, -1)
        ... y aquí toman el miembro -1, así nunca se pierde una venta.
     -> Contar filas (Row Count)
     -> Destino FactVentas (OLE DB Destination, fast load, TABLOCK)
          cantidad <- quantity, precio_unitario <- list_price,
          porcentaje_descuento <- discount
   ===================================================================== */
SELECT  oi.order_id, oi.item_id, oi.product_id,
        o.customer_id, o.staff_id, o.store_id,
        o.order_date, o.required_date, o.shipped_date,     -- shipped_date puede ser NULL
        CAST(o.order_date AS DATETIME) AS order_datetime,  -- mismo tipo que fecha_inicio (Lookup SCD2)
        oi.quantity, oi.list_price, oi.discount            -- list_price = precio AL VENDER
FROM sales.order_items oi
JOIN sales.orders o ON o.order_id = oi.order_id;
GO

/* ---- Lookup SCD2 por RANGO DE FECHAS ------------------------------
   ¿Por qué? Si se usara "es_actual = 1", cuando un cliente se muda TODAS
   sus ventas viejas pasarían a la versión nueva (con la ciudad nueva) y
   el SCD2 no serviría. Se busca la versión vigente EN LA FECHA DE LA ORDEN.

   Buscar cliente vigente:
     Cache mode : No cache
     Consulta   : SELECT cliente_sk, customer_id, fecha_inicio FROM dbo.DimCliente
     Columnas   : customer_id -> customer_id, order_datetime -> fecha_inicio
                  salida: cliente_sk (como lkp_cliente_sk)
     Advanced   : consulta parametrizada (Parameter0 = customer_id,
                  Parameter1 = order_datetime):
       SELECT * FROM (SELECT cliente_sk, customer_id, fecha_inicio FROM dbo.DimCliente) AS refTable
       WHERE refTable.customer_id = ?
         AND refTable.fecha_inicio = (SELECT MAX(x.fecha_inicio) FROM dbo.DimCliente x
                                      WHERE x.customer_id = refTable.customer_id AND x.fecha_inicio <= ?)
   Las versiones son contiguas (usp_ETL_AplicarDimCliente cierra la vieja
   con fecha_fin = StartTime y abre la nueva con fecha_inicio = StartTime),
   por eso la versión vigente en la fecha D es la de MAYOR fecha_inicio <= D.
   La consulta parametrizada debe devolver las mismas columnas que la
   consulta principal (si no, SSIS da error de metadatos).

   Buscar producto vigente: igual, con producto_sk / product_id.
   --------------------------------------------------------------------- */


/* =====================================================================
   8) Fact_Inventario.dtsx   (snapshot diario)
   Control Flow:
     Registrar inicio
     Borrar foto del dia -> EXEC dbo.usp_ETL_PrepararFactInventario ?   (System::StartTime)
     Cargar FactInventario -> Data Flow
     Registrar fin

   Data Flow:
     Origen stocks (consulta de abajo)
     -> Calcular fecha y valor (Derived Column):
          fecha_key        = YEAR(@[System::StartTime])*10000
                             + MONTH(@[System::StartTime])*100 + DAY(@[System::StartTime])
          valor_inventario = (DT_NUMERIC,18,2)(cantidad_inventario * list_price)
     -> Buscar producto actual (Full cache):
          SELECT producto_sk, product_id FROM dbo.DimProducto WHERE es_actual = 1
        (aquí SÍ va la versión actual: la foto es de HOY)
     -> Buscar tienda (Full cache)
     -> Asignar miembro desconocido -> Contar filas -> Destino FactInventario
   ===================================================================== */
SELECT  s.store_id, s.product_id,
        ISNULL(s.quantity, 0) AS cantidad_inventario,   -- stocks.quantity admite NULL
        p.list_price
FROM production.stocks s
JOIN production.products p ON p.product_id = s.product_id;
GO


/* =====================================================================
   9) Master_ETL.dtsx   (orquestador)
     Registrar inicio
     Cargar dimensiones (Sequence Container, Execute Package Tasks en orden):
         Dim_Fecha -> Dim_Tienda -> Dim_Empleado -> Dim_Cliente
         -> Dim_Producto -> Dim_Orden -> Ajustar inicio SCD2
            (EXEC dbo.usp_AjustarInicioSCD2: la primera versión de cada
             cliente/producto vale desde 1900-01-01)
     Cargar hechos (Sequence Container):
         Fact_Ventas -> Fact_Inventario
     Contar filas cargadas -> Registrar fin
   Todas las restricciones son On Success: si una dimensión falla, los
   hechos no se cargan con llaves incompletas. El OnError de cada paquete
   deja el error en etl_log.
   ===================================================================== */
