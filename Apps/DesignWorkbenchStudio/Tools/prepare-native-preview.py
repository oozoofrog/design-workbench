#!/usr/bin/env python3
"""Stage the Mac and iOS apps against a local SwiftalPreview checkout."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path, help='absolute path to Swiftal')
    parser.add_argument('stage', type=Path, help='empty staging directory outside both checkouts')
    args = parser.parse_args()
    source = Path(__file__).resolve().parents[1]
    project = args.project.resolve()
    stage = args.stage.resolve()
    if not args.project.is_absolute() or not args.stage.is_absolute():
        parser.error('both paths must be absolute')
    if not (project / 'Package.swift').is_file():
        parser.error('project must contain Package.swift')
    if stage == project or stage == source or project in stage.parents or source in stage.parents:
        parser.error('staging directory must be outside the input trees')
    if stage.exists() and (not stage.is_dir() or any(stage.iterdir())):
        parser.error('staging directory must be empty')

    project_file = Path('DesignWorkbenchStudio.xcodeproj/project.xcproj')
    # Xcode allows trailing commas. Preserve all punctuation inside quoted strings.
    raw = (source / project_file).read_text(encoding='utf-8')
    data = json.loads(re.sub(r'("(?:\\.|[^"\\])*")|,\s*(?=[}\]])', r'\1', raw))
    if not (project / 'Sources/SwiftalPreview/PreviewCompiler.swift').is_file():
        parser.error('supply a trusted Swiftal checkout with SwiftalPreview')
    package = next(p for p in data['packages'] if p.get('repository', '').endswith('/Swiftal'))
    package.clear()
    package.update({'kind': 'local', 'path': os.path.relpath(project, stage)})
    shutil.copytree(source, stage, dirs_exist_ok=True, ignore=shutil.ignore_patterns('xcuserdata', '.DS_Store'))
    (stage / project_file).write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    print(stage / project_file.parent)


if __name__ == '__main__':
    main()
