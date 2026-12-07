#!/usr/bin/env python3
"""Unit-test the usage-limit reset-time parser against captured notice strings.
We do NOT burn an account to force a real weekly limit; instead we verify the regex a supervisor might use against a range of plausible notice texts, and flag which forms it does/doesn't catch.
Run: python3 test-limit-parser.py
"""
import re, datetime, time

# A representative usage-limit parser regex:
LIMIT_RE = re.compile(r"hit your [^\n]*limit[^\n]*?resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)", re.I)

def limit_reset(out, now=None):
    m = LIMIT_RE.search(out or "")
    if not m: return None
    h = int(m.group(1)) % 12 + (12 if m.group(3).lower() == "pm" else 0)
    now = time.time() if now is None else now
    t = datetime.datetime.fromtimestamp(now, datetime.timezone.utc).replace(
        hour=h, minute=int(m.group(2) or 0), second=0, microsecond=0)
    if t.timestamp() <= now - 60: t += datetime.timedelta(days=1)
    return t.timestamp()

# (text, should_match)
CASES = [
    ("You've hit your usage limit · resets 9:10pm (UTC)", True),
    ("You've hit your 5-hour limit, resets 9pm (UTC)", True),
    ("hit your weekly limit  resets 11:59 pm (UTC)", True),
    ("Claude usage limit reached. Your limit will reset at 9pm (UTC).", False),  # different phrasing
    ("You've hit your usage limit · resets 9:10pm PST", False),                  # non-UTC tz
    ("hit your limit resets 12:00am (UTC)", True),
    ("rate limited, try again later", False),
]

print("area|case|input|matched|expected|reset_utc|verdict")
now = datetime.datetime(2026,12,4,15,0,tzinfo=datetime.timezone.utc).timestamp()
allpass = True
for i,(txt,exp) in enumerate(CASES,1):
    r = limit_reset(txt, now)
    matched = r is not None
    iso = datetime.datetime.fromtimestamp(r, datetime.timezone.utc).isoformat() if r else "-"
    verdict = "OK" if matched==exp else "FAIL"
    if matched!=exp: allpass=False
    print(f"LIMIT|L{i}|{txt!r}|{matched}|{exp}|{iso}|{verdict}")
print("ALLPASS" if allpass else "SOME-FAIL")
print("\nKEY FINDING: the parser ONLY matches the exact shape 'hit your ... limit ... resets H[:MM](am|pm) (UTC)'.")
print("Notices in other phrasings or non-UTC tz are NOT parsed -> supervisor would fall back to a flat 120s wait.")
print("[UNTESTABLE-LIVE] the ACTUAL current notice wording from the API — needs a real limit hit (would burn an account).")
