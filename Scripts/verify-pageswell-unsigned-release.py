#!/usr/bin/env python3
"""One unsigned device Release build; local evidence only, no signing or publication."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def run(*args, log=None):
    result = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if log:
        log.write_bytes(result.stdout + b'\n' + result.stderr)
    require(result.returncode == 0, f'{args[0]} exit {result.returncode}; see {log or "local output"}')
    return result.stdout

def snapshot(manifest_sha=None):
    if manifest_sha is not None:
        import pageswell_source_archive as source
        record = source.verify_tree(ROOT, manifest_sha, after_install=True)
        result = {name: entry['sha256'] for name, entry in record['files'].items()}
        head = record['head']
    else:
        head = run('git','rev-parse','HEAD').decode().strip()
        result = git_snapshot()
    integration = [ROOT/'Pods/Manifest.lock', ROOT/'Pods/Pods.xcodeproj/project.pbxproj']
    support = ROOT/'Pods/Target Support Files'
    require(support.is_dir(), 'generated Pods support missing')
    integration += [p for p in support.rglob('*') if p.is_file() and p.suffix in {'.xcconfig','.sh','.xcfilelist'}]
    result = {'head':head, 'files':result,
            'generated_integration':{str(p.relative_to(ROOT)):sha(p) for p in sorted(integration)}}
    if manifest_sha is not None:
        result['source_manifest_sha256'] = manifest_sha
    return result

def git_snapshot():
    paths = set(run('git','ls-files','-z','--cached','--others','--exclude-standard').split(b'\0')) - {b''}
    result = {}
    for raw in sorted(paths):
        name = os.fsdecode(raw)
        p = ROOT / name
        require(p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(ROOT), 'missing/unsafe source: '+name)
        result[name] = sha(p)
    return result

def verify_product(app, out):
    require(app.is_dir() and app.suffix == '.app', 'app missing')
    info = plistlib.loads((app/'Info.plist').read_bytes())
    require(info.get('CFBundleSupportedPlatforms') == ['iPhoneOS'], 'not device product')
    require(not list(app.rglob('_CodeSignature')) and not list(app.rglob('embedded.mobileprovision')), 'signature resources unexpectedly present')
    for script in ('verify-release-privacy.py','install-pageswell-notices.py','retire-pageswell-fonts.py'):
        args = ['--app',str(app)] if script != 'verify-release-privacy.py' else [str(app)]
        print(run(sys.executable,'Scripts/'+script,*args,log=out/(script+'.log')).decode(),end='')
    sys.path.insert(0,str(ROOT/'Scripts'))
    import pageswell_mathjax_profile as mj
    require(mj.validate_compact(app/'MathJax') == mj.validate_compact(ROOT/'Vendor/MathJax'), 'MathJax bundle mismatch')
    count,size,fonts,font_bytes = mj.stats(app/'MathJax')
    require(count==617 and fonts==22,'MathJax profile count mismatch')
    print(f'MATHJAX_RELEASE_BUNDLE=PASS;FILES={count};FONT_FILES={fonts}')
    vendor = ROOT/'Vendor/DOMPurify'
    manifest = json.loads((vendor/'provenance.json').read_bytes())
    for path,digest in manifest['files'].items():
        require(sha(vendor/path)==digest,'DOMPurify provenance mismatch: '+path)
    for name,source in [('purify.js',vendor/'dist/purify.js')]+[(name,ROOT/'Functions/HTML'/name) for name in ('reader-sanitize.js','marked.js','h.js')]:
        require(sha(app/name)==sha(source),'reader resource mismatch: '+name)
    print('READER_JS_RELEASE_BUNDLE=PASS')
    binaries = [app/info['CFBundleExecutable'],*app.rglob('*.dylib')]
    retired = re.compile(r'(?i)(MMKV|oc[_-]util|ui[_-]util|KSCrash)\.framework')
    classes = re.compile(r'OBJC_(?:CLASS|METACLASS)_\$_(?:MMKV|MVCKeyValue|GCDQuene|KSCrash|UUTest|UUTableViewController|OttoFPSButton|PWToastView)')
    for framework in (app/'Frameworks').rglob('*.framework'):
        require(not retired.search(framework.name),'retired framework embedded')
        binaries.append(framework/plistlib.loads((framework/'Info.plist').read_bytes())['CFBundleExecutable'])
    for i,binary in enumerate(sorted(set(binaries))):
        linked=run('otool','-L',str(binary),log=out/f'link-{i}.log').decode(errors='replace')
        symbols=run('nm','-a',str(binary),log=out/f'symbols-{i}.log').decode(errors='replace')
        require(not retired.search(linked) and not classes.search(symbols),'retired linkage/class: '+binary.name)
    print('RELEASE_RETIRED_FRAMEWORK_LINKS=ABSENT;AVAILABLE_SYMBOLS_CHECKED=YES')
    # Record rather than assert the completeness of permission usage or localization coverage.
    print('BUNDLE_LOCALES='+','.join(sorted(p.stem for p in app.glob('*.lproj'))))
    print('CAMERA_DECLARATION='+str('NSCameraUsageDescription' in info))
    print('PHOTO_ADD_DECLARATION='+str('NSPhotoLibraryAddUsageDescription' in info))
    files={str(p.relative_to(app)):sha(p) for p in sorted(app.rglob('*')) if p.is_file() and not p.is_symlink()}
    (out/'product-files.json').write_text(json.dumps(files,sort_keys=True,indent=2)+'\n')
    print('PRODUCT_FILE_MANIFEST_SHA256='+sha(out/'product-files.json'))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-manifest-sha256', help='explicit Git-free candidate verification; requires external digest')
    args_cli = parser.parse_args()
    manifest_sha = args_cli.source_manifest_sha256
    if manifest_sha is not None:
        sys.dont_write_bytecode = True
        import pageswell_source_archive as source
        source.verify_tree(ROOT, manifest_sha, after_install=True)
    require(sys.platform=='darwin','requires macOS/Xcode')
    commands = ('xcodebuild','ruby','otool','nm') + (() if manifest_sha is not None else ('git',))
    for cmd in commands:
        require(shutil.which(cmd),'missing '+cmd)
    out=Path(tempfile.mkdtemp(prefix='pageswell-unsigned-release-')).resolve()
    print('RESULT_DIR='+str(out),flush=True)
    require((ROOT/'Pods/Manifest.lock').read_bytes()==(ROOT/'Podfile.lock').read_bytes(),'Pods lock mismatch')
    mode = ('--corresponding-source',) if manifest_sha is not None else ()
    print(run('ruby','Scripts/verify-local-pods.rb','--after',*mode,log=out/'pods.log').decode(),end='')
    for script in ('install-pageswell-notices.py','install-pageswell-mathjax.py'):
        print(run(sys.executable,'Scripts/'+script,log=out/(script+'.log')).decode(),end='')
    before=snapshot(manifest_sha)
    (out/'source-files.json').write_text(json.dumps(before,sort_keys=True,indent=2)+'\n')
    print('SOURCE_FILE_MANIFEST_SHA256='+sha(out/'source-files.json'))
    args=('xcodebuild','-workspace','rework-reader.xcworkspace','-scheme','rework-reader','-configuration','Release','-sdk','iphoneos','-destination','generic/platform=iOS','-derivedDataPath',str(out/'DerivedData'),'CODE_SIGNING_ALLOWED=NO','CODE_SIGNING_REQUIRED=NO')
    settings=json.loads(run(*args,'-showBuildSettings','-json',log=out/'settings.log'))
    targets=[x['buildSettings'] for x in settings if x.get('target')=='rework-reader']
    require(len(targets)==1,'expected normal app settings'); s=targets[0]
    require(s.get('CONFIGURATION')=='Release' and s.get('CODE_SIGNING_ALLOWED')=='NO','wrong build settings')
    require(not s.get('PRODUCT_BUNDLE_IDENTIFIER','').startswith('org.pageswell.uiaudit.'),'audit identity')
    require(bool(s.get('PRODUCT_BUNDLE_IDENTIFIER')),'missing bundle identity')
    definitions=' '.join(str(s.get(k,'')) for k in ('GCC_PREPROCESSOR_DEFINITIONS','PW_INTERNAL_DEFINITIONS','OTHER_CFLAGS','OTHER_CPLUSPLUSFLAGS'))
    require(not re.search(r'PW_INTERNAL_DIAGNOSTICS(?![A-Za-z0-9_])(?:\s*=\s*(?!0(?:\s|$))[^\s]+|(?=\s|$))',definitions),'internal diagnostics potentially enabled')
    app=Path(s['TARGET_BUILD_DIR'])/s['FULL_PRODUCT_NAME']
    require(app.resolve().is_relative_to(out),'product outside private build directory')
    run(*args,'build',log=out/'Build.log'); print('BUILD_EXIT=0',flush=True)
    verify_product(app,out)
    require(snapshot(manifest_sha)==before,'source changed during build')
    require((ROOT/'Pods/Manifest.lock').read_bytes()==(ROOT/'Podfile.lock').read_bytes(),'Pods lock changed during build')
    print('UNSIGNED_RELEASE=PASS;BUILD_COUNT=1;SOURCE_SNAPSHOT_UNCHANGED=YES;LEGAL_SIGNOFF=NOT_DONE;FULL_PRIVACY_SIGNOFF=NOT_DONE;IPA=NOT_RUN;APPLE_WRITE=NO;RELEASE_ALLOWED=NO')

if __name__=='__main__':
    try: main()
    except (OSError,ValueError,KeyError,RuntimeError) as e: sys.exit('UNSIGNED_RELEASE=BLOCKED;'+str(e))
