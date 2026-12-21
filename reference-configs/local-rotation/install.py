#!/usr/bin/env python3
"""Install reference tools without credentials, network requests, or service startup."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import sys

BUNDLE = Path(__file__).resolve().parent


def install(prefix, overwrite=False, launchd=False):
    prefix = Path(prefix).expanduser().resolve()
    config, binary = prefix / '.config/anthropic', prefix / '.local/bin'
    files = [(p, binary / p.name) for p in (BUNDLE / 'bin').iterdir() if p.is_file()]
    files += [(p, config / p.name) for p in (BUNDLE / 'lib').iterdir() if p.is_file() and not p.name.endswith('.pyc')]
    collisions = [str(dst) for _, dst in files if dst.exists()]
    if collisions and not overwrite:
        raise ValueError('Tools already exist; review/back up first or explicitly use --overwrite')
    launch_target = prefix / 'Library/LaunchAgents/local.claude-seat-rotation.plist'
    if launchd and launch_target.exists() and not overwrite:
        raise ValueError('Launch agent already exists; not overwritten')
    if launchd and sys.platform != 'darwin':
        raise ValueError('--launchd is supported only on macOS')
    config.mkdir(parents=True, exist_ok=True, mode=0o700)
    binary.mkdir(parents=True, exist_ok=True)
    (config / 'backups').mkdir(exist_ok=True, mode=0o700)
    for src, dst in files:
        shutil.copy2(src, dst)
        dst.chmod(0o700 if dst.parent == binary or dst.name == 'claude-seat-home' else 0o600)
    policy = config / 'rotation.json'
    if not policy.exists():
        shutil.copy2(BUNDLE / 'examples/rotation.json.example', policy)
        policy.chmod(0o600)
    # No credential/metadata files are copied from examples or the source machine.
    if launchd:
        target = prefix / 'Library/LaunchAgents/local.claude-seat-rotation.plist'
        if target.exists() and not overwrite:
            raise ValueError('Launch agent already exists; not overwritten')
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(plistlib.dumps({
            'Label': 'local.claude-seat-rotation',
            'ProgramArguments': [sys.executable, str(binary / 'claude-rotate'), 'watch', '--apply'],
            'RunAtLoad': True, 'KeepAlive': True, 'ThrottleInterval': 30, 'ExitTimeOut': 45,
            'Umask': 0o77, 'WorkingDirectory': str(prefix),
            'EnvironmentVariables': {'HOME': str(prefix), 'PATH': str(binary) + ':/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'},
            'StandardOutPath': str(config / 'rotation-launchd.log'),
            'StandardErrorPath': str(config / 'rotation-launchd-error.log')}))
        target.chmod(0o600)
    print('Installed code; no service was started. New policies default to disabled; existing policy is preserved.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prefix', type=Path, default=Path.home(), help='Home-like destination root')
    parser.add_argument('--overwrite', action='store_true')
    parser.add_argument('--launchd', action='store_true', help='Render a plist; does not load it')
    args = parser.parse_args()
    try:
        install(args.prefix, args.overwrite, args.launchd)
    except (ValueError, OSError) as error:
        parser.exit(1, str(error) + '\n')
