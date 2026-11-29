#Requires -Version 7.0
param([string] $InstallLocation)

$ErrorActionPreference = 'Stop'

# Each upgrade code maps to a default installed component GUID and its path relative to the application directory.
$families = @{
    '{5466A3D8-3AA1-4240-B6A0-3A051940A3EC}' = @{
        '{0E6D5742-D500-4E24-A0FA-E6316DB70D8B}' = 'SxS\*\bin\fsptool-x86.exe'
        '{35EE49E2-9565-4FA2-A0AC-D51FD94FA380}' = 'SxS\*\bin\fsptool-x64.exe'
        '{8ACEB970-CAD5-491D-8CE8-12675CC0E812}' = 'SxS\*\bin\fsptool-a64.exe'
    }
}
if (!$families.Count) { throw 'The MSI recipe has no product families.' }

if (!('Tapka.MsiRegistration' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace Tapka
{
    public static class MsiRegistration
    {
        private const uint Machine = 4;
        private const uint NoMoreItems = 259;
        private const uint MoreData = 234;
        private const uint UnknownProduct = 1605;
        private const uint UnknownProperty = 1608;
        private const int ComponentLocal = 3;
        private const int ComponentMoreData = -3;

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("msi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint MsiEnumRelatedProductsW(string upgradeCode, uint reserved, uint index, StringBuilder productCode);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("msi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint MsiGetProductInfoExW(string productCode, string userSid, uint context, string property,
            StringBuilder value, ref uint length);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("msi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int MsiGetComponentPathExW(string productCode, string componentCode, string userSid, uint context,
            StringBuilder path, ref uint length);

        public static string[] RelatedProducts(string upgradeCode)
        {
            var products = new List<string>();
            for (uint index = 0; ; index++)
            {
                var code = new StringBuilder(39);
                uint result = MsiEnumRelatedProductsW(upgradeCode, 0, index, code);
                if (result == NoMoreItems) return products.ToArray();
                if (result != 0) throw new Win32Exception((int)result);
                products.Add(code.ToString());
            }
        }

        public static string Property(string productCode, string property, uint context)
        {
            uint capacity = 512;
            while (true)
            {
                var value = new StringBuilder(checked((int)capacity));
                uint length = capacity;
                uint result = MsiGetProductInfoExW(productCode, null, context, property, value, ref length);
                if (result == 0) return value.ToString();
                if (result == UnknownProduct || (result == UnknownProperty && property == "InstallLocation")) return null;
                if (result != MoreData) throw new Win32Exception((int)result);
                capacity = checked(length + 1);
            }
        }

        public static string ComponentPath(string productCode, string componentCode)
        {
            uint capacity = 512;
            while (true)
            {
                var path = new StringBuilder(checked((int)capacity));
                uint length = capacity;
                int state = MsiGetComponentPathExW(productCode, componentCode, null, Machine, path, ref length);
                if (state == ComponentLocal) return path.ToString();
                if (state != ComponentMoreData) return null;
                capacity = checked(length + 1);
            }
        }
    }
}
'@
}

function Find-InstalledProduct {
    $products = @{}
    foreach ($upgradeCode in $families.Keys) {
        foreach ($code in [Tapka.MsiRegistration]::RelatedProducts($upgradeCode)) {
            if ([Tapka.MsiRegistration]::Property($code, 'State', 1) -eq '5' -or
                [Tapka.MsiRegistration]::Property($code, 'State', 2) -eq '5') {
                throw "MSI product $code has a per-user installation. The recipe requires a machine installation."
            }
            $state = [Tapka.MsiRegistration]::Property($code, 'State', 4)
            if (!$state -or $state -eq '1') { continue }
            if ($state -ne '5') { throw "Unexpected Windows Installer state '$state' for $code." }
            if ($products.ContainsKey($code) -and $products[$code] -ne $upgradeCode) {
                throw "MSI product $code is registered under multiple upgrade codes."
            }
            $products[$code] = $upgradeCode
        }
    }
    if ($products.Count -gt 1) { throw 'Multiple installed Windows Installer products match this recipe.' }
    foreach ($code in $products.Keys) {
        [pscustomobject]@{ Code = $code; UpgradeCode = $products[$code] }
    }
}

function Get-ProductLocation($Product) {
    $components = $families[$Product.UpgradeCode]
    $locations = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($component in $components.GetEnumerator()) {
        $path = [Tapka.MsiRegistration]::ComponentPath($Product.Code, $component.Key)
        if (!$path -or ![IO.Path]::IsPathFullyQualified($path)) { continue }
        $path = [IO.Path]::GetFullPath($path)
        $parts = $component.Value.Split('\')
        for ($index = $parts.Length - 1; $index -ge 0; $index--) {
            $name = [IO.Path]::GetFileName($path)
            if (!$name -or ($parts[$index] -ne '*' -and $parts[$index] -ne $name)) {
                $path = $null
                break
            }
            $path = [IO.Path]::GetDirectoryName($path)
        }
        if ($path) { $null = $locations.Add([IO.Path]::TrimEndingDirectorySeparator($path)) }
    }
    if ($locations.Count -gt 1) { throw "MSI product $($Product.Code) has conflicting component locations." }
    if ($locations.Count -eq 1) { return [string[]]$locations }

    $location = [Tapka.MsiRegistration]::Property($Product.Code, 'InstallLocation', 4)
    if ($location -and [IO.Path]::IsPathFullyQualified($location)) {
        $location = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($location))
        foreach ($keyPath in $components.Values) {
            if (!$keyPath.Contains('*') -and (Test-Path -LiteralPath (Join-Path $location $keyPath) -PathType Leaf)) {
                return $location
            }
        }
    }
    throw "Could not determine the installation directory for MSI product $($Product.Code)."
}

$uninstall = $PSBoundParameters.ContainsKey('InstallLocation')
if ($uninstall -and (!$InstallLocation -or ![IO.Path]::IsPathFullyQualified($InstallLocation))) {
    throw 'Expected an absolute installation directory.'
}

$product = Find-InstalledProduct
if (!$product) { return }
$location = Get-ProductLocation $product
if (!$uninstall) {
    $version = [Tapka.MsiRegistration]::Property($product.Code, 'VersionString', 4)
    if ($version -cnotmatch '\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\.(0|[1-9][0-9]*))?(?:\.0)?\z') {
        throw "Unsupported Windows Installer version '$version' for $($product.Code)."
    }
    $env:TAPKA_INSTALL_LOCATION = $location
    '{0}.{1}.{2}' -f $Matches[1], $Matches[2], ($Matches[3] ?? '0')
    return
}

$expected = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($InstallLocation))
if (![string]::Equals($expected, $location, [StringComparison]::OrdinalIgnoreCase)) {
    throw "MSI product $($product.Code) is installed at '$location', which differs from the recorded directory '$expected'."
}

$code = ([guid]$product.Code).ToString('B').ToUpperInvariant()
$msiexec = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
$process = Start-Process -FilePath $msiexec -ArgumentList @('/x', $code, '/norestart') -Wait -PassThru
if ($process.ExitCode -notin @(0, 1605, 1641, 3010)) { throw "Windows Installer failed (exit code $($process.ExitCode))." }
if (Find-InstalledProduct) {
    if ($process.ExitCode -in @(1641, 3010)) { throw 'Windows Installer requires a restart before removal can be verified.' }
    throw 'Windows Installer still reports a matching installed product.'
}
if ($process.ExitCode -in @(1641, 3010)) { Write-Output 'Windows Installer requires a restart.' }
