#Requires -Version 7.0
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Destination
)

$ErrorActionPreference = 'Stop'

$source = Join-Path $Destination 'xh-v0.26.3-x86_64-pc-windows-msvc/xh.exe'
if (Test-Path -LiteralPath $source -PathType Leaf) {
    Copy-Item -LiteralPath $source -Destination (Join-Path $Destination 'xh-v0.26.3-x86_64-pc-windows-msvc/xhs.exe')
}
