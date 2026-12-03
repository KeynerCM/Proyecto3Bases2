/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Fase 3/4: Objetos de soporte del ETL (se ejecutan en BikeStoresDW)
   ---------------------------------------------------------------------
   Ejecutar DESPUÉS de 01_Crear_BikeStoresDW.sql.
   Contiene los procedimientos que llaman los paquetes SSIS desde
   Execute SQL Tasks para llenar la bitácora dbo.etl_log.
   ===================================================================== */
USE BikeStoresDW;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   usp_ETL_LogInicio
   Registra el inicio de un paquete y DEVUELVE el log_id como resultado.
   En SSIS (Execute SQL Task, conexión OLE_BikeStoresDW):
     SQLStatement : EXEC dbo.usp_ETL_LogInicio ?
     Parameter Mapping: System::PackageName -> 0 (VARCHAR)
     ResultSet    : Single row  ->  log_id  ->  User::LogId (Int32)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_LogInicio
    @paquete VARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.etl_log (paquete) VALUES (@paquete);
    SELECT CAST(SCOPE_IDENTITY() AS INT) AS log_id;
END
GO

/* ---------------------------------------------------------------------
   usp_ETL_LogFin
   Cierra el registro. Se llama al final del paquete (camino On Success)
   y desde el event handler OnError con @estado = 'Error'.
   En SSIS:
     SQLStatement : EXEC dbo.usp_ETL_LogFin ?, ?, ?, ?
     Parameter Mapping:
       User::LogId          -> 0 (LONG)
       User::FilasCargadas  -> 1 (LONG)    (lo llena un Row Count)
       User::Estado         -> 2 (VARCHAR) ('Exitoso' / 'Error')
       System::ErrorDescription -> 3 (VARCHAR) (solo en OnError; si no, "")
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_LogFin
    @log_id         INT,
    @filas_cargadas INT           = NULL,
    @estado         VARCHAR(20)   = 'Exitoso',
    @mensaje        VARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.etl_log
       SET fecha_fin      = GETDATE(),
           filas_cargadas = @filas_cargadas,
           estado         = @estado,
           mensaje        = NULLIF(@mensaje, '')
     WHERE log_id = @log_id;
END
GO

/* ---------------------------------------------------------------------
   usp_ETL_PrepararFactInventario
   El snapshot de inventario es por DÍA: si el job corre dos veces el
   mismo día, se borra la foto de hoy antes de volver a tomarla
   (así el paquete es re-ejecutable y no choca con la PK).
   En SSIS: Execute SQL Task antes del Data Flow de Fact_Inventario:
     EXEC dbo.usp_ETL_PrepararFactInventario ?
     Parameter Mapping: System::StartTime -> 0 (DATE)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_PrepararFactInventario
    @fecha DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @fecha_key INT =
        CONVERT(INT, CONVERT(CHAR(8), ISNULL(@fecha, CAST(GETDATE() AS DATE)), 112));
    DELETE FROM dbo.FactInventario WHERE fecha_key = @fecha_key;
END
GO

/* ---------------------------------------------------------------------
   Vista para el dashboard de inventario: solo el snapshot más reciente.
   Power BI puede leer esta vista en vez de la tabla completa y así nunca
   suma fotos de días distintos (error común a evitar).
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_InventarioActual
AS
SELECT fi.*
FROM dbo.FactInventario fi
WHERE fi.fecha_key = (SELECT MAX(fecha_key) FROM dbo.FactInventario);
GO
