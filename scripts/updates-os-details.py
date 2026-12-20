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


if __name__ == '__main__':
    try:
        for entry in changes(json.load(sys.stdin)):
            print(entry)
    except (ValueError, TypeError, AttributeError):
        sys.exit(1)
