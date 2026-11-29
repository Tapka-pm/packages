#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
