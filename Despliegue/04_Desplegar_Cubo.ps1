<#
  PROYECTO 3 - BASES DE DATOS II
  Despliega el modelo Tabular (BikeStoresCubo/Model.bim) en SSAS y lo procesa.
  Equivale a Deploy + Process Full desde Visual Studio.

  Requisitos: SSAS en modo Tabular, el usuario es administrador de SSAS y
  se ejecutó 03_Permisos_Cubo.sql (la cuenta de SSAS lee BikeStoresDW).

  Uso:
    powershell -ExecutionPolicy Bypass -File Despliegue\04_Desplegar_Cubo.ps1 -Servidor "localhost\SQLDEV"
    -SoloProcesar  vuelve a procesar el cubo ya desplegado sin redesplegarlo
#>
param(
    [string]$Servidor = 'localhost\SQLDEV',
    [string]$BaseDatos = 'BikeStoresCubo',
    [string]$Modelo = (Join-Path $PSScriptRoot '..\BikeStoresCubo\Model.bim'),
    [switch]$SoloProcesar
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'Microsoft.AnalysisServices, Version=15.0.0.0, Culture=neutral, PublicKeyToken=89845dcd8080cc91'

function Invoke-Tmsl([Microsoft.AnalysisServices.Server]$srv, [string]$tmsl, [string]$paso) {
    $resultados = $srv.Execute($tmsl)
    $errores = foreach ($r in $resultados) { foreach ($m in $r.Messages) { if ($m -is [Microsoft.AnalysisServices.XmlaError]) { $m.Description } } }
    if ($errores) { throw "$paso falló:`n" + ($errores -join "`n") }
    Write-Host "$paso OK"
}

$srv = New-Object Microsoft.AnalysisServices.Server
$srv.Connect($Servidor)
try {
    if (-not $SoloProcesar) {
        # El Model.bim se envía tal cual; solo se cambian su nombre e id por el de la base destino
        $bim = Get-Content -Raw -Encoding UTF8 (Resolve-Path $Modelo)
        $bim = $bim -replace '^\{\s*"name":\s*"[^"]*"', ('{ "name": "' + $BaseDatos + '"')
        $bim = $bim -replace '"id":\s*"SemanticModel"\s*\}\s*$', ('"id": "' + $BaseDatos + '" }')
        $crear = '{ "createOrReplace": { "object": { "database": "' + $BaseDatos + '" }, "database": ' + $bim + ' } }'
        Invoke-Tmsl $srv $crear "Despliegue de $BaseDatos"
    }
    $procesar = @{ refresh = @{ type = 'full'; objects = @(@{ database = $BaseDatos }) } } | ConvertTo-Json -Depth 5 -Compress
    $t = [Diagnostics.Stopwatch]::StartNew()
    Invoke-Tmsl $srv $procesar 'Procesamiento completo'
    Write-Host ("Tiempo de procesamiento: {0:N1} s" -f $t.Elapsed.TotalSeconds)
    $srv.Refresh()
    $d = $srv.Databases.FindByName($BaseDatos)
    Write-Host ("Base {0}: último procesamiento {1}" -f $d.Name, $d.LastProcessed)
}
finally { $srv.Disconnect() }
