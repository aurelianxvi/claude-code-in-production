"""Local account metadata and credential registry. Never print secret values."""
import csv
import datetime
import json
import os
from pathlib import Path
import re
import tempfile

ROOT = Path.home() / '.config/anthropic'
TOKEN_FILE = Path(os.environ.get('CTOK_FILE', ROOT / 'tokens.env'))
META_FILE = TOKEN_FILE.parent / 'seats.json'


def atomic_write(path, text):
    path = Path(path)
    fd, tmp = tempfile.mkstemp(prefix='.' + path.name, dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as f:
            f.write(text)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def load():
    tokens, labels = {}, {}
    for line in TOKEN_FILE.read_text().splitlines():
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        m = re.fullmatch(r'\s*(token|label)-0*(\d+)\s*:\s*(.*?)\s*', line)
        if not m:
            raise ValueError('Invalid registry line (contents withheld)')
        kind, n, value = m.groups()
        n = int(n)
        target = tokens if kind == 'token' else labels
        if n in target:
            raise ValueError(f'Duplicate {kind} for seat {n}')
        target[n] = value.strip('"\'') if kind == 'token' else value
    if set(tokens) != set(labels):
        raise ValueError('Seat credentials and labels do not match')
    if len(set(tokens.values())) != len(tokens):
        raise ValueError('A credential is assigned to multiple seats')
    if any(not re.fullmatch(r'sk-ant-oat01-[A-Za-z0-9_-]+', t) for t in tokens.values()):
        raise ValueError('Invalid credential format')
    metadata = json.loads(META_FILE.read_text()) if META_FILE.exists() else {'seats': {}}
    out = {}
    for n, token in tokens.items():
        email = labels[n].split()[0].lower()
        meta = metadata.get('seats', {}).get(str(n), {})
        if meta and meta['email'] != email:
            raise ValueError(f'Metadata/account mismatch for seat {n}')
        out[n] = dict(meta, email=email, label=labels[n], token=token)
    if len({r['email'] for r in out.values()}) != len(out):
        raise ValueError('An account is assigned to multiple seats')
    return out, metadata


def sync_members(source):
    seats, old = load()
    with Path(source).open(encoding='utf-8-sig', newline='') as f:
        rows = list(csv.DictReader(f))
    members = {r['Email'].strip().lower(): r for r in rows}
    if len(members) != len(rows):
        raise ValueError('Duplicate member emails in export')
    records = {}
    for n, row in seats.items():
        m = members.get(row['email'])
        if not m:
            raise ValueError(f'Seat {n} account is absent from member export')
        records[str(n)] = {
            'email': row['email'], 'name': m['Name'], 'tier': m['Seat Tier'],
            'status': m['Status'], 'role': m['Role'],
        }
    data = {'schema_version': 1, 'member_source': str(Path(source).resolve()),
            'reconciled_at': datetime.datetime.now().astimezone().isoformat(),
            'retired_seats': old.get('retired_seats', {}),
            'automatic_rotation': json.loads((ROOT / 'rotation.json').read_text()).get('enabled', False)
                if (ROOT / 'rotation.json').exists() else False, 'seats': records,
            'members_without_credentials': sorted(set(members) - {r['email'] for r in seats.values()})}
    atomic_write(META_FILE, json.dumps(data, indent=2) + '\n')
    return data


def inventory_text(seats, meta):
    lines = ['LOCAL CLAUDE CODE ACCOUNT INVENTORY', '',
             'Generated from tokens.env + seats.json. Secret values are intentionally omitted.',
             'Seat numbers are local identifiers, not the numbers in account email addresses.',
             'Never renumber existing seats or reuse retired identifiers.', '',
             f"{'Seat':<6}{'Account':<32}{'Tier':<22}Status"]
    for n, r in sorted(seats.items()):
        lines.append(f"{n:<6}{r['email']:<32}{r.get('tier', 'Unknown'):<22}{r.get('status', 'Unknown')}")
    lines += ['', 'Member export: ' + meta.get('member_source', 'not reconciled'),
              'Reconciled: ' + meta.get('reconciled_at', 'never'),
              'Missing credentials: ' + (', '.join(meta.get('members_without_credentials', [])) or 'none'),
              'Authentication and quota are live checks; membership is a dated export snapshot.', '']
    return '\n'.join(lines)
