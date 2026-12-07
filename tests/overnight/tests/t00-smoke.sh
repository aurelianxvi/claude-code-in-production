#!/usr/bin/env bash
# t00-smoke: auth works, basic -p returns, stream-json parses, gating fields present.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t00.log"
cc_p "$L" -- --model sonnet <<<"Reply with exactly the word: PONG"
if echo "$CC_RESULT" | grep -q "PONG"; then
  emit t00-smoke MATCH "auth+basic -p returns a result; stream-json has usage+is_error gating" \
    "result='$CC_RESULT' usage=[$CC_USAGE] is_error=[${CC_IS_ERROR:-none}] api_err=[${CC_API_ERR:-none}] ver=$CC_VERSION"
else
  emit t00-smoke FAIL "expected PONG from a live -p call" "result='$CC_RESULT' is_error=[${CC_IS_ERROR:-none}] api=[${CC_API_ERR:-none}] (see $L)"
fi
