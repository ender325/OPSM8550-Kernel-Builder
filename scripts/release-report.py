#!/usr/bin/env python3
"""Add a changelog to the release notes by comparing with the last matching release."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

# Short descriptions, for example "NoMount v2.4.1": "several fixes"
DESCRIPTIONS = json.loads((Path(__file__).parent / "config/changelog.json").read_text())


def identity(info):
    return tuple(info[key] for key in ("profile_id", "branch", "root_solution", "rom_gki_module_compat"))


def short(value):
    if not value:
        return "none"
    if not isinstance(value, str) or not re.fullmatch(r"[a-zA-Z0-9_./+ ()-]{1,128}", value):
        return "?"
    return f"`{value[:12]}`" if re.fullmatch("[a-f0-9]{40}", value) else value


def load_manifests(folder):
    for path in sorted(folder.glob("build-info-*.json")):
        if path.is_file() and path.stat().st_size < 128 * 1024:
            yield json.loads(path.read_text())


def download_manifests(release, prefix, folder):
    """Use the build-info files, or read them from the ZIPs when they were removed."""
    names = [asset["name"] for asset in release["assets"]]
    has_info = any(name.startswith("build-info-") for name in names)
    pattern = "build-info-*.json" if has_info else prefix + "*.zip"
    subprocess.run(["gh", "release", "download", release["tag_name"], "-p", pattern, "-D", str(folder)],
                   timeout=120, check=True)
    if has_info:
        return list(load_manifests(folder))
    found = []
    for path in sorted(folder.glob("*.zip")):
        with zipfile.ZipFile(path) as package:
            if package.getinfo("build-info.json").file_size < 128 * 1024:
                found.append(json.loads(package.read("build-info.json")))
    return found


def previous_builds(current):
    """Read up to three earlier releases of this profile. Never require a baseline."""
    previous = {}
    wanted = {identity(item) for item in current}
    # OP12-crDroid-12.14-FinaSU-r6 -> OP12-crDroid-
    prefix = "-".join(current[0]["package_name"].split("-")[:2]) + "-"
    try:
        releases = json.loads(subprocess.check_output(
            ["gh", "api", f"repos/{os.environ['GH_REPO']}/releases?per_page=30"], timeout=20))
        count = 0
        for release in releases:
            tag = release["tag_name"]
            if (release["draft"] or not re.fullmatch(r"kernel-build-[0-9]+(-[0-9]+)?", tag)
                    or int(tag.split("-")[2]) >= int(os.environ["GITHUB_RUN_ID"])
                    or not any(a["name"].startswith(prefix) for a in release["assets"])):
                continue
            with tempfile.TemporaryDirectory() as tmp:
                for item in download_manifests(release, prefix, Path(tmp)):
                    key = identity(item)
                    if key in wanted:
                        previous.setdefault(key, item)
            count += 1
            if count == 3 or wanted == previous.keys():
                break
    except (OSError, ValueError, KeyError, TypeError, zipfile.BadZipFile, subprocess.SubprocessError):
        print("::warning::Some previous release metadata was unavailable.", file=sys.stderr)
    return previous


def describe(name, text):
    return f"- {text}: {DESCRIPTIONS[name]}" if name in DESCRIPTIONS else f"- {text}"


def compare(before, now):
    """Return one line for each thing that changed."""
    lines = []

    def updated(name, key, commit=None):
        old, new = before.get(key), now.get(key)
        if old and new and old != new:
            lines.append(describe(f"{name} {new}", f"{name} updated from {short(old)} to {short(new)}"))
        elif commit and before.get(commit) and now.get(commit) and before[commit] != now[commit]:
            lines.append(f"- {name} updated to {short(now[commit])}")

    if now.get("rom_release") and before.get("rom_release") != now["rom_release"]:
        lines.append(f"- Made for {short(now['rom_release'])}")
    updated("Kernel source", "kernel_commit")
    updated("Kernel modules source", "modules_commit")
    if now.get("manager_reference_release"):
        updated("FinaSU", "manager_reference_release", "kernelsu_commit")
    else:
        updated(now["root_solution"].split("-with-")[0], "kernelsu_commit")
    updated("SUSFS", "susfs_version", "susfs_commit")
    # Other root solutions follow the NoMount master branch, so they only have a commit
    if (now.get("nomount_ref") or "").startswith("v"):
        updated("NoMount", "nomount_ref", "nomount_commit")
    else:
        updated("NoMount", "nomount_commit")
    updated("ZeroMount", "zeromount_patch_commit")
    updated("KPM", "kpm_patch_version")
    updated("Clang", "clang")

    old_fixes, new_fixes = before.get("security_fixes") or [], now.get("security_fixes") or []
    for fix in new_fixes:
        if fix not in old_fixes:
            lines.append(describe(fix, f"Security fix {short(fix)} added"))
    for fix in old_fixes:
        if fix not in new_fixes:
            lines.append(f"- Extra patch for {short(fix)} no longer used")

    old_options = (before.get("performance") or {}).get("kernel", {})
    new_options = (now.get("performance") or {}).get("kernel", {})
    for name in sorted(old_options.keys() | new_options.keys()):
        old, new = old_options.get(name, "Stock"), new_options.get(name, "Stock")
        if old == new:
            continue
        if name == "rcu_lazy":
            state = "on" if new == "Enable" else "off"
            lines.append(describe(f"Lazy RCU {state}", f"Lazy RCU turned {state}"))
        else:
            lines.append(f"- {short(name)} changed from {short(old)} to {short(new)}")
    return lines or ["- Rebuilt with the same sources and settings"]


def render(current, previous):
    lines = ["## Changelog", ""]
    for item in current:
        if len(current) > 1:
            lines += [f"### {short(item['root_solution'])} on {short(item['branch'])}", ""]
        match = previous.get(identity(item))
        if match:
            lines += compare(match, item)
        else:
            lines.append("- No earlier release of this setup to compare with")
        lines.append("")
    return "\n".join(lines)


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    current = list(load_manifests(folder))
    notes = folder / "release-notes.md"
    notes.write_text(notes.read_text().rstrip() + "\n\n" + render(current, previous_builds(current)))
