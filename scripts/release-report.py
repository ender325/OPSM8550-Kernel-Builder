#!/usr/bin/env python3
"""Add the changes since the last matching release to verified release notes."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

FIELDS = {
    "kernel_commit": "Kernel", "modules_commit": "Modules", "kernelsu_commit": "Root",
    "susfs_commit": "SUSFS", "nomount_commit": "NoMount", "zeromount_patch_commit": "ZeroMount",
    "anykernel_commit": "AnyKernel3", "manager_reference_release": "Manager",
    "kpm_patch_version": "KPM", "clang": "Clang", "builder_commit": "Builder",
}


def identity(info):
    return tuple(info[key] for key in ("profile_id", "branch", "root_solution", "rom_gki_module_compat"))


def label(value):
    if not value:
        return "—"
    if not isinstance(value, str) or not re.fullmatch(r"[a-zA-Z0-9_./+-]{1,128}", value):
        return "?"
    return f"`{value[:12] if re.fullmatch('[a-f0-9]{40}', value) else value}`"


def load_manifests(folder):
    for path in sorted(folder.glob("build-info-*.json")):
        if path.is_file() and path.stat().st_size < 128 * 1024:
            yield json.loads(path.read_text())


def previous_builds(current):
    """Read up to three earlier releases of this profile. Never require a baseline."""
    previous = {}
    wanted = {identity(item) for item in current}
    prefix = current[0]["profile_id"] + "_"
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
                subprocess.run(["gh", "release", "download", tag, "-p", "build-info-*.json", "-D", tmp],
                               timeout=30, check=True)
                for item in load_manifests(Path(tmp)):
                    key = identity(item)
                    if key in wanted:
                        previous.setdefault(key, (tag, item))
            count += 1
            if count == 3 or wanted == previous.keys():
                break
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        print("::warning::Some previous release metadata was unavailable.", file=sys.stderr)
    return previous


def render(current, previous):
    lines = []
    for item in current:
        match = previous.get(identity(item))
        if not match:
            continue
        tag, before = match
        changes = [f"- {field} {label(before.get(k))} → {label(item.get(k))}" for k, field in FIELDS.items()
                   if (item.get(k) or "") != (before.get(k) or "")]
        title = f"### Changes since `{tag}`"
        if len(current) > 1:
            title += f" for {label(item['root_solution'])} on {label(item['branch'])}"
        lines += [title, "", *(changes or ["- No source changes"]), ""]
    return "\n".join(lines)


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    current = list(load_manifests(folder))
    notes = folder / "release-notes.md"
    text = notes.read_text().rstrip() + "\n\n" + render(current, previous_builds(current))
    notes.write_text(text + "Full build details are in the `build-info` file below.\n")
