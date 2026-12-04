/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Job de SQL Server Agent que ejecuta el ETL y procesa el cubo
   ---------------------------------------------------------------------
   Requisitos:
     - Proyecto BikeStoresETL desplegado en SSISDB\BikeStores (02_Desplegar_Proyecto.ps1).
     - Cubo BikeStoresCubo desplegado en SSAS (04_Desplegar_Cubo.ps1) y la
       cuenta del Agent (NT Service\SQLAgent$<instancia>) como administradora de SSAS.
     - El servicio SQL Server Agent corriendo.

   El Job:
     - Paso 1: ejecuta Master_ETL.dtsx desde el catálogo SSISDB, en modo
       sincrónico (el paso espera a que termine el paquete y falla si el
       paquete falla). Reintenta 1 vez a los 5 minutos.
     - Paso 2 (solo si el paso 1 termina bien): procesa el cubo completo
       (Process Full) con un comando TMSL en Analysis Services.
     - Programación: todos los días a las 2:00 a. m.
     - El historial queda en el Job (SQL Agent) y en los reportes de SSISDB.
   Se puede re-ejecutar: borra y recrea el Job.
   ===================================================================== */
USE msdb;
GO

DECLARE @job     SYSNAME = N'JOB_ETL_BikeStores';
DECLARE @horario SYSNAME = N'Diario 2:00 a. m.';

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job, @delete_unused_schedule = 1;

EXEC msdb.dbo.sp_add_job
     @job_name         = @job,
     @enabled          = 1,
     @description      = N'Proyecto 3: carga BikeStoresDW ejecutando Master_ETL.dtsx (SSISDB\BikeStores\BikeStoresETL) y procesa el cubo BikeStoresCubo',
     @category_name    = N'[Uncategorized (Local)]',
     @owner_login_name = NULL;   -- dueño = quien ejecuta el script (debe ser sysadmin)

-- Comando con el mismo formato que genera SSMS para un paso tipo
-- "SQL Server Integration Services Package" con origen "SSIS Catalog".
DECLARE @cmd NVARCHAR(4000) =
      N'/ISSERVER "\"\SSISDB\BikeStores\BikeStoresETL\Master_ETL.dtsx\"" '
    + N'/SERVER "\"' + @@SERVERNAME + N'\"" '
    + N'/Par "\"$ServerOption::LOGGING_LEVEL(Int16)\"";1 '
    + N'/Par "\"$ServerOption::SYNCHRONIZED(Boolean)\"";True '
    + N'/CALLERINFO SQLAGENT /REPORTING E';

EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @job,
     @step_name         = N'Ejecutar Master_ETL',
     @subsystem         = N'SSIS',
     @command           = @cmd,
     @database_name     = N'master',
     @on_success_action = 3,     -- ir al siguiente paso
     @on_fail_action    = 2,     -- terminar con error
     @retry_attempts    = 1,
     @retry_interval    = 5;

-- Paso 2: procesar el cubo (tipo "SQL Server Analysis Services Command").
-- La instancia de SSAS tiene el mismo nombre que la del motor (SERVIDOR\SQLDEV).
EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @job,
     @step_name         = N'Procesar cubo BikeStoresCubo',
     @subsystem         = N'ANALYSISCOMMAND',
     @server            = @@SERVERNAME,
     @command           = N'{ "refresh": { "type": "full", "objects": [ { "database": "BikeStoresCubo" } ] } }',
     @on_success_action = 1,     -- terminar con éxito
     @on_fail_action    = 2,     -- terminar con error
     @retry_attempts    = 1,
     @retry_interval    = 5;

EXEC msdb.dbo.sp_add_schedule
     @schedule_name     = @horario,
     @enabled           = 1,
     @freq_type         = 4,        -- diario
     @freq_interval     = 1,        -- cada 1 día
     @active_start_time = 20000;    -- 02:00:00

EXEC msdb.dbo.sp_attach_schedule @job_name = @job, @schedule_name = @horario;
EXEC msdb.dbo.sp_add_jobserver   @job_name = @job, @server_name = N'(local)';
GO

/* Para ejecutarlo a mano (demo) y ver el resultado:
   EXEC msdb.dbo.sp_start_job N'JOB_ETL_BikeStores';
   -- esperar unos segundos
   SELECT TOP 5 j.name, h.step_name, h.run_status, h.run_date, h.run_time, h.run_duration, h.message
   FROM msdb.dbo.sysjobhistory h JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id
   WHERE j.name = N'JOB_ETL_BikeStores' ORDER BY h.instance_id DESC;
*/
