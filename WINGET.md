# Packages imported from WinGet

The initial import used the WinGet Community Repository snapshot at commit `9ccc21ccaba4972c7013b714c92c0b297e7065db` and cross-checked its releases against the published WinGet index `2026.1129.1726.56`. The catalog downloads the original artifacts from their publishers and verifies their SHA-256 hashes. [WinGet manifest snapshot](https://github.com/microsoft/winget-pkgs/tree/9ccc21ccaba4972c7013b714c92c0b297e7065db/manifests)

[winget-packages.tsv](winget-packages.tsv) maps Tapka package IDs to the original WinGet IDs. Most IDs use the package name in lowercase, with the publisher added where package names collide. The manifest data is covered by the [WinGet repository license](WINGET-LICENSE).

Imported recipes use the latest indexed release of each WinGet package ID and include compatible x64 and ARM64 targets. Recipes require a version-specific download and include declared package dependencies when those dependencies are available for the same architecture. Packages requiring a different installer, an unavailable dependency, or an additional installation condition need an individual recipe.

Go, Neovim, and PuTTY use the publishers' portable ZIP releases. The Go recipe includes both currently maintained release lines. [Go releases](https://go.dev/dl/) · [Neovim releases](https://github.com/neovim/neovim/releases) · [PuTTY downloads](https://www.chiark.greenend.org.uk/~sgtatham/putty/latest.html)

## MSI packages

The MSI import checks the current and a preceding release for each published architecture. It verifies the download hashes, machine installation defaults, MSI product version and codes, the major upgrade rule, and a stable key file installed by default.

The hook reads the installed version and location from Windows Installer. It uses the registered product code for removal after matching the directory recorded by Tapka. When Windows Installer still reports a matching product after removal, Tapka keeps its receipt so removal can be retried. [Windows Installer API](https://learn.microsoft.com/en-us/windows/win32/msi/installer-function-reference)

The package-local `msi.ps1` includes its upgrade codes and key file paths in `$families`. The rest comes from [the MSI hook template](tools/msi-hook-template.ps1). Tapka caches the package-local hook for offline removal. Run `pwsh -NoProfile -File tests/msi-hook.ps1` from the catalog root to exercise the template's detection and removal paths.

WinFsp publishes one MSI for x64 and ARM64. Its hook resolves the application directory from the registered path of a component in WinFsp's versioned `SxS` directory. [WinFsp on ARM64](https://winfsp.dev/doc/WinFsp-on-ARM64/) · [WinFsp registry settings](https://github.com/winfsp/winfsp/blob/master/doc/WinFsp-Registry-Settings.md)
