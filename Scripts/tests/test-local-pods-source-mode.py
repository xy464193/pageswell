#!/usr/bin/env python3
"""Exercise both modes with a synthetic lock and a strictly local fake pod CLI.

No real CocoaPods install, Xcode, signing or network operation is performed.
"""
import copy
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
RETIRED = ['KSCrash', 'MMKV', 'oc-util', 'ui-util']
REMOTE = [f'SDK{i:02d}' for i in range(24)]
LOCAL = {'MGJRouter': '0.10.0', 'RegexKitLite': '4.0'}
ACTIVE = REMOTE + list(LOCAL)


def digest(raw, kind='sha256'):
    return hashlib.new(kind, raw).hexdigest()


class SourceModeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='pageswell-source-mode-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        scripts = self.root / 'Scripts'
        scripts.mkdir()
        for name in ('verify-local-pods.rb', 'install-local-pods.py'):
            shutil.copyfile(SCRIPTS / name, scripts / name)
        self.vendor = self.root / 'Vendor/Pods'
        self.vendor.mkdir(parents=True)
        podfile = b'# synthetic Podfile; no code executed by fake pod\n'
        (self.root / 'Podfile').write_bytes(podfile)
        self.inv = {'pods': {}, 'retired_pods': RETIRED,
                    'localized_podfile_sha1': digest(podfile, 'sha1'),
                    'pre_ui_util_retirement_podfile_sha1': '0' * 40}
        checksums = {}
        paths = {}
        for name in REMOTE + RETIRED + list(LOCAL):
            path = f'Vendor/{name}' if name in LOCAL else f'Vendor/Pods/{name}'
            directory = self.root / path
            directory.mkdir(parents=True)
            version = LOCAL.get(name, '1.0')
            raw = json.dumps({'name': name, 'version': version}, indent=2).encode() + b'\n'
            spec = name + ('.podspec' if name in LOCAL else '.podspec.json')
            (directory / spec).write_bytes(raw)
            (directory / 'source.m').write_bytes(name.encode())
            checksums[name] = digest(raw, 'sha1')
            paths[name] = path
            if name not in LOCAL:
                self.inv['pods'][name] = {'version': version, 'spec_sha1': checksums[name],
                    'files': {spec: digest(raw), 'source.m': digest(name.encode())}}
        self.base = {'PODS': [f'{n} ({LOCAL.get(n, "1.0")})' for n in checksums],
                     'SPEC CHECKSUMS': checksums, 'COCOAPODS': '1.16.2'}
        self.current = {'PODS': [p for p in self.base['PODS'] if p.split()[0] in ACTIVE],
                        'SPEC CHECKSUMS': {n: checksums[n] for n in ACTIVE},
                        'COCOAPODS': '1.16.2',
                        'PODFILE CHECKSUM': self.inv['localized_podfile_sha1'],
                        'EXTERNAL SOURCES': {n: {':path': paths[n]} for n in ACTIVE},
                        'DEPENDENCIES': [f'{n} (from `{paths[n]}`)' for n in ACTIVE]}
        self.write_json(self.vendor / 'inventory.json', self.inv)
        self.write_json(self.vendor / 'original-Podfile.lock', self.base)
        self.write_lock()
        # The fake CLI records real installer arguments and checks the temporary
        # Git index. It never calls CocoaPods, Xcode or any network API.
        bin_dir = self.root / 'bin'
        bin_dir.mkdir()
        pod = bin_dir / 'pod'
        pod.write_text('#!' + sys.executable + '\n' + '''import json, os, pathlib, sys, urllib.parse
root = pathlib.Path.cwd()
args = sys.argv[1:]
with (root/'fake-pod.log').open('a') as f:
    f.write(json.dumps(args)+'\\n')
if args == ['--version']:
    print('1.16.2')
elif args[:2] == ['ipc','spec'] and args[-1] == '--no-ansi':
    raw = pathlib.Path(args[2]).read_bytes()
    if os.environ.get('TEST_SERIALIZE_COMPACT') == '1' and args[2].endswith('.podspec.json'):
        raw = json.dumps(json.loads(raw), separators=(',', ':')).encode()
    sys.stdout.buffer.write(raw)
elif args[:3] == ['repo','add','pageswell-local'] and len(args) == 4:
    assert args[3] == os.environ['PAGESWELL_LOCAL_SPECS_URL']
    u = urllib.parse.urlparse(args[3])
    assert u.scheme == 'file' and not u.netloc
    index = pathlib.Path(urllib.parse.unquote(u.path))
    names = sorted(x.name for x in (index/'Specs').iterdir())
    assert names == sorted(json.loads(os.environ['TEST_ACTIVE']))
    assert (index/'.git').is_dir()
elif args == ['install','--no-repo-update','--deployment']:
    assert os.environ['CP_HOME_DIR'] != os.path.expanduser('~/.cocoapods')
    assert os.environ['GIT_ALLOW_PROTOCOL'] == 'file'
    p = root/'Pods/Pods.xcodeproj'
    p.mkdir(parents=True, exist_ok=True)
    (p/'project.pbxproj').write_text('synthetic active project')
    (root/'Pods/Manifest.lock').write_bytes((root/'Podfile.lock').read_bytes())
else:
    raise SystemExit('unexpected fake pod arguments: '+repr(args))
''')
        pod.chmod(0o755)
        self.env = dict(os.environ, PATH=str(bin_dir)+os.pathsep+os.environ['PATH'],
                        TEST_ACTIVE=json.dumps(ACTIVE))

    @staticmethod
    def write_json(path, obj):
        path.write_text(json.dumps(obj, indent=2)+'\n')

    def write_lock(self):
        # YAML accepts JSON but Python installer requires CocoaPods' exact
        # PODFILE CHECKSUM line. Emit that one scalar at top level as YAML.
        data = copy.deepcopy(self.current)
        checksum = data.pop('PODFILE CHECKSUM')
        lines = [f'{key}: {json.dumps(value)}' for key, value in data.items()]
        (self.root / 'Podfile.lock').write_text('\n'.join(lines)+f'\nPODFILE CHECKSUM: {checksum}\n')

    def strip_retired(self):
        for name in RETIRED:
            shutil.rmtree(self.vendor / name)

    def run_checked(self, args, success, contains=None):
        result = subprocess.run(args, cwd=self.root, env=self.env, capture_output=True, text=True, timeout=30)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode == 0, success, output)
        if contains:
            self.assertIn(contains, output)
        return output

    def verify(self, *args, success=True, contains=None):
        return self.run_checked(['ruby', 'Scripts/verify-local-pods.rb', *args], success, contains)

    def install(self, *args, success=True, contains=None):
        return self.run_checked([sys.executable, 'Scripts/install-local-pods.py', *args], success, contains)

    def test_default_requires_all_historical_snapshots(self):
        self.verify('--install-input', contains='ARCHIVED_ROOT_COUNT=30;ACTIVE_ROOT_COUNT=26')
        self.strip_retired()
        self.verify('--install-input', success=False, contains='NOT_DIRECTORY=KSCrash')

    def test_export_input(self):
        self.strip_retired()
        self.verify('--install-input', '--corresponding-source', contains='MODE=CORRESPONDING_SOURCE;REMOTE_SNAPSHOT_COUNT=24;ACTIVE_ROOT_COUNT=26')

    def test_export_refuses_retired_directory(self):
        self.verify('--install-input', '--corresponding-source', success=False, contains='RETIRED_SOURCE_PRESENT=KSCrash')

    def test_export_refuses_retired_dangling_symlink(self):
        self.strip_retired()
        (self.vendor/'MMKV').symlink_to('missing')
        self.verify('--install-input', '--corresponding-source', success=False, contains='RETIRED_SOURCE_PRESENT=MMKV')

    def test_export_missing_active(self):
        self.strip_retired()
        shutil.rmtree(self.vendor/REMOTE[0])
        self.verify('--install-input', '--corresponding-source', success=False, contains='NOT_DIRECTORY='+REMOTE[0])

    def test_export_tampered_active(self):
        self.strip_retired()
        (self.vendor/REMOTE[0]/'source.m').write_bytes(b'changed')
        self.verify('--install-input', '--corresponding-source', success=False, contains='FILE_HASH=')

    def test_export_extra_active_file(self):
        self.strip_retired()
        (self.vendor/REMOTE[0]/'extra.m').write_bytes(b'extra')
        self.verify('--install-input', '--corresponding-source', success=False, contains='FILE_SET=')

    def test_export_symlink_active(self):
        self.strip_retired()
        (self.vendor/REMOTE[0]/'link').symlink_to('source.m')
        self.verify('--install-input', '--corresponding-source', success=False, contains='SYMLINK=')

    def test_export_missing_local_spec(self):
        self.strip_retired()
        (self.root/'Vendor/MGJRouter/MGJRouter.podspec').unlink()
        self.verify('--install-input', '--corresponding-source', success=False, contains='LOCAL_SPEC_MISSING=MGJRouter')

    def test_export_graph_change(self):
        self.strip_retired()
        self.current['PODS'][0] = REMOTE[0] + ' (2.0)'
        self.write_lock()
        self.verify('--install-input', '--corresponding-source', success=False, contains='DEPENDENCY_GRAPH_CHANGED')

    def test_export_rejects_retired_dependency(self):
        self.strip_retired()
        self.base['PODS'][0] = {REMOTE[0]+' (1.0)': ['MMKV']}
        self.write_json(self.vendor/'original-Podfile.lock', self.base)
        self.verify('--install-input', '--corresponding-source', success=False, contains='RETIRED_POD_REQUIRED')

    def test_export_rejects_remote_source(self):
        self.strip_retired()
        self.current['SPEC REPOS'] = {'trunk': [REMOTE[0]]}
        self.write_lock()
        self.verify('--install-input', '--corresponding-source', success=False, contains='REMOTE_SPEC_REPOS_PRESENT')

    def test_export_serialization_still_required(self):
        self.strip_retired()
        raw = (self.vendor/REMOTE[0]/(REMOTE[0]+'.podspec.json')).read_bytes()
        generated = json.dumps(json.loads(raw), separators=(',', ':')).encode()
        self.current['SPEC CHECKSUMS'][REMOTE[0]] = digest(generated, 'sha1')
        self.write_lock()
        self.verify('--install-input', '--corresponding-source', success=False, contains='SPEC_SERIALIZATION_HASH=')
        self.env['TEST_SERIALIZE_COMPACT'] = '1'
        self.verify('--install-input', '--corresponding-source', contains='SERIALIZATION_VERIFIED=1')

    def test_export_rejects_missing_historical_metadata(self):
        self.strip_retired()
        del self.inv['pods']['KSCrash']
        self.write_json(self.vendor/'inventory.json', self.inv)
        self.verify('--install-input', '--corresponding-source', success=False, contains='ROOT_COUNT')

    def test_export_retirement_modes_mutually_exclusive(self):
        self.verify('--retire-input', '--corresponding-source', success=False, contains='Usage:')
        self.install('--retire-ui-util', '--corresponding-source', success=False, contains='not allowed')
        self.assertFalse((self.root/'fake-pod.log').exists())

    def test_default_install_preserves_lock(self):
        before = (self.root/'Podfile.lock').read_bytes()
        self.install(contains='LOCAL_PODS_INSTALL=PASS')
        self.assertEqual(before, (self.root/'Pods/Manifest.lock').read_bytes())
        self.assertEqual(before, (self.root/'Podfile.lock').read_bytes())

    def test_export_install_preserves_lock(self):
        self.strip_retired()
        before = (self.root/'Podfile.lock').read_bytes()
        output = self.install('--corresponding-source', contains='LOCAL_PODS_INSTALL=PASS')
        self.assertEqual(output.count('MODE=CORRESPONDING_SOURCE'), 2)
        self.assertIn('LOCAL_SPECS_INDEX=PASS;COUNT=26', output)
        self.assertEqual(before, (self.root/'Pods/Manifest.lock').read_bytes())
        self.assertEqual(before, (self.root/'Podfile.lock').read_bytes())
        self.assertFalse(any((self.vendor/n).exists() for n in RETIRED))

    def test_export_postinstall_rejects_retired_integration(self):
        self.strip_retired()
        self.install('--corresponding-source')
        (self.root/'Pods/Pods.xcodeproj/project.pbxproj').write_text('MMKV.framework')
        self.verify('--after', '--corresponding-source', success=False, contains='RETIRED_POD_IN_PROJECT')

    def test_default_install_missing_archive_does_not_call_install(self):
        self.strip_retired()
        self.install(success=False, contains='NOT_DIRECTORY=KSCrash')
        self.assertNotIn('install', (self.root/'fake-pod.log').read_text())

    def test_export_install_bad_input_does_not_call_install(self):
        self.strip_retired()
        (self.vendor/REMOTE[0]/'source.m').write_bytes(b'bad')
        self.install('--corresponding-source', success=False, contains='FILE_HASH=')
        self.assertNotIn('install', (self.root/'fake-pod.log').read_text())


if __name__ == '__main__':
    unittest.main(verbosity=2)
