#!/usr/bin/env python3
"""Add only the privacy resource references, preserving local project identity."""
import argparse
import pathlib
import plistlib
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--apply', action='store_true')
args = parser.parse_args()
root = pathlib.Path(__file__).resolve().parent.parent
project = root / 'rework-reader.xcodeproj/project.pbxproj'
manifest = root / 'rework-reader/PrivacyInfo.xcprivacy'
with manifest.open('rb') as f:
    data = plistlib.load(f)
assert data['NSPrivacyAccessedAPITypes'], 'Missing API declarations'
old = project.read_bytes().decode('utf-8')
ref = 'B70000000000000000000302'
build = 'B70000000000000000000303'
changes = [
    ('/* Begin PBXBuildFile section */\n', '\t\t' + build + ' /* PrivacyInfo.xcprivacy in Resources */ = {isa = PBXBuildFile; fileRef = ' + ref + ' /* PrivacyInfo.xcprivacy */; };\n'),
    ('/* Begin PBXFileReference section */\n', '\t\t' + ref + ' /* PrivacyInfo.xcprivacy */ = {isa = PBXFileReference; lastKnownFileType = text.xml; path = PrivacyInfo.xcprivacy; sourceTree = "<group>"; };\n'),
    ('\t\t\t\tB70000000000000000000023 /* InfoPlist.xcstrings */,\n', '\t\t\t\t' + ref + ' /* PrivacyInfo.xcprivacy */,\n'),
    ('\t\t\t\tB70000000000000000000022 /* InfoPlist.xcstrings in Resources */,\n', '\t\t\t\t' + build + ' /* PrivacyInfo.xcprivacy in Resources */,\n'),
]
for anchor, line in changes:
    if old.count(anchor) != 1:
        raise SystemExit('REFUSED: missing or duplicate anchor')
if all(old.count(a + b) == 1 for a,b in changes) and old.count(ref) == 3 and old.count(build) == 2:
    print('PRIVACY_RESOURCE=ALREADY_PRESENT')
    raise SystemExit(0)
if ref in old or build in old or 'PrivacyInfo.xcprivacy' in old:
    raise SystemExit('REFUSED: conflicting or partial privacy resource')
new = old
for anchor, line in changes:
    new = new.replace(anchor, anchor + line, 1)
recovered = new
for anchor, line in changes:
    recovered = recovered.replace(anchor + line, anchor, 1)
assert recovered == old
if not args.apply:
    print('PRIVACY_RESOURCE=PREVIEW_PASS;INSERTIONS=4')
    raise SystemExit(0)
with tempfile.TemporaryDirectory(prefix='pageswell-privacy-') as directory:
    candidate = pathlib.Path(directory) / 'project.pbxproj'
    candidate.write_bytes(new.encode('utf-8'))
    import sys
    if sys.platform == 'darwin':
        subprocess.run(['plutil', '-lint', str(candidate), str(manifest)], check=True)
    if project.read_bytes() != old.encode('utf-8'):
        raise SystemExit('REFUSED: project changed during validation')
    project.write_bytes(candidate.read_bytes())
print('PRIVACY_RESOURCE=APPLIED;INSERTIONS=4;EXISTING_BYTES_PRESERVED=YES')
