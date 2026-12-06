# Proyecto 3: comprobaciones contra las especificaciones

Este documento reúne las evidencias del proyecto BikeStores (ETL, orquestador, Data Warehouse, cubo y dashboards). Para cada comprobación indica:

- qué requisito del enunciado (`Proyecto 3 2026 bases.pdf`) se verifica;
- cómo se hizo la prueba;
- qué cifra se esperaba y cuál se obtuvo;
- la captura que lo respalda.

Todas las capturas están en [`Evidencias/`](Evidencias/). Las salidas de texto completas de los scripts están en [`Evidencias/resultados/`](Evidencias/resultados/).

## 0. Entorno de las pruebas

| Elemento | Valor |
| --- | --- |
| Motor | SQL Server 2022 Developer, instancia `ChedxPc\SJ` (`.\SJ`) |
| Servicios | Database Engine, Integration Services (catálogo SSISDB), Analysis Services Tabular (`localhost\SJ`), SQL Server Agent |
| Herramientas | SSMS 22, Visual Studio 2026 con SSIS, Power BI Desktop |
| Bases | `BikeStores` (origen OLTP), `BikeStoresDW` (almacén), `BikeStoresCubo` (modelo tabular) |
| Fecha de las pruebas | 6/12/2026 |

> **Nota sobre la instancia.** El repositorio está configurado para `.\SQLDEV`, la máquina de Keyner. Estas pruebas se hicieron en `.\SJ`, así que se cambiaron dos valores **solo en local**:
>
> - el parámetro de proyecto SSIS `ServidorSQL`, en `BikeStoresETL/Project.params`;
> - el parámetro `ServidorSQL` del modelo de Power BI, en `Dashboards/BikeStores.SemanticModel/definition/expressions.tmdl`.
>
> Estos dos cambios **no se deben subir** al repositorio.

### Resumen de cumplimiento

| Entregable (enunciado) | Valor | Evidencias | Resultado |
| --- | --- | --- | --- |
| Transformaciones (ETL) | 30 | §1 | Cumple: cuadre 100 % con el origen (diferencia 0 en las 6 medidas) |
| Orquestador | 20 | §2 | Cumple: maestro desplegado en SSISDB y Job diario con 2 pasos exitosos |
| Modelado del DW | 30 | §3 y §4 | Cumple: estrella con 6 dimensiones y 2 hechos; 2 dimensiones SCD2 probadas antes y después |
| 2 Dashboards | 20 | §5 | Cumple: Ventas e Inventario, con totales, gráficos de detalle y los filtros pedidos, consultando el DW |
| Requisito 4 "Publicarlo en el servidor" | — | §2 y §4 | Cumple: el proyecto SSIS está en el catálogo y el cubo está desplegado en SSAS |

---

## 1. Transformaciones (ETL), 30 puntos

### 1.1 Qué pide el enunciado

- "Preparar las transformaciones necesarias".
- Conocer las cantidades vendidas, el total de ventas, el total de descuentos y la cantidad de facturas.
- Identificar las fechas de orden, requerida y envío.
- La unidad mínima de tiempo es el día.
- El nombre completo de clientes y empleados va en formato "nombre apellidos".

### 1.2 Los paquetes SSIS

El proyecto `BikeStoresETL` tiene 9 paquetes:

- 6 de dimensiones: `Dim_Fecha`, `Dim_Tienda`, `Dim_Empleado`, `Dim_Cliente`, `Dim_Producto` y `Dim_Orden`.
- 2 de hechos: `Fact_Ventas` y `Fact_Inventario`.
- 1 maestro: `Master_ETL`.

Todos siguen el mismo patrón:

1. **Registrar inicio** en la bitácora `etl_log`.
2. **Limpiar staging.**
3. **Data Flow de carga.**
4. **Aplicar cambios**, con el `MERGE` SCD1 o SCD2 sobre la dimensión.
5. **Registrar fin** con las filas cargadas.

#### `Dim_Cliente.dtsx`: dimensión SCD2

![Dim_Cliente, Control Flow](Evidencias/03_3_ssis_dim_cliente_control_flow.png)

El Control Flow tiene cinco tareas en secuencia: *Registrar inicio → Limpiar staging → Cargar DimCliente → Aplicar cambios → Registrar fin*.

![Dim_Cliente, Data Flow (parte 1)](Evidencias/03_4_ssis_dim_cliente_data_flow_1.png)
![Dim_Cliente, Data Flow (parte 2)](Evidencias/03_4_ssis_dim_cliente_data_flow_2.png)

El Data Flow aplica la lógica SCD2:

- **Origen customers:** lee `sales.customers`.
- **Calcular columnas** (Derived Column): arma `nombre_completo = first_name + " " + last_name`, que cumple el formato "nombre apellidos" del enunciado.
- **Contar filas** (Row Count): alimenta la bitácora.
- **Buscar en DimCliente** (Lookup contra la versión vigente):
  - *No Match:* el cliente es nuevo y va a **Insertar nuevos en DimCliente**.
  - *Match:* el cliente ya existe y pasa a **Detectar cambios** (Conditional Split), que tiene dos salidas:
    - **Cambio histórico** (ciudad, estado, etc.): va a *Staging DimCliente histórico*. "Aplicar cambios" cierra la versión vieja (`fecha_fin`, `es_actual = 0`) e inserta una nueva.
    - **Cambio tipo 1** (correo, teléfono): va a *Staging DimCliente tipo 1* y se sobrescribe sin crear versión.

Así se pueden ver juntos el Lookup y el Conditional Split con sus dos salidas, como pide el punto 3.3 de la guía de pendientes.

#### `Fact_Ventas.dtsx`: hecho de ventas

![Fact_Ventas, Control Flow](Evidencias/03_5_ssis_fact_ventas_control_flow.png)

El Control Flow es *Registrar inicio → Vaciar FactVentas → Cargar FactVentas → Registrar fin*. El hecho se recarga completo en cada corrida.

![Fact_Ventas, Data Flow (parte 1)](Evidencias/03_6_ssis_fact_ventas_data_flow_1.png)
![Fact_Ventas, Data Flow (parte 2)](Evidencias/03_6_ssis_fact_ventas_data_flow_2.png)

El Data Flow tiene estos pasos:

- **Origen ventas:** lee `order_items` unido a `orders`. Hay una fila por línea de orden.
- **Calcular llaves y montos** y **Calcular monto neto** (dos Derived Column):
  - convierten las tres fechas (`order_date`, `required_date`, `shipped_date`) a llaves `yyyymmdd`, con granularidad de **día**;
  - si la orden no se ha enviado, asignan **99991231**;
  - calculan `monto_bruto = quantity × list_price`, `monto_descuento = monto_bruto × discount` y el monto neto.
- **Los 5 Lookups:** *Buscar tienda*, *Buscar empleado*, *Buscar orden*, *Buscar cliente vigente* y *Buscar producto vigente*. Los dos últimos buscan la versión SCD2 que estaba vigente en la fecha de la orden (Lookup por rango de fechas).
- **Asignar miembro desconocido:** si algún Lookup no encuentra la llave, usa **-1**.
- **Contar filas** y **Destino FactVentas**.

Con esto quedan cubiertos los requisitos de negocio:

- cantidad (`cantidad`);
- total de ventas (`monto_bruto` y neto);
- descuentos (`monto_descuento`);
- facturas (conteo distinto de `orden_sk`);
- las tres fechas (`fecha_orden_key`, `fecha_requerida_key`, `fecha_envio_key`).

### 1.3 Cuadre del DW contra el origen

**Prueba.** Se ejecutó `SQL Scripts ETL/04_Validacion_ETL.sql`, secciones 1 a 4. La salida completa está en [`04_Validacion_ETL.txt`](Evidencias/resultados/04_Validacion_ETL.txt).

![Validación del ETL](Evidencias/03_2_validacion_etl.png)

| Medida | Esperado (origen) | Obtenido (DW) | Diferencia |
| --- | --- | --- | --- |
| Líneas de venta | 4,722 | 4,722 | 0 |
| Unidades vendidas | 7,078 | 7,078 | 0 |
| Facturas | 1,615 | 1,615 | 0 |
| Total descuentos | 889,879.17 | 889,879.17 | 0 |
| Ventas netas | 7,689,109.71 | 7,689,109.71 | 0 |
| Unidades en inventario (último snapshot) | 13,511 | 13,511 | 0 |

**Integridad referencial (sección 2).**

- Hay 0 filas de `FactVentas` en el miembro -1 para producto, cliente, empleado, tienda y orden. Todos los Lookups resolvieron.
- Hay **508 líneas sin fecha de envío**, apuntadas a `99991231`. Corresponden a órdenes pendientes, procesando o rechazadas.

**Dimensiones (sección 3).**

| Dimensión | Filas | Composición |
| --- | --- | --- |
| DimTienda | 4 | 3 tiendas + miembro -1 |
| DimEmpleado | 11 | 10 empleados + miembro -1 |
| DimOrden | 1,616 | 1,615 órdenes + miembro -1 |
| DimCliente | 1,446 | 1,446 vigentes |
| DimProducto | 322 | 322 vigentes |

Al momento de esta validación, en las dos dimensiones SCD2 todas las filas estaban vigentes. Todavía no se había hecho la prueba de historia.

**Bitácora (sección 4).** Los 9 registros de `etl_log` terminaron en **Exitoso**. Las filas cargadas son:

| Paquete | Filas |
| --- | --- |
| Dim_Fecha | 5,480 |
| Dim_Tienda | 3 |
| Dim_Empleado | 10 |
| Dim_Cliente | 1,445 |
| Dim_Producto | 321 |
| Dim_Orden | 1,615 |
| Fact_Ventas | 4,722 |
| Fact_Inventario | 939 |

**Conclusión.** El ETL lleva al DW exactamente los mismos totales que el origen, en las cuatro medidas de negocio que pide el enunciado y en el inventario, sin perder ni duplicar líneas.

---

## 2. Orquestador, 20 puntos

### 2.1 Qué pide el enunciado

- "Preparar las transformaciones necesarias **el job para ejecutar el ETL**".
- "Publicarlo en el servidor".

### 2.2 Paquete maestro `Master_ETL.dtsx`

![Master_ETL (1)](Evidencias/03_7_ssis_master_etl_1.png)
![Master_ETL (2)](Evidencias/03_7_ssis_master_etl_2.png)
![Master_ETL (3)](Evidencias/03_7_ssis_master_etl_3.png)

El maestro ejecuta los demás paquetes en este orden:

1. **Registrar inicio.**
2. **Contenedor "Cargar dimensiones"**, con tareas *Execute Package*: Dim_Fecha, Dim_Tienda, Dim_Empleado, Dim_Cliente, Dim_Producto y Dim_Orden, más *Ajustar inicio SCD2*.
3. **Contenedor "Cargar hechos"**: Fact_Ventas y Fact_Inventario.
4. **Contar filas cargadas.**
5. **Registrar fin.**

Separar los contenedores garantiza que los hechos se carguen después de las dimensiones, que es lo que necesitan los Lookups.

### 2.3 Despliegue en el catálogo SSISDB

**Prueba.** Se ejecutó `SQL Scripts ETL/06_Evidencias_Orquestador.sql`. La salida está en [`06_Evidencias_Orquestador.txt`](Evidencias/resultados/06_Evidencias_Orquestador.txt). También se usó la interfaz de SSMS.

![Catálogo y ejecuciones](Evidencias/04_1_orquestador_catalogo_ejecuciones.png)
![SSISDB y Job en el Explorador de objetos](Evidencias/04_3_catalogo_ssisdb_y_job.png)
![Informe "All Executions"](Evidencias/04_4_informe_todas_las_ejecuciones.png)

| Comprobación | Esperado | Obtenido |
| --- | --- | --- |
| Proyecto desplegado | Carpeta `BikeStores`, proyecto `BikeStoresETL`, 9 paquetes | Los 9 paquetes, desplegados el 6/12/2026 15:02 |
| Parámetro `ServidorSQL` en el catálogo | La instancia de trabajo | `.\SJ`. Las cadenas de conexión de `OLE_BikeStores` y `OLE_BikeStoresDW` lo usan. |
| Última ejecución del maestro | Exitoso | Ejecución 2, **Exitoso**, 22 s, ejecutada como `NT SERVICE\SQLAgent$SJ` |
| Tiempo por paquete | Todos exitosos | Los 59 nodos están en *Exitoso*. Cargar dimensiones tomó 8.9 s y Cargar hechos 7.1 s; Fact_Ventas fue el más pesado, con 5.6 s. |
| Informe *All Executions* | 1 ejecución correcta | 1 *Correcto*, 0 errores |

El paquete corrió desde el catálogo, con la cuenta del Agente, y no desde Visual Studio. Esto demuestra que la solución está **publicada en el servidor**.

### 2.4 Job de SQL Server Agent

![Pasos del Job](Evidencias/04_6_job_pasos.png)
![Programación del Job](Evidencias/04_7_job_programacion.png)
![Historial del Job](Evidencias/04_5_historial_job.png)
![Job y bitácora por consulta](Evidencias/04_2_orquestador_job_bitacora.png)

| Comprobación | Esperado | Obtenido |
| --- | --- | --- |
| Job | `JOB_ETL_BikeStores` habilitado | Habilitado |
| Paso 1 | Ejecutar `Master_ETL` desde SSISDB | "Ejecutar Master_ETL": **Exitoso**, 29 s |
| Paso 2 | Procesar el cubo | "Procesar cubo BikeStoresCubo" (comando TMSL `refresh`): **Exitoso**, 2 s |
| Programación | Diaria | "Diario 2:00 a. m.", activa, hora 02:00:00 |
| Resultado del Job | Exitoso | "The job succeeded… The last step to run was step 2" |

> `next_run_date` aparece como `0` en la consulta porque el Agente recalcula la próxima ejecución al refrescar su caché de programaciones. La programación está activa, como muestra la pestaña *Schedules*.

**Conclusión.** El ETL está automatizado de punta a punta. Un solo Job diario corre el maestro desde el catálogo y deja el cubo procesado con los datos nuevos. Cada corrida queda registrada en el historial del Agente, en SSISDB y en `etl_log`.

---

## 3. Modelado del Data Warehouse, 30 puntos

### 3.1 Qué pide el enunciado

- Dimensiones de producto, órdenes, sucursales (tiendas), clientes, empleados y fecha.
- El inventario también se modela.
- La granularidad es por día.
- El nombre completo va en formato "nombre apellidos".
- Debe haber **al menos 2 dimensiones SCD2** y el resto SCD1.

### 3.2 Modelo estrella

![Modelo en Power BI](Evidencias/07_7_modelo_powerbi.png)

El modelo es una estrella con 2 hechos y 6 dimensiones compartidas.

| Tabla | Tipo | Grano / SCD | Notas |
| --- | --- | --- | --- |
| `FactVentas` | Hecho | Una fila por línea de orden y por día | Medidas: `cantidad`, `monto_bruto`, `monto_descuento`. Tres llaves de fecha: orden, requerida y envío. |
| `FactInventario` | Hecho (snapshot) | Producto × tienda × día de la foto | Medidas: `cantidad_inventario`, `valor_inventario` |
| `DimFecha` | Dimensión | Día (5,479 días, de 2016-01-01 a 2030-12-31, más la fila 99991231) | Año, mes, día, día de la semana, fin de semana |
| `DimCliente` | Dimensión | **SCD2** | `nombre_completo` ("Debra Burks"); `fecha_inicio`, `fecha_fin`, `es_actual` |
| `DimProducto` | Dimensión | **SCD2** | Marca y categoría desnormalizadas; `list_price` versionado |
| `DimEmpleado` | Dimensión | SCD1 | `nombre_completo`, `nombre_gerente`, `tienda` |
| `DimTienda` | Dimensión | SCD1 | Sucursal |
| `DimOrden` | Dimensión | SCD1 | Estado de la orden (`estado_descripcion`) |

`FactVentas` se relaciona con `DimFecha` por la fecha de orden, que es la relación activa. Las relaciones de fecha requerida y de envío son inactivas. Así se cumple "identificar las fechas de emisión de la orden, requerido y de envío" sin tener tres tablas de fecha.

**Decisiones de diseño**

- **Cliente y Producto son SCD2.** Son los atributos que afectan el análisis histórico: la ubicación del cliente y el precio de lista. Una venta debe quedar asociada a la ciudad y al precio vigentes cuando ocurrió.
- **El inventario es un hecho de snapshot.** Es una cantidad medible por día; no es un atributo descriptivo, así que no va como dimensión.
- **Miembro -1 y fecha `99991231`.** Evitan llaves nulas en los hechos, para órdenes sin envío o llaves no encontradas.

### 3.3 Prueba de SCD2 (antes y después)

**Prueba.** Se siguió el procedimiento de la sección 5 de la guía, con la consulta [`05_SCD2_consulta.sql`](Evidencias/consultas/05_SCD2_consulta.sql):

1. Se tomó la foto del estado inicial.
2. En el **origen** se subió el precio del producto 2 un 10 % y se cambió la ciudad del cliente 1 a Houston, TX.
3. Se ejecutó el Job.
4. Se repitieron las consultas.
5. Se revirtió el origen.

**Antes**

![SCD2 antes](Evidencias/05_1_scd2_antes.png)

| Tabla | Filas | Estado |
| --- | --- | --- |
| DimProducto, producto 2 (Ritchey Timberwolf Frameset - 2016) | 1 | `list_price = 749.99`, `es_actual = 1` |
| DimCliente, cliente 1 (Debra Burks) | 1 | Orchard Park, NY, `es_actual = 1` |

Las ventas de Debra Burks son 11 líneas. El producto 2 tiene 45 unidades en inventario.

**Después del cambio**

Salida completa: [`05_SCD2_despues.txt`](Evidencias/resultados/05_SCD2_despues.txt).

![SCD2 después](Evidencias/05_2_scd2_despues.png)

| Comprobación | Esperado | Obtenido |
| --- | --- | --- |
| Versiones del producto 2 | 2 filas | sk 2: 749.99, `fecha_fin` 15:18:21, `es_actual = 0`. sk 322: **824.99**, vigente. |
| Versiones del cliente 1 | 2 filas | sk 1: Orchard Park, cerrada. sk 1446: **Houston, TX**, vigente. |
| Ventas históricas del cliente 1 | Siguen en la versión vieja | **11 líneas en `cliente_sk = 1` (Orchard Park)**. Ninguna pasó a Houston. |
| Inventario (snapshot de hoy) | Usa la versión vigente | 45 unidades en `producto_sk = 322` |

![SCD2 reflejado en el cubo](Evidencias/05_3_scd2_en_el_cubo.png)

En el cubo, una consulta DAX sobre las ventas de Debra Burks devuelve **27,888.17** en 3 facturas, asociadas a la versión histórica.

**Por qué esto demuestra que el SCD2 funciona.** El cambio del origen no reescribió la historia:

- las ventas pasadas siguen ligadas a la ciudad y al precio que tenían cuando ocurrieron;
- los hechos nuevos, como la foto de inventario de hoy, usan la versión vigente.

Esto se logra con dos piezas:

- el Conditional Split "Cambio histórico" de `Dim_Cliente`;
- el Lookup por rango de fechas de `Fact_Ventas`.

**Reversión**

Salida: [`05_SCD2_revertido.txt`](Evidencias/resultados/05_SCD2_revertido.txt).

El origen volvió a sus valores originales: `list_price = 749.99` y Orchard Park. Se volvió a correr el Job y se generó una **tercera versión** de cada registro:

- producto, sk 323: 749.99, vigente;
- cliente, sk 1447: Orchard Park, vigente.

Es el comportamiento correcto, porque el SCD2 guarda toda la historia, incluida la reversión. Las 11 líneas de venta siguen en la versión original (sk 1).

**Conclusión.** El DW tiene las 6 dimensiones pedidas y el inventario como hecho. La granularidad es por día y los nombres están en formato "nombre apellidos". Hay **2 dimensiones SCD2** (Cliente y Producto), y las demás son SCD1. Las dos SCD2 se probaron con datos reales.

---

## 4. Cubo SSAS Tabular (publicación en el servidor)

El enunciado pide "crear un cubo enfocado a sus ventas" y "publicarlo en el servidor".

![Cubo en SSMS](Evidencias/06_1_cubo_ssms.png)
![Propiedades del cubo](Evidencias/06_2_cubo_propiedades.png)

`BikeStoresCubo` está desplegado en `localhost\SJ`:

- nivel de compatibilidad 1600;
- 8 tablas: las 6 dimensiones y los 2 hechos.

La fecha de último procesamiento de la captura (15:18:38) es de una corrida del Job durante la prueba de SCD2. Las consultas de validación siguientes se hicieron después de revertir y reprocesar.

### Validación con DAX (`BikeStoresCubo/Validacion_Cubo.dax`)

![Totales del cubo](Evidencias/06_3_cubo_totales_dax.png)

| Medida | Esperado (DW) | Cubo |
| --- | --- | --- |
| Total ventas (neto) | 7,689,109.71 | 7,689,109.71 |
| Ventas brutas | — | 8,578,988.88 (= neto + descuentos) |
| Total descuentos | 889,879.17 | 889,879.17 |
| Cantidad vendida | 7,078 | 7,078 |
| Cantidad de facturas | 1,615 | 1,615 |
| Unidades en inventario | 13,511 | 13,511 |
| Valor del inventario | — | 19,819,582.65 |

![Ventas por año: orden contra envío](Evidencias/06_4_cubo_ventas_por_anio.png)

| Año | Por fecha de orden | Por fecha de envío |
| --- | --- | --- |
| 2016 | 2,427,376.17 | 2,372,846.88 |
| 2017 | 3,447,205.06 | 3,338,246.81 |
| 2018 | 1,814,528.48 | 951,515.45 |
| Sin año (`99991231`) | — | 1,026,500.57 |

Las dos columnas suman lo mismo, 7,689,109.71. La fila sin año son las órdenes no enviadas. Esto demuestra que la relación inactiva de fecha de envío funciona con `USERELATIONSHIP`, y que las tres fechas del negocio pueden analizarse sobre la misma `DimFecha`.

---

## 5. Dashboards, 20 puntos

### 5.1 Qué pide el enunciado

- **Ventas:**
  - total vendido y cantidad por producto, cliente, tienda, empleado y categoría;
  - filtros por **Cliente**, **Marca** y **rango de fechas**.
- **Inventario:**
  - total de inventario por categoría, marca y tienda;
  - filtros por **sucursal** y **categoría**.
- Los dos dashboards deben consultar el Almacén de Datos.
- Se piden totales generales, gráficos de detalle, buen diseño y filtros de búsqueda.

**Consultan el DW.** Las 8 tablas del modelo de Power BI usan `Sql.Database(ServidorSQL, "BikeStoresDW")` en modo **Import**. No leen el OLTP.

El entregable se guardó como [`Dashboards/BikeStores.pbix`](../Dashboards/BikeStores.pbix), de 428 KB y con los datos incluidos.

### 5.2 Dashboard de Ventas

![Ventas sin filtros](Evidencias/07_1_dashboard_ventas.png)

**Sin filtros**

| Tarjeta | Esperado | Obtenido |
| --- | --- | --- |
| Total vendido | 7,689,109.71 | $7.689.109,71 |
| Cantidad vendida | 7,078 | 7.078 |
| Facturas | 1,615 | 1.615 |
| Descuentos | 889,879.17 | $889.879,17 |

**Visuales de detalle**

- Top 10 productos.
- Top 10 clientes.
- Ventas por mes.
- Ventas por tienda: Baldwin $5,2 mill., Santa Cruz $1,6 mill., Rowlett $0,9 mill.
- Ventas por empleado.
- Ventas por categoría: Mountain Bikes 35,31 %, Road Bikes 21,66 %, etc.

Cubren las cinco vistas pedidas: producto, cliente, tienda (store), empleado (staff) y categoría.

**Filtros:** *Rango de fechas* (01/01/2016 – 28/12/2018), *Cliente* con búsqueda, y *Marca*.

**Filtro por Marca: Trek**

![Ventas filtradas por Trek](Evidencias/07_2_dashboard_ventas_filtro_trek.png)

| Tarjeta | Power BI | SQL sobre el DW |
| --- | --- | --- |
| Total vendido | $4.602.752,71 | 4,602,752.71 |
| Cantidad | 1.839 | 1,839 |
| Facturas | 883 | 883 |
| Descuentos | $526.629,20 | 526,629.20 |

Todos los visuales se recalculan solo con productos Trek.

**Filtro por Cliente, con búsqueda**

![Búsqueda en el filtro de cliente](Evidencias/07_3_dashboard_ventas_busqueda_cliente.png)

El filtro de cliente tiene cuadro de **búsqueda**: al escribir "Debra" la lista se reduce a *Debra Burks*. Esto atiende la "aplicación de filtros de búsquedas" del enunciado.

![Ventas filtradas por Debra Burks](Evidencias/07_4_dashboard_ventas_filtro_cliente.png)

Con Debra Burks seleccionada:

| Tarjeta | Valor |
| --- | --- |
| Total vendido | **$27.888,17** |
| Cantidad | 17 |
| Facturas | 3 |
| Descuentos | $2.757,70 |

El total coincide con el que dio el cubo en la prueba de SCD2 (§3.3). Las ventas por tienda se concentran en Baldwin Bikes, y las de empleado en Marcelene Boyer y Venita Daniel.

### 5.3 Dashboard de Inventario

![Inventario sin filtros](Evidencias/07_5_dashboard_inventario.png)

**Sin filtros**

| Tarjeta | Esperado | Obtenido |
| --- | --- | --- |
| Unidades en inventario | 13,511 | 13.511 |
| Valor del inventario | 19,819,582.65 | $19.819.582,65 |
| Fecha de la foto | Día de la carga | 06/12/2026 |

**Visuales**

- Unidades por **categoría**: Cruisers Bicycles 3,4 mil, Mountain Bikes 2,7 mil, etc.
- Unidades por **marca**: Trek 5,5 mil, Electra 5,0 mil, etc.
- Unidades por **tienda**: Baldwin 4,4 mil, Santa Cruz 4,5 mil, Rowlett 4,6 mil.
- Matriz categoría × tienda, con sus totales.

**Filtros:** *Sucursal* y *Categoría*.

**Filtro por Sucursal: Baldwin Bikes**

![Inventario filtrado por Baldwin Bikes](Evidencias/07_6_dashboard_inventario_filtro_sucursal.png)

| Tienda | Unidades (Power BI) | Unidades (SQL) | Valor (Power BI) | Valor (SQL) |
| --- | --- | --- | --- | --- |
| Baldwin Bikes | 4.359 | 4,359 | $6.473.126,28 | 6,473,126.28 |
| Rowlett Bikes | — | 4,620 | — | 6,859,214.21 |
| Santa Cruz Bikes | — | 4,532 | — | 6,487,242.16 |
| **Total** | 13.511 | 13,511 | $19.819.582,65 | 19,819,582.65 |

Los gráficos por categoría y por marca se recalculan para la sucursal. Por ejemplo, Cruisers Bicycles queda en 1.137 y Trek en 1.806.

**Conclusión.** Los dos dashboards muestran los totales generales y el detalle por todas las dimensiones que pide el enunciado. Tienen exactamente los filtros solicitados y sus cifras cuadran con el DW y con el cubo.

---

## 6. Trazabilidad de una misma cifra

El total de ventas netas se verificó en las cuatro capas de la solución. En todas da el mismo valor.

| Capa | Dónde | Valor |
| --- | --- | --- |
| Origen OLTP (`BikeStores`) | `04_Validacion_ETL.sql`, columna *origen* | 7,689,109.71 |
| Data Warehouse (`BikeStoresDW`) | `04_Validacion_ETL.sql`, columna *dw* | 7,689,109.71 |
| Cubo (`BikeStoresCubo`) | `Validacion_Cubo.dax` | 7,689,109.71 |
| Dashboard de Ventas (Power BI) | Tarjeta "Total vendido" | $7.689.109,71 |

Lo mismo ocurre con las unidades vendidas (7,078), las facturas (1,615), los descuentos (889,879.17) y el inventario (13,511 unidades y 19,819,582.65).

---

## 7. Índice de evidencias

| Archivo | Sección |
| --- | --- |
| `03_2_validacion_etl.png` | 1.3 Cuadre del ETL |
| `03_3_ssis_dim_cliente_control_flow.png` | 1.2 Dim_Cliente, Control Flow |
| `03_4_ssis_dim_cliente_data_flow_1.png`, `_2.png` | 1.2 Dim_Cliente, Data Flow (Lookup y Conditional Split) |
| `03_5_ssis_fact_ventas_control_flow.png` | 1.2 Fact_Ventas, Control Flow |
| `03_6_ssis_fact_ventas_data_flow_1.png`, `_2.png` | 1.2 Fact_Ventas, Data Flow (Derived Column y 5 Lookups) |
| `03_7_ssis_master_etl_1.png` a `_3.png` | 2.2 Master_ETL |
| `04_1_orquestador_catalogo_ejecuciones.png` | 2.3 Catálogo, parámetro y ejecuciones |
| `04_2_orquestador_job_bitacora.png` | 2.4 Job, historial y `etl_log` |
| `04_3_catalogo_ssisdb_y_job.png` | 2.3 Árbol SSISDB y Job |
| `04_4_informe_todas_las_ejecuciones.png` | 2.3 Informe All Executions |
| `04_5_historial_job.png` | 2.4 Historial del Job |
| `04_6_job_pasos.png`, `04_7_job_programacion.png` | 2.4 Pasos y programación |
| `05_1_scd2_antes.png`, `05_2_scd2_despues.png`, `05_3_scd2_en_el_cubo.png` | 3.3 Prueba SCD2 |
| `06_1_cubo_ssms.png` a `06_4_cubo_ventas_por_anio.png` | 4 Cubo |
| `07_1` a `07_6` | 5 Dashboards |
| `07_7_modelo_powerbi.png` | 3.2 Modelo estrella |
| `resultados/*.txt` | Salidas completas de los scripts |
