#!/usr/bin/env python3
"""Verify reviewed notices and add only the local credit resource to the real project."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REF, BUILD = 'B70000000000000000000314', 'B70000000000000000000315'
NAME = 'PageswellThirdPartyNotices.txt'
INDEX = 'Vendor/Licenses/notice-inventory.json'
RETIRED = {'KSCrash', 'MMKV', 'oc-util', 'ui-util'}

def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def project_bytes(old):
    changes = [
        ('/* Begin PBXBuildFile section */\n', f'\t\t{BUILD} /* {NAME} in Resources */ = {{isa = PBXBuildFile; fileRef = {REF} /* {NAME} */; }};\n'),
        ('/* Begin PBXFileReference section */\n', f'\t\t{REF} /* {NAME} */ = {{isa = PBXFileReference; lastKnownFileType = text; path = "rework-reader/{NAME}"; sourceTree = SOURCE_ROOT; }};\n'),
        ('\t\t\t\tB70000000000000000000023 /* InfoPlist.xcstrings */,\n', f'\t\t\t\t{REF} /* {NAME} */,\n'),
        ('\t\t\t\tB70000000000000000000022 /* InfoPlist.xcstrings in Resources */,\n', f'\t\t\t\t{BUILD} /* {NAME} in Resources */,\n'),
    ]
    require(all(old.count(anchor) == 1 for anchor, _ in changes), 'PBX anchors missing or duplicated')
    if REF in old or BUILD in old:
        require(old.count(REF) == 3 and old.count(BUILD) == 2 and all(old.count(line) == 1 for _, line in changes), 'partial/conflicting notice integration')
        return old
    require(NAME not in old, 'existing notice integration requires review')
    new = old
    for anchor, line in changes:
        new = new.replace(anchor, anchor + line, 1)
    reverse = new
    for anchor, line in changes:
        reverse = reverse.replace(anchor + line, anchor, 1)
    require(reverse == old, 'unrelated PBX changes')
    return new

def notice_path(root, relative):
    require(isinstance(relative, str) and relative, 'invalid notice path')
    path = PurePosixPath(relative)
    require(path.parts and not path.is_absolute() and '..' not in path.parts and
            str(path) == relative and '\\' not in relative, 'unsafe notice path: ' + relative)
    require(path.parts[0] != 'replica' and not (
        len(path.parts) >= 3 and path.parts[:2] == ('Vendor', 'Pods') and
        path.parts[2] in RETIRED), 'historical source dependency: ' + relative)
    target = root / relative
    require(target.is_file() and target.resolve() == target, 'missing/unsafe notice file: ' + relative)
    return target


def verify_notices(root):
    root = root.resolve(strict=True)
    index = json.loads(notice_path(root, INDEX).read_bytes())
    require(index['schema'] == 'pageswell-notice-inventory-v1', 'unsupported notice index schema')
    require(len(index['active_dependencies']) == 26 and len(index['notices']) == 39, 'notice scope changed')
    require(set(index['retired_dependencies']) == RETIRED and
            not RETIRED.intersection(index['active_dependencies']), 'retired dependency scope changed')
    paths = [row['path'] for row in index['notices']]
    require(len(set(paths)) == 39, 'duplicate notice path')
    for dep in index['active_dependencies'].values():
        require(dep['paths'] and all(p in paths for p in dep['paths']), 'unindexed dependency notice')
    for row in index['notices']:
        p = notice_path(root, row['path'])
        require(sha(p) == row['sha256'], 'notice mismatch: ' + row['path'])
        for item in row.get('source_files', []):
            src = notice_path(root, item['path'])
            require(sha(src) == item['sha256'], 'source attribution mismatch: ' + item['path'])
    require(sha(notice_path(root, 'rework-reader/' + NAME)) == index['notice_resource_sha256'], 'credit resource mismatch')
    return index

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--app', type=Path, help='optional already-built app for resource verification')
    args = parser.parse_args()
    index = verify_notices(ROOT)
    project = ROOT / 'rework-reader.xcodeproj/project.pbxproj'
    old = project.read_bytes().decode('utf-8')
    new = project_bytes(old)
    if args.apply and new != old:
        with tempfile.TemporaryDirectory(prefix='pageswell-notices-', dir=project.parent) as td:
            candidate = Path(td) / 'project.pbxproj'
            candidate.write_bytes(new.encode('utf-8'))
            if sys.platform == 'darwin':
                subprocess.run(['plutil', '-lint', str(candidate)], check=True)
            require(project.read_bytes() == old.encode('utf-8'), 'project changed concurrently')
            os.chmod(candidate, project.stat().st_mode & 0o777)
            candidate.replace(project)
    elif new != old:
        print('NOTICE_RESOURCE=NOT_INTEGRATED;RUN_WITH=--apply')
        return 2
    if args.app:
        require(args.app.is_dir() and args.app.suffix == '.app', 'expected .app directory')
        require(sha(args.app / NAME) == index['notice_resource_sha256'], 'built credit resource mismatch')
        print('NOTICE_BUNDLE_HASH=PASS')
    print('NOTICE_SOURCE_HASHES=PASS;COUNT=39;NOTICE_RESOURCE=INTEGRATED;PROJECT_IDENTITY_PRESERVED=YES;LEGAL_SIGNOFF=NOT_DONE')
    return 0

if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        raise SystemExit('NOTICE_RESOURCE=FAIL;' + str(exc)) from None
