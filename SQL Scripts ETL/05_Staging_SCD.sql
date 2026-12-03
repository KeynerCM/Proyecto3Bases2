/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Fase 3: Staging y aplicación de cambios SCD (se ejecuta en BikeStoresDW)
   ---------------------------------------------------------------------
   Ejecutar DESPUÉS de 01_Crear_BikeStoresDW.sql y 02_ETL_Soporte.sql.

   Cómo trabajan los paquetes de dimensiones:
     1. Execute SQL: vacía las tablas stg de la dimensión.
     2. Data Flow:
          Origen -> Derived Column -> Lookup contra la dimensión (por la
          llave de negocio, versión vigente)
            - No Match  -> registro NUEVO  -> se inserta directo en la Dim.
            - Match     -> Conditional Split compara atributo por atributo:
                 * cambió un atributo histórico (SCD2) -> stg.<Dim>_Historico
                 * cambió un atributo tipo 1          -> stg.<Dim>_Tipo1 / _Cambios
                 * no cambió nada                     -> se descarta
     3. Execute SQL: usp_ETL_Aplicar<Dim> aplica los cambios en bloque
        (set-based), que es mucho más rápido que un OLE DB Command
        fila por fila.

   El esquema stg no forma parte del modelo estrella: son tablas de
   paso que se vacían en cada corrida.
   ===================================================================== */
USE BikeStoresDW;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF SCHEMA_ID('stg') IS NULL EXEC ('CREATE SCHEMA stg');
GO

/* ---------------------------------------------------------------------
   1. TABLAS DE STAGING (mismas columnas y tipos que la dimensión)
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS stg.DimTienda_Cambios, stg.DimEmpleado_Cambios, stg.DimOrden_Cambios,
                     stg.DimCliente_Tipo1, stg.DimCliente_Historico,
                     stg.DimProducto_Tipo1, stg.DimProducto_Historico;
GO

CREATE TABLE stg.DimTienda_Cambios (
    store_id    INT          NOT NULL,
    store_name  VARCHAR(255) NOT NULL,
    phone       VARCHAR(25)  NULL,
    email       VARCHAR(255) NULL,
    street      VARCHAR(255) NULL,
    city        VARCHAR(255) NULL,
    state       VARCHAR(10)  NULL,
    zip_code    VARCHAR(5)   NULL
);

CREATE TABLE stg.DimEmpleado_Cambios (
    staff_id         INT          NOT NULL,
    nombre_completo  VARCHAR(101) NOT NULL,
    email            VARCHAR(255) NULL,
    phone            VARCHAR(25)  NULL,
    activo           VARCHAR(10)  NOT NULL,
    tienda           VARCHAR(255) NULL,
    nombre_gerente   VARCHAR(101) NULL
);

CREATE TABLE stg.DimOrden_Cambios (
    order_id            INT         NOT NULL,
    order_status        TINYINT     NOT NULL,
    estado_descripcion  VARCHAR(20) NOT NULL
);

-- Cliente: Tipo1 = cambió nombre/teléfono/email (se sobrescribe)
--          Historico = cambió dirección (nueva versión)
CREATE TABLE stg.DimCliente_Tipo1 (
    customer_id      INT          NOT NULL,
    nombre_completo  VARCHAR(511) NOT NULL,
    phone            VARCHAR(25)  NULL,
    email            VARCHAR(255) NULL,
    street           VARCHAR(255) NULL,
    city             VARCHAR(50)  NULL,
    state            VARCHAR(25)  NULL,
    zip_code         VARCHAR(5)   NULL
);
CREATE TABLE stg.DimCliente_Historico (
    customer_id      INT          NOT NULL,
    nombre_completo  VARCHAR(511) NOT NULL,
    phone            VARCHAR(25)  NULL,
    email            VARCHAR(255) NULL,
    street           VARCHAR(255) NULL,
    city             VARCHAR(50)  NULL,
    state            VARCHAR(25)  NULL,
    zip_code         VARCHAR(5)   NULL
);

-- Producto: Tipo1 = cambió nombre/año de modelo
--           Historico = cambió precio, marca o categoría
CREATE TABLE stg.DimProducto_Tipo1 (
    product_id    INT           NOT NULL,
    product_name  VARCHAR(255)  NOT NULL,
    marca         VARCHAR(255)  NOT NULL,
    categoria     VARCHAR(255)  NOT NULL,
    model_year    SMALLINT      NULL,
    list_price    DECIMAL(10,2) NULL
);
CREATE TABLE stg.DimProducto_Historico (
    product_id    INT           NOT NULL,
    product_name  VARCHAR(255)  NOT NULL,
    marca         VARCHAR(255)  NOT NULL,
    categoria     VARCHAR(255)  NOT NULL,
    model_year    SMALLINT      NULL,
    list_price    DECIMAL(10,2) NULL
);
GO

/* ---------------------------------------------------------------------
   2. LIMPIEZA DE STAGING (primer paso de cada paquete de dimensión)
   En SSIS:  EXEC dbo.usp_ETL_LimpiarStaging 'DimCliente';
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_LimpiarStaging
    @dimension VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    IF @dimension = 'DimTienda'   TRUNCATE TABLE stg.DimTienda_Cambios;
    IF @dimension = 'DimEmpleado' TRUNCATE TABLE stg.DimEmpleado_Cambios;
    IF @dimension = 'DimOrden'    TRUNCATE TABLE stg.DimOrden_Cambios;
    IF @dimension = 'DimCliente'
    BEGIN
        TRUNCATE TABLE stg.DimCliente_Tipo1;
        TRUNCATE TABLE stg.DimCliente_Historico;
    END
    IF @dimension = 'DimProducto'
    BEGIN
        TRUNCATE TABLE stg.DimProducto_Tipo1;
        TRUNCATE TABLE stg.DimProducto_Historico;
    END
END
GO

/* ---------------------------------------------------------------------
   3. SCD TIPO 1: sobrescribir
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_AplicarDimTienda
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE d
       SET store_name = s.store_name, phone = s.phone, email = s.email,
           street = s.street, city = s.city, state = s.state, zip_code = s.zip_code
    FROM dbo.DimTienda d
    JOIN stg.DimTienda_Cambios s ON s.store_id = d.store_id;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_ETL_AplicarDimEmpleado
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE d
       SET nombre_completo = s.nombre_completo, email = s.email, phone = s.phone,
           activo = s.activo, tienda = s.tienda, nombre_gerente = s.nombre_gerente
    FROM dbo.DimEmpleado d
    JOIN stg.DimEmpleado_Cambios s ON s.staff_id = d.staff_id;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_ETL_AplicarDimOrden
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE d
       SET order_status = s.order_status, estado_descripcion = s.estado_descripcion
    FROM dbo.DimOrden d
    JOIN stg.DimOrden_Cambios s ON s.order_id = d.order_id;
END
GO

/* ---------------------------------------------------------------------
   4. SCD TIPO 2: cerrar la versión vigente e insertar una nueva
   @fecha = System::StartTime del paquete (la misma que usan las filas
   nuevas), así las versiones quedan contiguas:
       vieja.fecha_fin = nueva.fecha_inicio = @fecha
   Los atributos tipo 1 se sobrescriben en TODAS las versiones del
   cliente/producto (igual que la opción "Change all the matching
   records" del wizard SCD de SSIS).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_AplicarDimCliente
    @fecha DATETIME
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRAN;

    -- Tipo 1 (también para los que cambiaron de dirección)
    UPDATE d
       SET nombre_completo = s.nombre_completo, phone = s.phone, email = s.email
    FROM dbo.DimCliente d
    JOIN (SELECT customer_id, nombre_completo, phone, email FROM stg.DimCliente_Tipo1
          UNION ALL
          SELECT customer_id, nombre_completo, phone, email FROM stg.DimCliente_Historico) s
      ON s.customer_id = d.customer_id;

    -- Tipo 2: primero se cierra la vigente (el índice único filtrado no
    -- permite dos versiones con fecha_fin NULL para el mismo cliente)
    UPDATE d SET fecha_fin = @fecha
    FROM dbo.DimCliente d
    JOIN stg.DimCliente_Historico s ON s.customer_id = d.customer_id
    WHERE d.fecha_fin IS NULL;

    INSERT INTO dbo.DimCliente (customer_id, nombre_completo, phone, email, street, city, state, zip_code, fecha_inicio, fecha_fin)
    SELECT customer_id, nombre_completo, phone, email, street, city, state, zip_code, @fecha, NULL
    FROM stg.DimCliente_Historico;

    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_ETL_AplicarDimProducto
    @fecha DATETIME
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRAN;

    UPDATE d
       SET product_name = s.product_name, model_year = s.model_year
    FROM dbo.DimProducto d
    JOIN (SELECT product_id, product_name, model_year FROM stg.DimProducto_Tipo1
          UNION ALL
          SELECT product_id, product_name, model_year FROM stg.DimProducto_Historico) s
      ON s.product_id = d.product_id;

    UPDATE d SET fecha_fin = @fecha
    FROM dbo.DimProducto d
    JOIN stg.DimProducto_Historico s ON s.product_id = d.product_id
    WHERE d.fecha_fin IS NULL;

    INSERT INTO dbo.DimProducto (product_id, product_name, marca, categoria, model_year, list_price, fecha_inicio, fecha_fin)
    SELECT product_id, product_name, marca, categoria, model_year, list_price, @fecha, NULL
    FROM stg.DimProducto_Historico;

    COMMIT;
END
GO
