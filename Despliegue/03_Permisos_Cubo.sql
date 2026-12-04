/* =====================================================================
   PROYECTO 3 - BASES DE DATOS II
   Permisos para que Analysis Services lea BikeStoresDW
   ---------------------------------------------------------------------
   El cubo procesa con la cuenta de servicio de SSAS (impersonación
   "Service Account"), así que esa cuenta necesita un login en el motor y
   permiso de lectura en el DW.
   Cambiar SQLDEV por el nombre de la instancia de SSAS si es otra.
   ===================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE master;
GO
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'NT Service\MSOLAP$SQLDEV')
    CREATE LOGIN [NT Service\MSOLAP$SQLDEV] FROM WINDOWS;
GO
USE BikeStoresDW;
GO
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'NT Service\MSOLAP$SQLDEV')
    CREATE USER [NT Service\MSOLAP$SQLDEV] FOR LOGIN [NT Service\MSOLAP$SQLDEV];
GO
ALTER ROLE db_datareader ADD MEMBER [NT Service\MSOLAP$SQLDEV];
GO
SELECT dp.name AS usuario, r.name AS rol
FROM sys.database_role_members rm
JOIN sys.database_principals dp ON dp.principal_id = rm.member_principal_id
JOIN sys.database_principals r  ON r.principal_id  = rm.role_principal_id
WHERE dp.name = N'NT Service\MSOLAP$SQLDEV';
GO
