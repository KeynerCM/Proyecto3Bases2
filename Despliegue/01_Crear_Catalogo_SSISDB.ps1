<#
  PROYECTO 3 - BASES DE DATOS II
  Fase 4: Crear el catálogo de Integration Services (SSISDB)
  ---------------------------------------------------------------------------
  Requisitos:
    - SQL Server con la característica "Integration Services" instalada en el
      mismo equipo (si no, falta ISServerExec.exe y el catálogo no se puede crear).
    - Ser sysadmin de la instancia.
  La contraseña protege la llave de cifrado del catálogo: GUARDARLA, se pide
  para restaurar SSISDB en otro servidor.

  Uso:
    .\01_Crear_Catalogo_SSISDB.ps1 -Servidor ".\SQLDEV" -Password "<contraseña segura>"
#>
param(
    [string]$Servidor = ".\SQLDEV",
    [Parameter(Mandatory = $true)][string]$Password
)
$ErrorActionPreference = "Stop"

# 1. El catálogo necesita CLR habilitado
sqlcmd -S $Servidor -E -C -b -Q "EXEC sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sp_configure 'clr enabled', 1; RECONFIGURE;" | Out-Null

# 2. Crear SSISDB con la API de Integration Services
[void][Reflection.Assembly]::LoadWithPartialName("Microsoft.SqlServer.Management.IntegrationServices")
$con  = New-Object System.Data.SqlClient.SqlConnection "Data Source=$Servidor;Initial Catalog=master;Integrated Security=SSPI;"
$ssis = New-Object Microsoft.SqlServer.Management.IntegrationServices.IntegrationServices $con

if ($ssis.Catalogs["SSISDB"]) {
    Write-Host "El catálogo SSISDB ya existe en $Servidor"
} else {
    $cat = New-Object Microsoft.SqlServer.Management.IntegrationServices.Catalog ($ssis, "SSISDB", $Password)
    $cat.Create()
    Write-Host "Catálogo SSISDB creado en $Servidor"
}
