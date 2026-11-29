#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
if ($filename -in @('GitHubView-2026.06.17.27686834029-windows-2022-SingleFile.exe')) {
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
}
