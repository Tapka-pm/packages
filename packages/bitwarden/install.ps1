#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
if ($filename -in @('bit-Bitwarden-Portable-2026.11.0.exe')) {
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
}
