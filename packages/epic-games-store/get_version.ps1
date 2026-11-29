#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$relativeExe = 'Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe'
$uninstallKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
function Get-LauncherVersion([string] $location) {
    if (!$location -or ![IO.Path]::IsPathFullyQualified($location)) { return }
    $path = Join-Path $location $relativeExe
    try { $file = Get-Item -LiteralPath $path -ErrorAction Stop }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    $stamp = $file.LastWriteTimeUtc
    $env:TAPKA_INSTALL_LOCATION = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($location))
    [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:yyyyMMdd}.{1}.{2}',
        $stamp, ($stamp.Hour * 100 + $stamp.Minute), $stamp.Second)
}
$locations = @(
    $env:TAPKA_INSTALL_LOCATION
    Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Epic Games'
    Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Epic Games'
)
foreach ($location in $locations) {
    if ($version = Get-LauncherVersion $location) { return $version }
}
foreach ($entry in Get-ItemProperty -Path $uninstallKeys | Where-Object DisplayName -eq 'Epic Games Launcher') {
    if ($version = Get-LauncherVersion $entry.InstallLocation) { return $version }
}
