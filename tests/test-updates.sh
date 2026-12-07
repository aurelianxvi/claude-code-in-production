#!/usr/bin/env bash
# UPDATES / version — observable via claude doctor + settings, without forcing a real update.
set -u; cd "$(dirname "$0")"; source ./lib.sh
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }

echo "## UPDATES"

# U1: DISABLE_AUTOUPDATER reflected by claude doctor
C=$(mkcfg u1 "{$(tok),\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\",\"DISABLE_AUTOUPDATER\":\"1\"}}")
CLAUDE_CONFIG_DIR="$C" tmo 60 claude doctor >u1.out 2>u1.err
row U1 "DISABLE_AUTOUPDATER in settings env -> doctor auto-update line: $(grep -i 'auto-update' u1.out | head -1 | tr -s ' ')"

# U1b: default (no disable) doctor line, for contrast
C=$(mkcfg u1b "{$(tok)}")
CLAUDE_CONFIG_DIR="$C" tmo 60 claude doctor >u1b.out 2>u1b.err
row U1b "default doctor auto-update line: $(grep -i 'auto-update' u1b.out | head -1 | tr -s ' ')"

# U2: minimumVersion accepted (no error) — doctor still runs clean
C=$(mkcfg u2 "{$(tok),\"autoUpdatesChannel\":\"stable\",\"minimumVersion\":\"2.1.336\"}")
CLAUDE_CONFIG_DIR="$C" tmo 60 claude doctor >u2.out 2>u2.err; E=$?
row U2 "autoUpdatesChannel+minimumVersion accepted: doctor exit=$E errors=$(grep -ci error u2.out)"

# U3: version
row U3 "installed version: $(claude --version)"

echo "## full doctor (default) ##"; sed -n '1,60p' u1b.out
