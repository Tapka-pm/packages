#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
if ($filename -in @('GitHubView-2026.07.03.28636649659-windows-2022-SingleFile.exe')) {
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
}
