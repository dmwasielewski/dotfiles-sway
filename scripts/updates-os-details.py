#!/usr/bin/env python3
"""Describe rpm-ostree's cached transaction without starting another preview."""
import json
import sys


def changes(status):
    update = status.get('cached-update') or {}
    booted = next((d for d in status.get('deployments', []) if d.get('booted')), {})
    local = set(booted.get('requested-local-packages') or [])
    diff = update.get('rpm-diff') or {}
    for kind in ('upgraded', 'downgraded', 'added', 'removed'):
        for row in diff.get(kind, []):
            if not isinstance(row, list) or len(row) < 3:
                continue
            _, name, old, *rest = row
            if not isinstance(old, list) or len(old) < 2:
                continue
            pinned = f'{name}-{old[0]}.{old[1]}' in local
            if rest and isinstance(rest[0], list) and rest[0]:
                label = f'{old[0]} → {rest[0][0]}'
            else:
                label = f'{old[0]} ({kind})'
            yield f'{name}  {label}' + ('  [local RPM]' if pinned else '')


def held_only(status, expected):
    """Use local data first. Request a preview only on older status formats."""
    update = status.get('cached-update') or {}
    diff = update.get('rpm-diff')
    if not diff:
        return 2
    if update.get('ref-has-new-commit') is not False:
        return 0
    booted = next(d for d in status['deployments'] if d.get('booted'))
    if update.get('version') != booted.get('version') or not booted.get('version'):
        return 0
    rows = diff.get('upgraded', [])
    if not rows or len(rows) != expected or any(v for k, v in diff.items() if k != 'upgraded'):
        return 0
    local = set(booted.get('requested-local-packages') or [])
    if all(f'{name}-{old[0]}.{old[1]}' in local for _, name, old, new in rows):
        for _, name, old, new in rows:
            print(f'{name} {old[0]} -> {new[0]}')
    return 0


if __name__ == '__main__':
    try:
        status = json.load(sys.stdin)
        if len(sys.argv) == 3 and sys.argv[1] == '--held-only':
            sys.exit(held_only(status, int(sys.argv[2])))
        for entry in changes(status):
            print(entry)
    except (ValueError, TypeError, AttributeError, KeyError, StopIteration, IndexError):
        sys.exit(1)
