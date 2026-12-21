"""Isolated checks for registry rejection and credential precedence."""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import sys
BUNDLE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BUNDLE / 'lib'))
import seat_registry as registry


class RegistryChecks(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.previous = registry.TOKEN_FILE, registry.META_FILE
        registry.TOKEN_FILE = self.root / 'tokens.env'
        registry.META_FILE = self.root / 'seats.json'
        self.token = 'sk-ant-oat01-FAKE_FOR_TEST_ONLY'
        registry.TOKEN_FILE.write_text(f'token-02: {self.token}\nlabel-02: test@example.org\n')

    def tearDown(self):
        registry.TOKEN_FILE, registry.META_FILE = self.previous
        self.tmp.cleanup()

    def test_no_secret_in_inventory(self):
        seats, meta = registry.load()
        text = registry.inventory_text(seats, meta)
        self.assertIn('test@example.org', text)
        self.assertNotIn(self.token, text)

    def test_duplicate_seat_rejected(self):
        with registry.TOKEN_FILE.open('a') as f:
            f.write('token-02: sk-ant-oat01-OTHER_FAKE\n')
        with self.assertRaisesRegex(ValueError, 'Duplicate token'):
            registry.load()

    def test_conflicting_identity_rejected(self):
        registry.META_FILE.write_text(json.dumps({'seats': {'2': {'email': 'wrong@example.org'}}}))
        with self.assertRaisesRegex(ValueError, 'Metadata/account mismatch'):
            registry.load()

    def test_duplicate_credential_rejected(self):
        with registry.TOKEN_FILE.open('a') as f:
            f.write(f'token-03: {self.token}\nlabel-03: other@example.org\n')
        with self.assertRaisesRegex(ValueError, 'multiple seats'):
            registry.load()

    def test_wrapper_pins_selected_seat_and_strips_overriding_credentials(self):
        home = self.root / 'home'
        cfg = home / '.config/anthropic'
        cfg.mkdir(parents=True)
        (cfg / 'tokens.env').write_text(registry.TOKEN_FILE.read_text())
        builder = cfg / 'claude-seat-home'
        builder.write_text('#!/bin/sh\nmkdir -p "$HOME/.claude/seats/02"\nprintf "%s\\n" "$HOME/.claude/seats/02"\n')
        builder.chmod(0o700)
        bindir = self.root / 'bin'
        bindir.mkdir()
        claude = bindir / 'claude'
        claude.write_text('#!/bin/sh\n[ -z "${ANTHROPIC_API_KEY+x}" ] || exit 21\n[ -z "${ANTHROPIC_AUTH_TOKEN+x}" ] || exit 22\n[ -z "${CLAUDE_CODE_OAUTH_TOKEN+x}" ] || exit 23\n[ "$CLAUDE_CONFIG_DIR" = "$HOME/.claude/seats/02" ] || exit 24\n[ "$1" = --settings ] || exit 25\n[ "$3" = --resume ] || exit 26\n[ "$4" = example-session ] || exit 27\n')
        claude.chmod(0o700)
        env = dict(os.environ, HOME=str(home), CTOK_FILE=str(cfg / 'tokens.env'),
                   PATH=str(bindir) + ':' + os.environ['PATH'],
                   ANTHROPIC_API_KEY='FAKE', ANTHROPIC_AUTH_TOKEN='FAKE', CLAUDE_CODE_OAUTH_TOKEN='FAKE')
        result = subprocess.run(['/bin/bash', str(BUNDLE / 'bin/claude-as'),
                                 '2', '--resume', 'example-session'], env=env, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr.decode())


if __name__ == '__main__':
    unittest.main()
