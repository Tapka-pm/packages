# Tapka package catalog

Recipes live in `packages/<id>/config.json`. Match the directory name to the package ID and use `package-schema.json` as the reference for the format.

- Use version-specific HTTPS URLs from upstream. Portable downloads require a checksum for the exact artifact and architecture. MSI downloads may omit it. Omit `download` while an artifact is pending.
- Keep one current release per maintained release line in `versions`. When a release supersedes another in the same line, replace the old entry and update the affected aliases in the same commit. Git history retains superseded recipes.
- Keep all published versions of `tapka` in its recipe. Each release's installer requests its own version.
- Keep `latest` as the default. Publish aliases such as `lts` or `sts` when they apply to the package. Check that aliases resolve to published releases without cycles and that dependencies support the architectures of the release that uses them.
- Keep install scripts compatible with PowerShell 7. They receive a verified local artifact as `-Installer` and stage files in `-Destination`. When a recipe also sets `install.archive`, Tapka extracts the archive into `-Destination` before running the script. Tapka handles publishing the staged files, shims, and PATH.
- MSI recipes use `install.type: "msi"`, empty `commands`, and a recipe-relative `get_version` PowerShell script. The script returns one SemVer string and sets `$env:TAPKA_INSTALL_LOCATION` to the application's absolute installation directory. It returns no output if the application is absent and throws on detection errors. The previous location is available in the same environment variable.
- An optional recipe-relative `install.uninstall` PowerShell script receives `-InstallLocation`. Tapka caches the script when it installs or adopts the release. Return success when removal completes or the application is already absent, and fail on cancellation or errors so the user can retry offline.
- From the repository root, validate each changed recipe with `Test-Json -Json (Get-Content -Raw packages/<id>/config.json) -SchemaFile package-schema.json` in PowerShell 7. If you change the schema, validate all recipes.

The **Update package recipes** workflow polls [Uppdates](https://uppdates.xavescor.dev/agents.md) daily and supports manual runs. Set the repository Actions secret `UPPDATES_TOKEN`. Subscriptions come from the current recipes' GitHub release URLs. The workflow matches stable tags and asset names against each recipe, verifies downloads, and commits recipes and polling checkpoints together. If an expected asset or MSI component changes, inspect the workflow summary. The next run retries that source from its previous checkpoint.
