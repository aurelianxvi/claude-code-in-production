"""Offline-tested stream-json quota classification for supervisor examples.

This is not a live quota API. Parse CLI events; do not infer exhaustion from
localized prose, a generic 429, a missing result, or exit code 1 alone.
"""
import json
import math
from pathlib import Path


def epoch(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return float(value) if math.isfinite(value) and value > 0 else None


def parse_output(output):
    result, info = {}, {}
    for line in output.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        if event.get('type') == 'rate_limit_event' and isinstance(event.get('rate_limit_info'), dict):
            info = event['rate_limit_info']
        elif event.get('type') == 'result':
            result = event
    windows = info.get('unifiedWindows', {})
    if not isinstance(windows, dict):
        windows = {}
    blocked = [v for v in windows.values() if isinstance(v, dict)
               and v.get('status') in ('rejected', 'blocked')]
    rejected = info.get('status') in ('rejected', 'blocked') or bool(blocked)
    limited = rejected or (result.get('is_error') is True
                           and result.get('api_error') == 'usage_limit_reached')
    # A later successful final result takes precedence over an interim rejection.
    if result and result.get('is_error') is False and not result.get('api_error_status'):
        limited = False
    resets = [n for w in blocked if (n := epoch(w.get('resetsAt'))) is not None]
    top = epoch(info.get('resetsAt'))
    if limited and top is not None:
        resets.append(top)
    # Both windows must be available before the same account can be retried.
    return result, limited, max(resets) if limited and resets else None


def validate_profile(directory):
    """Require the selected settings to be the actual OAuth authority.

    Pass this exact file as --settings on the next fresh process. Do not edit a
    settings file shared by another live session to implement a seat change.
    """
    directory = Path(directory).expanduser().resolve()
    path = directory / 'settings.json'
    settings = json.loads(path.read_text())
    env = settings.get('env', {})
    if not isinstance(env, dict) or not env.get('CLAUDE_CODE_OAUTH_TOKEN'):
        raise ValueError('Selected profile has no pinned OAuth credential')
    conflicting = ('ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN',
                   'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY')
    if settings.get('apiKeyHelper') or any(env.get(key) for key in conflicting):
        raise ValueError('Selected profile has a higher-priority credential source')
    if path.stat().st_mode & 0o077:
        raise ValueError('Selected profile settings must be private (0600)')
    return directory


def ready_index(pool, current, cooldowns, now):
    """Bound one pass over the pool; never spin when every seat is cooling down."""
    for offset in range(1, len(pool) + 1):
        candidate = (current + offset) % len(pool)
        if cooldowns.get(candidate, 0) <= now:
            return candidate
    return None


def validate_pool(paths):
    pool = [validate_profile(path) for path in paths]
    if not pool:
        raise ValueError('Seat pool is empty')
    history = [p / 'projects' for p in pool]
    if any(not p.is_dir() for p in history) or len({p.resolve() for p in history}) != 1:
        raise ValueError('Resumable seats must share the same projects/history directory')
    return pool
