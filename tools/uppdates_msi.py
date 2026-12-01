"""Check an MSI against its Tapka detection hook without installing it."""

import fnmatch
import json
import re


def verify_msi(path, package_dir, version, previous, architecture):
    import msilib  # Available on the Windows runner with Python 3.12.
    recipe = json.loads((package_dir / "config.json").read_text("utf-8-sig"))
    hook = (package_dir / recipe["get_version"]).read_text("utf-8-sig")
    installer = msilib.OpenDatabase(str(path), msilib.MSIDBOPEN_READONLY)

    def rows(query, size):
        view = installer.OpenView(query)
        view.Execute(None)
        try:
            while record := view.Fetch():
                yield tuple(record.GetString(index + 1) for index in range(size))
        finally:
            view.Close()

    def number(text):
        parts = [int(p) for p in text.split(".")]
        return tuple((parts + [0, 0, 0, 0])[:4])

    try:
        props = dict(rows("SELECT `Property`, `Value` FROM `Property`", 2))
        platform = installer.GetSummaryInformation(0).GetProperty(msilib.PID_TEMPLATE)
        platform = platform.decode().split(";")[0].lower()
        if platform != architecture and not (package_dir.name == "winfsp" and platform == "intel"):
            raise ValueError(f"unexpected MSI platform {platform} for {architecture}")
        family = props["UpgradeCode"]
        block = re.search(re.escape("'" + family + "'") + r"\s*=\s*@\{(.*?)^\s*\}",
                          hook, re.IGNORECASE | re.MULTILINE | re.DOTALL)
        if not block:
            raise ValueError("MSI upgrade code differs from the installed product family")
        keys = {guid.upper(): name for guid, name in
                re.findall(r"'(\{[A-Fa-f0-9-]+\})'\s*=\s*'([^']+)'", block[1])}
        if props.get("ALLUSERS") not in ("1", "2") or props.get("MSIINSTALLPERUSER"):
            raise ValueError("MSI machine installation is no longer the default")
        if number(props["ProductVersion"]) != number(version):
            raise ValueError("MSI ProductVersion differs from the release version")
        old = number(previous)
        def covers_old(code, low, high, flags):
            flags = int(flags or 0)
            return (code.upper() == family.upper() and not flags & 2
                    and (not low or old > number(low) or (old == number(low) and flags & 256))
                    and (not high or old < number(high) or (old == number(high) and flags & 512)))

        if not any(covers_old(*row) for row in rows(
                "SELECT `UpgradeCode`, `VersionMin`, `VersionMax`, `Attributes` FROM `Upgrade`", 4)):
            raise ValueError("MSI major upgrade rule is missing")

        files = {key: name.split("|")[-1] for key, name in rows("SELECT `File`, `FileName` FROM `File`", 2)}
        dirs = {key: (parent, name.split(":")[0].split("|")[-1]) for key, parent, name
                in rows("SELECT `Directory`, `Directory_Parent`, `DefaultDir` FROM `Directory`", 3)}
        for component, directory, file in rows("SELECT `ComponentId`, `Directory_`, `KeyPath` FROM `Component`", 3):
            expected = keys.get(component.upper())
            if not expected or file not in files:
                continue
            segments = [files[file]]
            seen = set()
            while directory in dirs and directory not in seen:
                seen.add(directory)
                directory, name = dirs[directory]
                if name and name != ".":
                    segments.insert(0, name)
            pattern = expected.casefold().split("\\")
            tail = segments[-len(pattern):]
            if len(tail) == len(pattern) and all(fnmatch.fnmatchcase(name.casefold(), part)
                                                  for name, part in zip(tail, pattern)):
                return
        raise ValueError("MSI installed component path differs from the detection hook")
    except (KeyError, msilib.MSIError) as exc:
        raise ValueError(f"MSI metadata check failed: {exc}") from exc
    finally:
        installer.Close()
