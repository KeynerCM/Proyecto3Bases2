# Proyecto 3 – BI sobre BikeStores (Bases de Datos II)

ETL (SSIS) → Data Warehouse `BikeStoresDW` → cubo (SSAS) → 2 dashboards (Power BI), orquestado con un Job de SQL Server Agent.

## Estructura

| Carpeta | Contenido |
| --- | --- |
| `SQL-Server-Sample-Database/` | Scripts oficiales de BikeStores (crear objetos, cargar datos, borrar) |
| `SQL Scripts/` | Tablas de origen separadas por archivo (referencia) |
| `SQL Scripts DW/` | **`01_Crear_BikeStoresDW.sql`** = script completo del DW (usar este). Los demás archivos son las mismas tablas por separado |
| `SQL Scripts ETL/` | Soporte del ETL (bitácora, staging SCD), documentación de los paquetes, validación, evidencias y carga de referencia |
| `BikeStoresETL/` | Proyecto SSIS (Visual Studio): 8 paquetes de carga + `Master_ETL` |
| `BikeStoresCubo/` | Proyecto Tabular de SSAS (cubo) y consultas DAX de validación |
| `Dashboards/` | Proyecto de Power BI (`BikeStores.pbip`): dashboards de Ventas e Inventario sobre el DW |
| `Despliegue/` | Catálogo SSISDB, despliegue del proyecto SSIS, despliegue del cubo y Job de SQL Server Agent |

## Orden de ejecución (desde cero)

1. Crear BD `BikeStores` → `create objects.sql` → `load data.sql` (en `SQL-Server-Sample-Database/`).
2. `SQL Scripts DW/01_Crear_BikeStoresDW.sql` (borra y recrea el DW, llena DimFecha y miembros -1).
3. `SQL Scripts ETL/02_ETL_Soporte.sql` (bitácora, limpieza del snapshot, vista `vw_InventarioActual`).
4. `SQL Scripts ETL/05_Staging_SCD.sql` (esquema `stg` y procedimientos que aplican los cambios SCD1/SCD2).
5. Cargar el DW con el ETL (ver abajo): Visual Studio, `DTExec` o el Job.
6. `SQL Scripts ETL/04_Validacion_ETL.sql` → todas las diferencias deben dar 0.

> Si se corre con `sqlcmd`, agregar `-I` (los scripts ya traen `SET QUOTED_IDENTIFIER ON`).
> Plan B sin SSIS: `90_Carga_Referencia_TSQL.sql` y luego `EXEC BikeStoresDW.dbo.usp_ETL_CargaReferencia;` (misma lógica, mismas cifras).

## Proyecto SSIS `BikeStoresETL`

- Abrir `BikeStoresETL/BikeStoresETL.slnx` (Visual Studio 2026) o directamente `BikeStoresETL/BikeStoresETL.dtproj` (Visual Studio 2022), con la extensión *SQL Server Integration Services Projects*.
- Versión destino: **SQL Server 2022**. Nivel de protección: `DontSaveSensitive` (autenticación de Windows, sin contraseñas guardadas).
- Conexiones a nivel de proyecto: `OLE_BikeStores` (origen) y `OLE_BikeStoresDW` (destino). El servidor sale del **parámetro de proyecto `ServidorSQL`** (por defecto `.\SQLDEV`): en otra máquina solo se cambia ese valor.
- Cada paquete registra inicio, fin, filas y errores en `dbo.etl_log`.

| Paquete | Flujo | Tipo |
| --- | --- | --- |
| `Dim_Fecha` | Execute SQL `usp_LlenarDimFecha` | estática |
| `Dim_Tienda` | Origen → Row Count → Lookup → nuevos a la Dim / cambios a staging → `usp_ETL_AplicarDimTienda` | SCD1 |
| `Dim_Empleado` | Origen (JOIN tienda + gerente) → Derived Column (`nombre_completo`, `nombre_gerente`, `activo`) → Lookup → Conditional Split | SCD1 |
| `Dim_Cliente` | Origen → Derived Column (`nombre_completo`) → Lookup versión vigente → Conditional Split (histórico / tipo 1) | SCD2 |
| `Dim_Producto` | Origen (JOIN marca/categoría) → Lookup versión vigente → Conditional Split (histórico / tipo 1) | SCD2 |
| `Dim_Orden` | Origen → Derived Column (`estado_descripcion`) → Lookup → Conditional Split | SCD1 |
| `Fact_Ventas` | TRUNCATE → Origen → 2 Derived Column (llaves de fecha y montos) → 5 Lookups (SCD2 por rango de fechas) → miembro -1 → Destino | hecho |
| `Fact_Inventario` | Borrar foto del día → Origen → Derived Column → 2 Lookups → miembro -1 → Destino | snapshot |
| `Master_ETL` | Contenedor *Cargar dimensiones* → `usp_AjustarInicioSCD2` → contenedor *Cargar hechos* | orquestador |

El detalle de cada paquete (consultas, expresiones, condiciones y Lookups) está en `SQL Scripts ETL/03_Consultas_SSIS.sql`.

Puntos importantes del diseño:
- Concatenar texto en una expresión da `DT_WSTR`; el DW es `VARCHAR` → se castea con `(DT_STR,largo,1252)`.
- `discount` ya es decimal (0.07 = 7 %); no se divide entre 100.
- `monto_neto = monto_bruto - monto_descuento` (segundo Derived Column) para cuadrar al centavo.
- Lookup de Cliente/Producto en `Fact_Ventas`: la versión vigente **en la fecha de la orden**, no `es_actual = 1` (si no, las ventas viejas se "mudan" a la versión nueva y el SCD2 no sirve).
- Los cambios de dimensiones se aplican en bloque con procedimientos (staging), no fila por fila.

## Cubo `BikeStoresCubo` (SSAS Tabular)

- Abrir `BikeStoresCubo/BikeStoresCubo.smproj` en Visual Studio con la extensión *Microsoft Analysis Services Projects*. Nivel de compatibilidad 1600 (SQL Server 2022). Servidor de despliegue: `localhost\SQLDEV`, base `BikeStoresCubo`.
- Origen: `BikeStoresDW` con la cuenta de servicio de SSAS (por eso el script `03_Permisos_Cubo.sql`).
- Tablas: las 6 dimensiones y los 2 hechos. Llaves subrogadas y columnas de los hechos ocultas; se usan las medidas.
- Relaciones: `FactVentas` → `DimFecha` por `fecha_orden_key` (activa); `fecha_requerida_key` y `fecha_envio_key` inactivas, usadas con `USERELATIONSHIP`. `FactInventario` → `DimFecha`, `DimProducto`, `DimTienda`.
- `DimFecha` marcada como tabla de fechas (la fila "Sin fecha" entra como 31/12/9999 para que la columna no tenga vacíos).
- Jerarquías: *Calendario* (Año → Trimestre → Mes → Día), *Categoría - Marca - Producto* y *Geografía* del cliente (Estado → Ciudad → Cliente).

| Medida | Definición |
| --- | --- |
| Total Ventas | `SUM(monto_neto)` |
| Ventas Brutas / Total Descuentos | `SUM(monto_bruto)` / `SUM(monto_descuento)` |
| Cantidad Vendida | `SUM(cantidad)` |
| Cantidad Facturas | `DISTINCTCOUNT(order_id)` |
| Ticket Promedio / % Descuento | Ventas entre facturas / descuentos entre ventas brutas |
| Ventas por Fecha de Envío / Requerida | `Total Ventas` con la relación inactiva correspondiente |
| Total Inventario / Valor Inventario | Semiaditivas: suman solo la foto más reciente del período (no se suman fotos de días distintos) |

Las consultas para comprobar las cifras y tomar las capturas están en `BikeStoresCubo/Validacion_Cubo.dax`.

## Dashboards (Power BI)

- Abrir `Dashboards/BikeStores.pbip` con Power BI Desktop. Es un *Proyecto de Power BI*: el modelo y el informe se guardan como archivos de texto, por eso se pueden versionar. Los datos no se guardan en el repo: al abrirlo por primera vez, usar **Actualizar** (o *Aplicar cambios*) para cargarlos desde el DW.
- Origen: `BikeStoresDW` en modo Importar. El servidor es el parámetro de Power Query `ServidorSQL` (por defecto `localhost\SQLDEV`; se cambia en *Transformar datos → Administrar parámetros*).
- Modelo: las 6 dimensiones y los 2 hechos con las mismas relaciones del cubo (fecha de orden activa; fecha requerida y de envío inactivas), `DimFecha` como tabla de fechas sin la fila "Sin fecha", y la tabla `Medidas` con Total Ventas, Cantidad Vendida, Cantidad Facturas, Total Descuentos, Ticket Promedio, Total Inventario y Valor Inventario (estas dos solo suman la foto más reciente).
- Página **Ventas**: tarjetas de total vendido, cantidad, facturas y descuentos; Top 10 productos y clientes, ventas por mes, tienda, empleado y categoría; filtros de rango de fechas, cliente (con búsqueda) y marca.
- Página **Inventario**: tarjetas de unidades, valor y fecha de la foto; inventario por categoría, marca y tienda y matriz categoría x tienda; filtros de sucursal y categoría.
- Los botones de la banda superior cambian de página (en Power BI Desktop, con Ctrl+clic).
- Para entregar un solo archivo: *Archivo → Guardar como → BikeStores.pbix*.

## Despliegue y Job (orquestador)

Requisitos: SQL Server con **Integration Services** instalado (para el catálogo), **Analysis Services** en modo Tabular y **SQL Server Agent** corriendo.

1. Compilar el proyecto en Visual Studio (*Build*) → genera `BikeStoresETL/bin/Development/BikeStoresETL.ispac`.
2. Crear el catálogo (una sola vez):
   `powershell -ExecutionPolicy Bypass -File Despliegue\01_Crear_Catalogo_SSISDB.ps1 -Servidor ".\SQLDEV" -Password "<contraseña>"`
3. Desplegar el proyecto en `SSISDB\BikeStores` (equivale a *Deploy* en Visual Studio):
   `powershell -ExecutionPolicy Bypass -File Despliegue\02_Desplegar_Proyecto.ps1 -Servidor ".\SQLDEV"`
4. Dar lectura del DW a la cuenta de SSAS: `Despliegue\03_Permisos_Cubo.sql`.
5. Desplegar y procesar el cubo (equivale a *Deploy* + *Process Full* en Visual Studio):
   `powershell -ExecutionPolicy Bypass -File Despliegue\04_Desplegar_Cubo.ps1 -Servidor "localhost\SQLDEV"`
6. Crear el Job `JOB_ETL_BikeStores` (diario 2:00 a. m.): paso 1 ejecuta `Master_ETL.dtsx` desde el catálogo y, si termina bien, el paso 2 procesa el cubo: `Despliegue\05_Crear_Job_ETL.sql`. La cuenta del Agent (`NT Service\SQLAgent$SQLDEV`) debe ser administradora de SSAS.
7. Probarlo: `EXEC msdb.dbo.sp_start_job N'JOB_ETL_BikeStores';`
8. Evidencias (despliegue, ejecuciones, historial del Job, bitácora): `SQL Scripts ETL/06_Evidencias_Orquestador.sql`; del cubo: `BikeStoresCubo/Validacion_Cubo.dax`.

## Cifras esperadas

| Medida | Valor |
| --- | --- |
| Líneas de venta (FactVentas) | 4,722 |
| Unidades vendidas | 7,078 |
| Facturas (`COUNT DISTINCT order_id`) | 1,615 |
| Total descuentos | 889,879.17 |
| Ventas netas | 7,689,109.71 |
| Ventas brutas | 8,578,988.88 |
| Unidades en inventario (snapshot) | 13,511 (939 filas) |
| Líneas sin fecha de envío (99991231) | 508 |
| Dimensiones | Tienda 3+1, Empleado 10+1, Orden 1,615+1, Cliente 1,445+1, Producto 321+1 (el +1 es el miembro -1) |

## Prueba SCD2 para la demo

En `04_Validacion_ETL.sql`, sección 5 (usa el producto 2, porque el producto 1 no tiene ventas): se cambia el precio de un producto y la ciudad de un cliente en el origen, se ejecuta el Job y se ve la versión vieja cerrada, la nueva vigente, las ventas históricas apuntando a la versión vieja y el inventario de hoy a la nueva.
