#!/usr/bin/env python3
"""Stage a developer-only SwiftPM executable. Leave its production checkout untouched."""
import argparse
import json
from pathlib import Path
import re
import shutil

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("project", type=Path)
parser.add_argument("swiftal", type=Path)
parser.add_argument("target")
parser.add_argument("destination", type=Path)
args = parser.parse_args()
app, sdk, stage = (p.resolve() for p in (args.project, args.swiftal, args.destination))
if stage.exists() or app in stage.parents or sdk in stage.parents:
    parser.error("use a new directory outside both checkouts")
if not re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]*", args.target):
    parser.error("expected an executable target name")
entry = Path("Sources", args.target, "main.swift")
if not (app / entry).is_file() or not (sdk / "Sources/SwiftalPreview/LiveApplicationSharing.swift").is_file():
    parser.error("expected SwiftPM main.swift and a local SwiftalPreview checkout")
manifest = (app / "Package.swift").read_text()
if not re.fullmatch(r"[a-zA-Z0-9._/ +()-]+", str(sdk)):
    parser.error("unsupported checkout path")
manifest, replacements = re.subn(
    r'\.package\(url:\s*"https://github.com/oozoofrog/Swiftal(?:\.git)?",[^)]+\)',
    lambda _: ".package(path: " + json.dumps(str(sdk)) + ")", manifest)
dependency = '.product(name: "Swiftal", package: "Swiftal")'
if replacements != 1 or manifest.count(dependency) != 1:
    parser.error("expected one Swiftal product dependency in the app target")
manifest = manifest.replace(dependency, dependency + ', .product(name: "SwiftalPreview", package: "Swiftal")')
stage.mkdir(parents=True)
(stage / "Package.swift").write_text(manifest)
for item in ("Sources", "Tests", "Resources", "scripts"):
    if (app / item).is_dir():
        shutil.copytree(app / item, stage / item, symlinks=True)
# Install the SDK's local consent UI on the application's first event loop.
# No sender, receiver or registration is started by this bootstrap.
bootstrap = """import SwiftalPreview
import Dispatch
DispatchQueue.main.async { LiveApplicationSharing.install() }
"""
(stage / entry).write_text(bootstrap + (app / entry).read_text())
print(stage)
