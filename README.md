# Proyecto 3 – BI sobre BikeStores (Bases de Datos II)

ETL (SSIS) → Data Warehouse `BikeStoresDW` → cubo (SSAS) → 2 dashboards (Power BI), orquestado con un Job de SQL Server Agent.

## Estructura

| Carpeta | Contenido |
| --- | --- |
| `SQL-Server-Sample-Database/` | Scripts oficiales de BikeStores (crear objetos, cargar datos, borrar) |
| `SQL Scripts/` | Tablas de origen separadas por archivo (referencia) |
| `SQL Scripts DW/` | **`01_Crear_BikeStoresDW.sql`** = script completo del DW (usar este). Los demás archivos son las mismas tablas por separado |
| `SQL Scripts ETL/` | Soporte del ETL, consultas para SSIS, validación y carga de referencia |
| `BikeStoresETL/` | Proyecto SSIS (Visual Studio) |

## Orden de ejecución (desde cero)

1. Crear BD `BikeStores` → `create objects.sql` → `load data.sql` (en `SQL-Server-Sample-Database/`).
2. `SQL Scripts DW/01_Crear_BikeStoresDW.sql` (borra y recrea el DW, llena DimFecha y miembros -1).
3. `SQL Scripts ETL/02_ETL_Soporte.sql` (bitácora, limpieza del snapshot, vista `vw_InventarioActual`).
4. Cargar el DW:
   - **Oficial:** paquete SSIS `Master_ETL.dtsx` (o el Job).
   - **Referencia/plan B:** `90_Carga_Referencia_TSQL.sql` y luego `EXEC BikeStoresDW.dbo.usp_ETL_CargaReferencia;`
5. `SQL Scripts ETL/04_Validacion_ETL.sql` → todas las diferencias deben dar 0.

> Si se corre con `sqlcmd`, agregar `-I` o usar el script 01 tal cual (ya trae `SET QUOTED_IDENTIFIER ON`).

## Cifras esperadas (para validar SSIS)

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

## Estado por fase

| Fase | Valor | Estado |
| --- | --- | --- |
| 1. Origen BikeStores | – | ✅ |
| 2. Modelado del DW | 30 | ✅ Probado: crea sin errores, cuadra con el origen, SCD2 verificado |
| 3. ETL SSIS | 30 | ⏳ Proyecto creado (solo `Package.dtsx` vacío). Consultas y expresiones listas en `03_Consultas_SSIS.sql` |
| 4. Orquestador (maestro + Job) | 20 | ⏳ Pendiente (necesita SSISDB) |
| 5. Cubo SSAS Tabular | – | ⏳ Pendiente (necesita SSAS instalado) |
| 6. Dashboards Power BI | 20 | ⏳ Se puede empezar YA contra el DW cargado con la carga de referencia |

## Paquetes SSIS a construir

Todo lo que va dentro de cada paquete (consulta de origen, expresiones del Derived Column, configuración del wizard SCD y de los Lookup) está en **`SQL Scripts ETL/03_Consultas_SSIS.sql`**.

| Paquete | Flujo | Notas |
| --- | --- | --- |
| `Dim_Fecha` | Execute SQL `EXEC dbo.usp_LlenarDimFecha` | idempotente |
| `Dim_Tienda` | Source → SCD (todo *changing*) | SCD1 |
| `Dim_Empleado` | Source (JOIN tienda + self-join gerente) → Derived Column → SCD | SCD1, `nombre_completo` |
| `Dim_Cliente` | Source → Derived Column → SCD (*historical*: street/city/state/zip) | SCD2, fechas con `System::StartTime` |
| `Dim_Producto` | Source (JOIN marca/categoría) → SCD (*historical*: list_price/marca/categoria) | SCD2 |
| `Dim_Orden` | Source → Derived Column (descripción del estado) → SCD | SCD1 |
| `Fact_Ventas` | TRUNCATE → Source → Derived Column ×2 → 5 Lookups → Row Count → Destination | Lookup SCD2 **por rango de fechas** |
| `Fact_Inventario` | `usp_ETL_PrepararFactInventario` → Source → Derived Column → 2 Lookups → Destination | snapshot diario |
| `Master_ETL` | Secuencia Dimensiones → `usp_AjustarInicioSCD2` → Secuencia Hechos; log en `etl_log` | luego deploy a SSISDB + Job |

Trampas de SSIS ya resueltas en las expresiones:
- Concatenar texto en una expresión da `DT_WSTR`; el DW es `VARCHAR` → castear con `(DT_STR,largo,1252)`.
- `discount` ya es decimal (0.07 = 7 %); no dividir entre 100.
- `monto_neto = monto_bruto - monto_descuento` (2.º Derived Column) para cuadrar al centavo.
- Lookup de Cliente/Producto: la versión vigente **en la fecha de la orden**, no `es_actual = 1` (si no, las ventas viejas se "mudan" a la versión nueva y el SCD2 no sirve).

## Prueba SCD2 para la demo

En `04_Validacion_ETL.sql`, sección 5 (usa el producto 2, porque el producto 1 no tiene ventas). Ya probada con la carga de referencia: la versión vieja queda cerrada, las ventas históricas siguen apuntando a ella y el inventario usa la nueva.
