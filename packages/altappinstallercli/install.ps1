#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
if ($filename -in @('altappinstaller-v1.1.1.exe')) {
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
}
