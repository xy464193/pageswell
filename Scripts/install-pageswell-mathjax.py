#!/usr/bin/env python3
"""Install the pinned MathJax distribution, with an identity-preserving PBX insertion."""
import argparse
import base64
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

import pageswell_mathjax_profile as profile

ROOT = Path(__file__).resolve().parent.parent
URL = 'https://registry.npmjs.org/mathjax/-/mathjax-2.7.5.tgz'
# Cross-check: Apache Zeppelin's published package-lock (mathjax 2.7.5).
INTEGRITY = 'sha512-OzsJNitEHAJB3y4IIlPCAvS0yoXwYjlo2Y4kmm9KQzyIBZt2d8yKRalby3uTRNN4fZQiGL2iMXjpdP1u2Rq2DQ=='
REF, BUILD = 'B70000000000000000000312', 'B70000000000000000000313'
MANIFEST = 'PageswellMathJaxIntegrity.json'


def require(condition, message):
    if not condition: raise ValueError(message)


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def files(directory):
    entries = sorted(directory.rglob('*'))
    require(not any(p.is_symlink() for p in entries), 'MathJax symlink')
    return {p.relative_to(directory).as_posix(): sha(p) for p in entries if p.is_file() and p.relative_to(directory).as_posix()!=MANIFEST}


def validate_tree(directory):
    require((directory/'MathJax.js').is_file(), 'missing MathJax.js')
    require((directory/'config/TeX-MML-AM_CHTML.js').is_file(), 'missing CommonHTML config')
    for name in ('jax', 'extensions', 'fonts'):
        require((directory/name).is_dir(), 'missing '+name)
    require(any((directory/'fonts').rglob('*.woff')), 'missing WOFF fonts')
    require(any(p.is_file() and p.name.lower().startswith('license') for p in directory.iterdir()), 'missing license')
    package=json.loads((directory/'package.json').read_bytes())
    require(package.get('name')=='mathjax' and package.get('version')=='2.7.5', 'package identity mismatch')


def extract(archive, target):
    digest='sha512-'+base64.b64encode(hashlib.sha512(archive.read_bytes()).digest()).decode()
    require(digest==INTEGRITY, 'archive SHA512 mismatch')
    total=0; seen=set()
    with tarfile.open(archive,'r:gz') as tf:
        for item in tf:
            path=PurePosixPath(item.name)
            require(path.parts and path.parts[0]=='package' and '..' not in path.parts and not path.is_absolute(), 'invalid archive path')
            relative=path.parts[1:]
            if not relative:
                require(item.isdir(),'invalid package root'); continue
            dest=target.joinpath(*relative)
            name='/'.join(relative).casefold()
            require(name not in seen, 'duplicate archive path'); seen.add(name)
            require(item.isfile() or item.isdir(), 'nonregular archive member')
            if item.isdir(): dest.mkdir(parents=True,exist_ok=True); continue
            total+=item.size
            require(total<=300*1024*1024, 'archive too large')
            dest.parent.mkdir(parents=True,exist_ok=True)
            with tf.extractfile(item) as source, dest.open('xb') as output: shutil.copyfileobj(source,output)
    validate_tree(target)
    record={'version':'2.7.5','url':URL,'integrity':INTEGRITY,'files':files(target)}
    (target/MANIFEST).write_text(json.dumps(record,sort_keys=True,indent=2)+'\n')
    return record


def project_bytes(old):
    changes=[
        ('/* Begin PBXBuildFile section */\n',f'\t\t{BUILD} /* MathJax in Resources */ = {{isa = PBXBuildFile; fileRef = {REF} /* MathJax */; }};\n'),
        ('/* Begin PBXFileReference section */\n',f'\t\t{REF} /* MathJax */ = {{isa = PBXFileReference; lastKnownFileType = folder; path = "Vendor/MathJax"; sourceTree = SOURCE_ROOT; }};\n'),
        ('\t\t\t\tB70000000000000000000023 /* InfoPlist.xcstrings */,\n',f'\t\t\t\t{REF} /* MathJax */,\n'),
        ('\t\t\t\tB70000000000000000000022 /* InfoPlist.xcstrings in Resources */,\n',f'\t\t\t\t{BUILD} /* MathJax in Resources */,\n')]
    require(all(old.count(a)==1 for a,b in changes),'missing/duplicate PBX anchor')
    # Anchors can already have other safe insertions (privacy resource).
    if REF in old or BUILD in old:
        require(old.count(REF)==3 and old.count(BUILD)==2 and all(old.count(b)==1 for a,b in changes),'partial/conflicting MathJax integration')
        return old
    require('Vendor/MathJax' not in old, 'existing MathJax integration requires review')
    new=old
    for a,b in changes: new=new.replace(a,a+b,1)
    restored=new
    for a,b in changes: restored=restored.replace(a+b,a,1)
    require(restored==old,'unrelated PBX changes'); return new


def verify(directory):
    if profile.sha(directory / MANIFEST) == profile.PROFILE_SHA256:
        return len(profile.validate_compact(directory)['files'])
    validate_tree(directory)
    record=json.loads((directory/MANIFEST).read_bytes())
    require(record.get('version')=='2.7.5' and record.get('integrity')==INTEGRITY and record.get('url')==URL,'manifest identity')
    require(record.get('files')==files(directory),'MathJax file hashes changed')
    return len(record['files'])


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply',action='store_true')
    parser.add_argument('--archive',type=Path,help='optional predownloaded pinned npm tarball')
    args=parser.parse_args()
    target=ROOT/'Vendor/MathJax'; project=ROOT/'rework-reader.xcodeproj/project.pbxproj'
    old=project.read_bytes().decode('utf-8'); new=project_bytes(old)
    if not args.apply:
        require(target.is_dir() and new==old,'MathJax installation missing; run --apply')
        record=profile.validate_compact(target)
        print(f'MATHJAX_LOCAL=PASS;VERSION=2.7.5;FILES={len(record["files"])};PROFILE={profile.PROFILE}'); return
    require(not (target.parent / '.pageswell-mathjax-original-pending').exists(), 'interrupted resource swap; recover original before applying')
    with tempfile.TemporaryDirectory(prefix='pageswell-mathjax-',dir=ROOT/'Vendor') as tmp:
        tmp=Path(tmp)
        candidate=tmp/'project.pbxproj'; candidate.write_bytes(new.encode('utf-8'))
        if sys.platform=='darwin': subprocess.run(['plutil','-lint',str(candidate)],check=True)
        require(project.read_bytes()==old.encode('utf-8'),'project changed concurrently')
        if target.exists():
            record, backup=profile.compact_existing(target)
        else:
            archive=args.archive
            if archive is None:
                archive=tmp/'mathjax.tgz'
                with urllib.request.urlopen(URL,timeout=60) as stream, archive.open('xb') as output:
                    raw=stream.read(100*1024*1024+1); require(len(raw)<=100*1024*1024,'archive too large'); output.write(raw)
            full=tmp/'Full'; full.mkdir(); extract(archive,full)
            stage=tmp/'MathJax'; record=profile.build_compact(full,stage); stage.rename(target)
        require(project.read_bytes()==old.encode('utf-8'),'project changed concurrently')
        if new!=old: candidate.replace(project)
        counts=profile.stats(target)
        print(f'MATHJAX_COMPACT=PASS;PROFILE={profile.PROFILE};FILES={counts[0]};BYTES={counts[1]};FONT_FILES={counts[2]};FONT_BYTES={counts[3]}')
        print(f'MATHJAX_LOCAL=PASS;VERSION=2.7.5;FILES={verify(target)};PROJECT_IDENTITY_PRESERVED=YES')

if __name__=='__main__':
    try: main()
    except (OSError,ValueError,KeyError,tarfile.TarError,subprocess.CalledProcessError) as exc:
        raise SystemExit('MATHJAX_LOCAL=FAIL;'+str(exc)) from None
