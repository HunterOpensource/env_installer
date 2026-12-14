"""Replace ROS 2 repository addresses in the active APT entries."""

import re
import subprocess
import sys
from filecmp import cmp
from os import link
from pathlib import Path
from shutil import copy2, copymode
from tempfile import NamedTemporaryFile, TemporaryDirectory

from aptsources.sourceslist import Deb822SourceEntry


ROS_URI = r"https?://[^\s]+/ros2/ubuntu/?"
ROS_URI_TOKEN = re.compile(rf"(^|[ \t]+){ROS_URI}(?!\S)")
ROS_LINE = re.compile(
    rf"^([ \t]*deb(?:-src)?[ \t]+(?:\[[^\n]*?\][ \t]+)?){ROS_URI}(?=[ \t])", re.M
)
URI_FIELD = re.compile(r"^(URIs:)([^\n]*(?:\n(?:[ \t]+[^\n]+|#[^\n]*))*)", re.I | re.M)


def replace_uri_field(value, uri):
    # Several mirrors in the same field collapse to one address after switching.
    seen = False

    def replace_token(match):
        nonlocal seen
        if seen:
            return ""
        seen = True
        return match[1] + uri

    lines = []
    for line in value.split("\n"):
        if not line.startswith("#"):
            line = ROS_URI_TOKEN.sub(replace_token, line)
        # An empty continuation would end the stanza before Suites and Signed-By.
        if not lines or line.strip():
            lines.append(line)
    return "\n".join(lines)


def replace_stanza_uris(path, text, uri):
    parts = re.split(r"(\n[ \t]*\n)", text)
    for index in range(0, len(parts), 2):
        stanza = parts[index]
        field = URI_FIELD.search(stanza)
        if not field:
            continue
        entry = Deb822SourceEntry(stanza, str(path))
        if entry.disabled or not any(re.fullmatch(ROS_URI, item) for item in entry.uris):
            continue
        updated = replace_uri_field(field[2], uri)
        parts[index] = stanza[:field.start(2)] + updated + stanza[field.end(2):]
    return "".join(parts)


def backup_path(apt, source):
    return apt / "hunter-backups" / source.relative_to(apt)


def keep_first_copy(source, backup):
    if backup.exists():
        return
    backup.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=backup.parent) as staged:
        copy2(source, staged.name)
        try:
            link(staged.name, backup)
        except FileExistsError:
            pass


def archive_backups(apt):
    parts = apt / "sources.list.d"
    legacy = [apt / "sources.list.hunter-backup", *parts.glob("*.list.hunter-backup"),
              *parts.glob("*.sources.hunter-backup")]
    for old in legacy:
        if old.is_file() and not old.is_symlink():
            backup = backup_path(apt, old.with_suffix(""))
            keep_first_copy(old, backup)
            if not cmp(old, backup, shallow=False):
                raise FileExistsError(f"{old} ≠ {backup}")
            old.unlink()


def save(path, contents, apt):
    if path.exists():
        keep_first_copy(path, backup_path(apt, path))
    with NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
        stream.write(contents)
    try:
        if path.exists():
            copymode(path, temp)
        else:
            temp.chmod(0o644)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def add_binary_source(files, target, uri, arch, keyring):
    def append(path, entry):
        contents = files.get(path, "").rstrip("\n")
        return path, (contents + "\n\n" if contents else "") + entry

    # Reuse repository options when only sources or a different architecture is enabled.
    line = re.compile(rf"^[ \t]*deb(?:-src)?[ \t]+(?:\[([^\]\n]*)\][ \t]+)?"
                      rf"{re.escape(uri)}/?[ \t]+noble[ \t]", re.M)
    for path, text in files.items():
        if path.suffix == ".list":
            match = line.search(text)
            if match:
                options = [item for item in (match[1] or "").split()
                           if not re.match(r"arch[+-]?=", item)]
                options.append(f"arch={arch}")
                return append(path, f"deb [{' '.join(options)}] {uri} noble main\n")
        else:
            for stanza in re.split(r"\n[ \t]*\n", text):
                if not URI_FIELD.search(stanza):
                    continue
                entry = Deb822SourceEntry(stanza, str(path))
                if entry.disabled or uri not in entry.uris or "noble" not in entry.suites:
                    continue
                # Extend a dedicated binary stanza to avoid fetching shared indexes twice.
                if (entry.types == ["deb"] and entry.uris == [uri] and entry.suites == ["noble"]
                        and entry.comps == ["main"] and entry.architectures and arch not in entry.architectures
                        and not entry.section.get("Architectures-Remove")):
                    updated = re.sub(r"^(Architectures:)[ \t]*", rf"\1 {arch} ", stanza, count=1, flags=re.I | re.M)
                    return path, text.replace(stanza, updated, 1)
                entry.types, entry.uris, entry.suites = ["deb"], [uri], ["noble"]
                entry.comps, entry.architectures = ["main"], [arch]
                for field in ("Architectures-Add", "Architectures-Remove"):
                    if entry.section.get(field) is not None:
                        del entry.section[field]
                return append(path, entry.str())
    return append(target, f"Types: deb\nURIs: {uri}\nSuites: noble\nComponents: main\n"
                          f"Architectures: {arch}\nSigned-By: {keyring}\n")


def configure(target, uri, arch, keyring):
    directory = target.parent
    archive_backups(directory.parent)
    paths = [directory.parent / "sources.list", *sorted(directory.glob("*.list")),
             *sorted(p for p in directory.glob("*.sources") if p != target), target]
    apt = directory.parent
    planned = {}
    files = {}
    with TemporaryDirectory() as tmp:
        # Ask APT to parse the proposed configuration before changing any live sources.
        stage = Path(tmp)
        (stage / directory.name).mkdir()
        for path in paths:
            if not path.is_file():
                continue
            text = path.read_text()
            if path.suffix == ".list":
                updated = ROS_LINE.sub(lambda m: m[1] + uri, text)
            else:
                updated = replace_stanza_uris(path, text, uri)
            files[path] = updated
            (stage / path.relative_to(apt)).write_text(updated)
            if updated != text:
                planned[path] = updated

        args = [
            "apt-get", "-o", f"Dir::Etc::sourcelist={stage}/sources.list",
            "-o", f"Dir::Etc::sourceparts={stage / directory.name}",
            "-o", f"APT::Architecture={arch}", "indextargets", "--no-release-info",
            "--format", "$(IDENTIFIER) $(ARCHITECTURE) $(REPO_URI) $(RELEASE) $(COMPONENT)",
        ]
        expected = f"Packages {arch} {uri.rstrip('/')}/ noble main"
        targets = subprocess.check_output(args, text=True).splitlines()
        if expected not in targets:
            path, contents = add_binary_source(files, target, uri, arch, keyring)
            planned[path] = contents
            (stage / path.relative_to(apt)).write_text(planned[path])
            if expected not in subprocess.check_output(args, text=True).splitlines():
                raise ValueError(f"{target}: {expected}")

    for path, contents in planned.items():
        save(path, contents, apt)


if __name__ == "__main__":
    if sys.argv[1:] == ["--archive-backups"]:
        archive_backups(Path("/etc/apt"))
    else:
        configure(Path(sys.argv[1]), *sys.argv[2:])
