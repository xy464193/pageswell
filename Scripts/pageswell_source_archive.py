"""Exact local source candidate projection and independently pinned manifest verification."""
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import tarfile
import tempfile
import unicodedata

MANIFEST = 'PageswellSourceManifest.json'
SCHEMA = 'pageswell-source-candidate-v1'
RETIRED = {'KSCrash', 'MMKV', 'oc-util', 'ui-util'}
ROOT_FILES = {'LICENSE', 'README.md', '.gitignore', 'Podfile', 'Podfile.lock', 'PrefixHeader.pch'}
SOURCE_ROOTS = {'Cells', 'Devtest', 'Ext', 'Functions', 'Help', 'Models', 'PageswellUITests', 'Scenes',
                'rework-reader', 'rework-readerTests', 'rework-reader.xcodeproj', 'rework-reader.xcworkspace'}
VENDOR_ROOTS = {'MGJRouter', 'RegexKitLite', 'DOMPurify', 'MathJax', 'SDKPrivacy', 'Licenses', 'WebComponents'}
VENDOR_METADATA = {'inventory.json', 'original-Podfile.lock'}
SCRIPTS = set('''README.md build-common.sh build-config.example.env build-ios.sh build-ipa.sh
install-local-pods.py verify-local-pods.rb install-pageswell-mathjax.py pageswell_mathjax_profile.py
MathJaxPageswellProfile.js MathJaxTeXFontNotices.txt install-pageswell-notices.py
install-pageswell-privacy-resource.py verify-release-privacy.py verify-pageswell-identity.py
retire-pageswell-fonts.py retire-pageswell-fonts.json verify-pageswell-unsigned-release.py
export-corresponding-source.py pageswell_source_archive.py tests/test-corresponding-source.py
tests/test-local-pods-source-mode.py tests/test-pageswell-notices.py
'''.split())
# Explicitly classified development-only scripts; new scripts require a scope decision.
HISTORICAL_SCRIPTS = set('''audit-pageswell-e-compliance.py
build-pw109-matrix.py
export-pageswell-e-evidence.py
install-pageswell-ui-tests.py
package-sanitized.py
retire-pageswell-legacy-resources.py
sync-boost.sh
tests/test-build-scripts.sh
tests/test-cold-restore-sqlite.py
tests/test-kscrash-lock-delta.py
tests/test-legacy-numeric-import.py
tests/test-mathjax-install.py
tests/test-mathjax-profile.js
tests/test-mathjax-profile.py
tests/test-mmkv-lock-delta.py
tests/test-numeric-authority-sqlite.py
tests/test-numeric-state-sqlite.py
tests/test-numeric-upgrade-audit.py
tests/test-package-sanitized.py
tests/test-pageswell-font-retirement.py
tests/test-pageswell-legacy-resources.py
tests/test-pageswell-reader-sanitize.py
tests/test-pw109-injected-verifier.py
tests/test-pw109-matrix.py
tests/test-pw109-natural-verifier.py
tests/test-release-privacy.py
tests/test-ui-util-lock-delta.py
tests/test-vendor-package.py
verify-kscrash-lock-delta.rb
verify-mmkv-lock-delta.rb
verify-pageswell-abcd-ui.sh
verify-pageswell-abcd.sh
verify-pageswell-about-release-ui.sh
verify-pageswell-about-visual.sh
verify-pageswell-current.sh
verify-pageswell-data-safety-batch2.sh
verify-pageswell-data-safety-batch3.sh
verify-pageswell-data-safety.sh
verify-pageswell-database-snapshot.sh
verify-pageswell-e-consolidated.sh
verify-pageswell-ef-closeout.sh
verify-pageswell-fonts.sh
verify-pageswell-internal.sh
verify-pageswell-joint.sh
verify-pageswell-mathjax-profile.sh
verify-pageswell-multilocal.sh
verify-pageswell-next.sh
verify-pageswell-notices-ui.sh
verify-pageswell-numeric-upgrade.py
verify-pageswell-opml-boundaries.sh
verify-pageswell-p0p1-final.sh
verify-pageswell-p0p1.sh
verify-pageswell-pw109-core.sh
verify-pageswell-pw109-injected.py
verify-pageswell-pw109-lifecycle.sh
verify-pageswell-pw109-natural.py
verify-pageswell-reading-behavior.sh
verify-pageswell-reading-integrity.sh
verify-pageswell-remote-folders.sh
verify-pageswell-review-mathjax.py
verify-pageswell-search.sh
verify-pageswell-ui.sh
verify-ui-util-lock-delta.rb
verify-vendor-package.py'''.split())
HISTORICAL_ROOT_FILES = {'APPEARANCE-PREFERENCES.md', 'READING-BEHAVIOR.md', 'ROADMAP.md', 'TODO.md'}
PENDING = ['A3_WEB_SOURCE_AND_PROVENANCE_OPEN', 'A5_ISOLATED_RELEASE_NOT_RUN',
           'A6_DISTRIBUTION_RIGHTS_AND_LEGAL_SIGNOFF_OPEN']


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + '\n').encode()


def path_parts(name):
    require(isinstance(name, str) and name and not any(ord(c) < 32 for c in name), 'invalid path')
    p = PurePosixPath(name)
    require(not p.is_absolute() and str(p) == name and p.parts and '..' not in p.parts
            and '\\' not in name, 'unsafe path: ' + name)
    return p.parts


def safe_name(name):
    parts = path_parts(name)
    require(not any(p.lower() in {'.git', '.env', '.netrc', 'xcuserdata', 'certificate', '__pycache__',
                                  'node_modules', 'deriveddata', '.ds_store'} or
                    p.lower().startswith(('.env.', 'build-config.local.', 'id_rsa', 'id_ed25519')) or
                    Path(p).suffix.lower() in {'.p8', '.p12', '.pfx', '.key', '.mobileprovision',
                                               '.provisionprofile', '.ipa', '.xcarchive', '.xcresult', '.pem'}
                    for p in parts), 'private/generated path: ' + name)
    return parts


def regular(root, name):
    p = root / name
    require(p.is_file() and p.resolve() == p, 'missing/nonregular/symlink path: ' + name)
    return p


def active_pods(root):
    inv = json.loads(regular(root, 'Vendor/Pods/inventory.json').read_bytes())
    require(set(inv['retired_pods']) == RETIRED and len(inv['pods']) == 28 and RETIRED <= inv['pods'].keys(),
            'unexpected historical dependency scope')
    names = set(inv['pods']) - RETIRED
    require(all(re.fullmatch(r'[A-Za-z0-9_-]+', n) for n in names), 'unsafe Pod name')
    return names


def include(name, active):
    p = path_parts(name)
    if name in ROOT_FILES or p[0] in SOURCE_ROOTS:
        safe_name(name)
        return True
    if p[0] == 'replica' or name in HISTORICAL_ROOT_FILES:
        return False
    if p[0] == 'Scripts':
        rel = '/'.join(p[1:])
        if rel in SCRIPTS:
            return True
        if rel in HISTORICAL_SCRIPTS:
            return False
    if p[0] == 'Vendor' and len(p) >= 3:
        if p[1] in VENDOR_ROOTS:
            safe_name(name)
            return True
        if p[1] == 'Pods':
            if p[2] in RETIRED:
                return False
            if p[2] in active or (len(p) == 3 and p[2] in VENDOR_METADATA):
                safe_name(name)
                return True
    raise ValueError('unclassified source path: ' + name)


def git(root, *args):
    return subprocess.check_output(['git', '-C', str(root), *args])


def git_state(root, candidate):
    require(Path(os.fsdecode(git(root, 'rev-parse', '--show-toplevel').rstrip(b'\n'))).resolve() == root,
            'expected repository root')
    head = git(root, 'rev-parse', 'HEAD').decode().strip()
    require(re.fullmatch(r'[0-9a-f]{40}', head), 'invalid Git HEAD')
    status = git(root, 'status', '--porcelain=v1', '-z', '--untracked-files=all')
    require(candidate or not status, 'dirty repository; use --candidate only for local acceptance')
    require(not git(root, 'ls-files', '--unmerged'), 'unmerged index')
    require(not git(root, 'diff', '--cached', '--name-only'), 'staged changes not supported')
    tracked = {}
    for row in git(root, 'ls-files', '--stage', '-z').split(b'\0'):
        if not row:
            continue
        meta, name = row.split(b'\t', 1)
        mode, _, stage = meta.split()
        require(mode in (b'100644', b'100755') and stage == b'0', 'nonregular Git index entry: ' + os.fsdecode(name))
        tracked[os.fsdecode(name)] = int(mode[-3:], 8)
    others = {os.fsdecode(n) for n in git(root, 'ls-files', '-z', '--others', '--exclude-standard').split(b'\0') if n}
    require(not others or candidate, 'untracked source')
    return head, status, tracked, others


def collect(root, state):
    _, _, tracked, others = state
    active = active_pods(root)
    payload = {}
    folded = set()
    for name in sorted(set(tracked) | others):
        if not include(name, active):
            continue
        p = regular(root, name)
        key = unicodedata.normalize('NFC', name).casefold()
        require(key not in folded, 'case/Unicode path collision: ' + name)
        folded.add(key)
        data = p.read_bytes()
        # Narrow secret guard, not an IP/privacy certification. Preserve bytes; never redact.
        require(not re.search(rb'-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----', data), 'private key marker: ' + name)
        require(not re.search(rb'/Users/[A-Za-z0-9_.-]+/', data), 'local home path marker: ' + name)
        mode = 0o755 if p.stat().st_mode & 0o111 else 0o644
        require(name not in tracked or tracked[name] == mode, 'tracked executable mode changed: '+name)
        payload[name] = (data, mode)
    required = ROOT_FILES | {'Scripts/' + n for n in SCRIPTS} | {
        'Vendor/Pods/' + n for n in VENDOR_METADATA} | {'Vendor/Licenses/notice-inventory.json',
        'Vendor/MathJax/PageswellMathJaxIntegrity.json', 'Vendor/DOMPurify/provenance.json',
        'rework-reader.xcodeproj/project.pbxproj', 'rework-reader.xcworkspace/contents.xcworkspacedata'}
    require(required <= payload.keys(), 'required source missing: ' + ', '.join(sorted(required-payload.keys())))
    for directory in SOURCE_ROOTS | {'Vendor/'+n for n in VENDOR_ROOTS} | {'Vendor/Pods/'+n for n in active}:
        require(any(n.startswith(directory+'/') for n in payload), 'missing source root: '+directory)
    inv = json.loads(payload['Vendor/Pods/inventory.json'][0])
    for name in active:
        prefix = 'Vendor/Pods/'+name+'/'
        actual = {n[len(prefix):]: sha(data) for n,(data,_) in payload.items() if n.startswith(prefix)}
        require(actual == inv['pods'][name]['files'], 'active vendor file set/hash: '+name)
    return payload


def manifest_for(payload, state):
    head, status, _, _ = state
    return {'schema': SCHEMA, 'head': head, 'worktree_dirty': bool(status), 'release_allowed': False,
            'corresponding_source_ready': False, 'open_gates': PENDING,
            'files': {n: {'sha256': sha(data), 'mode': mode} for n,(data,mode) in sorted(payload.items())}}


def generated(parts):
    # The independent build writes outside the source tree; allow only known local integration/caches.
    return parts == ('Pods',) or (parts[0] == 'Scripts' and parts[-1] == '__pycache__') or (
        parts[0] in ('rework-reader.xcodeproj', 'rework-reader.xcworkspace') and parts[-1] == 'xcuserdata')


def verify_tree(root, expected_sha, *, after_install=False):
    root = root.resolve(strict=True)
    require(re.fullmatch(r'[0-9a-f]{64}', expected_sha or ''), 'external manifest SHA256 required')
    raw = regular(root, MANIFEST).read_bytes()
    require(sha(raw) == expected_sha, 'source manifest SHA256 mismatch')
    record = json.loads(raw)
    require(record['schema'] == SCHEMA and record['release_allowed'] is False and
            record['corresponding_source_ready'] is False and record['open_gates'] == PENDING and
            re.fullmatch(r'[0-9a-f]{40}', record['head']), 'invalid source manifest identity')
    expected = record['files']
    active = active_pods(root)
    for name, entry in expected.items():
        require(include(name, active), 'excluded manifest member: '+name)
        p = regular(root, name)
        require(sha(p.read_bytes()) == entry['sha256'], 'source hash mismatch: '+name)
        require(entry['mode'] in (0o644, 0o755) and bool(p.stat().st_mode & 0o111) == (entry['mode'] == 0o755), 'source executable mode mismatch: '+name)
    actual = set()
    expected_dirs = {str(parent) for name in expected for parent in PurePosixPath(name).parents if str(parent) != '.'}
    swiftpm = ('rework-reader.xcworkspace', 'xcshareddata', 'swiftpm')
    allow_empty_swiftpm = after_install and '/'.join(swiftpm) not in expected_dirs

    def walk_error(error):
        raise error

    for directory, dirs, files in os.walk(root, followlinks=False, onerror=walk_error):
        base = Path(directory)
        for n in list(dirs)+files:
            p = base/n
            parts = p.relative_to(root).parts
            in_swiftpm = parts[:len(swiftpm)] == swiftpm
            if in_swiftpm and allow_empty_swiftpm:
                # Xcode may create this empty tree. Never prune it: visit every child,
                # including names that would otherwise match the generated-root rules.
                require(p.is_dir() and not p.is_symlink(), 'unsafe/nonempty generated swiftpm: '+str(p.relative_to(root)))
                continue
            if after_install and not in_swiftpm and generated(parts):
                require(p.is_dir() and not p.is_symlink(), 'unsafe generated root: '+str(p.relative_to(root)))
                if n in dirs:
                    dirs.remove(n)
                continue
            require(not p.is_symlink() and (p.is_dir() or p.is_file()), 'unsafe extracted member: '+str(p.relative_to(root)))
            if p.is_dir():
                require(p.relative_to(root).as_posix() in expected_dirs, 'unexpected directory: '+str(p.relative_to(root)))
            if p.is_file():
                actual.add(p.relative_to(root).as_posix())
    require(actual == set(expected) | {MANIFEST}, 'archive file set differs from pinned manifest')
    return record


def write_archive(output, payload, record):
    raw = json_bytes(record)
    members = dict(payload, **{MANIFEST: (raw, 0o644)})
    with tempfile.NamedTemporaryFile(dir=output.parent, prefix='.pageswell-source-', delete=False) as f:
        temp = Path(f.name)
    try:
        with temp.open('wb') as stream, gzip.GzipFile(filename='', mode='wb', fileobj=stream, mtime=0) as gz, tarfile.open(fileobj=gz, mode='w', format=tarfile.PAX_FORMAT) as archive:
            for name, (data, mode) in sorted(members.items()):
                info = tarfile.TarInfo('Pageswell-source/'+name)
                info.size, info.mode, info.mtime = len(data), mode, 0
                archive.addfile(info, io.BytesIO(data))
        os.link(temp, output)  # Refuse overwrite, including a competing writer.
    finally:
        temp.unlink(missing_ok=True)
    return sha(raw)
