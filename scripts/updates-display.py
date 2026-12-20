#!/usr/bin/env python3
"""Render the same snapshot in Waybar and foot. Never execute cached data."""
import html
import json
import re
import sys
from pathlib import Path


def read(path):
    try:
        data = json.loads(Path(path).read_text())
        if isinstance(data.get('tooltip'), str) and data.get('class') in {
            'uptodate', 'warning', 'critical', 'error', 'busy'
        }:
            return data
    except (OSError, ValueError, AttributeError):
        pass
    return None


def clean(text):
    return re.sub(r'[\x00-\x09\x0b-\x1f\x7f-\x9f]', ' ', text)


def render():
    mode = sys.argv[1]
    if mode == 'encode':
        text, state = sys.argv[2:]
        result = dict(text=text, **{'class': state}, tooltip=html.escape(clean(sys.stdin.read()), quote=False))
    else:
        data = read(sys.argv[2])
        if mode == 'menu':
            message = html.unescape(data['tooltip']) if data else 'Waiting for the first check…'
            print('\n'.join('  ' + line for line in clean(message).splitlines()))
            return
        if mode == 'busy':
            result = {'text': '⟳', 'class': 'busy', 'tooltip': 'Checking or applying updates…'}
            if data:
                result['tooltip'] += '\n\nLast result\n' + data['tooltip']
        elif data:
            result = data
        else:
            sys.exit(1)
    print(json.dumps(result, ensure_ascii=False, separators=(',', ':')))


if __name__ == '__main__':
    render()
