#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$recipe = Join-Path $PSScriptRoot '../packages/epic-games-store'
$testRoot = [IO.Directory]::CreateTempSubdirectory('tapka-epic-').FullName
$savedLocation = $env:TAPKA_INSTALL_LOCATION
$productCode = '{11111111-1111-1111-1111-111111111111}'
$entries = @()
$calls = [Collections.Generic.List[string]]::new()
$msiExit = 0
function Get-ItemProperty { param($Path) $entries }
function Start-Process {
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru)
    if ($FilePath -ne (Join-Path ([Environment]::SystemDirectory) 'msiexec.exe') -or !$Wait -or !$PassThru) {
        throw 'Unexpected process invocation'
    }
    $calls.Add(($ArgumentList -join ' '))
    [pscustomobject]@{ ExitCode = $msiExit }
}
try {
    $exe = Join-Path $testRoot 'Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe'
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($exe))
    [IO.File]::WriteAllBytes($exe, @())
    [IO.File]::SetLastWriteTimeUtc($exe, [datetimeoffset]::Parse('2026-11-05T00:59:01Z').UtcDateTime)
    $env:TAPKA_INSTALL_LOCATION = $testRoot
    if ((& (Join-Path $recipe 'get_version.ps1')) -cne '20261105.59.1') { throw 'Incorrect UTC version' }

    $uninstall = Join-Path $recipe 'uninstall.ps1'
    $entries = @(
        [pscustomobject]@{ DisplayName = 'Epic Games Launcher'; WindowsInstaller = 1; InstallLocation = $testRoot; PSChildName = $productCode }
        [pscustomobject]@{ DisplayName = 'Epic Games Launcher Prerequisites (x64)'; WindowsInstaller = 1; InstallLocation = $testRoot }
        [pscustomobject]@{ DisplayName = 'Epic Games Launcher'; WindowsInstaller = 1; InstallLocation = "$testRoot-other" }
    )
    $msiExit = 1602
    try { & $uninstall -InstallLocation $testRoot; throw 'Expected MSI cancellation' }
    catch { if ($_.Exception.Message -notlike '*1602*') { throw } }
    $msiExit = 0
    & $uninstall -InstallLocation $testRoot
    if ($calls.Count -ne 2 -or $calls[1] -ne "/x $productCode /norestart") { throw 'Unexpected retry or product code' }
    $entries = @()
    [IO.File]::Delete($exe)
    & $uninstall -InstallLocation $testRoot
    if ($calls.Count -ne 2) { throw 'Invoked MSI for an absent application' }
    'Epic recipe tests passed.'
} finally {
    $env:TAPKA_INSTALL_LOCATION = $savedLocation
    $resolved = [IO.Path]::GetFullPath($testRoot)
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        [IO.Path]::GetFileName($resolved).StartsWith('tapka-epic-')) { [IO.Directory]::Delete($resolved, $true) }
}
