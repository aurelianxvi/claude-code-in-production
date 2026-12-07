#!/usr/bin/env python3
"""version-delta.py — the per-release drift detector.

Reads a results.jsonl (one record per test run: {id, verdict, ts, cc_version,
doc_claim, observed}) and, for each test id, compares the TWO most recent
cc_version values seen for that id. Any id whose verdict or observed text
changed between those two versions is a CHANGED row — i.e. a finding: the tool's
behavior moved and our docs may be stale.

This is the mechanism that keeps the reference current: wire it after a matrix
run on a new release and fail CI on any CHANGED row so a human re-confirms it.

Usage:
  python3 version-delta.py [results.jsonl]        # default: tests/overnight/results/results.jsonl
  python3 version-delta.py --json results.jsonl   # machine-readable summary
Exit code: 0 = no drift (all STABLE/NEW), 3 = at least one CHANGED row.
"""
import json, sys, os, re
from collections import defaultdict

def normalize_observed(text, cc_version):
    """Strip version noise so the detector flags BEHAVIOR drift, not the version stamp.
    Tests may embed `ver=<x>` in their observed text and/or the literal cc_version;
    neither is a behavior change. Remove both before comparing."""
    t = text or ""
    t = re.sub(r"\bver=\S+", "", t)            # drop a `ver=2.1.337` token
    if cc_version:
        t = t.replace(cc_version, "<VER>")     # neutralize any inline version literal
    t = re.sub(r"\b\d+\.\d+\.\d+\b", "<VER>", t)  # any other semver literal
    return re.sub(r"\s+", " ", t).strip()

def version_key(v):
    # sort semantic-ish versions: "2.1.337" -> (2,1,337); junk sorts last
    parts = []
    for p in (v or "").split("."):
        parts.append(int(p) if p.isdigit() else -1)
    return tuple(parts) if parts else (-1,)

def latest_two(records):
    """records: list of result dicts for ONE id. Return (prev, latest) by cc_version
    (latest ts within a version wins), or (None, latest) if only one version."""
    by_ver = {}
    for r in records:
        v = r.get("cc_version") or "?"
        # keep the most recent ts per version
        if v not in by_ver or (r.get("ts","") > by_ver[v].get("ts","")):
            by_ver[v] = r
    vers = sorted(by_ver, key=version_key)
    if len(vers) == 1:
        return None, by_ver[vers[-1]]
    return by_ver[vers[-2]], by_ver[vers[-1]]

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    as_json = "--json" in sys.argv[1:]
    path = args[0] if args else os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "overnight", "results", "results.jsonl")
    if not os.path.exists(path):
        print(f"no results file at {path}", file=sys.stderr); sys.exit(2)

    byid = defaultdict(list)
    with open(path, encoding="utf-8", errors="replace") as f:
        for ln in f:
            ln = ln.strip()
            if not ln: continue
            try: o = json.loads(ln)
            except Exception: continue
            if "id" in o: byid[o["id"]].append(o)

    rows = []
    changed = 0
    for tid in sorted(byid):
        prev, latest = latest_two(byid[tid])
        if prev is None:
            rows.append(("NEW", tid, latest.get("cc_version"), latest.get("verdict"), ""))
            continue
        vd_changed = prev.get("verdict") != latest.get("verdict")
        ob_changed = (normalize_observed(prev.get("observed"), prev.get("cc_version"))
                      != normalize_observed(latest.get("observed"), latest.get("cc_version")))
        if vd_changed or ob_changed:
            changed += 1
            detail = []
            if vd_changed: detail.append(f"verdict {prev.get('verdict')}→{latest.get('verdict')}")
            if ob_changed: detail.append("observed text changed")
            rows.append(("CHANGED", tid,
                         f"{prev.get('cc_version')}→{latest.get('cc_version')}",
                         latest.get("verdict"), "; ".join(detail)))
        else:
            rows.append(("STABLE", tid,
                         f"{prev.get('cc_version')}→{latest.get('cc_version')}",
                         latest.get("verdict"), ""))

    if as_json:
        print(json.dumps([{"status":s,"id":i,"versions":v,"verdict":vd,"detail":d}
                          for (s,i,v,vd,d) in rows], indent=2))
    else:
        w = max((len(r[1]) for r in rows), default=4)
        print(f"{'STATUS':<9} {'ID':<{w}} {'VERSIONS':<18} VERDICT")
        for s,i,v,vd,d in rows:
            line = f"{s:<9} {i:<{w}} {str(v):<18} {vd}"
            if d: line += f"   [{d}]"
            print(line)
        print(f"\n{changed} CHANGED, "
              f"{sum(1 for r in rows if r[0]=='STABLE')} STABLE, "
              f"{sum(1 for r in rows if r[0]=='NEW')} NEW "
              f"across {len(rows)} test ids.")
        if changed:
            print("\n⚠️  CHANGED rows are findings: the tool's behavior moved between versions. "
                  "Re-run the test, confirm, and update the MATRIX + knowledge files.")
    sys.exit(3 if changed else 0)

if __name__ == "__main__":
    main()
