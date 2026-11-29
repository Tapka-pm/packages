#Requires -Version 7.0
param([Parameter(Mandatory)][string] $InstallLocation)

$ErrorActionPreference = 'Stop'
$location = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($InstallLocation))
$uninstallKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$products = @(Get-ItemProperty -Path $uninstallKeys | Where-Object {
    $_.DisplayName -eq 'Epic Games Launcher' -and $_.WindowsInstaller -eq 1 -and
    $_.InstallLocation -and [IO.Path]::IsPathFullyQualified($_.InstallLocation) -and
    [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($_.InstallLocation)) -eq $location
})
if ($products.Count -eq 0) {
    if (Test-Path -LiteralPath (Join-Path $location 'Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe')) {
        throw "Found the launcher at '$location' but could not identify its MSI registration."
    }
    return
}
$productCode = [guid]::Empty
if ($products.Count -ne 1 -or ![guid]::TryParseExact([string]$products[0].PSChildName, 'B', [ref]$productCode)) {
    throw "Could not identify a unique MSI product for the launcher at '$location'."
}
$msiexec = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
$process = Start-Process -FilePath $msiexec -ArgumentList @('/x', $productCode.ToString('B'), '/norestart') -Wait -PassThru
if ($process.ExitCode -eq 3010) { Write-Output 'Windows Installer requires a restart.' }
elseif ($process.ExitCode -eq 1605 -and !(Test-Path -LiteralPath (Join-Path $location 'Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe'))) { return }
elseif ($process.ExitCode -ne 0) { throw "Windows Installer failed (exit code $($process.ExitCode))." }
