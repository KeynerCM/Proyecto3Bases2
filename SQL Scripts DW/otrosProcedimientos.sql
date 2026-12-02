/* =====================================================================
   3. TABLA DE BITÁCORA DEL ETL
   No es parte del modelo estrella; la usa el orquestador
   para registrar cada ejecución.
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
   Entonces lo que se hace es que la PRIMERA versión de cada cliente/producto se considera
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

SELECT 'DimFecha' AS tabla, COUNT(*) AS filas FROM dbo.DimFecha   -- ~5,480 días + 1 desconocido
UNION ALL SELECT 'DimTienda',   COUNT(*) FROM dbo.DimTienda       -- 1 (desconocido)
UNION ALL SELECT 'DimEmpleado', COUNT(*) FROM dbo.DimEmpleado
UNION ALL SELECT 'DimCliente',  COUNT(*) FROM dbo.DimCliente
UNION ALL SELECT 'DimProducto', COUNT(*) FROM dbo.DimProducto
UNION ALL SELECT 'DimOrden',    COUNT(*) FROM dbo.DimOrden;

SELECT TOP 10 * FROM dbo.DimFecha WHERE anio = 2017 ORDER BY fecha_key;
GO