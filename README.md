# Proyecto 3 – Inteligencia de negocios sobre BikeStores

Proyecto de Bases de Datos II. Toma la base transaccional `BikeStores` y construye sobre ella una solución de BI completa:

- un proceso ETL en SSIS que carga un Data Warehouse en estrella (`BikeStoresDW`), con dimensiones SCD1 y SCD2;
- un orquestador: el paquete maestro desplegado en el catálogo SSISDB, que corre a diario desde un Job de SQL Server Agent;
- un cubo tabular de Analysis Services (`BikeStoresCubo`) con las medidas del negocio;
- dos dashboards de Power BI, uno de Ventas y otro de Inventario.

```mermaid
flowchart LR
    A[(BikeStores<br/>OLTP)] -->|SSIS<br/>8 paquetes + Master_ETL| B[(BikeStoresDW<br/>modelo estrella)]
    B -->|Process Full| C[[BikeStoresCubo<br/>SSAS Tabular]]
    B -->|Importar| D[Power BI<br/>Ventas e Inventario]
    J{{JOB_ETL_BikeStores<br/>SQL Server Agent}} -.->|paso 1| E[SSISDB<br/>Master_ETL.dtsx]
    E -.-> B
    J -.->|paso 2| C
```

## Contenido

- [Requisitos](#requisitos)
- [Estructura del repositorio](#estructura-del-repositorio)
- [Puesta en marcha desde cero](#puesta-en-marcha-desde-cero)
- [Data Warehouse](#data-warehouse-bikestoresdw)
- [Proyecto SSIS](#proyecto-ssis-bikestoresetl)
- [Orquestador](#orquestador-ssisdb-y-job)
- [Cubo](#cubo-bikestorescubo-ssas-tabular)
- [Dashboards](#dashboards-power-bi)
- [Cifras esperadas](#cifras-esperadas)
- [Prueba de SCD2](#prueba-de-scd2)
- [Documentación y evidencias](#documentación-y-evidencias)
- [Usar otra instancia de SQL Server](#usar-otra-instancia-de-sql-server)
- [Problemas frecuentes](#problemas-frecuentes)

## Requisitos

| Componente | Versión usada | Para qué |
| --- | --- | --- |
| SQL Server 2022 (Developer) | instancia `.\SQLDEV` | Motor de bases de datos y SQL Server Agent |
| Integration Services | SQL Server 2022 | Catálogo SSISDB y ejecución de los paquetes |
| Analysis Services, modo Tabular | SQL Server 2022 | Cubo `BikeStoresCubo` |
| Visual Studio 2022 o 2026 | con *SQL Server Integration Services Projects* y *Microsoft Analysis Services Projects* | Editar y compilar el ETL y el cubo |
| SQL Server Management Studio | 20 o superior | Ejecutar scripts, revisar el catálogo, el Job y el cubo |
| Power BI Desktop | con soporte de proyectos `.pbip` | Dashboards |

## Estructura del repositorio

| Carpeta | Contenido |
| --- | --- |
| `SQL-Server-Sample-Database/` | Scripts oficiales de BikeStores: crear objetos, cargar datos y borrar. |
| `SQL Scripts/` | Tablas de origen, una por archivo (referencia). |
| `SQL Scripts DW/` | `01_Crear_BikeStoresDW.sql` es el script completo del DW y el que se usa. Los demás archivos son las mismas tablas por separado. |
| `SQL Scripts ETL/` | Soporte del ETL (bitácora, staging SCD), detalle de los paquetes, validación, evidencias y carga de referencia en T-SQL. |
| `BikeStoresETL/` | Proyecto SSIS: 8 paquetes de carga y el paquete maestro `Master_ETL`. |
| `BikeStoresCubo/` | Proyecto tabular de SSAS y consultas DAX de validación. |
| `Dashboards/` | Proyecto de Power BI (`BikeStores.pbip`) con los dashboards de Ventas e Inventario. |
| `Despliegue/` | Scripts del catálogo SSISDB, despliegue del proyecto SSIS, permisos y despliegue del cubo, y creación del Job. |
| `Documentacion/` | `Comprobaciones.md`, que verifica cada requisito del enunciado, y la carpeta `Evidencias/` con capturas, consultas y resultados. |

## Puesta en marcha desde cero

Los pasos asumen la instancia `.\SQLDEV`. Si la tuya tiene otro nombre, revisa primero [Usar otra instancia de SQL Server](#usar-otra-instancia-de-sql-server).

**1. Origen y Data Warehouse**

1. Crear la base `BikeStores` y ejecutar `create objects.sql` y `load data.sql` (en `SQL-Server-Sample-Database/`).
2. `SQL Scripts DW/01_Crear_BikeStoresDW.sql`: borra y recrea el DW, llena `DimFecha` y agrega los miembros desconocidos (-1).
3. `SQL Scripts ETL/02_ETL_Soporte.sql`: bitácora, limpieza del snapshot y vista `vw_InventarioActual`.
4. `SQL Scripts ETL/05_Staging_SCD.sql`: esquema `stg` y procedimientos que aplican los cambios SCD1 y SCD2.

**2. ETL**

5. Abrir `BikeStoresETL/BikeStoresETL.slnx` (VS 2026) o `BikeStoresETL/BikeStoresETL.dtproj` (VS 2022) y compilar (*Build*). Esto genera `BikeStoresETL/bin/Development/BikeStoresETL.ispac`.
6. Crear el catálogo, una sola vez:
   ```powershell
   powershell -ExecutionPolicy Bypass -File Despliegue\01_Crear_Catalogo_SSISDB.ps1 -Servidor ".\SQLDEV" -Password "<contraseña>"
   ```
7. Desplegar el proyecto en `SSISDB\BikeStores` (equivale a *Deploy* en Visual Studio):
   ```powershell
   powershell -ExecutionPolicy Bypass -File Despliegue\02_Desplegar_Proyecto.ps1 -Servidor ".\SQLDEV"
   ```

**3. Cubo**

8. `Despliegue/03_Permisos_Cubo.sql`: da lectura del DW a la cuenta de servicio de SSAS.
9. Desplegar y procesar el cubo (equivale a *Deploy* y *Process Full* en Visual Studio):
   ```powershell
   powershell -ExecutionPolicy Bypass -File Despliegue\04_Desplegar_Cubo.ps1 -Servidor "localhost\SQLDEV"
   ```
   Con `-SoloProcesar` reprocesa el cubo sin volver a desplegar el modelo.

**4. Orquestación y validación**

10. `Despliegue/05_Crear_Job_ETL.sql`: crea el Job `JOB_ETL_BikeStores`.
11. Ejecutarlo una vez: `EXEC msdb.dbo.sp_start_job N'JOB_ETL_BikeStores';`
12. `SQL Scripts ETL/04_Validacion_ETL.sql`: todas las diferencias entre el origen y el DW deben dar 0.
13. Abrir `Dashboards/BikeStores.pbip` en Power BI Desktop y pulsar **Actualizar**.

> Si los scripts se corren con `sqlcmd`, agregar `-I`. Los scripts ya traen `SET QUOTED_IDENTIFIER ON`, necesario por las columnas calculadas persistidas.
>
> Plan B sin SSIS: ejecutar `SQL Scripts ETL/90_Carga_Referencia_TSQL.sql` y luego `EXEC BikeStoresDW.dbo.usp_ETL_CargaReferencia;`. Aplica la misma lógica y da las mismas cifras.

## Data Warehouse `BikeStoresDW`

Modelo estrella con dos tablas de hechos que comparten dimensiones. Las dimensiones usan llave subrogada (`*_sk`, `IDENTITY`), salvo `DimFecha`, cuya llave es `AAAAMMDD`. Cada dimensión tiene un miembro desconocido con llave -1, al que apuntan los hechos cuando no encuentran su referencia.

| Tabla | Tipo | Grano o comportamiento |
| --- | --- | --- |
| `FactVentas` | Hecho transaccional | Una fila por línea de orden (`order_id`, `item_id`). Tiene tres fechas: orden, requerida y envío. |
| `FactInventario` | Hecho de snapshot | Una fila por fecha de la foto, producto y tienda. |
| `DimFecha` | Estática | Calendario completo y la fila `99991231` para "sin fecha". |
| `DimTienda` | SCD1 | Se sobrescriben los cambios. |
| `DimEmpleado` | SCD1 | Incluye el nombre completo, la tienda y el gerente. |
| `DimOrden` | SCD1 | Estado de la orden con su descripción. |
| `DimCliente` | SCD2 | Una versión por cambio, con `fecha_inicio`, `fecha_fin` y `es_actual` (columna calculada). |
| `DimProducto` | SCD2 | Igual que cliente; también guarda la marca y la categoría. |
| `etl_log` | Bitácora | Inicio, fin, filas y errores de cada paquete. |

## Proyecto SSIS `BikeStoresETL`

- Versión destino: **SQL Server 2022**. Nivel de protección: `DontSaveSensitive`, con autenticación de Windows y sin contraseñas guardadas.
- Conexiones a nivel de proyecto: `OLE_BikeStores` (origen) y `OLE_BikeStoresDW` (destino). El servidor sale del **parámetro de proyecto `ServidorSQL`** (por defecto `.\SQLDEV`).
- Cada paquete registra su ejecución en `dbo.etl_log`.

| Paquete | Flujo | Tipo |
| --- | --- | --- |
| `Dim_Fecha` | Execute SQL `usp_LlenarDimFecha` | estática |
| `Dim_Tienda` | Origen → Row Count → Lookup → nuevos a la dimensión, cambios a staging → `usp_ETL_AplicarDimTienda` | SCD1 |
| `Dim_Empleado` | Origen (JOIN tienda y gerente) → Derived Column (`nombre_completo`, `nombre_gerente`, `activo`) → Lookup → Conditional Split | SCD1 |
| `Dim_Cliente` | Origen → Derived Column (`nombre_completo`) → Lookup de la versión vigente → Conditional Split (histórico / tipo 1) | SCD2 |
| `Dim_Producto` | Origen (JOIN marca y categoría) → Lookup de la versión vigente → Conditional Split (histórico / tipo 1) | SCD2 |
| `Dim_Orden` | Origen → Derived Column (`estado_descripcion`) → Lookup → Conditional Split | SCD1 |
| `Fact_Ventas` | TRUNCATE → Origen → 2 Derived Column (llaves de fecha y montos) → 5 Lookups (SCD2 por rango de fechas) → miembro -1 → Destino | hecho |
| `Fact_Inventario` | Borrar la foto del día → Origen → Derived Column → 2 Lookups → miembro -1 → Destino | snapshot |
| `Master_ETL` | Contenedor *Cargar dimensiones* → `usp_AjustarInicioSCD2` → contenedor *Cargar hechos* | orquestador |

El detalle de cada paquete (consultas, expresiones, condiciones y Lookups) está en `SQL Scripts ETL/03_Consultas_SSIS.sql`.

Decisiones de diseño:

- Concatenar texto en una expresión da `DT_WSTR`, pero el DW usa `VARCHAR`. Por eso se castea con `(DT_STR,largo,1252)`.
- `discount` ya es decimal (0.07 = 7 %), así que no se divide entre 100.
- `monto_neto = monto_bruto - monto_descuento` se calcula en un segundo Derived Column para que cuadre al centavo.
- En `Fact_Ventas`, el Lookup de cliente y producto busca la versión vigente **en la fecha de la orden**, no la que tiene `es_actual = 1`. Si no, las ventas viejas se "mudarían" a la versión nueva y el SCD2 no serviría.
- Los cambios de las dimensiones se aplican en bloque con procedimientos (staging), no fila por fila.

## Orquestador: SSISDB y Job

- El proyecto se despliega en el catálogo `SSISDB`, carpeta `BikeStores`. Allí quedan el historial de ejecuciones y los informes estándar.
- El Job `JOB_ETL_BikeStores` corre a diario a las 2:00 a. m. y tiene dos pasos:
  1. Ejecuta `Master_ETL.dtsx` desde el catálogo.
  2. Si el paso 1 termina bien, procesa el cubo con un comando TMSL `refresh` de tipo `full`.
- La cuenta del Agent (`NT Service\SQLAgent$SQLDEV`) debe ser administradora de SSAS para poder procesar el cubo.
- Las consultas de evidencia (despliegue, ejecuciones, historial del Job y bitácora) están en `SQL Scripts ETL/06_Evidencias_Orquestador.sql`.

## Cubo `BikeStoresCubo` (SSAS Tabular)

- Abrir `BikeStoresCubo/BikeStoresCubo.smproj` en Visual Studio con la extensión *Microsoft Analysis Services Projects*. Nivel de compatibilidad 1600 (SQL Server 2022). Se despliega en `localhost\SQLDEV`, base `BikeStoresCubo`.
- Origen: `BikeStoresDW`, leído con la cuenta de servicio de SSAS (de ahí el script `03_Permisos_Cubo.sql`).
- Tablas: las 6 dimensiones y los 2 hechos. Las llaves subrogadas y las columnas de los hechos están ocultas; el análisis se hace con las medidas.
- Relaciones: `FactVentas` → `DimFecha` por `fecha_orden_key` (activa). `fecha_requerida_key` y `fecha_envio_key` son inactivas y se usan con `USERELATIONSHIP`. `FactInventario` se relaciona con `DimFecha`, `DimProducto` y `DimTienda`.
- `DimFecha` está marcada como tabla de fechas. La fila "Sin fecha" entra como 31/12/9999 para que la columna no tenga vacíos.
- Jerarquías: *Calendario* (Año → Trimestre → Mes → Día), *Categoría - Marca - Producto* y *Geografía* del cliente (Estado → Ciudad → Cliente).

| Medida | Definición |
| --- | --- |
| Total Ventas | `SUM(monto_neto)` |
| Ventas Brutas / Total Descuentos | `SUM(monto_bruto)` / `SUM(monto_descuento)` |
| Cantidad Vendida | `SUM(cantidad)` |
| Cantidad Facturas | `DISTINCTCOUNT(order_id)` |
| Ticket Promedio / % Descuento | Ventas entre facturas / descuentos entre ventas brutas |
| Ventas por Fecha de Envío / Requerida | `Total Ventas` con la relación inactiva correspondiente |
| Total Inventario / Valor Inventario | Semiaditivas: suman solo la foto más reciente del período, nunca fotos de días distintos |

Las consultas para comprobar las cifras están en `BikeStoresCubo/Validacion_Cubo.dax`.

## Dashboards (Power BI)

- Abrir `Dashboards/BikeStores.pbip` con Power BI Desktop. Es un *Proyecto de Power BI*: el modelo y el informe se guardan como archivos de texto y por eso se pueden versionar. Los datos no se guardan en el repositorio; al abrirlo por primera vez hay que pulsar **Actualizar** para cargarlos desde el DW.
- Origen: `BikeStoresDW` en modo Importar. El servidor es el parámetro de Power Query `ServidorSQL` (por defecto `localhost\SQLDEV`). Se cambia en *Transformar datos → Administrar parámetros*.
- Modelo: las mismas tablas y relaciones del cubo. `DimFecha` se carga sin la fila "Sin fecha", y la tabla `Medidas` agrupa Total Ventas, Cantidad Vendida, Cantidad Facturas, Total Descuentos, Ticket Promedio, Total Inventario y Valor Inventario.
- Tema: *Accessible Orchid*, incluido en el informe.

| Página | Contenido | Filtros |
| --- | --- | --- |
| Ventas | Tarjetas de total vendido, cantidad, facturas y descuentos. Top 10 de productos y de clientes, y ventas por mes, tienda, empleado y categoría; al pasar el cursor, cada gráfico de detalle muestra también la cantidad vendida. | Rango de fechas, cliente (con búsqueda) y marca |
| Inventario | Tarjetas de unidades, valor y fecha de la foto. Inventario por categoría, marca y tienda, y matriz categoría x tienda. | Sucursal y categoría |

Los botones de la banda superior cambian de página. En Power BI Desktop se activan con Ctrl+clic. Para entregar un solo archivo se usa *Archivo → Guardar como → BikeStores.pbix*.

## Cifras esperadas

Después de una carga completa, el DW, el cubo y Power BI deben dar las mismas cifras.

| Medida | Valor |
| --- | --- |
| Líneas de venta (`FactVentas`) | 4,722 |
| Unidades vendidas | 7,078 |
| Facturas (`COUNT DISTINCT order_id`) | 1,615 |
| Ventas brutas | 8,578,988.88 |
| Total descuentos | 889,879.17 |
| Ventas netas | 7,689,109.71 |
| Unidades en inventario (snapshot) | 13,511 (939 filas) |
| Valor del inventario | 19,819,582.65 |
| Líneas sin fecha de envío (`99991231`) | 508 |
| Filas por dimensión | Tienda 3+1, Empleado 10+1, Orden 1,615+1, Cliente 1,445+1, Producto 321+1 (el +1 es el miembro -1) |

## Prueba de SCD2

La sección 5 de `SQL Scripts ETL/04_Validacion_ETL.sql` hace la prueba. Usa el producto 2, porque el producto 1 no tiene ventas.

1. Cambia el precio de un producto y la ciudad de un cliente en el origen.
2. Ejecuta el Job.
3. Comprueba que la versión vieja quedó cerrada y la nueva vigente.
4. Comprueba que las ventas históricas siguen apuntando a la versión vieja y que el inventario de hoy usa la nueva.

El mismo script trae al final la reversión del origen.

## Documentación y evidencias

[`Documentacion/Comprobaciones.md`](Documentacion/Comprobaciones.md) recorre cada requisito del enunciado. Para cada uno indica cómo se probó, la cifra esperada, la obtenida y la captura que lo respalda. Cubre transformaciones, orquestador, modelo del DW, SCD2, cubo y dashboards, y sigue una misma cifra desde el origen hasta el dashboard.

| Carpeta | Contenido |
| --- | --- |
| `Documentacion/Evidencias/` | Capturas numeradas por sección: `03_*` ETL, `04_*` orquestador, `05_*` SCD2, `06_*` cubo y `07_*` dashboards. |
| `Documentacion/Evidencias/consultas/` | Consultas usadas en las pruebas. |
| `Documentacion/Evidencias/resultados/` | Salida de texto completa de los scripts de validación y evidencias. |

## Usar otra instancia de SQL Server

El repositorio está configurado para `.\SQLDEV`. En otra instancia (por ejemplo `.\SJ`), cambia estos valores en tu copia local:

| Dónde | Qué cambiar |
| --- | --- |
| `BikeStoresETL/Project.params` (o *Parámetros del proyecto* en Visual Studio) | `ServidorSQL` |
| Scripts `Despliegue/01` y `02` | Parámetro `-Servidor` |
| `Despliegue/03_Permisos_Cubo.sql` | `NT Service\MSOLAP$SQLDEV` → `NT Service\MSOLAP$<instancia>` |
| `BikeStoresCubo/Model.bim` | `Data Source` de la conexión al DW |
| `Despliegue/04_Desplegar_Cubo.ps1` | Parámetro `-Servidor` |
| Administradores de SSAS | Agregar `NT Service\SQLAgent$<instancia>` |
| `Dashboards/BikeStores.SemanticModel/definition/expressions.tmdl` (o *Administrar parámetros*) | `ServidorSQL` |

`05_Crear_Job_ETL.sql` no necesita cambios: toma el servidor de `@@SERVERNAME`.

## Problemas frecuentes

| Síntoma | Causa y solución |
| --- | --- |
| `Connection manager "{GUID}" does not exist` al validar un paquete | Se abrió un `.dtsx` suelto o la carpeta. Las conexiones son de proyecto: abre el `.slnx` o el `.dtproj`. |
| Error de `QUOTED_IDENTIFIER` al correr un script con `sqlcmd` | Falta el parámetro `-I`. |
| El cubo falla al procesar por falta de acceso a `BikeStoresDW` | La cuenta de servicio de SSAS no tiene lectura: ejecuta `03_Permisos_Cubo.sql` con el nombre de tu instancia. |
| El paso 2 del Job falla y el paso 1 termina bien | La cuenta del Agent no es administradora de SSAS. |
| Visual Studio no abre `BikeStoresCubo.smproj` | Falta la extensión *Microsoft Analysis Services Projects*. |
| Los dashboards abren vacíos | Los datos no se versionan: pulsa **Actualizar** y revisa el parámetro `ServidorSQL`. |
| Los botones de página no responden en Desktop | En Power BI Desktop se usan con Ctrl+clic. |
