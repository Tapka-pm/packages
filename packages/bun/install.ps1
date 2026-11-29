#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'

$source = Join-Path $Destination 'bun-windows-x64/bun.exe'
if (Test-Path -LiteralPath $source -PathType Leaf) {
    Copy-Item -LiteralPath $source -Destination (Join-Path $Destination 'bun-windows-x64/bunx.exe')
}
$source = Join-Path $Destination 'bun-windows-aarch64/bun.exe'
if (Test-Path -LiteralPath $source -PathType Leaf) {
    Copy-Item -LiteralPath $source -Destination (Join-Path $Destination 'bun-windows-aarch64/bunx.exe')
}
