"""Poll Uppdates from the catalog root and stage compatible GitHub releases."""

import collections
import copy
import hashlib
import json
import os
import re
import subprocess
import tempfile
import urllib.request
import zipfile
from pathlib import Path
from urllib.parse import unquote


API = "https://uppdates.xavescor.dev/v1/updates"
STATE = Path(".github/uppdates-state.json")
ASSET_URL = re.compile(
    r"https://github\.com/([A-Za-z0-9.-]+/[A-Za-z0-9_.-]+)/releases/download/"
    r"([^/?#\s]+(?:/[^/?#\s]+)*)/([^/?#\s]+)"
)
NUMERIC = r"[0-9]+(?:\.[0-9]+)*"
CHANNELS = {"alpha", "beta", "rc", "prerelease", "preview", "nightly", "unstable",
            "canary", "experimental", "playtest", "insiders", "dev", "snapshot"}


def write_json(path, content):
    path.write_text(json.dumps(content, ensure_ascii=False, indent=2) + "\n",
                    encoding="utf-8", newline="\n")


def asset_parts(url):
    match = ASSET_URL.fullmatch(url)
    if not match:
        return None
    repository, tag, filename = match.groups()
    tag, filename = unquote(tag), unquote(filename)
    if (any(part in {"", ".", ".."} for part in tag.split("/"))
            or "/" in filename or filename in {".", ".."}
            or any(ord(c) < 32 or c == "\\" for c in tag + filename)):
        return None
    return repository.lower(), tag, filename


def current_version(recipe):
    versions = recipe["versions"]
    key = "latest"
    visited = set()
    while versions[key]["type"] == "alias":
        if key in visited:
            raise ValueError(f"Alias cycle in {recipe['id']}")
        visited.add(key)
        key = versions[key]["to"]
    return key


def catalog(root):
    repositories = collections.defaultdict(list)
    for path in sorted((root / "packages").glob("*/config.json")):
        recipe = json.loads(path.read_text(encoding="utf-8-sig"))
        if recipe["id"] == "tapka" or CHANNELS.intersection(recipe["id"].split("-")):
            continue
        version = current_version(recipe)
        targets = recipe["versions"][version]["architectures"]
        sources = [asset_parts(t.get("download", {}).get("url", "")) for t in targets.values()]
        if all(sources) and len({s[:2] for s in sources}) == 1:
            repositories[sources[0][0]].append((path, recipe))
    return repositories


def candidate(package, current, previous_tag, tag):
    if package == "git":
        pattern = rf"v({NUMERIC}\.windows\.[0-9]+)"
    elif re.fullmatch(NUMERIC, current) and previous_tag.count(current) == 1:
        prefix, suffix = previous_tag.split(current)
        pattern = re.escape(prefix) + f"({NUMERIC})" + re.escape(suffix)
    else:
        return None
    match = re.fullmatch(pattern, tag)
    if not match:
        return None
    version = match[1]
    old = tuple(map(int, re.findall(r"[0-9]+", current)))
    new = tuple(map(int, re.findall(r"[0-9]+", version)))
    width = max(len(old), len(new))
    if new + (0,) * (width - len(new)) <= old + (0,) * (width - len(old)):
        return None
    major = re.search(r"-(\d+)$", package)
    if major and int(major[1]) == old[0] and new[0] != old[0]:
        return None
    return version


def versioned_name(package, name, old, new):
    if package == "7zip":
        return name.replace("7z" + old.replace(".", ""), "7z" + new.replace(".", ""))
    if package == "git":
        def portable_version(version):
            base, revision = version.split(".windows.")
            return base if revision == "1" else base + "." + revision
        return name.replace(portable_version(old), portable_version(new))
    # A version "2" must not change the 2 in an architecture or product name.
    prefix = r"(?<![0-9])" if "." in old else r"(?<![A-Za-z0-9])(v?)"
    return re.sub(prefix + re.escape(old) + r"(?![0-9])",
                  lambda match: (match[1] if match.lastindex else "") + new, name)


class ReviewNeeded(Exception):
    """The current installation recipe cannot be carried forward automatically."""


def download_hash(url, destination):
    digest = hashlib.sha256()
    with urllib.request.urlopen(url, timeout=90) as response, destination.open("wb") as out:
        if not response.geturl().startswith("https://"):
            raise ValueError("Insecure asset redirect")
        while chunk := response.read(1024 * 1024):
            digest.update(chunk)
            out.write(chunk)
    return digest.hexdigest()


def verify_asset(asset, target, package_dir, version, previous, architecture):
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "artifact"
        checksum = download_hash(asset["url"], path)
        supplied = asset.get("digest")
        if supplied is not None and supplied.lower() != "sha256:" + checksum:
            raise ReviewNeeded("upstream digest differs from downloaded SHA-256")
        install = target["install"]
        if install["type"] == "msi":
            from uppdates_msi import verify_msi
            try:
                verify_msi(path, package_dir, version, previous, architecture)
            except ValueError as exc:
                raise ReviewNeeded(str(exc)) from exc
        elif install.get("archive") == "zip" and "script" not in install:
            with zipfile.ZipFile(path) as archive:
                names = {name.replace("\\", "/").casefold() for name in archive.namelist()}
            for command in target["commands"].values():
                if command.replace("\\", "/").casefold() not in names:
                    raise ReviewNeeded(f"missing command in ZIP: {command}")
        return {"url": asset["url"], "sha256": checksum}


def update_recipe(path, recipe, repository, release, verify):
    versions = recipe["versions"]
    old = current_version(recipe)
    entry = versions[old]
    first = next(iter(entry["architectures"].values()))
    previous_tag = asset_parts(first["download"]["url"])[1]
    new = candidate(recipe["id"], old, previous_tag, release["tag"])
    if not new:
        return False
    if new in versions or sum(v["type"] == "package" for v in versions.values()) > 1:
        raise ReviewNeeded("release line requires individual handling")

    assets = {}
    for asset in release["assets"]:
        parts = asset_parts(asset["url"])
        if parts and parts[:2] == (repository, release["tag"]):
            if parts[2] in assets:
                raise ReviewNeeded(f"ambiguous asset name: {parts[2]}")
            assets[parts[2]] = asset
    updated = copy.deepcopy(entry)
    for architecture, target in updated["architectures"].items():
        name = asset_parts(target["download"]["url"])[2]
        expected = versioned_name(recipe["id"], name, old, new)
        if expected not in assets:
            raise ReviewNeeded(f"missing asset: {expected}")
        script = target["install"].get("script")
        if script and len(old) >= 3 and old in (path.parent / script).read_text("utf-8-sig"):
            raise ReviewNeeded(f"{script} references the previous version")
        target["commands"] = {
            command: versioned_name(recipe["id"], value, old, new)
            for command, value in target["commands"].items()
        }
        target["download"] = verify(assets[expected], target, path.parent, new, old, architecture)

    if recipe["id"] == "git":
        versions.pop(old.split(".windows.")[0], None)
        versions[new.split(".windows.")[0]] = {"type": "alias", "to": new}
    for value in versions.values():
        if value.get("to") == old:
            value["to"] = new
    del versions[old]
    versions[new] = updated
    write_json(path, recipe)
    print(f"{recipe['id']}: {old} -> {new}")
    return True


def fetch_updates(repositories, since):
    token = os.environ.get("UPPDATES_TOKEN")
    if not token:
        raise RuntimeError("Configure the UPPDATES_TOKEN Actions secret before polling")
    limit = {"type": "since", "date": since} if since else {"type": "latest"}
    payload = {"repositories": repositories, "ttl": 1209600, "limit": limit}
    if "\r" in token or "\n" in token:
        raise ValueError("UPPDATES_TOKEN contains a newline")
    # Pass the secret through stdin so it stays out of the command line.
    # A response file lets curl discard a partial response before a retry.
    with tempfile.TemporaryDirectory() as directory:
        response = Path(directory) / "response.json"
        result = subprocess.run(
            ["curl", "--silent", "--show-error", "--proto", "=https", "--retry", "2",
             "--max-time", "90", "--header", "@-", "--header", "Content-Type: application/json",
             "--data-binary", json.dumps(payload), "--output", str(response),
             "--write-out", "%{http_code}", API],
            input="Authorization: Bearer " + token + "\n", text=True,
            stdout=subprocess.PIPE, check=True)
        if result.stdout != "200":
            raise RuntimeError(f"Uppdates returned HTTP {result.stdout} for {len(repositories)} repositories")
        return json.loads(response.read_text(encoding="utf-8"))


def poll(root, fetch=fetch_updates, verify=verify_asset):
    repositories = catalog(root)
    state_path = root / STATE
    previous = json.loads(state_path.read_text("utf-8")) if state_path.exists() else {}
    cursors = {repo: batch["since"] for batch in previous.get("checkpoints", [])
               for repo in batch["repositories"]}
    processed = {repo: ids for repo, ids in previous.get("processed", {}).items()
                 if repo in repositories}
    groups = collections.defaultdict(list)
    for repo in sorted(repositories):
        groups[cursors.get(repo)].append(repo)
    checkpoints = collections.defaultdict(list)
    errors = []
    changed = 0
    for since, group in groups.items():
        for start in range(0, len(group), 50):
            batch = group[start:start + 50]
            data = fetch(batch, since)
            cursor = data["next_since"]
            # Validate the timestamp, then persist the original text with its full precision.
            if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)", cursor):
                raise ValueError("Expected an RFC 3339 next_since")
            events = collections.defaultdict(dict)
            for release in data["releases"]:
                repository = release["repository"].lower()
                if repository not in batch or release["type"] != "github":
                    raise ValueError("Unexpected repository or release type in Uppdates response")
                for version in release["versions"]:
                    events[repository][version["release_id"]] = version
            for repo in batch:
                recent = list(processed.get(repo, []))
                failed = False
                for release_id, event in sorted(events[repo].items(),
                                                key=lambda item: item[1]["published_at"], reverse=True):
                    if release_id in recent:
                        continue
                    complete = True
                    for path, recipe in repositories[repo]:
                        try:
                            changed += update_recipe(path, recipe, repo, event, verify)
                        except (ReviewNeeded, OSError, zipfile.BadZipFile) as exc:
                            errors.append(f"{recipe['id']} ({event['tag']}): {exc}")
                            failed = True
                            complete = False
                    if complete:
                        recent.append(release_id)
                checkpoints[since if failed else cursor].append(repo)
                if recent:
                    processed[repo] = recent[-32:]

    batches = [{"since": date, "repositories": sorted(members)} for date, members in checkpoints.items()]
    write_json(state_path, {"checkpoints": sorted(batches, key=lambda b: b["repositories"][0]),
                            "processed": dict(sorted(processed.items()))})
    summary = f"Polled {len(repositories)} upstream repositories. Applied {changed} recipe updates."
    print(summary)
    for error in errors:
        print("Needs another look:", error)
    if output := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(output, "a", encoding="utf-8") as stream:
            print(summary, file=stream)
            for error in errors:
                print(f"\n- {error}", file=stream)
    return errors


if __name__ == "__main__":
    problems = poll(Path.cwd())
    # Publish successful independent updates and checkpoints before flagging partial failures.
    if problems and (output := os.environ.get("GITHUB_OUTPUT")):
        with open(output, "a", encoding="utf-8") as stream:
            print("incomplete=true", file=stream)
    elif problems:
        raise SystemExit(1)
