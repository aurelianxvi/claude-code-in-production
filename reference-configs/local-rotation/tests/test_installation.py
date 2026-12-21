import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

BUNDLE = Path(__file__).resolve().parents[1]


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


class Installation(unittest.TestCase):
    def test_fresh_registry_can_register_and_pin_a_default_without_network(self):
        installer = module('test_bootstrap_installer', BUNDLE/'install.py')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            installer.install(root)
            config = root/'.config/anthropic'
            tokens = config/'tokens.env'
            tokens.write_text('')
            tokens.chmod(0o600)
            members = root/'members.csv'
            members.write_text((BUNDLE/'examples/member-export.csv.example').read_text())
            tool = root/'.local/bin/claude-tokens'
            env = dict(os.environ,HOME=str(root),CTOK_FILE=str(tokens),CLAUDE_HOME_REAL=str(root/'.claude'))
            result = subprocess.run([sys.executable,str(tool),'sync','--members',str(members)],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            # Only a fixture credential; no private prompt or provider request.
            register = "import getpass,runpy,sys; getpass.getpass=lambda _: 'sk-ant-oat01-FAKE_TEST_CREDENTIAL'; sys.argv=[sys.argv[1],'register','agent-a@example.org']; runpy.run_path(sys.argv[0],run_name='__main__')"
            result = subprocess.run([sys.executable,'-c',register,str(tool)],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            result = subprocess.run([sys.executable,str(tool),'default','1'],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            result = subprocess.run([sys.executable,str(tool),'doctor'],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr+result.stdout)
            self.assertIn('PASS:',result.stdout)

    def test_install_is_disabled_secret_free_and_does_not_overwrite(self):
        installer = module('test_installer', BUNDLE / 'install.py')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            installer.install(root)
            config = root / '.config/anthropic'
            self.assertFalse(json.loads((config / 'rotation.json').read_text())['enabled'])
            self.assertFalse((config / 'tokens.env').exists())
            self.assertFalse((config / 'seats.json').exists())
            self.assertFalse((config / 'rotation-state.json').exists())
            self.assertEqual((root / '.local/bin/claude-rotate').stat().st_mode & 0o777, 0o700)
            (root / '.local/bin/claude-as').write_text('keep this existing tool')
            with self.assertRaisesRegex(ValueError,'already exist'):
                installer.install(root)
            self.assertEqual((root / '.local/bin/claude-as').read_text(),'keep this existing tool')

    def test_overlay_refuses_to_delete_existing_seat_data(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shared = root / 'claude-home'
            (shared / 'projects').mkdir(parents=True)
            owned = shared / 'seats/01/projects'
            owned.mkdir(parents=True)
            marker = owned / 'do-not-delete'
            marker.write_text('user data')
            tokens = root / 'tokens.env'
            tokens.write_text('token-01: sk-ant-oat01-FAKE_TEST\nlabel-01: test@example.org\n')
            env = dict(os.environ, CLAUDE_HOME_REAL=str(shared), CTOK_FILE=str(tokens))
            result = subprocess.run(['/bin/bash',str(BUNDLE/'lib/claude-seat-home'),'1'],env=env,capture_output=True,text=True)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('refusing to replace',result.stderr)
            self.assertEqual(marker.read_text(),'user data')

    def test_overlay_pins_credential_and_shares_history(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shared = root / 'claude-home'
            (shared / 'projects').mkdir(parents=True)
            (shared/'settings.json').write_text('{"env":{"ANTHROPIC_API_KEY":"FAKE_CONFLICT"}}')
            tokens = root/'tokens.env'
            tokens.write_text('token-01: sk-ant-oat01-FAKE_TEST\nlabel-01: test@example.org\n')
            env = dict(os.environ,HOME=str(root),CLAUDE_HOME_REAL=str(shared),CTOK_FILE=str(tokens))
            result = subprocess.run(['/bin/bash',str(BUNDLE/'lib/claude-seat-home'),'1'],env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            pin=shared/'seats/01/seat-pin.json'
            self.assertEqual(json.loads(pin.read_text())['env'],{'CLAUDE_CODE_OAUTH_TOKEN':'sk-ant-oat01-FAKE_TEST'})
            self.assertEqual(pin.stat().st_mode & 0o077,0)
            self.assertEqual((shared/'seats/01/projects').resolve(),(shared/'projects').resolve())

    def test_broken_shared_settings_are_not_silently_dropped(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory)
            shared=root/'claude-home'
            shared.mkdir()
            (shared/'settings.json').write_text('{broken JSON')
            tokens=root/'tokens.env'
            tokens.write_text('token-01: sk-ant-oat01-FAKE_TEST\nlabel-01: test@example.org\n')
            env=dict(os.environ,HOME=str(root),CLAUDE_HOME_REAL=str(shared),CTOK_FILE=str(tokens))
            result=subprocess.run(['/bin/bash',str(BUNDLE/'lib/claude-seat-home'),'1'],env=env,capture_output=True,text=True)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('refusing to drop',result.stderr)
            self.assertFalse((shared/'seats/01/seat-pin.json').exists())


class JournalPatch(unittest.TestCase):
    def test_patch_is_idempotent_and_refuses_unknown_layout(self):
        patcher = module('test_patcher', BUNDLE/'telegram/apply-journal.py')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root/'server.ts'
            source.write_text(patcher.IMPORT+'\nfunction handleInbound() {\n'+patcher.HOOK+'\n}\n')
            self.assertTrue(patcher.apply(root))
            self.assertFalse(patcher.apply(root))
            self.assertEqual(len(list(root.glob('*.bak'))),1)
            self.assertIn('journalInbound(STATE_DIR',source.read_text())
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root/'server.ts'
            source.write_text('unknown new plugin version')
            with self.assertRaisesRegex(ValueError,'Unsupported'):
                patcher.apply(root)
            self.assertEqual(source.read_text(),'unknown new plugin version')
            self.assertFalse((root/'rotation-journal.ts').exists())


if __name__=='__main__':
    unittest.main()
