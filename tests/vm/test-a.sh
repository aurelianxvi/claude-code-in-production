#!/usr/bin/env bash
export PATH="$HOME/.local/bin:$PATH"
V=~/.local/share/claude/versions
echo "STEP1 current version: $(claude --version)"
echo "STEP1 symlink -> $(readlink ~/.local/bin/claude)"
echo "STEP1 versions on disk: $(ls -1 $V | tr '\n' ' ')"

echo "STEP2 launching a long headless run on the OLD binary (sleep 120 via bash)..."
cd ~
nohup claude -p "Use the Bash tool to run exactly: sleep 120; echo DONE" --model sonnet </dev/null >bg.out 2>bg.err &
PID=$!
sleep 12   # let it spawn and start the sleep
echo "STEP2 bg PID=$PID running=$(kill -0 $PID 2>/dev/null && echo yes || echo no)"
echo "STEP2 /proc/$PID/exe -> $(readlink -f /proc/$PID/exe 2>/dev/null)"

echo "STEP3 running 'claude update' now (should move to latest)..."
claude update 2>&1 | tail -4
echo "STEP3 AFTER update: symlink -> $(readlink ~/.local/bin/claude)"
echo "STEP3 AFTER update: fresh 'claude --version' -> $(claude --version)"
echo "STEP3 AFTER update: OLD bg process still running=$(kill -0 $PID 2>/dev/null && echo yes || echo no), its /proc/$PID/exe -> $(readlink -f /proc/$PID/exe 2>/dev/null)"
echo "STEP3 versions on disk now: $(ls -1 $V | tr '\n' ' ')"
echo "STEP3 interpretation: if bg exe stays OLD while symlink+fresh-version are NEW => update applies only on next start"
kill $PID 2>/dev/null
