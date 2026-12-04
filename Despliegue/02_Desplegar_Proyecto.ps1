<#
  PROYECTO 3 - BASES DE DATOS II
  Fase 4: Desplegar el proyecto BikeStoresETL al catálogo SSISDB
  ---------------------------------------------------------------------------
  Equivale a: Visual Studio -> clic derecho en el proyecto -> Deploy.
  El .ispac lo genera Visual Studio al compilar (Build) el proyecto:
      BikeStoresETL\bin\Development\BikeStoresETL.ispac

  Qué hace:
    1. Crea la carpeta "BikeStores" en SSISDB (si no existe).
    2. Despliega (o actualiza) el proyecto BikeStoresETL.
    3. Fija el parámetro de proyecto ServidorSQL al servidor indicado, para
       que las conexiones apunten al servidor correcto al ejecutarse desde SSISDB.

  Uso:
    .\02_Desplegar_Proyecto.ps1 -Servidor ".\SQLDEV" -Ispac "..\BikeStoresETL\bin\Development\BikeStoresETL.ispac"
#>
param(
    [string]$Servidor = ".\SQLDEV",
    [string]$Ispac = (Join-Path $PSScriptRoot "..\BikeStoresETL\bin\Development\BikeStoresETL.ispac"),
    [string]$Carpeta = "BikeStores",
    [string]$Proyecto = "BikeStoresETL"
)
$ErrorActionPreference = "Stop"
$Ispac = (Resolve-Path $Ispac).Path

[void][Reflection.Assembly]::LoadWithPartialName("Microsoft.SqlServer.Management.IntegrationServices")
$con  = New-Object System.Data.SqlClient.SqlConnection "Data Source=$Servidor;Initial Catalog=master;Integrated Security=SSPI;"
$ssis = New-Object Microsoft.SqlServer.Management.IntegrationServices.IntegrationServices $con
$cat  = $ssis.Catalogs["SSISDB"]
if (-not $cat) { throw "No existe el catálogo SSISDB en $Servidor. Ejecutar antes 01_Crear_Catalogo_SSISDB.ps1" }

$folder = $cat.Folders[$Carpeta]
if (-not $folder) {
    $folder = New-Object Microsoft.SqlServer.Management.IntegrationServices.CatalogFolder ($cat, $Carpeta, "Proyecto 3 - ETL de BikeStores hacia BikeStoresDW")
    $folder.Create()
    Write-Host "Carpeta $Carpeta creada"
}

Write-Host "Desplegando $Ispac ..."
[void]$folder.DeployProject($Proyecto, [IO.File]::ReadAllBytes($Ispac))
$folder.Refresh()
$proj = $folder.Projects[$Proyecto]

# Valor del servidor para las conexiones cuando corre desde el catálogo
$proj.Parameters["ServidorSQL"].Set([Microsoft.SqlServer.Management.IntegrationServices.ParameterInfo+ParameterValueType]::Literal, $Servidor)
$proj.Alter()

Write-Host "Proyecto $Proyecto desplegado en SSISDB\$Carpeta"
$proj.Packages | ForEach-Object { Write-Host "  - $($_.Name)" }
