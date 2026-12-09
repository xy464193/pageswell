"""Deterministic subset of the reviewed upstream MathJax 2.7.5 tree."""
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

MANIFEST = 'PageswellMathJaxIntegrity.json'
FULL_SHA256 = 'ca0bcf1ca2dc34c9eb60147978c228e42df5910aec36c729b500e3f15666a3bb'
PROFILE = 'pageswell-commonhtml-woff-v1'
PROFILE_SHA256 = '0eacb12192503c015a416f3d88b4d3ea635c92263035ae9ca805787601821263'
HERE = Path(__file__).resolve().parent
CONFIG = 'config/Pageswell-CommonHTML.js'
FONT_PREFIX = 'fonts/HTML-CSS/TeX/woff/'
FONT_SUFFIXES = {'.woff', '.woff2', '.ttf', '.otf', '.eot', '.svg'}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def files(root):
    require(root.is_dir() and not root.is_symlink(), 'invalid MathJax directory')
    result = {}
    for p in sorted(root.rglob('*')):
        require(not p.is_symlink() and (p.is_dir() or p.is_file()), 'nonregular MathJax member: ' + str(p))
        if p.is_file() and p.relative_to(root).as_posix() != MANIFEST:
            result[p.relative_to(root).as_posix()] = sha(p)
    return result


def retained(name):
    # Retain all original license files, even for retired font families, for the
    # existing provenance/notice verifier. No original retained bytes are edited.
    parts = name.split('/')
    if parts[0] == 'fonts':
        return (name.startswith(FONT_PREFIX) and name.endswith('.woff')) or Path(name).suffix.lower() not in FONT_SUFFIXES
    if parts[0] in ('unpacked', 'test', 'docs'):
        return False
    if name.startswith('jax/output/'):
        return parts[2] in ('CommonHTML', 'PreviewHTML')
    if parts[0] == 'config':
        return name in ('config/TeX-MML-AM_CHTML.js', 'config/Safe.js')
    return True


def record_bytes(record):
    return (json.dumps(record, sort_keys=True, indent=2) + '\n').encode('utf-8')


def validate_full(root):
    require(sha(root / MANIFEST) == FULL_SHA256, 'full upstream manifest mismatch')
    record = json.loads((root / MANIFEST).read_bytes())
    require(record['files'] == files(root), 'upstream files changed')
    return record


def validate_compact(root):
    require(sha(root / MANIFEST) == PROFILE_SHA256, 'compact manifest mismatch')
    record = json.loads((root / MANIFEST).read_bytes())
    require(record['profile'] == PROFILE and record['source_manifest_sha256'] == FULL_SHA256, 'wrong profile')
    require(record['files'] == files(root), 'compact files changed')
    fonts = [name for name in record['files'] if name.startswith('fonts/') and Path(name).suffix.lower() in FONT_SUFFIXES]
    require(len(fonts) == 22 and all(n.startswith(FONT_PREFIX) and n.endswith('.woff') for n in fonts), 'unexpected font set')
    return record


def build_compact(source, target):
    record = validate_full(source)
    require(not target.exists(), 'candidate already exists')
    target.mkdir()
    selected = {n: h for n, h in record['files'].items() if retained(n)}
    for name in selected:
        dest = target / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source / name, dest)
    shutil.copyfile(HERE / 'MathJaxPageswellProfile.js', target / CONFIG)
    shutil.copyfile(HERE / 'MathJaxTeXFontNotices.txt', target / 'PageswellTeXFontNotices.txt')
    result = dict(record, profile=PROFILE, source_manifest_sha256=FULL_SHA256, files=files(target))
    require(all(result['files'][n] == h for n, h in selected.items()), 'retained bytes changed')
    (target / MANIFEST).write_bytes(record_bytes(result))
    return validate_compact(target)


def compact_existing(target):
    # Backup is an exact, verified full tree, outside the Xcode folder reference.
    # Stage on the same volume and keep the original on that volume on interruption.
    if sha(target / MANIFEST) == PROFILE_SHA256:
        return validate_compact(target), None
    validate_full(target)
    backup = Path(tempfile.mkdtemp(prefix='pageswell-mathjax-full-', dir='/tmp')) / 'MathJax'
    shutil.copytree(target, backup)
    validate_full(backup)
    print('MATHJAX_FULL_BACKUP=' + str(backup), flush=True)
    displaced = target.parent / '.pageswell-mathjax-original-pending'
    require(not displaced.exists(), 'previous transaction pending: ' + str(displaced))
    with tempfile.TemporaryDirectory(prefix='.pageswell-mathjax-stage-', dir=target.parent) as stage:
        candidate = Path(stage) / 'MathJax'
        record = build_compact(backup, candidate)
        validate_full(target)
        target.rename(displaced)
        try:
            candidate.rename(target)
            validate_compact(target)
        except BaseException:
            if target.exists():
                target.rename(candidate)
            displaced.rename(target)
            raise
        shutil.rmtree(displaced)
    return record, backup


def stats(root):
    all_files = [p for p in root.rglob('*') if p.is_file()]
    fonts = [p for p in all_files if p.relative_to(root).parts[0] == 'fonts' and p.suffix.lower() in FONT_SUFFIXES]
    return len(all_files), sum(p.stat().st_size for p in all_files), len(fonts), sum(p.stat().st_size for p in fonts)
