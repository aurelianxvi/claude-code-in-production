set -e
sudo systemctl start cc-session.service
sleep 3
echo "=== TURN 1: store a word ==="
printf '{"text":"Remember the secret word GECKO. Reply with exactly: STORED"}' > ~/cc/inbox/001.json
sleep 16
echo "active=$(systemctl is-active cc-session)"; echo "session_id=$(cat ~/cc/session_id 2>/dev/null)"
echo "runs:"; cat ~/cc/runs.jsonl 2>/dev/null | sed 's#/home/appuser#~#g'
echo "=== TURN 2: resume continuity ==="
printf '{"text":"What was the secret word? Reply with only the word."}' > ~/cc/inbox/002.json
sleep 16
echo "runs:"; cat ~/cc/runs.jsonl 2>/dev/null | sed 's#/home/appuser#~#g'
SID_BEFORE=$(cat ~/cc/session_id)
echo "=== SIGINT RESTART AT IDLE (systemctl restart; KillSignal=SIGINT) ==="
sudo systemctl restart cc-session.service
sleep 4
echo "active_after_restart=$(systemctl is-active cc-session)"
echo "clean-exit logged?"; sudo journalctl -u cc-session --no-pager | grep -E 'clean exit|Stopped|Started' | tail -4 | sed 's#/home/appuser#~#g'
echo "session_id intact? before=$SID_BEFORE after=$(cat ~/cc/session_id)"
echo "=== TURN 3 after restart: does the resumed session still recall? ==="
printf '{"text":"Do you still remember the secret word? Reply with only the word, or NONE."}' > ~/cc/inbox/003.json
sleep 16
echo "runs (all):"; cat ~/cc/runs.jsonl 2>/dev/null | sed 's#/home/appuser#~#g'
echo "inbox empty (drained)? [$(ls ~/cc/inbox)]"
