#!/usr/bin/env python3
"""Verify the exact shipped browser assets against their archived official distributions."""
import hashlib
import json
from pathlib import Path
import tarfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

def check(ok, label):
    if not ok:
        raise ValueError(label)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for row in json.loads((HERE / 'provenance.json').read_text())['components']:
    name = row['name']
    folder = HERE / name
    runtime = ROOT / 'Functions/HTML' / row['output']
    for path, key in [(runtime, 'runtime_sha256'), (folder/'upstream-source.tar.gz', 'source_archive_sha256'), (folder/'LICENSE', 'license_sha256')]:
        check(sha(path) == row[key], str(path))
    if name == 'marked':
        package = folder/'marked-18.3.0.tgz'
        check(sha(package) == row['package_sha256'], 'Marked package hash')
        with tarfile.open(package) as tf:
            expected = tf.extractfile('package/lib/marked.umd.js').read()
    elif name == 'highlight':
        package = folder/'cdn-release.tar.gz'
        check(sha(package) == row['cdn_archive_sha256'], 'Highlight CDN hash')
        assembly = json.loads((folder/'assembly.json').read_text())
        check(assembly == row['assembly'], 'Highlight assembly manifest')
        with tarfile.open(package) as tf:
            parts = [tf.extractfile('build/highlight.min.js').read()]
            parts += [tf.extractfile('build/languages/'+n).read() for n in assembly['appended_files']]
            expected = b'\n;\n'.join(parts)+b'\n'
    else:
        raise ValueError(name)
    check(expected == runtime.read_bytes(), name+' runtime reproduction')
    print('OFFICIAL_RUNTIME_REPRODUCTION=PASS;COMPONENT='+name)
