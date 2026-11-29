#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'
$filename = [IO.Path]::GetFileName($Installer)
if ($filename -in @('go-cqhttp_windows_amd64.exe')) {
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $Destination $filename)
}
