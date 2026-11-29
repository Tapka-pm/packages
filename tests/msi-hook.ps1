#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$upgradeCode = '{10101010-1010-1010-1010-101010101010}'
$productCode = '{20202020-2020-2020-2020-202020202020}'
$otherCode = '{30303030-3030-3030-3030-303030303030}'
$componentCode = '{40404040-4040-4040-4040-404040404040}'
$testRoot = [IO.Directory]::CreateTempSubdirectory('tapka-msi-hook-').FullName
$savedLocation = $env:TAPKA_INSTALL_LOCATION
$location = Join-Path $testRoot 'custom directory'
$calls = [Collections.Generic.List[string]]::new()
$removal = @{ ExitCode = 0; Unregister = $true }

Add-Type -TypeDefinition @'
namespace Tapka
{
    public static class MsiRegistration
    {
        public static string[] Codes = System.Array.Empty<string>();
        public static string InstalledVersion = "1.2.3.0";
        public static string KeyPath;
        public static string Location;
        public static bool PerUser;
        public static bool Advertised;

        public static string[] RelatedProducts(string upgradeCode) => Codes;
        public static string ComponentPath(string productCode, string componentCode) => KeyPath;

        public static string Property(string productCode, string property, uint context)
        {
            if (property == "State")
                return context == 4 ? (Advertised ? "1" : "5") : context == 2 && PerUser ? "5" : null;
            if (property == "VersionString") return InstalledVersion;
            if (property == "InstallLocation") return Location;
            throw new System.ArgumentException(property);
        }
    }
}
'@

function Start-Process {
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru)
    if ($FilePath -ne (Join-Path ([Environment]::SystemDirectory) 'msiexec.exe') -or !$Wait -or !$PassThru) {
        throw 'Unexpected Windows Installer invocation.'
    }
    $calls.Add($ArgumentList -join ' ')
    if ($removal.Unregister) { [Tapka.MsiRegistration]::Codes = @() }
    [pscustomobject]@{ ExitCode = $removal.ExitCode }
}

function Assert-Failure([scriptblock] $Action, [string] $Pattern) {
    try { & $Action }
    catch {
        if ($_.Exception.Message -notlike $Pattern) { throw }
        return
    }
    throw "Expected failure matching '$Pattern'."
}

try {
    $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../tools/msi-hook-template.ps1') -Raw
    $data = @"
`$families = @{
    '$upgradeCode' = @{ '$componentCode' = 'bin\test.exe' }
}
"@
    $hook = [scriptblock]::Create($template.Replace('$families = @{}', $data))

    if (@(& $hook).Count) { throw 'Absent product returned a version.' }
    & $hook -InstallLocation $location
    if ($calls.Count) { throw 'Absent product invoked Windows Installer.' }

    [Tapka.MsiRegistration]::Codes = @($productCode)
    [Tapka.MsiRegistration]::Advertised = $true
    if (@(& $hook).Count) { throw 'Advertised product returned a version.' }
    [Tapka.MsiRegistration]::Advertised = $false

    [Tapka.MsiRegistration]::KeyPath = Join-Path $location 'bin/test.exe'
    if ((& $hook) -cne '1.2.3' -or $env:TAPKA_INSTALL_LOCATION -ne $location) {
        throw 'Version or custom installation directory was wrong.'
    }
    $versionedHook = [scriptblock]::Create($template.Replace('$families = @{}', $data.Replace('bin\test.exe', 'SxS\*\bin\test.exe')))
    [Tapka.MsiRegistration]::KeyPath = Join-Path $location 'SxS/1.2.3/bin/test.exe'
    if ((& $versionedHook) -cne '1.2.3' -or $env:TAPKA_INSTALL_LOCATION -ne $location) {
        throw 'Version-specific subdirectory lost the application directory.'
    }
    [Tapka.MsiRegistration]::KeyPath = $null
    [Tapka.MsiRegistration]::Location = $location
    $file = Join-Path $location 'bin/test.exe'
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    [IO.File]::WriteAllBytes($file, @())
    if ((& $hook) -cne '1.2.3') { throw 'Registered installation directory was ignored.' }

    [Tapka.MsiRegistration]::PerUser = $true
    Assert-Failure { & $hook } '*per-user*'
    [Tapka.MsiRegistration]::PerUser = $false
    [Tapka.MsiRegistration]::Codes = @($productCode, $otherCode)
    Assert-Failure { & $hook -InstallLocation $location } '*Multiple installed*'
    [Tapka.MsiRegistration]::Codes = @($productCode)
    Assert-Failure { & $hook -InstallLocation "$location-other" } '*recorded directory*'
    if ($calls.Count) { throw 'Ambiguous or mismatched product invoked Windows Installer.' }

    $removal.ExitCode = 1602
    $removal.Unregister = $false
    Assert-Failure { & $hook -InstallLocation $location } '*1602*'
    $removal.ExitCode = 1605
    Assert-Failure { & $hook -InstallLocation $location } '*still reports*'
    $removal.ExitCode = 3010
    Assert-Failure { & $hook -InstallLocation $location } '*restart before removal*'
    $removal.Unregister = $true
    $result = & $hook -InstallLocation ($location + '\')
    if ($result -notlike '*requires a restart*' -or $calls.Count -ne 4 -or
        ($calls | Where-Object { $_ -cne "/x $productCode /norestart" })) {
        throw 'Unexpected uninstall result or target.'
    }
    'MSI hook tests passed.'
} finally {
    $env:TAPKA_INSTALL_LOCATION = $savedLocation
    $resolved = [IO.Path]::GetFullPath($testRoot)
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        [IO.Path]::GetFileName($resolved).StartsWith('tapka-msi-hook-')) { [IO.Directory]::Delete($resolved, $true) }
}
