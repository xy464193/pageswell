#!/usr/bin/env python3
"""Read-only check of the eight Pageswell-owned manifest resources, not full compliance."""
import argparse
import plistlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SDKS = ('IQKeyboardManager', 'MBProgressHUD', 'SDWebImage', 'SVProgressHUD',
        'ChameleonFramework', 'ReactiveObjC', 'ui-base')
FRAMEWORK_NAMES = {'ui-base': 'ui_base'}


def framework_name(sdk):
    return FRAMEWORK_NAMES.get(sdk, sdk) + '.framework'


def verify(product, root=ROOT):
    if product.suffix == '.xcarchive':
        apps = list((product / 'Products/Applications').glob('*.app'))
        if len(apps) != 1:
            raise ValueError('expected exactly one archived application')
        product = apps[0]
    if product.suffix != '.app' or not product.is_dir():
        raise ValueError('expected an existing .app or .xcarchive')
    pairs = [('App', root / 'rework-reader/PrivacyInfo.xcprivacy', product)]
    pairs.extend((sdk, root / 'Vendor/SDKPrivacy' / sdk / 'PrivacyInfo.xcprivacy',
                  product / 'Frameworks' / framework_name(sdk)) for sdk in SDKS)
    for name, expected, bundle in pairs:
        actual = bundle / 'PrivacyInfo.xcprivacy'
        if not actual.is_file():
            raise ValueError(f'{name}: manifest missing at bundle root')
        if plistlib.loads(actual.read_bytes()) != plistlib.loads(expected.read_bytes()):
            raise ValueError(f'{name}: manifest content mismatch')
        print(f'PRIVACY_RESOURCE={name};MATCH=YES')
    print(f'PRIVACY_RESOURCE_CHECK=PASS;COUNT={len(pairs)};FULL_COMPLIANCE=NOT_EVALUATED')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('product', type=Path)
    args = parser.parse_args()
    try:
        verify(args.product)
    except (OSError, ValueError, plistlib.InvalidFileException) as exc:
        print(f'PRIVACY_RESOURCE_CHECK=FAIL;{exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
