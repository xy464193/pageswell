#!/usr/bin/env python3
"""Create a local corresponding-source candidate; never publish or authorize release."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import pageswell_source_archive as source

ROOT = Path(__file__).resolve().parents[1]


def validate_payload(root):
    for name in ('install-pageswell-notices.py', 'install-pageswell-mathjax.py'):
        subprocess.run([sys.executable, '-B', str(root/'Scripts'/name)], cwd=root, check=True)
    vendor = root/'Vendor/DOMPurify'
    manifest = json.loads((vendor/'provenance.json').read_bytes())
    source.require(manifest['version'] == '3.5.0', 'unexpected DOMPurify version')
    actual = {p.relative_to(vendor).as_posix(): source.sha(p.read_bytes()) for p in vendor.rglob('*')
              if p.is_file() and p.name != 'provenance.json'}
    source.require(actual == manifest['files'], 'DOMPurify provenance file set/hash mismatch')
    print('SOURCE_ACTIVE_RESOURCES=PASS', flush=True)


def export(root, output, candidate):
    root = root.resolve(strict=True)
    output = output.absolute()
    output = output.parent.resolve(strict=True) / output.name
    source.require(not output.is_relative_to(root), 'output must be outside checkout')
    source.require(output.name.endswith('.tar.gz') and not output.exists() and not output.is_symlink(),
                   'new .tar.gz output required')
    state = source.git_state(root, candidate)
    payload = source.collect(root, state)
    record = source.manifest_for(payload, state)
    raw = source.json_bytes(record)
    with tempfile.TemporaryDirectory(prefix='pageswell-source-check-') as td:
        stage = Path(td).resolve()
        for name, (data, mode) in sorted(payload.items()):
            path = stage/name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            path.chmod(mode)
        (stage/source.MANIFEST).write_bytes(raw)
        digest = source.sha(raw)
        source.verify_tree(stage, digest)
        validate_payload(stage)
        source.verify_tree(stage, digest)
    again = source.git_state(root, candidate)
    source.require(state == again and payload == source.collect(root, again), 'source changed during export')
    digest = source.write_archive(output, payload, record)
    print('SOURCE_HEAD='+record['head'])
    print('WORKTREE_DIRTY='+('YES' if record['worktree_dirty'] else 'NO'))
    print('SOURCE_FILES='+str(len(payload)))
    print('SOURCE_MANIFEST_SHA256='+digest)
    print('ARCHIVE_SHA256='+source.sha(output.read_bytes()))
    print('PACKAGE='+str(output))
    print('SOURCE_CANDIDATE_EXPORT=PASS;CORRESPONDING_SOURCE_READY=NO;LEGAL_SIGNOFF=NOT_DONE;SOURCE_PUBLICATION=NO;RELEASE_ALLOWED=NO')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='action', required=True)
    create = commands.add_parser('export')
    create.add_argument('--output', type=Path, required=True)
    create.add_argument('--candidate', action='store_true', help='explicit local-only snapshot of unstaged changes')
    check = commands.add_parser('verify')
    check.add_argument('--root', type=Path, default=ROOT)
    check.add_argument('--manifest-sha256', required=True)
    check.add_argument('--after-install', action='store_true')
    args = parser.parse_args()
    if args.action == 'export':
        export(ROOT, args.output, args.candidate)
    else:
        record = source.verify_tree(args.root, args.manifest_sha256, after_install=args.after_install)
        print(f'SOURCE_MANIFEST=PASS;FILES={len(record["files"])};HEAD={record["head"]};RELEASE_ALLOWED=NO')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        sys.exit('SOURCE_CANDIDATE=BLOCKED;'+str(exc))
