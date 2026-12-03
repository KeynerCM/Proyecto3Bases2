/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Fase 2: Creación del Data Warehouse BikeStoresDW
   ---------------------------------------------------------------------
   Modelo: ESQUEMA ESTRELLA (Kimball)
     - 6 dimensiones: DimFecha, DimTienda, DimEmpleado, DimCliente,
                      DimProducto, DimOrden
     - 2 tablas de hechos: FactVentas, FactInventario
   SCD2 (guardan historia): DimCliente, DimProducto
   SCD1 (sobrescriben):     DimTienda, DimEmpleado, DimOrden
   Granularidad de tiempo:  DÍA

   Orden de ejecución: este script completo, una sola vez.
   Se puede re-ejecutar: borra y recrea la BD.
   ===================================================================== */

USE master;
GO

-- Obligatorio: los índices filtrados (UX_*_vigente) y las columnas
-- calculadas PERSISTED (es_actual) exigen QUOTED_IDENTIFIER y ANSI_NULLS
-- en ON al crear las tablas Y al crear los procedimientos que las
-- modifican. SSMS los trae en ON, pero sqlcmd no (falla con Msg 1934).
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   0. CREAR LA BASE DE DATOS
   El DW es una BD SEPARADA de BikeStores (la transaccional/OLTP).
   ¿Por qué? Porque el DW está optimizado para CONSULTAR (lecturas
   masivas, sumas, agrupaciones), no para registrar ventas. Así los
   reportes no le quitan rendimiento al sistema que vende.
   --------------------------------------------------------------------- */
IF DB_ID('BikeStoresDW') IS NOT NULL
BEGIN
    ALTER DATABASE BikeStoresDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE BikeStoresDW;
END
GO

CREATE DATABASE BikeStoresDW;
GO

-- Modelo de recuperación SIMPLE: el DW se puede reconstruir con el ETL,
-- así que no necesitamos backups de log; esto evita que el log crezca
-- enormemente durante las cargas masivas.
ALTER DATABASE BikeStoresDW SET RECOVERY SIMPLE;
GO

USE BikeStoresDW;
GO


/* =====================================================================
   1. DIMENSIONES
   ---------------------------------------------------------------------
   Reglas comunes a TODAS las dimensiones:

   a) LLAVE SUBROGADA (xxx_sk INT IDENTITY):
      Es una llave propia del DW, independiente del sistema origen.
      - Es obligatoria para SCD2: un mismo cliente (customer_id = 5)
        puede tener VARIAS filas (versiones), así que customer_id ya
        no sirve como PK. Cada versión tiene su propio sk.
      - Los INT son pequeños y rápidos para los JOIN con los hechos.

   b) LLAVE DE NEGOCIO (customer_id, product_id, ...):
      Se guarda para que el ETL sepa a qué registro del origen
      corresponde cada fila (la usa el Lookup / componente SCD).

   c) MIEMBRO DESCONOCIDO (sk = -1):
      Si en el ETL un hecho no encuentra su dimensión (dato nulo o
      inconsistente), se le asigna -1 en vez de perder la fila o
      romper la FK. Así los totales siempre cuadran con el origen.

   d) Tipos de datos IGUALES al origen (VARCHAR, DECIMAL(10,2)...):
      BikeStores usa VARCHAR; si aquí usáramos NVARCHAR, SSIS exigiría
      un "Data Conversion" en cada flujo (DT_STR -> DT_WSTR).
   ===================================================================== */


/* ---------------------------------------------------------------------
   1.1 DimFecha  (dimensión de tiempo, estática)
   - Unidad mínima = DÍA (requisito del enunciado): una fila por día.
   - PK "inteligente" AAAAMMDD (ej. 20170315) en vez de IDENTITY:
     el ETL la calcula directo desde la fecha sin hacer Lookup,
     y es legible al revisar la tabla de hechos.
   - Se usa 3 veces desde FactVentas (fecha de orden, requerida y
     de envío): es una dimensión "role-playing".
   - Atributos descriptivos (nombre de mes, trimestre...) para que
     Power BI pueda agrupar y filtrar sin calcular nada.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimFecha (
    fecha_key      INT          NOT NULL,  -- AAAAMMDD
    fecha          DATE         NULL,      -- NULL solo en el miembro desconocido
    dia            TINYINT      NULL,
    dia_semana     TINYINT      NULL,      -- 1 = Lunes ... 7 = Domingo
    nombre_dia     VARCHAR(15)  NOT NULL,
    semana_anio    TINYINT      NULL,
    mes            TINYINT      NULL,
    nombre_mes     VARCHAR(15)  NOT NULL,
    trimestre      TINYINT      NULL,
    nombre_trimestre VARCHAR(10) NOT NULL, -- 'T1'...'T4'
    anio           SMALLINT     NULL,
    anio_mes       VARCHAR(7)   NOT NULL,  -- '2017-03', útil para ordenar ejes
    es_fin_semana  BIT          NULL,
    CONSTRAINT PK_DimFecha PRIMARY KEY CLUSTERED (fecha_key)
);
GO

/* ---------------------------------------------------------------------
   1.2 DimTienda  (SCD Tipo 1)
   Representa las sucursales (sales.stores).
   SCD1: si cambia el teléfono o la dirección de una tienda, se
   SOBRESCRIBE. No interesa analizar ventas por "la dirección vieja".
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimTienda (
    tienda_sk    INT IDENTITY(1,1) NOT NULL,
    store_id     INT           NOT NULL,   -- llave de negocio
    store_name   VARCHAR(255)  NOT NULL,
    phone        VARCHAR(25)   NULL,
    email        VARCHAR(255)  NULL,
    street       VARCHAR(255)  NULL,
    city         VARCHAR(255)  NULL,
    state        VARCHAR(10)   NULL,
    zip_code     VARCHAR(5)    NULL,
    CONSTRAINT PK_DimTienda PRIMARY KEY CLUSTERED (tienda_sk)
);
-- En SCD1 hay UNA sola fila por tienda: la llave de negocio es única.
-- El índice además acelera el Lookup del ETL.
CREATE UNIQUE INDEX UX_DimTienda_store_id ON dbo.DimTienda (store_id);
GO

/* ---------------------------------------------------------------------
   1.3 DimEmpleado  (SCD Tipo 1)
   Viene de sales.staffs.
   - nombre_completo: requisito del enunciado, formato "nombre apellidos"
     (se arma en el ETL con una Derived Column: first_name + ' ' + last_name).
   - Se DESNORMALIZA: guardamos el nombre de la tienda y del gerente
     aquí mismo (en vez de store_id / manager_id) para que el reporte
     no tenga que hacer más JOINs. Eso es típico de un esquema estrella.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimEmpleado (
    empleado_sk      INT IDENTITY(1,1) NOT NULL,
    staff_id         INT           NOT NULL,   -- llave de negocio
    nombre_completo  VARCHAR(101)  NOT NULL,   -- 50 + ' ' + 50
    email            VARCHAR(255)  NULL,
    phone            VARCHAR(25)   NULL,
    activo           VARCHAR(10)   NOT NULL,   -- 'Activo' / 'Inactivo' (legible en el reporte)
    tienda           VARCHAR(255)  NULL,       -- nombre de la tienda donde trabaja
    nombre_gerente   VARCHAR(101)  NULL,       -- nombre completo del jefe (NULL si no tiene)
    CONSTRAINT PK_DimEmpleado PRIMARY KEY CLUSTERED (empleado_sk)
);
CREATE UNIQUE INDEX UX_DimEmpleado_staff_id ON dbo.DimEmpleado (staff_id);
GO

/* ---------------------------------------------------------------------
   1.4 DimCliente  (SCD Tipo 2)  <-- guarda historia
   ¿Por qué SCD2? Si un cliente se muda de Buffalo (NY) a Houston (TX),
   sus compras ANTERIORES deben seguir contando para NY. Con SCD1 se
   sobrescribiría la ciudad y todas sus ventas "se mudarían" a TX,
   falseando los reportes por zona.

   Columnas de control SCD2:
   - fecha_inicio: desde cuándo es válida esta versión.
   - fecha_fin:    hasta cuándo. NULL = versión vigente.
     (Usamos NULL porque así trabaja el componente "Slowly Changing
      Dimension" de SSIS con el método de fechas inicio/fin.)
   - es_actual:    columna CALCULADA (1 si fecha_fin es NULL). No la
     llena nadie, SQL la deriva sola; sirve para filtrar fácil
     (WHERE es_actual = 1) en el Lookup de los hechos y en reportes.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimCliente (
    cliente_sk       INT IDENTITY(1,1) NOT NULL,
    customer_id      INT           NOT NULL,   -- llave de negocio (se repite entre versiones)
    nombre_completo  VARCHAR(511)  NOT NULL,   -- "nombre apellidos"
    phone            VARCHAR(25)   NULL,
    email            VARCHAR(255)  NULL,
    street           VARCHAR(255)  NULL,
    city             VARCHAR(50)   NULL,
    state            VARCHAR(25)   NULL,
    zip_code         VARCHAR(5)    NULL,
    fecha_inicio     DATETIME      NOT NULL,
    fecha_fin        DATETIME      NULL,
    es_actual        AS (CAST(CASE WHEN fecha_fin IS NULL THEN 1 ELSE 0 END AS BIT)) PERSISTED,
    CONSTRAINT PK_DimCliente PRIMARY KEY CLUSTERED (cliente_sk)
);
-- Aquí customer_id NO puede ser único (hay varias versiones), pero sí
-- debe existir UNA sola versión vigente por cliente. El índice filtrado
-- lo garantiza y además acelera el Lookup del ETL.
CREATE UNIQUE INDEX UX_DimCliente_vigente
    ON dbo.DimCliente (customer_id) WHERE fecha_fin IS NULL;
-- Índice para buscar la versión correcta por rango de fechas.
CREATE INDEX IX_DimCliente_historia
    ON dbo.DimCliente (customer_id, fecha_inicio, fecha_fin);
GO

/* ---------------------------------------------------------------------
   1.5 DimProducto  (SCD Tipo 2)  <-- guarda historia
   Viene de production.products + brands + categories, APLANADO:
   marca y categoría van como texto en la misma fila (copo de nieve
   -> estrella). Así Power BI filtra por marca/categoría sin JOINs extra.

   ¿Por qué SCD2? Si cambia el precio de lista, o un producto se
   reclasifica de categoría/marca, las ventas viejas deben quedar con
   el precio y la categoría que tenían cuando se vendieron.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimProducto (
    producto_sk      INT IDENTITY(1,1) NOT NULL,
    product_id       INT            NOT NULL,  -- llave de negocio
    product_name     VARCHAR(255)   NOT NULL,
    marca            VARCHAR(255)   NOT NULL,  -- brands.brand_name
    categoria        VARCHAR(255)   NOT NULL,  -- categories.category_name
    model_year       SMALLINT       NULL,
    list_price       DECIMAL(10,2)  NULL,
    fecha_inicio     DATETIME       NOT NULL,
    fecha_fin        DATETIME       NULL,
    es_actual        AS (CAST(CASE WHEN fecha_fin IS NULL THEN 1 ELSE 0 END AS BIT)) PERSISTED,
    CONSTRAINT PK_DimProducto PRIMARY KEY CLUSTERED (producto_sk)
);
CREATE UNIQUE INDEX UX_DimProducto_vigente
    ON dbo.DimProducto (product_id) WHERE fecha_fin IS NULL;
CREATE INDEX IX_DimProducto_historia
    ON dbo.DimProducto (product_id, fecha_inicio, fecha_fin);
GO

/* ---------------------------------------------------------------------
   1.6 DimOrden  (SCD Tipo 1)
   Atributos propios de la orden/factura que no son medidas.
   SCD1: el estado cambia (Pending -> Processing -> Completed) y solo
   interesa el estado actual, así que se sobrescribe.
   estado_descripcion: el número 1-4 no le dice nada al usuario del
   dashboard; se traduce en el ETL (Derived Column).
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimOrden (
    orden_sk            INT IDENTITY(1,1) NOT NULL,
    order_id            INT          NOT NULL,   -- llave de negocio / nº de factura
    order_status        TINYINT      NOT NULL,
    estado_descripcion  VARCHAR(20)  NOT NULL,   -- Pending/Processing/Rejected/Completed
    CONSTRAINT PK_DimOrden PRIMARY KEY CLUSTERED (orden_sk)
);
CREATE UNIQUE INDEX UX_DimOrden_order_id ON dbo.DimOrden (order_id);
GO


/* =====================================================================
   2. TABLAS DE HECHOS
   ---------------------------------------------------------------------
   Los hechos guardan MEDIDAS numéricas (lo que se suma) y LLAVES hacia
   las dimensiones (por qué se agrupa/filtra). Lo primero al diseñar un
   hecho es definir su GRANULARIDAD: qué representa UNA fila.
   ===================================================================== */

/* ---------------------------------------------------------------------
   2.1 FactVentas
   GRANULARIDAD: una fila por LÍNEA de orden (sales.order_items).
   ¿Por qué no una fila por orden? Porque una orden tiene varios
   productos, y el negocio quiere ventas POR PRODUCTO. Con el nivel
   más detallado podemos sumar hacia arriba cualquier cosa; al revés
   no se puede.

   Medidas (calculadas en el ETL con Derived Column):
     monto_bruto     = quantity * list_price
     monto_descuento = quantity * list_price * discount   (total pagado en descuentos)
     monto_neto      = quantity * list_price * (1 - discount)  (total de la venta)
   ¡Ojo! discount ya viene en decimal (0.07 = 7%), no se divide /100.

   Cantidad de facturas = COUNT(DISTINCT order_id) -> por eso order_id
   se guarda aquí como "dimensión degenerada" (un dato de la orden que
   vive en el hecho, sin tabla propia para contarlo).
   --------------------------------------------------------------------- */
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

/* ---------------------------------------------------------------------
   2.2 FactInventario  (hecho tipo SNAPSHOT / fotografía)
   GRANULARIDAD: una fila por producto x tienda x fecha de carga.
   El inventario no es un "evento" como una venta: es un ESTADO que se
   mide en un momento. Cada vez que corre el ETL se toma una "foto" de
   production.stocks con la fecha del día.

   Esto cubre la "dimensión de inventario" del enunciado: en Kimball el
   inventario se modela como hecho de snapshot relacionado con las
   dimensiones Producto y Tienda (y desde ahí, marca y categoría).

   IMPORTANTE para el dashboard: la cantidad de inventario NO se suma
   entre fechas distintas (sería contar el mismo stock varias veces);
   se filtra a la última fecha de carga.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.FactInventario (
    fecha_key            INT  NOT NULL,   -- fecha en que se tomó la foto
    producto_sk          INT  NOT NULL,
    tienda_sk            INT  NOT NULL,
    cantidad_inventario  INT            NOT NULL,   -- stocks.quantity
    valor_inventario     DECIMAL(18,2)  NOT NULL,   -- quantity * products.list_price
    CONSTRAINT PK_FactInventario PRIMARY KEY CLUSTERED (fecha_key, producto_sk, tienda_sk),
    CONSTRAINT FK_FI_Fecha    FOREIGN KEY (fecha_key)   REFERENCES dbo.DimFecha(fecha_key),
    CONSTRAINT FK_FI_Producto FOREIGN KEY (producto_sk) REFERENCES dbo.DimProducto(producto_sk),
    CONSTRAINT FK_FI_Tienda   FOREIGN KEY (tienda_sk)   REFERENCES dbo.DimTienda(tienda_sk)
);
CREATE INDEX IX_FI_Producto ON dbo.FactInventario (producto_sk);
CREATE INDEX IX_FI_Tienda   ON dbo.FactInventario (tienda_sk);
GO


/* =====================================================================
   3. TABLA DE BITÁCORA DEL ETL
   No es parte del modelo estrella; la usa el orquestador (fase 4)
   para registrar cada ejecución. Da evidencia para la nota y ayuda
   a depurar si el job falla.
   ===================================================================== */
CREATE TABLE dbo.etl_log (
    log_id          INT IDENTITY(1,1) PRIMARY KEY,
    paquete         VARCHAR(100)  NOT NULL,
    fecha_inicio    DATETIME      NOT NULL DEFAULT GETDATE(),
    fecha_fin       DATETIME      NULL,
    filas_cargadas  INT           NULL,
    estado          VARCHAR(20)   NOT NULL DEFAULT 'En proceso',  -- En proceso / Exitoso / Error
    mensaje         VARCHAR(4000) NULL
);
GO


/* =====================================================================
   4. PROCEDIMIENTO: LLENAR DimFecha
   ---------------------------------------------------------------------
   DimFecha no viene de ninguna tabla del origen: se GENERA.
   Rango 2016-01-01 a 2030-12-31:
     - Las órdenes de BikeStores van de 2016 a 2018 (+ fechas
       requeridas/envío un poco después).
     - FactInventario usa la fecha de HOY como fecha de la foto, así
       que el rango debe incluir el año actual o la FK fallará.
   Los nombres se arman con CHOOSE (y no con DATENAME) para que salgan
   en español sin depender del idioma de la sesión/servidor.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_LlenarDimFecha
    @fecha_desde DATE = '2016-01-01',
    @fecha_hasta DATE = '2030-12-31'
AS
BEGIN
    SET NOCOUNT ON;

    -- Generar todos los días del rango con un CTE recursivo
    ;WITH dias AS (
        SELECT @fecha_desde AS f
        UNION ALL
        SELECT DATEADD(DAY, 1, f) FROM dias WHERE f < @fecha_hasta
    ),
    calc AS (
        SELECT
            f,
            -- 1900-01-01 fue lunes -> esta fórmula da 1=Lunes...7=Domingo
            -- sin depender de SET DATEFIRST.
            (DATEDIFF(DAY, '19000101', f) % 7) + 1 AS dsem
        FROM dias
    )
    INSERT INTO dbo.DimFecha (fecha_key, fecha, dia, dia_semana, nombre_dia, semana_anio,
                              mes, nombre_mes, trimestre, nombre_trimestre, anio, anio_mes, es_fin_semana)
    SELECT
        YEAR(f) * 10000 + MONTH(f) * 100 + DAY(f),          -- AAAAMMDD
        f,
        DAY(f),
        dsem,
        CHOOSE(dsem, 'Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'),
        DATEPART(ISO_WEEK, f),
        MONTH(f),
        CHOOSE(MONTH(f), 'Enero','Febrero','Marzo','Abril','Mayo','Junio',
                         'Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre'),
        DATEPART(QUARTER, f),
        'T' + CAST(DATEPART(QUARTER, f) AS VARCHAR(1)),
        YEAR(f),
        CONVERT(VARCHAR(7), f, 120),                       -- 'AAAA-MM'
        CASE WHEN dsem IN (6, 7) THEN 1 ELSE 0 END
    FROM calc c
    -- Evita duplicados si el SP se ejecuta otra vez (lo llama el ETL)
    WHERE NOT EXISTS (SELECT 1 FROM dbo.DimFecha d
                      WHERE d.fecha_key = YEAR(c.f) * 10000 + MONTH(c.f) * 100 + DAY(c.f))
    OPTION (MAXRECURSION 0);  -- por defecto SQL corta la recursión en 100 niveles
END
GO


/* =====================================================================
   5. MIEMBROS DESCONOCIDOS
   ---------------------------------------------------------------------
   Se insertan ANTES de cualquier carga. IDENTITY_INSERT permite forzar
   el valor -1 en una columna IDENTITY (normalmente SQL no deja).
   ===================================================================== */

-- Fecha desconocida: para shipped_date NULL (orden aún no enviada)
INSERT INTO dbo.DimFecha (fecha_key, fecha, nombre_dia, nombre_mes, nombre_trimestre, anio_mes)
VALUES (99991231, NULL, 'Sin fecha', 'Sin fecha', 'Sin fecha', 'N/A');  -- anio_mes es VARCHAR(7)

SET IDENTITY_INSERT dbo.DimTienda ON;
INSERT INTO dbo.DimTienda (tienda_sk, store_id, store_name) VALUES (-1, -1, 'Desconocida');
SET IDENTITY_INSERT dbo.DimTienda OFF;

SET IDENTITY_INSERT dbo.DimEmpleado ON;
INSERT INTO dbo.DimEmpleado (empleado_sk, staff_id, nombre_completo, activo) VALUES (-1, -1, 'Desconocido', 'N/A');
SET IDENTITY_INSERT dbo.DimEmpleado OFF;

-- En SCD2 el miembro desconocido queda "vigente" (fecha_fin NULL) para
-- que lo encuentre el Lookup que filtra es_actual = 1.
SET IDENTITY_INSERT dbo.DimCliente ON;
INSERT INTO dbo.DimCliente (cliente_sk, customer_id, nombre_completo, fecha_inicio, fecha_fin)
VALUES (-1, -1, 'Desconocido', '1900-01-01', NULL);
SET IDENTITY_INSERT dbo.DimCliente OFF;

SET IDENTITY_INSERT dbo.DimProducto ON;
INSERT INTO dbo.DimProducto (producto_sk, product_id, product_name, marca, categoria, fecha_inicio, fecha_fin)
VALUES (-1, -1, 'Desconocido', 'Desconocida', 'Desconocida', '1900-01-01', NULL);
SET IDENTITY_INSERT dbo.DimProducto OFF;

SET IDENTITY_INSERT dbo.DimOrden ON;
INSERT INTO dbo.DimOrden (orden_sk, order_id, order_status, estado_descripcion) VALUES (-1, -1, 0, 'Desconocido');
SET IDENTITY_INSERT dbo.DimOrden OFF;
GO

-- Llenar el calendario
EXEC dbo.usp_LlenarDimFecha;
GO


/* =====================================================================
   6. PROCEDIMIENTO: AJUSTAR INICIO DE VERSIONES SCD2
   ---------------------------------------------------------------------
   Problema: en la PRIMERA carga, el componente SCD de SSIS pone como
   fecha_inicio la fecha/hora en que corrió el paquete (ej. 2026-12-03).
   Pero las ventas son de 2016-2018, así que si el Lookup de FactVentas
   busca "la versión vigente en la fecha de la orden", no encontraría
   ninguna.
   Solución: la PRIMERA versión de cada cliente/producto se considera
   válida "desde siempre" (1900-01-01). Se llama desde el paquete
   maestro justo después de cargar las dimensiones. Es idempotente:
   ejecutarlo varias veces no cambia nada más.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_AjustarInicioSCD2
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH primeras AS (
        SELECT cliente_sk,
               ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY fecha_inicio, cliente_sk) AS rn
        FROM dbo.DimCliente
    )
    UPDATE c SET fecha_inicio = '1900-01-01'
    FROM dbo.DimCliente c
    JOIN primeras p ON p.cliente_sk = c.cliente_sk
    WHERE p.rn = 1 AND c.fecha_inicio <> '1900-01-01';

    ;WITH primeras AS (
        SELECT producto_sk,
               ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY fecha_inicio, producto_sk) AS rn
        FROM dbo.DimProducto
    )
    UPDATE d SET fecha_inicio = '1900-01-01'
    FROM dbo.DimProducto d
    JOIN primeras p ON p.producto_sk = d.producto_sk
    WHERE p.rn = 1 AND d.fecha_inicio <> '1900-01-01';
END
GO


/* =====================================================================
   7. VERIFICACIÓN RÁPIDA
   ===================================================================== */
SELECT 'DimFecha' AS tabla, COUNT(*) AS filas FROM dbo.DimFecha   -- ~5,480 días + 1 desconocido
UNION ALL SELECT 'DimTienda',   COUNT(*) FROM dbo.DimTienda       -- 1 (desconocido)
UNION ALL SELECT 'DimEmpleado', COUNT(*) FROM dbo.DimEmpleado
UNION ALL SELECT 'DimCliente',  COUNT(*) FROM dbo.DimCliente
UNION ALL SELECT 'DimProducto', COUNT(*) FROM dbo.DimProducto
UNION ALL SELECT 'DimOrden',    COUNT(*) FROM dbo.DimOrden;

SELECT TOP 10 * FROM dbo.DimFecha WHERE anio = 2017 ORDER BY fecha_key;
GO
