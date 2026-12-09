#!/usr/bin/env python3
"""Archive contract tests; synthetic source tree, no CocoaPods or Xcode execution."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import pageswell_source_archive as source


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


exporter = load('exporter', SCRIPTS/'export-corresponding-source.py')
release = load('release', SCRIPTS/'verify-pageswell-unsigned-release.py')


class Contract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name).resolve()
        self.root = self.base/'repo'
        self.root.mkdir()
        active = {f'Pod{i}' for i in range(24)}
        pods = {}
        for name in active | source.RETIRED:
            data = name.encode()
            self.put('Vendor/Pods/'+name+'/source.m', data)
            pods[name] = {'files': {'source.m': source.sha(data)}}
        self.put('Vendor/Pods/inventory.json', source.json_bytes({'pods':pods,'retired_pods':sorted(source.RETIRED)}))
        for p in source.ROOT_FILES | {'Scripts/'+n for n in source.SCRIPTS}:
            self.put(p, b'fixture\n')
        for p in source.SOURCE_ROOTS | {'Vendor/'+n for n in source.VENDOR_ROOTS}:
            self.put(p+'/source.txt', b'fixture\n')
        for p in ('Vendor/Pods/original-Podfile.lock','Vendor/Licenses/notice-inventory.json',
                  'Vendor/MathJax/PageswellMathJaxIntegrity.json','Vendor/DOMPurify/provenance.json',
                  'rework-reader.xcodeproj/project.pbxproj','rework-reader.xcworkspace/contents.xcworkspacedata',
                  'rework-reader.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings',
                  'replica/research.txt','Scripts/package-sanitized.py','TODO.md'):
            self.put(p,b'fixture\n')
        self.put('.gitignore', b'/Pods/\n__pycache__/\nbuild/\n')
        (self.root/'Scripts/build-ios.sh').chmod(0o755)
        self.git('init','-q')
        self.git('add','.')
        self.git('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','-c','commit.gpgsign=false','-c','core.hooksPath=/dev/null','commit','-qm','fixture')

    def git(self,*args):
        return subprocess.check_output(['git','-C',str(self.root),*args])

    def put(self,name,data):
        path = self.root/name
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(data)

    def payload(self,candidate=False):
        state = source.git_state(self.root,candidate)
        payload = source.collect(self.root,state)
        return payload,source.manifest_for(payload,state)

    def extracted(self):
        payload,record = self.payload()
        archive = self.base/'candidate.tar.gz'
        digest = source.write_archive(archive,payload,record)
        # Members were emitted by our writer; manually extract regular members only.
        with tarfile.open(archive) as tf:
            for m in tf:
                self.assertTrue(m.isfile())
                self.assertTrue(m.name.startswith('Pageswell-source/'))
                target = self.base/m.name
                target.parent.mkdir(parents=True,exist_ok=True)
                target.write_bytes(tf.extractfile(m).read())
                target.chmod(m.mode)
        return self.base/'Pageswell-source',digest

    def test_reproducible_archive_and_exclusions(self):
        payload,record = self.payload()
        self.assertTrue(all(not n.startswith('replica/') and not any(n.startswith('Vendor/Pods/'+r+'/') for r in source.RETIRED) for n in payload))
        self.assertIn('Vendor/MGJRouter/source.txt', payload)
        self.assertIn('Vendor/RegexKitLite/source.txt', payload)
        self.assertNotIn('Scripts/package-sanitized.py',payload)
        a,b = self.base/'a.tar.gz',self.base/'b.tar.gz'
        self.assertEqual(source.write_archive(a,payload,record),source.write_archive(b,payload,record))
        self.assertEqual(a.read_bytes(),b.read_bytes())
        self.assertFalse(record['release_allowed'])

    def test_no_overwrite(self):
        payload,record = self.payload()
        a = self.base/'a.tar.gz'; a.write_bytes(b'preserve')
        with self.assertRaises(FileExistsError): source.write_archive(a,payload,record)
        self.assertEqual(a.read_bytes(),b'preserve')

    def test_dirty_requires_explicit_candidate(self):
        self.put('README.md', b'changed')
        with self.assertRaisesRegex(ValueError,'dirty'): self.payload()
        payload,record = self.payload(True)
        self.assertTrue(record['worktree_dirty'])
        self.assertEqual(payload['README.md'][0], b'changed')

    def test_staged_changes_rejected(self):
        self.put('README.md', b'changed'); self.git('add','README.md')
        with self.assertRaisesRegex(ValueError,'staged'): self.payload(True)

    def test_unknown_script_rejected(self):
        self.put('Scripts/new-script.py', b'new')
        with self.assertRaisesRegex(ValueError,'unclassified'): self.payload(True)

    def test_ignored_private_file_not_included(self):
        self.put('Pods/ignored.txt', b'private')
        self.assertNotIn('Pods/ignored.txt',self.payload()[0])

    def test_private_path_rejected(self):
        self.put('Functions/key.p8', b'private')
        with self.assertRaisesRegex(ValueError,'private/generated'): self.payload(True)

    def test_private_key_marker_rejected(self):
        self.put('Functions/source.txt',b'-----BEGIN '+b'PRIVATE KEY-----')
        with self.assertRaisesRegex(ValueError,'private key marker'): self.payload(True)

    def test_local_home_path_rejected(self):
        self.put('Functions/source.txt', b'/Users/'+b'fixture/private.txt')
        with self.assertRaisesRegex(ValueError,'local home path'): self.payload(True)

    def test_extracted_symlink_rejected(self):
        root,digest=self.extracted()
        (root/'README.md').unlink()
        (root/'README.md').symlink_to(self.root/'README.md')
        with self.assertRaisesRegex(ValueError,'symlink'): source.verify_tree(root,digest)

    def test_symlink_rejected(self):
        (self.root/'Functions/source.txt').unlink()
        (self.root/'Functions/source.txt').symlink_to(self.root/'README.md')
        with self.assertRaisesRegex(ValueError,'symlink'): self.payload(True)

    def test_active_vendor_hash_mismatch(self):
        self.put('Vendor/Pods/Pod0/source.m', b'changed')
        with self.assertRaisesRegex(ValueError,'active vendor'): self.payload(True)

    def test_missing_required_source(self):
        (self.root/'Scripts/install-local-pods.py').unlink()
        with self.assertRaisesRegex(ValueError,'missing'): self.payload(True)

    def test_manifest_and_modes(self):
        root,digest=self.extracted()
        self.assertFalse((root/'.git').exists())
        record=source.verify_tree(root,digest)
        self.assertEqual(record['files']['Scripts/build-ios.sh']['mode'],0o755)
        (root/'Scripts/build-ios.sh').chmod(0o644)
        with self.assertRaisesRegex(ValueError,'mode mismatch'): source.verify_tree(root,digest)

    def test_wrong_manifest_digest(self):
        root,digest=self.extracted()
        with self.assertRaisesRegex(ValueError,'SHA256 mismatch'): source.verify_tree(root,'0'*64)

    def test_tamper_and_delete(self):
        root,digest=self.extracted()
        p=root/'README.md'; p.write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError,'hash mismatch'): source.verify_tree(root,digest)
        p.unlink()
        with self.assertRaisesRegex(ValueError,'missing'): source.verify_tree(root,digest)

    def test_extra_and_empty_retired_dir_rejected(self):
        root,digest=self.extracted()
        (root/'extra.txt').write_text('extra')
        with self.assertRaisesRegex(ValueError,'file set'): source.verify_tree(root,digest)
        (root/'extra.txt').unlink(); (root/'Vendor/Pods/MMKV').mkdir()
        with self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest)

    def test_generated_integration_explicit_only(self):
        root,digest=self.extracted()
        (root/'Pods').mkdir(); (root/'Pods/Manifest.lock').write_text('lock')
        with self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest)
        source.verify_tree(root,digest,after_install=True)
        (root/'.git').mkdir()
        with self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest,after_install=True)

    def test_empty_swiftpm_only_after_install(self):
        root,digest=self.extracted()
        path=root/'rework-reader.xcworkspace/xcshareddata/swiftpm'
        # xcshareddata exists in the real archive; make it a pinned parent in the fixture.
        self.assertTrue((root/'rework-reader.xcworkspace/xcshareddata').is_dir())
        path.mkdir()
        with self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest)
        before=source.verify_tree(root,digest,after_install=True)
        (path/'configuration'/'empty').mkdir(parents=True)
        self.assertEqual(source.verify_tree(root,digest,after_install=True),before)
        self.assertTrue((path/'configuration'/'empty').is_dir())

    def test_swiftpm_files_rejected(self):
        root,digest=self.extracted()
        path=root/'rework-reader.xcworkspace/xcshareddata/swiftpm'
        (path/'configuration').mkdir(parents=True)
        (path/'xcuserdata').mkdir()
        for name in ('Package.resolved','.hidden','configuration/empty-file','xcuserdata/hidden-file'):
            p=path/name
            p.write_bytes(b'')
            with self.subTest(name=name), self.assertRaises(ValueError): source.verify_tree(root,digest,after_install=True)
            p.unlink()

    def test_swiftpm_symlinks_rejected(self):
        root,digest=self.extracted()
        path=root/'rework-reader.xcworkspace/xcshareddata/swiftpm'
        outside=self.base/'empty'; outside.mkdir()
        path.symlink_to(outside,target_is_directory=True)
        with self.assertRaisesRegex(ValueError,'unsafe/nonempty generated swiftpm'): source.verify_tree(root,digest,after_install=True)
        path.unlink(); path.mkdir()
        for target in (outside,self.base/'missing'):
            link=path/'link'; link.symlink_to(target,target_is_directory=True)
            with self.assertRaisesRegex(ValueError,'unsafe/nonempty generated swiftpm'): source.verify_tree(root,digest,after_install=True)
            link.unlink()

    def test_swiftpm_special_file_rejected(self):
        root,digest=self.extracted()
        path=root/'rework-reader.xcworkspace/xcshareddata/swiftpm'; path.mkdir()
        os.mkfifo(path/'fifo')
        with self.assertRaisesRegex(ValueError,'unsafe/nonempty generated swiftpm'): source.verify_tree(root,digest,after_install=True)

    def test_swiftpm_other_locations_rejected(self):
        root,digest=self.extracted()
        for rel in ('rework-reader.xcworkspace/swiftpm','rework-reader.xcodeproj/swiftpm','Functions/swiftpm'):
            path=root/rel; path.mkdir()
            with self.subTest(rel=rel), self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest,after_install=True)
            path.rmdir()

    def test_pinned_swiftpm_source_still_verified(self):
        rel='rework-reader.xcworkspace/xcshareddata/swiftpm/Package.resolved'
        self.put(rel,b'fixture lock'); self.git('add',rel)
        self.git('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','-c','commit.gpgsign=false','-c','core.hooksPath=/dev/null','commit','-qm','pinned SwiftPM')
        root,digest=self.extracted()
        source.verify_tree(root,digest,after_install=True)
        (root/rel).write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError,'hash mismatch'): source.verify_tree(root,digest,after_install=True)
        (root/rel).write_bytes(b'fixture lock')
        (root/rel).parent.joinpath('unexpected').mkdir()
        with self.assertRaisesRegex(ValueError,'unexpected directory'): source.verify_tree(root,digest,after_install=True)

    def test_git_free_release_snapshot(self):
        root,digest=self.extracted()
        (root/'Pods/Pods.xcodeproj').mkdir(parents=True)
        (root/'Pods/Target Support Files').mkdir()
        (root/'Pods/Manifest.lock').write_text('lock')
        (root/'Pods/Pods.xcodeproj/project.pbxproj').write_text('project')
        with mock.patch.object(release,'ROOT',root), mock.patch.object(release,'run',side_effect=AssertionError('Git must not run')):
            snap=release.snapshot(digest)
            self.assertEqual(snap['source_manifest_sha256'],digest)
            self.assertEqual(len(snap['generated_integration']),2)

    def test_git_default_snapshot(self):
        (self.root/'Pods/Pods.xcodeproj').mkdir(parents=True)
        (self.root/'Pods/Target Support Files').mkdir()
        (self.root/'Pods/Manifest.lock').write_text('lock')
        (self.root/'Pods/Pods.xcodeproj/project.pbxproj').write_text('project')
        with mock.patch.object(release,'ROOT',self.root):
            snap=release.snapshot()
            self.assertNotIn('source_manifest_sha256',snap)
            self.assertEqual(snap['head'],self.git('rev-parse','HEAD').decode().strip())

    def test_export_preflight_and_validator_failure(self):
        output=self.base/'archive.tar.gz'
        with mock.patch.object(exporter,'validate_payload',side_effect=ValueError('invalid resources')):
            with self.assertRaisesRegex(ValueError,'invalid resources'): exporter.export(self.root,output,False)
        self.assertFalse(output.exists())
        with mock.patch.object(exporter,'validate_payload') as validate:
            exporter.export(self.root,output,False)
            validate.assert_called_once()
        self.assertTrue(output.is_file())
        self.assertEqual(self.git('status','--short'),b'')


if __name__ == '__main__': unittest.main()
