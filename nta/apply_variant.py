#!/usr/bin/env python3
"""Brand a checkout as one NTA app before building it (NTA modification, see NTA-MODIFICATIONS.md).

    python3 nta/apply_variant.py host|quick-support|viewer [--github-env]

The Rust side needs only NTA_VARIANT at compile time (src/nta.rs). This script does the parts
that live in files the platform build tools read: icons, Windows version resources and the
macOS bundle name/identifier/URL scheme. It edits the working tree in place, so run it on a
clean CI checkout (or `git checkout -- .` afterwards). It fails loudly if an upstream file no
longer looks the way it expects, so an upstream merge cannot silently drop the branding.

With --github-env it appends NTA_VARIANT, NTA_APP_NAME, NTA_DISPLAY_NAME, NTA_BUNDLE_ID and
NTA_ARTIFACT to $GITHUB_ENV for the later workflow steps.
"""
import json
import os
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMPANY = 'National Technology Associates'
COPYRIGHT = ('Copyright © 2026 National Technology Associates. Based on RustDesk, '
             'Copyright © 2026 Purslane Tech Pte. Ltd. Licensed under the GNU AGPL-3.0.')

VARIANTS = {
    'host': {'bundle_id': 'com.ntechassoc.remote.host', 'artifact': 'NTARemoteHost',
             'description': 'NTA Remote Host - remote support agent'},
    'quick-support': {'bundle_id': 'com.ntechassoc.remote.quicksupport', 'artifact': 'NTAQuickSupport',
                      'description': 'NTA Quick Support'},
    'viewer': {'bundle_id': 'com.ntechassoc.remote.viewer', 'artifact': 'NTARemoteViewer',
               'description': 'NTA Remote Viewer'},
}

# branding file -> destinations in the tree
ICONS = {
    'icon.ico': ['res/icon.ico', 'flutter/windows/runner/resources/app_icon.ico'],
    'tray-icon.ico': ['res/tray-icon.ico'],
    'icon.png': ['res/icon.png', 'flutter/assets/icon.png'],
    'mac-icon.png': ['res/mac-icon.png'],
    '32x32.png': ['res/32x32.png'],
    '64x64.png': ['res/64x64.png'],
    '128x128.png': ['res/128x128.png'],
    '128x128@2x.png': ['res/128x128@2x.png'],
    'AppIcon.icns': ['flutter/macos/Runner/AppIcon.icns'],
    'mac-tray-dark-x2.png': ['res/mac-tray-dark-x2.png'],
    'mac-tray-light-x2.png': ['res/mac-tray-light-x2.png'],
}


def edit(rel: str, pairs, count_check=True):
    p = ROOT / rel
    s = p.read_text(encoding='utf-8')
    for pattern, repl in pairs:
        s2, n = re.subn(pattern, repl, s)
        if count_check and n == 0:
            sys.exit(f'apply_variant: pattern not found in {rel}: {pattern}')
        s = s2
    p.write_text(s, encoding='utf-8')


def rc_value(key, value):
    return (rf'(VALUE "{key}", )"[^"]*"', lambda m: f'{m.group(1)}"{value}"')


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if len(args) != 1 or args[0] not in VARIANTS:
        sys.exit(__doc__)
    variant = args[0]
    meta = VARIANTS[variant]
    cfg = json.loads((ROOT / 'nta' / 'variants' / f'{variant}.json').read_text())
    app, display = cfg['app-name'], cfg['nta-display-name']

    for src, dsts in ICONS.items():
        for dst in dsts:
            shutil.copyfile(ROOT / 'nta' / 'branding' / variant / src, ROOT / dst)

    # Windows version resource of the Flutter runner (also used by the portable packer).
    edit('flutter/windows/runner/Runner.rc', [
        rc_value('CompanyName', COMPANY),
        rc_value('FileDescription', meta['description']),
        rc_value('InternalName', app),
        rc_value('LegalCopyright', COPYRIGHT),
        rc_value('OriginalFilename', f'{app}.exe'),
        rc_value('ProductName', display),
    ])

    # macOS: bundle named after the app name (the service code expects
    # /Applications/<app-name>.app/Contents/MacOS/<app-name>), shown as the display name.
    # PRODUCT_MODULE_NAME stays RustDesk because MainMenu.xib names that Swift module.
    edit('flutter/macos/Runner/Configs/AppInfo.xcconfig', [
        (r'(?m)^PRODUCT_NAME = .*$', f'PRODUCT_NAME = {app}\nPRODUCT_MODULE_NAME = RustDesk'),
        (r'(?m)^PRODUCT_BUNDLE_IDENTIFIER = .*$', f'PRODUCT_BUNDLE_IDENTIFIER = {meta["bundle_id"]}'),
        (r'(?m)^PRODUCT_COPYRIGHT = .*$', f'PRODUCT_COPYRIGHT = {COPYRIGHT}'),
    ])
    edit('flutter/macos/Runner.xcodeproj/project.pbxproj', [
        (r'PRODUCT_BUNDLE_IDENTIFIER = com\.carriez\.rustdesk;', f'PRODUCT_BUNDLE_IDENTIFIER = {meta["bundle_id"]};'),
    ])
    edit('flutter/macos/Runner/Info.plist', [
        (r'<string>com\.carriez\.rustdesk</string>', f'<string>{meta["bundle_id"]}</string>'),
        # URI scheme = lower-case app name (src/common.rs get_uri_prefix)
        (r'(<key>CFBundleURLSchemes</key>\s*<array>\s*<string>)rustdesk(</string>)',
         lambda m: f'{m.group(1)}{app.lower()}{m.group(2)}'),
        (r'(<key>CFBundleName</key>\s*<string>\$\(PRODUCT_NAME\)</string>)',
         lambda m: f'{m.group(1)}\n\t<key>CFBundleDisplayName</key>\n\t<string>{display}</string>'),
    ])
    # build.py copies the macOS service binary into the hard-coded RustDesk.app.
    edit('build.py', [
        (r"Release/RustDesk\.app/Contents/MacOS/'\)", f"Release/{app}.app/Contents/MacOS/')"),
    ])

    print(f'apply_variant: {variant} -> {display} ({app}, {meta["bundle_id"]})')
    env_file = os.environ.get('GITHUB_ENV')
    if '--github-env' in sys.argv and env_file:
        with open(env_file, 'a', encoding='utf-8') as f:
            f.write(f'NTA_VARIANT={variant}\nNTA_APP_NAME={app}\nNTA_DISPLAY_NAME={display}\n'
                    f'NTA_BUNDLE_ID={meta["bundle_id"]}\nNTA_ARTIFACT={meta["artifact"]}\n')


if __name__ == '__main__':
    main()
