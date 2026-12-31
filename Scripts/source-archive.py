#!/usr/bin/env python3
"""Bundle committed sources with the library sources at each lockfile revision."""
import gzip
import io
import json
from pathlib import Path
import plistlib
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[1]


def git(repo, *args):
    return subprocess.check_output(["git", "-C", repo, *args])


def export(archive, repo, revision, prefix, paths=()):
    raw = git(repo, "archive", "--format=tar", revision, "--", *paths)
    with tarfile.open(fileobj=io.BytesIO(raw)) as files:
        for item in files:
            if item.isdir():
                continue
            if not item.isfile():
                raise ValueError(f"Unexpected archive entry {item.name}")
            stream = files.extractfile(item)
            item.name = prefix + "/" + item.name
            item.pax_headers = {}
            archive.addfile(item, stream)


def library_files(checkout, revision):
    files = git(checkout, "ls-tree", "-rz", "--name-only", revision).decode().split("\0")
    for name in files:
        if name in {"Package.swift", "LICENSE", "LICENSE.txt", "NOTICE", "swifterm-terminfo"}:
            yield name
        elif name.startswith("Plugins/SwiftTermBuildInfoPlugin/"):
            yield name
        elif name.startswith("Sources/") and ".docc/" not in name:
            module = name.split("/")[1]
            if checkout.name == "SwiftTerm" and module not in {"SwiftTerm", "SwiftTermBuildInfoGenerator"}:
                continue
            if checkout.name == "swift-png" and module not in {"LZ77", "PNG"}:
                continue
            if "Test" not in module and name.endswith((".swift", ".metal", ".md")):
                yield name


def main():
    revision = git(ROOT, "rev-parse", "HEAD").decode().strip()
    version = plistlib.loads(git(ROOT, "show", revision + ":Resources/Info.plist"))["CFBundleShortVersionString"]
    pins = json.loads(git(ROOT, "show", revision + ":Package.resolved"))["pins"]
    timestamp = int(git(ROOT, "show", "-s", "--format=%ct", revision))
    folder = "NewTerm-" + version
    output = ROOT / "dist" / (folder + "-source.tar.gz")
    output.parent.mkdir(exist_ok=True)
    temporary = output.with_suffix(".tmp")
    with temporary.open("wb") as file, gzip.GzipFile(filename="", mode="wb", fileobj=file, mtime=timestamp) as gz:
        with tarfile.open(fileobj=gz, mode="w") as archive:
            export(archive, ROOT, revision, folder)
            for pin in pins:
                name = pin["location"].split("/")[-1].removesuffix(".git")
                checkout = ROOT / ".build" / "checkouts" / name
                commit = pin["state"]["revision"]
                if not (checkout / ".git").exists() or git(checkout, "rev-parse", "HEAD").decode().strip() != commit:
                    raise SystemExit(f"Resolve pinned {name} before packaging.")
                export(archive, checkout, commit, folder + "/Dependencies/" + name, library_files(checkout, commit))
    temporary.replace(output)
    print(f"Exported {revision} to {output.name}")


if __name__ == "__main__":
    main()
