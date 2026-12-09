#!/usr/bin/env python3
"""Install locked, project-local Pods without using a remote Specs source."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
CHECKSUM = re.compile(rb'^PODFILE CHECKSUM: ([0-9a-f]{40})$', re.M)


def run(args, env, cwd=ROOT, capture=False):
    return subprocess.run(args, cwd=cwd, env=env, check=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def checksum(lock):
    matches = CHECKSUM.findall(lock)
    if len(matches) != 1:
        raise ValueError('Invalid Podfile checksum field')
    return matches[0].decode()


def create_index(index, inventory, env, corresponding_source=False):
    entries = inventory['pods']
    if len(entries) != 28:
        raise ValueError('Expected 28 vendor snapshots')
    retired = inventory['retired_pods']
    if retired != ['KSCrash', 'MMKV', 'oc-util', 'ui-util']:
        raise ValueError('Unexpected retirement scope')
    specs = []
    for name, entry in sorted(entries.items()):
        if corresponding_source and name in retired:
            continue
        spec = ROOT / 'Vendor/Pods' / name / (name + '.podspec.json')
        raw = spec.read_bytes()
        data = json.loads(raw)
        if (data['name'] != name or str(data['version']) != entry['version']
                or hashlib.sha1(raw).hexdigest() != entry['spec_sha1']):
            raise ValueError('Original podspec mismatch: ' + name)
        if name not in retired:
            specs.append((name, str(data['version']), spec.name, raw))
    for name, version in [('MGJRouter', '0.10.0'), ('RegexKitLite', '4.0')]:
        spec = ROOT / 'Vendor' / name / (name + '.podspec')
        raw = run(['pod', 'ipc', 'spec', str(spec), '--no-ansi'], env, capture=True)
        data = json.loads(raw)
        if data['name'] != name or str(data['version']) != version:
            raise ValueError('Existing local podspec mismatch: ' + name)
        specs.append((name, version, name + '.podspec.json', raw))
    for name, version, filename, raw in specs:
        if not re.fullmatch(r'[A-Za-z0-9_.-]+', name) or not re.fullmatch(r'[A-Za-z0-9_.-]+', version) or name in ('.', '..') or version in ('.', '..'):
            raise ValueError('Invalid Specs index path')
        dest = index / 'Specs' / name / version / filename
        dest.parent.mkdir(parents=True)
        dest.write_bytes(raw)
    run(['git', 'init', '-q', '-b', 'master', str(index)], env)
    run(['git', 'add', '--', 'Specs'], env, index)
    run(['git', '-c', 'user.name=Pageswell Local Specs', '-c',
         'user.email=local-specs@example.invalid', '-c', 'commit.gpgsign=false',
         '-c', 'core.hooksPath=/dev/null', 'commit', '-qm', 'Temporary local Specs index'], env, index)
    print(f'LOCAL_SPECS_INDEX=PASS;COUNT={len(specs)}', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--corresponding-source', action='store_true',
                      help='Install only the 26 active roots from an explicit source export')
    mode.add_argument('--retire-ui-util', action='store_true',
                        help='One-time dependency retirement; preserve every other locked dependency')
    args = parser.parse_args()
    inv = json.loads((ROOT / 'Vendor/Pods/inventory.json').read_bytes())
    lock = ROOT / 'Podfile.lock'
    before = lock.read_bytes()
    expected = inv['pre_ui_util_retirement_podfile_sha1'] if args.retire_ui_util else inv['localized_podfile_sha1']
    if checksum(before) != expected:
        raise ValueError('Unexpected lock baseline; --retire-ui-util requires the verified 27-root localized lock')
    if hashlib.sha1((ROOT / 'Podfile').read_bytes()).hexdigest() != inv['localized_podfile_sha1']:
        raise ValueError('Podfile does not match the audited configuration')
    with tempfile.TemporaryDirectory(prefix='pageswell-specs-', dir='/tmp') as tmp:
        temp = Path(tmp).resolve()
        env = os.environ.copy()
        for key in list(env):
            if key.startswith('GIT_'):
                env.pop(key)
        env.update(CP_HOME_DIR=str(temp / 'cocoapods'), CP_CACHE_DIR=str(temp / 'cache'),
                   COCOAPODS_SKIP_CACHE='1', COCOAPODS_DISABLE_STATS='true',
                   COCOAPODS_SKIP_UPDATE_MESSAGE='1', GIT_CONFIG_NOSYSTEM='1',
                   GIT_CONFIG_GLOBAL='/dev/null', GIT_ALLOW_PROTOCOL='file',
                   GIT_TERMINAL_PROMPT='0')
        env.pop('PAGESWELL_LOCAL_SPECS_URL', None)
        if run(['pod', '--version'], env, capture=True).decode().strip() != '1.16.2':
            raise ValueError('CocoaPods 1.16.2 required')
        verify = ['ruby', 'Scripts/verify-local-pods.rb']
        source_mode = ['--corresponding-source'] if args.corresponding_source else []
        run(verify + ['--retire-input' if args.retire_ui_util else '--install-input'] + source_mode, env)
        index = temp / 'local-specs'
        create_index(index, inv, env, corresponding_source=args.corresponding_source)
        url = index.as_uri()
        env['PAGESWELL_LOCAL_SPECS_URL'] = url
        print('COCOAPODS_CACHE=ISOLATED;SOURCE=LOCAL_FILE', flush=True)
        run(['pod', 'repo', 'add', 'pageswell-local', url], env)
        command = ['pod', 'install', '--no-repo-update']
        if not args.retire_ui_util:
            command.append('--deployment')
        if args.retire_ui_util:
            saved = Path(tempfile.mkdtemp(prefix='pageswell-pre-ui-util-lock-', dir='/tmp')) / 'Podfile.lock'
            saved.write_bytes(before)
            print(f'PRE_RETIREMENT_LOCK_BACKUP={saved}', flush=True)
        run(command, env)
        after = lock.read_bytes()
        if checksum(after) != inv['localized_podfile_sha1']:
            raise ValueError('Unexpected final Podfile checksum')
        if not args.retire_ui_util and before != after:
            raise ValueError('Deployment install changed the lock')
        if args.retire_ui_util:
            # Check exact semantic delta against the already verified input;
            # preserve all remaining checksums and every other lock section.
            with tempfile.NamedTemporaryFile(dir=temp, suffix='.lock') as original:
                original.write(before)
                original.flush()
                run(['ruby', 'Scripts/verify-ui-util-lock-delta.rb', original.name, str(lock)], env)
        run(verify + ['--after'] + source_mode, env)
    print('LOCAL_PODS_INSTALL=PASS', flush=True)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        raise SystemExit('LOCAL_PODS_INSTALL=FAIL;'+str(exc)) from None
