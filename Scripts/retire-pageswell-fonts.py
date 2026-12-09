#!/usr/bin/env python3
"""Remove only the audited legacy font files and references; keep real project identity."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PBX = 'rework-reader.xcodeproj/project.pbxproj'
INFO = 'rework-reader/Info.plist'


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def project_candidates(root, inventory):
    old = (root / PBX).read_bytes().decode('utf-8')
    lines = inventory['pbx_lines']
    counts = [old.count(line) for line in lines]
    require(all(n == 1 for n in counts) or all(n == 0 for n in counts), 'partial or changed PBX references')
    new = old
    for line in lines:
        new = new.replace(line, '', 1)
    require(not any(x in new for x in inventory['pbx_ids']), 'unexpected additional PBX reference')
    require(not any(Path(x['path']).name in new for x in inventory['files']), 'unexpected retired name in PBX')
    info = (root / INFO).read_bytes().decode('utf-8')
    before = plistlib.loads(info.encode())
    block = inventory['plist_block']
    if 'UIAppFonts' in before:
        require(before['UIAppFonts'] == ['SourceHanSerifCN-Light.otf'] and info.count(block) == 1, 'unexpected UIAppFonts registration')
        after = info.replace(block, '', 1)
    else:
        after = info
    expected = dict(before)
    expected.pop('UIAppFonts', None)
    require(plistlib.loads(after.encode()) == expected, 'unrelated Info.plist changes')
    return {PBX: (old.encode(), new.encode()), INFO: (info.encode(), after.encode())}


def run(root, apply=False):
    inventory = json.loads((root / 'Scripts/retire-pageswell-fonts.json').read_text())
    require(len(inventory['files']) == 7 and len(inventory['pbx_lines']) == 20, 'unexpected retirement inventory')
    pending = []
    for row in inventory['files']:
        p = root / row['path']
        require(not p.is_symlink() and all(not q.is_symlink() for q in p.parents if root in q.parents), 'symlink retirement path: ' + row['path'])
        if not p.exists():
            continue
        require(p.is_file() and p.stat().st_size == row['size'] and sha(p) == row['sha256'], 'retired source mismatch: ' + row['path'])
        pending.append(row['path'])
    candidates = project_candidates(root, inventory)
    changes = {k: v for k, v in candidates.items() if v[0] != v[1]}
    if not pending and not changes:
        print('FONT_RETIREMENT=PASS;ALREADY_APPLIED=YES;PROJECT_IDENTITY_PRESERVED=YES')
        return
    require(apply, 'font retirement not applied; run with --apply')
    # Refuse a partial initial state. Full rollback is supported for errors during this invocation.
    require(len(pending) == len(inventory['files']) and len(changes) == 2, 'partial retirement state; inspect before continuing')
    backup = Path(tempfile.mkdtemp(prefix='pageswell-font-retirement-backup-'))
    print('FONT_RETIREMENT_BACKUP=' + str(backup), flush=True)
    for rel in [*pending, *changes]:
        src = root / rel
        dest = backup / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dest)
    staged = {}
    done = []
    try:
        for rel, (old, new) in changes.items():
            target = root / rel
            fd, name = tempfile.mkstemp(prefix='.pw-font-', dir=target.parent)
            os.close(fd)
            tmp = Path(name)
            staged[rel] = tmp
            tmp.write_bytes(new)
            shutil.copymode(target, tmp)
            if sys.platform == 'darwin':
                subprocess.run(['plutil', '-lint', str(tmp)], check=True)
            require(target.read_bytes() == old, 'concurrent project change: ' + rel)
        for row in inventory['files']:
            require(sha(root / row['path']) == row['sha256'], 'concurrent retired file change: ' + row['path'])
        for rel, tmp in staged.items():
            os.replace(tmp, root / rel)
            done.append(rel)
        for rel in pending:
            (root / rel).unlink()
            done.append(rel)
        require(all(a == b for a, b in project_candidates(root, inventory).values()), 'post-write project check failed')
        require(all(not (root / p).exists() for p in pending), 'retirement incomplete')
    except BaseException:
        for rel in reversed(done):
            shutil.copy2(backup / rel, root / rel)
        raise
    finally:
        for tmp in staged.values():
            tmp.unlink(missing_ok=True)
    total = sum(x['size'] for x in inventory['files'] if x['path'].endswith('.otf'))
    print(f'FONT_RETIREMENT=PASS;FONTS_REMOVED=3;SOURCE_FONT_BYTES={total};LEGACY_SOURCE_FILES_REMOVED=4;PBX_REFERENCES_REMOVED=20;PROJECT_IDENTITY_PRESERVED=YES')


def verify_bundle(app):
    require(app.is_dir() and app.suffix == '.app', 'expected app bundle')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    require(not info.get('UIAppFonts'), 'bundled font registration remains')
    fonts = [p for p in app.rglob('*') if p.is_file() and p.suffix.lower() in {'.otf','.ttf','.ttc','.woff','.woff2','.eot'}]
    ordinary = [str(p.relative_to(app)) for p in fonts if p.relative_to(app).parts[0] != 'MathJax']
    require(not ordinary, 'unexpected fonts outside MathJax: ' + ', '.join(ordinary))
    require(not any('SourceHanSerifCN' in p.name for p in app.rglob('*')), 'retired font remains')
    print(f'READING_FONT_BUNDLE=PASS;NON_MATHJAX_FONTS=0;MATHJAX_FONT_FILES={len(fonts)};MATHJAX_FONT_BYTES={sum(p.stat().st_size for p in fonts)}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--app', type=Path)
    args = parser.parse_args()
    try:
        run(ROOT, args.apply)
        if args.app:
            verify_bundle(args.app)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        raise SystemExit('FONT_RETIREMENT=FAIL;' + str(exc)) from None
