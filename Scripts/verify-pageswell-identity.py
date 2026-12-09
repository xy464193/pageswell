#!/usr/bin/env python3
"""Validate built Pageswell app identity; never print profile device IDs or credentials."""
import argparse, datetime, hashlib, plistlib, subprocess, tempfile
from pathlib import Path
BUNDLE = 'com.xyhux.pageswell'
CONTAINER = 'iCloud.' + BUNDLE
PROFILE = 'Pageswell_Dev_Profile'
P = 'com.apple.developer.'

def require(ok, label):
    if not ok:
        raise ValueError(label)

def verify(info, ent, profile, leaf, distribution=False, final=False):
    require(info.get('CFBundleIdentifier') == BUNDLE, 'BUNDLE_ID_MISMATCH')
    require(info.get('CFBundleDisplayName') == 'Pageswell', 'DISPLAY_NAME_MISMATCH')
    require(info.get('BGTaskSchedulerPermittedIdentifiers') == [BUNDLE + '.refresh'], 'TASK_ID_MISMATCH')
    require(info.get('UIBackgroundModes') == ['fetch'], 'BACKGROUND_MODE_MISMATCH')
    require(set(info.get('NSUbiquitousContainers', {})) == {CONTAINER}, 'INFO_CONTAINER_MISMATCH')
    teams = profile.get('TeamIdentifier', [])
    require(len(teams) == 1, 'PROFILE_TEAM_MISSING_OR_AMBIGUOUS')
    team = teams[0]; pe = profile.get('Entitlements', {})
    require(ent.get(P+'team-identifier') == team == pe.get(P+'team-identifier'), 'TEAM_MISMATCH')
    require(ent.get('application-identifier') == pe.get('application-identifier') == team+'.'+BUNDLE, 'APP_ID_MISMATCH')
    require(leaf in profile.get('DeveloperCertificates', []), 'CERTIFICATE_NOT_AUTHORIZED')
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    expires = profile.get('ExpirationDate')
    require(isinstance(expires, datetime.datetime) and expires.replace(tzinfo=None) > now, 'PROFILE_EXPIRED')
    for key in ('icloud-container-identifiers', 'ubiquity-container-identifiers'):
        require(ent.get(P+key) == [CONTAINER] and CONTAINER in pe.get(P+key, []), 'CONTAINER_MISMATCH_'+key)
    require(ent.get(P+'icloud-services') == ['CloudDocuments'], 'ICLOUD_SERVICES_MISMATCH')
    allowed = pe.get(P+'icloud-services', [])
    require(allowed == '*' or '*' in allowed or 'CloudDocuments' in allowed, 'ICLOUD_SERVICE_NOT_AUTHORIZED')
    env = ent.get(P+'icloud-container-environment')
    # Xcode can omit the environment entitlement when signing iCloud Documents builds.
    if env is not None or distribution:
        allowed_env = pe.get(P+'icloud-container-environment', [])
        if isinstance(allowed_env, str):
            allowed_env = [allowed_env]
        require(env in ('Development', 'Production') and env in allowed_env, 'ICLOUD_ENV_MISMATCH')
    if distribution:
        require(ent.get('get-task-allow') is False and pe.get('get-task-allow') is False, 'DISTRIBUTION_DEBUG_ENTITLEMENT')
        require(not profile.get('ProvisionedDevices') and not profile.get('ProvisionsAllDevices'), 'NOT_APP_STORE_PROFILE')
        require(env == 'Production', 'DISTRIBUTION_ICLOUD_ENV')
    elif final:
        require(profile.get('Name') == PROFILE, 'FINAL_DEV_PROFILE_NAME_MISMATCH')
        require(ent.get('get-task-allow') is True and pe.get('get-task-allow') is True and bool(profile.get('ProvisionedDevices')), 'NOT_DEVELOPMENT_PROFILE')
    else:
        require(ent.get('get-task-allow') == pe.get('get-task-allow'), 'ARCHIVE_DEBUG_ENTITLEMENT_MISMATCH')

def main():
    p=argparse.ArgumentParser(); p.add_argument('app', type=Path); p.add_argument('kind', choices=['archive','development','appstore']); a=p.parse_args()
    app=a.app.resolve(); run=lambda *args, **kw: subprocess.check_output(args, stderr=subprocess.PIPE, **kw)
    try:
        run('codesign','--verify','--deep','--strict',str(app))
        info=plistlib.loads((app/'Info.plist').read_bytes())
        require((app/info['CFBundleExecutable']).is_file(), 'EXECUTABLE_MISSING')
        ent=plistlib.loads(run('codesign','-d','--entitlements',':-',str(app)))
        profile=plistlib.loads(run('security','cms','-D','-i',str(app/'embedded.mobileprovision')))
        with tempfile.TemporaryDirectory(prefix='pageswell-identity-') as td:
            run('codesign','-d','--extract-certificates',str(app),cwd=td)
            leaf=(Path(td)/'codesign0').read_bytes()
        verify(info,ent,profile,leaf,a.kind=='appstore',a.kind!='archive')
        print('PAGESWELL_IDENTITY_AUDIT=VERIFIED;KIND='+a.kind+';BUNDLE='+BUNDLE+';PROFILE='+profile['Name'])
    except (OSError, KeyError, TypeError, ValueError, subprocess.CalledProcessError, plistlib.InvalidFileException) as e:
        print('PAGESWELL_IDENTITY_AUDIT=FAILED;REASON='+ (str(e) if isinstance(e, ValueError) else type(e).__name__))
        raise SystemExit(1)
if __name__=='__main__': main()
