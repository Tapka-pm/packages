#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'

$filename = [IO.Path]::GetFileName($Installer)
if ($filename -eq 'conduitai-win-x64.exe') { $filename = 'conduitai.exe' }
Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
