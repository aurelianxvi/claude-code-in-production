import datetime as dt
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'lib'))
import seat_rotation as rot


def event(**extra):
    return dict(type='assistant', isApiErrorMessage=True, error='rate_limit',
                timestamp='2026-12-20T10:00:00Z', uuid='test-quota-event', **extra)


class Decisions(unittest.TestCase):
    def test_git_monitor_is_not_user_background_work(self):
        self.assertFalse(rot.background_work(['/bin/sh','-c','wrapper','sh','/opt/homebrew/bin/git','fsmonitor--daemon','run']))
        self.assertTrue(rot.background_work(['/bin/sh','-c','deploy.sh']))
        self.assertTrue(rot.background_work(['/bin/sh','-c','git status']))
        self.assertTrue(rot.background_work(['node','next-server']))

    def test_cross_project_resume_requires_unique_transcript(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            sid = '12345678-1111-2222-3333-123456789012'
            p = home / '.claude/projects/other-project' / (sid + '.jsonl')
            p.parent.mkdir(parents=True)
            p.write_text('{}\n')
            with patch.object(rot, 'HOME', home):
                self.assertEqual(rot.transcript_path(home, sid), p)
                duplicate = home / '.claude/projects/duplicate' / p.name
                duplicate.parent.mkdir()
                duplicate.write_text('{}\n')
                with self.assertRaisesRegex(RuntimeError,'ambiguous'):
                    rot.transcript_path(home,sid)

    def test_only_structured_latest_error(self):
        self.assertIsNotNone(rot.limit_event([event()]))
        self.assertIsNone(rot.limit_event([dict(type='assistant', message={'content': 'Usage limit reached'})]))
        self.assertIsNone(rot.limit_event([event(), dict(type='assistant')]))
        self.assertIsNone(rot.limit_event([event(), dict(type='api-request')]))
        self.assertIsNone(rot.limit_event([event(), dict(type='user')]))
        self.assertIsNone(rot.limit_event([dict(event(), error='authentication_error')]))

    def test_network_and_auth_errors_not_exhaustion(self):
        for code in (None, 401, 403, 500):
            self.assertFalse(rot.exhausted({'http': code, '5h': 1.0}))
        self.assertFalse(rot.exhausted({'http': 429}))
        self.assertTrue(rot.exhausted({'http': 429, '7d': 1.0}))
        self.assertTrue(rot.exhausted({'http':429,'7d':.98,'7d_status':'rejected'}))

    def test_selection_preserves_tier_and_spreads_sessions(self):
        from collections import Counter
        seats = {n: {'status': 'Active', 'tier': 'Premium' if n != 8 else 'Standard'} for n in (2, 3, 4, 8)}
        health = {n: {'http': 200, '5h': .1, '7d': .1} for n in seats}
        self.assertEqual(rot.choose(seats, health, 2, Counter({3: 1}), {'max_utilization': .9}), 4)
        health[4]['http'] = 401
        self.assertEqual(rot.choose(seats, health, 2, Counter(), {'max_utilization': .9}), 3)
        health[3]['7d'] = 1
        self.assertIsNone(rot.choose(seats, health, 2, Counter(), {'max_utilization': .9}))

    def test_missing_headers_rejected(self):
        self.assertFalse(rot.eligible({'status': 'Active'}, {'http': 200, '5h': 0}, .9))
        self.assertFalse(rot.eligible({'status': 'Active'}, {'http': 200, '5h': 0, '7d': 0, '7d_status': 'rejected'}, .9))

    def test_editor_draft_and_menu(self):
        self.assertEqual(rot.draft_from_screen('Usage limit reached\n────────\n❯ keep this\nsecond line\n────────\n'), 'keep this\nsecond line')
        self.assertEqual(rot.draft_from_screen('  ❯ 1. Stop and wait for limit to reset\n  2. Other choice'), '')
        old_prompt = '❯ previously submitted message\nold response\nWhat do you want to do?\n  ❯ 1. Stop and wait for limit to reset\n'
        self.assertEqual(rot.draft_from_screen(old_prompt), '')
        self.assertEqual(rot.draft_from_screen('❯ previous message\nresponse\n'), '')

    def test_unwrapped_duplicate_writer_detected(self):
        sid = '12345678-1111-2222-3333-123456789012'
        table = {1: {'argv': ['claude', '--resume', sid]}, 2: {'argv': ['claude', '--resume', sid]}}
        self.assertEqual(rot.writer_pids(table, sid), [1, 2])

    def test_pending_telegram_deduplicated_against_durable_user_input(self):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            transcript = directory / 'transcript.jsonl'
            journal = directory / 'journal.jsonl'
            envelope = '<channel source="plugin:telegram:telegram" chat_id="123" message_id="11">hello</channel>'
            transcript.write_text(json.dumps({'type': 'user', 'message': {'content': envelope}}) + '\n')
            rows = [{'params': {'content': 'old', 'meta': {'chat_id': '123', 'message_id': '11'}}},
                    {'params': {'content': 'new', 'meta': {'chat_id': '123', 'message_id': '12'}}},
                    {'params': {'content': 'new with attachment', 'meta': {'chat_id': '123', 'message_id': '12'}}}]
            journal.write_text(''.join(json.dumps(row) + '\n' for row in rows))
            pending = rot.pending_notifications(journal, transcript)
            self.assertEqual(len(pending), 1)
            self.assertEqual(pending[0]['content'], 'new with attachment')
            prompt = rot.recovery_prompt(directory / 'pane.txt', pending)
            self.assertNotIn('new with attachment', prompt)
            with transcript.open('a') as f:
                f.write(json.dumps({'type': 'user', 'message': {'content': prompt}}) + '\n')
            self.assertEqual(rot.pending_notifications(journal, transcript), [])


class RealTmuxHandoff(unittest.TestCase):
    """Real tty/process shutdown and respawn, fake CLI/bot and fake HTTP only."""
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='seat-rotation-test-')
        self.root = Path(self.tmp.name)
        self.socket = 'seat-test-' + str(os.getpid()) + '-' + str(time.time_ns())
        self.home = self.root / 'home'
        self.config = self.home / '.config/anthropic'
        self.bin = self.home / '.local/bin'
        self.config.mkdir(parents=True)
        self.bin.mkdir(parents=True)
        self.sid = '87654321-1111-2222-3333-123456789012'
        project = rot.re.sub(r'[^A-Za-z0-9]', '-', str(self.home.resolve()))
        self.transcript = self.home / '.claude/projects' / project / (self.sid + '.jsonl')
        self.transcript.parent.mkdir(parents=True)
        self.transcript.write_text(json.dumps(event()) + '\n')
        self.events = self.root / 'events.jsonl'
        self.fake = self.root / 'fake_claude.py'
        self.bot = self.root / 'fake_bot.py'
        self.bot.write_text('''import json,os,signal,time
from pathlib import Path
p=Path(os.environ['TEST_EVENTS'])
def record(kind):
 with p.open('a') as f:f.write(json.dumps({'kind':kind,'pid':os.getpid()})+'\\n')
def stop(*a):
 record('bot_stop');raise SystemExit
signal.signal(signal.SIGTERM,stop)
record('bot_start')
while True:time.sleep(.1)
''')
        self.fake.write_text('''import json,os,signal,subprocess,sys,time,tty
from pathlib import Path
p=Path(os.environ['TEST_EVENTS']);seat=os.environ['TEST_SEAT']
def record(kind,**kw):
 with p.open('a') as f:f.write(json.dumps(dict(kind=kind,pid=os.getpid(),seat=seat,**kw))+'\\n')
def stop(*a):
 record('claude_stop');raise SystemExit
signal.signal(signal.SIGTERM,stop)
record('claude_start',args=sys.argv[1:])
subprocess.Popen([sys.executable,os.environ['TEST_BOT']])
tty.setraw(0)
if seat=='2':print('Usage limit reached\\r\\n────────\\r\\n❯ retain this draft\\r\\n────────',flush=True)
else:print('Recovered\\r\\n────────\\r\\n❯ \\r\\n────────',flush=True)
while True:
 data=os.read(0,4096)
 if data:record('input',text=data.decode(errors='replace'))
 else:time.sleep(.1)
''')
        wrapper = self.bin / 'claude-as'
        wrapper.write_text('#!/bin/bash\nseat="$1"; shift\nexport TEST_SEAT="$seat"\ntrap ":" EXIT\n' +
                           rot.shlex.join([sys.executable, str(self.fake)]) + ' --settings fake "$@"\n')
        wrapper.chmod(0o700)
        self.env = dict(os.environ, TEST_EVENTS=str(self.events), TEST_BOT=str(self.bot))
        self.original_run = rot.run
        self.original_table = rot.process_table

        def isolate_run(args, **kwargs):
            if args[0] == 'tmux':
                args = ['tmux', '-L', self.socket] + args[1:]
            return self.original_run(args, env=self.env, **kwargs)

        def normalized_table():
            table = self.original_table()
            for row in table.values():
                a = row['argv']
                if str(self.fake) in a:
                    row['argv'] = ['claude'] + a[a.index(str(self.fake)) + 1:]
                elif str(self.bot) in a:
                    row['argv'] = ['bun', 'server.ts']
            return table

        self.patchers = [patch.object(rot, 'HOME', self.home), patch.object(rot, 'ROOT', self.config),
                         patch.object(rot, 'STATE', self.config / 'rotation-state.json'),
                         patch.object(rot, 'LOG', self.config / 'rotation.log'),
                         patch.object(rot, 'run', isolate_run), patch.object(rot, 'process_table', normalized_table)]
        for patcher in self.patchers:
            patcher.start()
        cmd = rot.shlex.join([str(wrapper), '2', '--resume', self.sid, '--model', 'test-model'])
        result = rot.run(['tmux', 'new-session', '-d', '-s', 'fixture', '-c', str(self.home), cmd])
        self.assertEqual(result.returncode, 0, result.stderr)
        for _ in range(100):
            if self.events.exists() and 'bot_start' in self.events.read_text():
                break
            time.sleep(.05)
        self.assertIn('bot_start', self.events.read_text())

    def tearDown(self):
        try:
            rot.run(['tmux', 'kill-server'])
        finally:
            for patcher in reversed(self.patchers):
                patcher.stop()
            # No orphan test bot or fake CLI survives a failed assertion.
            if self.events.exists():
                for line in self.events.read_text().splitlines():
                    pid = json.loads(line).get('pid')
                    if pid and rot.alive(pid):
                        try:os.kill(pid,15)
                        except ProcessLookupError:pass
            self.tmp.cleanup()

    def test_real_handoff_stops_bot_and_writer_before_resume_and_preserves_draft(self):
        table = rot.process_table()
        current = [s for s in rot.live_sessions(table) if s['sid'] == self.sid][0]
        pane = rot.run(['tmux','list-panes','-t','fixture','-F','#{pane_id}']).stdout.strip()
        spec = {'name':'fixture','session_id':self.sid,'cwd':str(self.home)}
        new = rot.move(current, 9, spec, pane, table, {})
        time.sleep(.3)
        self.assertFalse(rot.alive(current['pid']))
        self.assertEqual(new['seat'], 9)
        rows = [json.loads(line) for line in self.events.read_text().splitlines()]
        kinds = [r['kind'] for r in rows]
        bot_stop = kinds.index('bot_stop')
        old_stop = kinds.index('claude_stop')
        new_start = next(i for i,r in enumerate(rows) if r['kind']=='claude_start' and r['seat']=='9')
        self.assertLess(bot_stop, old_stop)
        self.assertLess(old_stop, new_start)
        args = rows[new_start]['args']
        self.assertIn(self.sid, args)
        self.assertIn('test-model', args)
        self.assertIn('confirmed quota error', args[-1])
        delivered = ''.join(r['text'] for r in rows if r['kind']=='input' and r['seat']=='9')
        self.assertIn('retain this draft', delivered)
        self.assertNotIn('\r', delivered)  # no Return submitted the saved draft
        saved = list((self.config / 'handoffs').glob('*/handoff.json'))
        self.assertEqual(json.loads(saved[0].read_text())['phase'], 'resumed')
        self.assertEqual(len([s for s in rot.live_sessions(rot.process_table()) if s['sid']==self.sid]),1)

    def policy(self):
        return {'sessions': [{'name': 'fixture', 'session_id': self.sid, 'cwd': str(self.home)}],
                'probe_model': 'fake-test-model', 'max_utilization': .9, 'retry_seconds': 300}

    def seats(self):
        return {2: {'token': 'FAKE_SOURCE', 'status': 'Active', 'tier': 'Premium'},
                9: {'token': 'FAKE_TARGET', 'status': 'Active', 'tier': 'Premium'}}

    def test_no_available_seat_preserves_writer(self):
        old = [s for s in rot.live_sessions(rot.process_table()) if s['sid']==self.sid][0]
        rot.STATE.write_text(json.dumps({'sessions': {'removed-tmux-session': {'status':'duplicate_writers'}}}))
        with patch.object(rot, 'load', return_value=(self.seats(), {})), \
             patch.object(rot, 'probe', return_value={'http':429,'5h':1.,'7d':1.}):
            rows = rot.cycle(self.policy(), apply=True)
        self.assertEqual(rows[0]['status'], 'no_healthy_seat')
        self.assertTrue(rot.alive(old['pid']))
        self.assertNotIn('claude_stop', self.events.read_text())
        self.assertNotIn('removed-tmux-session', json.loads(rot.STATE.read_text())['sessions'])

    def test_duplicate_unwrapped_writer_blocks_rotation(self):
        real_table = rot.process_table
        def duplicates():
            table = real_table()
            table[99999999] = {'ppid':1,'tty':'??','argv':['claude','--resume',self.sid]}
            return table
        with patch.object(rot, 'load', return_value=(self.seats(), {})), \
             patch.object(rot, 'process_table', side_effect=duplicates), patch.object(rot, 'probe') as probe:
            rows = rot.cycle(self.policy(), apply=True)
        self.assertEqual(rows[0]['status'], 'duplicate_writers')
        probe.assert_not_called()
        self.assertNotIn('claude_stop', self.events.read_text())

    def test_unrecoverable_pasted_draft_does_not_stop_old_writer(self):
        table = rot.process_table()
        current = [s for s in rot.live_sessions(table) if s['sid']==self.sid][0]
        spec = {'name':'fixture','session_id':self.sid,'cwd':str(self.home)}
        pane = rot.run(['tmux','list-panes','-t','fixture','-F','#{pane_id}']).stdout.strip()
        screen = 'Usage limit reached\n────────\n❯ [Pasted text #1 +3 lines]\n────────\n'
        with patch.object(rot,'capture',return_value=screen):
            with self.assertRaisesRegex(RuntimeError,'Collapsed editor'):
                rot.move(current,9,spec,pane,table,{})
        self.assertTrue(rot.alive(current['pid']))
        self.assertNotIn('bot_stop',self.events.read_text())

    def test_background_job_defers_handoff_without_stopping_it(self):
        base = rot.process_table
        current = [s for s in rot.live_sessions(base()) if s['sid']==self.sid][0]
        def with_job():
            table = base()
            table[99999998] = {'ppid':current['pid'],'tty':current['tty'],'argv':['/bin/sh','background-job']}
            return table
        spec = {'name':'fixture','session_id':self.sid,'cwd':str(self.home)}
        pane = rot.run(['tmux','list-panes','-t','fixture','-F','#{pane_id}']).stdout.strip()
        with patch.object(rot,'process_table',side_effect=with_job):
            with self.assertRaisesRegex(RuntimeError,'Background shell/job'):
                rot.move(current,9,spec,pane,with_job(),{})
        self.assertTrue(rot.alive(current['pid']))
        self.assertNotIn('bot_stop',self.events.read_text())

    def test_dry_run_probes_but_does_not_restart(self):
        def health(token, model):
            return {'http':429,'5h':1.,'7d':.4} if token=='FAKE_SOURCE' else {'http':200,'5h':.1,'7d':.2}
        with patch.object(rot, 'load', return_value=(self.seats(), {})), patch.object(rot, 'probe', side_effect=health):
            rows = rot.cycle(self.policy(), apply=False)
        self.assertEqual(rows[0]['status'], 'would_rotate')
        self.assertEqual(rows[0]['target_seat'],9)
        self.assertNotIn('claude_stop', self.events.read_text())
        self.assertFalse(rot.STATE.exists())

    def test_reset_quota_can_resume_same_seat_without_spending_another_seat(self):
        with patch.object(rot, 'load', return_value=(self.seats(), {})), \
             patch.object(rot, 'probe', return_value={'http':200,'5h':.1,'7d':.2}):
            rows = rot.cycle(self.policy(), apply=False)
        self.assertEqual(rows[0]['status'],'would_resume_recovered_quota')
        self.assertEqual(rows[0]['target_seat'],2)
        self.assertNotIn('claude_stop',self.events.read_text())

    def test_handled_error_is_not_repeated_on_subsequent_cycles(self):
        def health(token, model):
            return {'http':429,'5h':1.,'7d':.4} if token=='FAKE_SOURCE' else {'http':200,'5h':.1,'7d':.2}
        with patch.object(rot, 'load', return_value=(self.seats(), {})), patch.object(rot, 'probe', side_effect=health):
            first = rot.cycle(self.policy(), apply=True)
            self.assertEqual(first[0]['status'],'rotated')
            for _ in range(2):
                rows = rot.cycle(self.policy(), apply=True)
                self.assertEqual(rows[0]['status'], 'waiting_after_handled_event')
        starts = [json.loads(line) for line in self.events.read_text().splitlines() if json.loads(line)['kind']=='claude_start']
        self.assertEqual(len(starts),2)


if __name__ == '__main__':
    unittest.main()
