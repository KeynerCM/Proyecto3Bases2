/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Evidencias del orquestador: despliegue en SSISDB, Job y bitácora
   ---------------------------------------------------------------------
   Consultas de solo lectura para las capturas de la documentación.
   ===================================================================== */

/* 1. Proyecto desplegado en el catálogo SSISDB */
SELECT f.name  AS carpeta,
       p.name  AS proyecto,
       p.deployed_by_name AS desplegado_por,
       p.last_deployed_time AS ultimo_despliegue,
       pk.name AS paquete
FROM SSISDB.catalog.folders f
JOIN SSISDB.catalog.projects p  ON p.folder_id = f.folder_id
JOIN SSISDB.catalog.packages pk ON pk.project_id = p.project_id
WHERE f.name = 'BikeStores'
ORDER BY pk.name;
GO

/* 2. Valor del parámetro de proyecto en el catálogo */
SELECT op.parameter_name, op.design_default_value, op.default_value
FROM SSISDB.catalog.object_parameters op
JOIN SSISDB.catalog.projects p ON p.project_id = op.project_id
WHERE p.name = 'BikeStoresETL' AND op.object_type = 20;   -- 20 = parámetro de proyecto
GO

/* 3. Últimas ejecuciones en SSISDB (status 7 = Succeeded, 4 = Failed) */
SELECT TOP 10
       e.execution_id, e.package_name, e.executed_as_name,
       CASE e.status WHEN 1 THEN 'Creado' WHEN 2 THEN 'En ejecución' WHEN 3 THEN 'Cancelado'
                     WHEN 4 THEN 'Falló' WHEN 7 THEN 'Exitoso' ELSE CAST(e.status AS VARCHAR) END AS estado,
       e.start_time, e.end_time,
       DATEDIFF(SECOND, e.start_time, e.end_time) AS segundos
FROM SSISDB.catalog.executions e
WHERE e.folder_name = 'BikeStores'
ORDER BY e.execution_id DESC;
GO

/* 4. Tiempo de cada paquete dentro de la última ejecución del maestro */
SELECT es.execution_path, es.execution_duration AS ms,
       CASE es.execution_result WHEN 0 THEN 'Exitoso' WHEN 1 THEN 'Falló' ELSE CAST(es.execution_result AS VARCHAR) END AS resultado
FROM SSISDB.catalog.executable_statistics es
WHERE es.execution_id = (SELECT MAX(execution_id) FROM SSISDB.catalog.executions
                         WHERE folder_name = 'BikeStores' AND package_name = 'Master_ETL.dtsx')
ORDER BY es.start_time;
GO

/* 5. El Job, su programación y su historial */
SELECT j.name AS job, j.enabled AS habilitado, s.name AS programacion,
       STUFF(STUFF(RIGHT('000000' + CAST(s.active_start_time AS VARCHAR(6)), 6), 5, 0, ':'), 3, 0, ':') AS hora,
       js.next_run_date, js.next_run_time
FROM msdb.dbo.sysjobs j
JOIN msdb.dbo.sysjobschedules js ON js.job_id = j.job_id
JOIN msdb.dbo.sysschedules s     ON s.schedule_id = js.schedule_id
WHERE j.name = N'JOB_ETL_BikeStores';

SELECT TOP 10 h.step_name,
       CASE h.run_status WHEN 0 THEN 'Falló' WHEN 1 THEN 'Exitoso' WHEN 2 THEN 'Reintento'
                         WHEN 3 THEN 'Cancelado' WHEN 4 THEN 'En curso' END AS estado,
       msdb.dbo.agent_datetime(h.run_date, h.run_time) AS ejecutado,
       h.run_duration AS duracion_hhmmss,
       LEFT(h.message, 200) AS mensaje
FROM msdb.dbo.sysjobhistory h
JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id
WHERE j.name = N'JOB_ETL_BikeStores'
ORDER BY h.instance_id DESC;
GO

/* 6. Bitácora propia del ETL (etl_log) */
SELECT TOP 20 log_id, paquete, estado, filas_cargadas, fecha_inicio, fecha_fin,
       DATEDIFF(MILLISECOND, fecha_inicio, fecha_fin) AS ms, mensaje
FROM BikeStoresDW.dbo.etl_log
ORDER BY log_id DESC;
GO
