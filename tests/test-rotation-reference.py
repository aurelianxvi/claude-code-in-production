#!/usr/bin/env python3
"""Credential-free tests of the shipped headless helpers and documentation code."""
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / 'reference-configs'))
from rate_limit import parse_output, ready_index, validate_pool, validate_profile


def stream(*rows):
    return '\n'.join(json.dumps(row) for row in rows)


def rejected(**kwargs):
    return {'type': 'rate_limit_event', 'rate_limit_info': dict(status='rejected', **kwargs)}


class StructuredLimits(unittest.TestCase):
    def test_actual_named_timezone_notice_does_not_control_rotation(self):
        for notice in ["You've hit your 5-hour limit · resets 2:40pm (America/New_York)",
                       "You've hit your weekly limit · resets Dec 22 at 8am (America/New_York)"]:
            result = {'type': 'result', 'is_error': True, 'api_error': 'usage_limit_reached', 'result': notice}
            _, limited, reset = parse_output(stream(rejected(resetsAt=2000000000), result))
            self.assertTrue(limited)
            self.assertEqual(reset, 2000000000)

    def test_both_rejected_windows_use_later_reset(self):
        _, limited, reset = parse_output(stream(rejected(resetsAt=100, unifiedWindows={
            'five_hour': {'status': 'rejected', 'resetsAt': 100},
            'seven_day': {'status': 'rejected', 'resetsAt': 300}})))
        self.assertTrue(limited)
        self.assertEqual(reset, 300)

    def test_allowed_window_not_used_as_a_blocker(self):
        _, limited, reset = parse_output(stream(rejected(resetsAt=100, unifiedWindows={
            'five_hour': {'status': 'rejected', 'resetsAt': 100},
            'seven_day': {'status': 'allowed', 'resetsAt': 999}})))
        self.assertTrue(limited)
        self.assertEqual(reset, 100)

    def test_allowed_event_auth_and_generic_429_do_not_rotate(self):
        for row in [{'type':'rate_limit_event','rate_limit_info':{'status':'allowed','resetsAt':100}},
                    {'type':'result','is_error':True,'api_error_status':401},
                    {'type':'result','is_error':True,'api_error_status':429,'api_error':'rate_limit_error'}]:
            self.assertEqual(parse_output(stream(row))[1:], (False, None))

    def test_prose_alone_cannot_trigger_rotation(self):
        self.assertEqual(parse_output("You've hit your weekly limit · resets 8am (UTC)")[1:], (False, None))

    def test_missing_and_invalid_epochs_fall_back_without_guessing(self):
        for epoch in [None, True, -1, 'tomorrow', float('nan')]:
            self.assertEqual(parse_output(stream(rejected(resetsAt=epoch)))[1:], (True, None))

    def test_successful_final_result_overrides_interim_rejection(self):
        result = {'type':'result','is_error':False,'session_id':'example'}
        self.assertEqual(parse_output(stream(rejected(resetsAt=100), result)), (result,False,None))

    def test_unknown_events_and_partial_lines_are_ignored(self):
        output = stream({'type':'unknown'}, rejected(resetsAt=100)) + '\n{partial'
        self.assertEqual(parse_output(output)[1:], (True,100))

    def test_exhausted_pool_is_bounded(self):
        self.assertIsNone(ready_index(['a','b'],0,{0:200,1:300},100))
        self.assertEqual(ready_index(['a','b'],0,{0:200,1:90},100),1)
        self.assertEqual(ready_index(['a'],0,{0:90},100),0)


class CredentialSelection(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.history = self.home / 'shared-projects'
        self.history.mkdir()
        self.profiles = []
        for name in ('seat-a','seat-b'):
            p = self.home / name
            p.mkdir()
            (p/'projects').symlink_to(self.history, target_is_directory=True)
            f = p/'settings.json'
            f.write_text(json.dumps({'env': {'CLAUDE_CODE_OAUTH_TOKEN':'FAKE_TEST_'+name}}))
            f.chmod(0o600)
            self.profiles.append(p)

    def tearDown(self):
        self.tmp.cleanup()

    def test_shared_transcripts_required_for_cross_seat_resume(self):
        self.assertEqual(validate_pool(self.profiles),[p.resolve() for p in self.profiles])
        (self.profiles[1]/'projects').unlink()
        (self.profiles[1]/'projects').mkdir()
        with self.assertRaisesRegex(ValueError,'history'):
            validate_pool(self.profiles)

    def test_competing_settings_auth_source_rejected(self):
        f = self.profiles[1]/'settings.json'
        f.write_text(json.dumps({'env':{'CLAUDE_CODE_OAUTH_TOKEN':'FAKE','ANTHROPIC_API_KEY':'FAKE'}}))
        with self.assertRaisesRegex(ValueError,'higher-priority'):
            validate_profile(self.profiles[1])

    def test_every_new_process_consumes_the_selected_settings(self):
        # Execute the actual Markdown code, but never invoke Claude or an API.
        (self.home/'worker').mkdir()
        (self.home/'worker/seat-pool.json').write_text(json.dumps([str(p) for p in self.profiles]))
        code = re.search(r'```python\n(.*?)\n```', (REPO/'reference-configs/supervisor-pattern.md').read_text(), re.S).group(1)
        namespace = {'__name__':'test_documentation_example'}
        with patch.object(Path,'home',return_value=self.home), patch.dict(os.environ,{'SESSION_NAME':'worker'}):
            exec(compile(code,'supervisor-pattern.md','exec'),namespace)
        process = Mock(pid=99999999,returncode=0)
        process.communicate.return_value = ('{"type":"result","is_error":false}',None)
        with patch('subprocess.Popen',return_value=process) as popen, patch('os.killpg'), \
             patch.dict(os.environ,{'ANTHROPIC_API_KEY':'FAKE','ANTHROPIC_AUTH_TOKEN':'FAKE','CLAUDE_CODE_OAUTH_TOKEN':'OLD_FAKE'}):
            for profile in self.profiles:
                namespace['run_claude']('read-only fixture','example-session',profile)
                args, kwargs = popen.call_args
                command = args[0]
                self.assertEqual(command[command.index('--settings')+1],str(profile/'settings.json'))
                self.assertEqual(kwargs['env']['CLAUDE_CONFIG_DIR'],str(profile))
                for name in ('ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN'):
                    self.assertNotIn(name,kwargs['env'])
                self.assertEqual(command[command.index('--resume')+1],'example-session')
                self.assertEqual(command[command.index('--output-format')+1],'stream-json')
                self.assertNotIn('FAKE_TEST',str(command))


if __name__ == '__main__':
    unittest.main()
