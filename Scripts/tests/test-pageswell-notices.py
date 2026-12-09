#!/usr/bin/env python3
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('notices', ROOT / 'Scripts/install-pageswell-notices.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class NoticeTests(unittest.TestCase):
    def setUp(self):
        self.index = mod.verify_notices(ROOT)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tmp = Path(directory.name).resolve()
        self.paths = {row['path'] for row in self.index['notices']}
        self.paths.update(item['path'] for row in self.index['notices'] for item in row.get('source_files', []))
        self.paths.update([mod.INDEX, 'rework-reader/' + mod.NAME,
                           'rework-reader.xcodeproj/project.pbxproj', 'Scripts/install-pageswell-notices.py'])
        for relative in self.paths:
            target = self.tmp / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, target)

    def save_index(self):
        (self.tmp / mod.INDEX).write_text(json.dumps(self.index), encoding='utf-8')

    def run_cli(self, *args):
        return subprocess.run([sys.executable, str(self.tmp / 'Scripts/install-pageswell-notices.py'), *map(str, args)],
                              cwd=self.tmp, capture_output=True, text=True)

    def test_project_insertion_and_idempotence(self):
        old = (ROOT / 'rework-reader.xcodeproj/project.pbxproj').read_text()
        new = mod.project_bytes(old)
        self.assertEqual(mod.project_bytes(new), new)
        self.assertEqual(new.count(mod.REF), 3)
        self.assertEqual(new.count(mod.BUILD), 2)
        if mod.REF not in old:
            self.assertEqual(''.join(line for line in new.splitlines(True) if mod.REF not in line and mod.BUILD not in line), old)

    def test_conflicting_id_fails(self):
        old = (ROOT / 'rework-reader.xcodeproj/project.pbxproj').read_text()
        old = ''.join(line for line in old.splitlines(True) if mod.REF not in line and mod.BUILD not in line)
        with self.assertRaises(ValueError):
            mod.project_bytes(old + '\n' + mod.REF)

    def test_export_without_history(self):
        self.assertFalse((self.tmp / 'replica').exists())
        self.assertFalse((self.tmp / '.git').exists())
        for name in mod.RETIRED:
            self.assertFalse((self.tmp / 'Vendor/Pods' / name).exists())
        self.assertEqual(mod.verify_notices(self.tmp), self.index)
        self.assertEqual(len(self.index['notices']), 39)
        self.assertEqual(len(self.index['active_dependencies']), 26)
        resource = (self.tmp / 'rework-reader' / mod.NAME).read_bytes()
        start = resource.index('Original project / 原始项目 / 原始專案\n'.encode())
        end = resource.index('MagicalRecord project / 项目致谢\n'.encode())
        self.assertLess(start, end)
        attribution = resource[start:end]
        self.assertIn(b'https://github.com/zsy78191/Rework-Reader', attribution)
        self.assertIn(b'https://xy464193.github.io/pageswell/source/', attribution)
        self.assertIn(b'The upstream repository is not the corresponding source for Pageswell.', attribution)
        self.assertEqual(resource.count(b'https://github.com/zsy78191/Rework-Reader'), 1)
        self.assertEqual(resource.count(b'https://xy464193.github.io/pageswell/source/'), 1)
        self.assertEqual(hashlib.sha256(resource[:start] + resource[end:]).hexdigest(), '1394e58411505c39634e3548a09de3e1cfec40c049c7a117e27ad39d2b333058')
        self.assertEqual(self.index['notice_resource_sha256'], hashlib.sha256(resource).hexdigest())
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('NOTICE_SOURCE_HASHES=PASS;COUNT=39;', result.stdout)

    def test_source_attribution_tamper_rejected(self):
        path = next(item['path'] for row in self.index['notices'] for item in row.get('source_files', []))
        (self.tmp / path).write_text('altered')
        with self.assertRaisesRegex(ValueError, 'source attribution mismatch'):
            mod.verify_notices(self.tmp)

    def test_notice_tamper_rejected(self):
        (self.tmp / self.index['notices'][0]['path']).write_text('altered')
        with self.assertRaisesRegex(ValueError, 'notice mismatch'):
            mod.verify_notices(self.tmp)

    def test_credit_resource_tamper_rejected(self):
        (self.tmp / 'rework-reader' / mod.NAME).write_text('altered')
        with self.assertRaisesRegex(ValueError, 'credit resource mismatch'):
            mod.verify_notices(self.tmp)

    def test_no_historical_index_fallback(self):
        historical = self.tmp / 'replica/E-F-notice-inventory-20261129.json'
        historical.parent.mkdir()
        shutil.copyfile(self.tmp / mod.INDEX, historical)
        (self.tmp / mod.INDEX).unlink()
        with self.assertRaisesRegex(ValueError, 'missing/unsafe notice file'):
            mod.verify_notices(self.tmp)

    def test_duplicate_notice_rejected(self):
        self.index['notices'][-1] = self.index['notices'][0]
        self.save_index()
        with self.assertRaisesRegex(ValueError, 'duplicate notice path'):
            mod.verify_notices(self.tmp)

    def test_historical_source_reference_rejected(self):
        for path in ('replica/old.txt', 'Vendor/Pods/ui-util/LICENSE'):
            with self.subTest(path=path):
                self.index['notices'][-1]['path'] = path
                self.save_index()
                with self.assertRaisesRegex(ValueError, 'historical source dependency'):
                    mod.verify_notices(self.tmp)

    def test_unsafe_path_rejected(self):
        for path in ('../outside.txt', '/tmp/outside.txt', 'Vendor/../LICENSE', '.', 'Vendor//LICENSE'):
            with self.subTest(path=path):
                self.index['notices'][-1]['path'] = path
                self.save_index()
                with self.assertRaisesRegex(ValueError, 'unsafe notice path'):
                    mod.verify_notices(self.tmp)

    def test_symlink_rejected_even_if_content_matches(self):
        path = self.tmp / self.index['notices'][0]['path']
        copy = self.tmp / 'copy.txt'
        shutil.copyfile(path, copy)
        path.unlink()
        path.symlink_to(copy)
        with self.assertRaisesRegex(ValueError, 'missing/unsafe notice file'):
            mod.verify_notices(self.tmp)

    def test_missing_dependency_notice_rejected(self):
        next(iter(self.index['active_dependencies'].values()))['paths'] = ['missing.txt']
        self.save_index()
        with self.assertRaisesRegex(ValueError, 'unindexed dependency notice'):
            mod.verify_notices(self.tmp)

    def test_app_resource_verification(self):
        app = self.tmp / 'fixture.app'
        app.mkdir()
        resource = app / mod.NAME
        shutil.copyfile(self.tmp / 'rework-reader' / mod.NAME, resource)
        before = mod.sha(self.tmp / 'rework-reader.xcodeproj/project.pbxproj')
        result = self.run_cli('--app', app)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('NOTICE_BUNDLE_HASH=PASS', result.stdout)
        resource.write_text('altered')
        result = self.run_cli('--app', app)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('built credit resource mismatch', result.stderr)
        self.assertEqual(before, mod.sha(self.tmp / 'rework-reader.xcodeproj/project.pbxproj'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
