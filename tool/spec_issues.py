#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Turns docs/SPEC-FINDINGS.md into GitHub issues for the spec repository.

Usage (from the repository root):

  python3 tool/spec_issues.py                  dry run: writes previews, sends nothing
  python3 tool/spec_issues.py --send --only F1,F2
  python3 tool/spec_issues.py --send           everything not sent yet

Sending needs the GitHub CLI (`gh auth login`). Every sent issue is recorded in
build/spec-issues/sent.json, so a second run skips it.
"""

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = 'Powerbambus/open-notes-format'
FINDINGS = Path('docs/SPEC-FINDINGS.md')
OUT = Path('build/spec-issues')

# Findings that record a decision of the app and ask for no spec change, or
# that were withdrawn. They are not filed.
SKIP = {'F13', 'F29', 'F34', 'F36', 'F37', 'F40', 'F41', 'F42', 'F43', 'F45'}

# Findings about one topic are filed as one issue with several parts.
GROUPS = {
    'G-layers': {
        'ids': ['F31', 'F35', 'F46'],
        'title': 'Sections 3.4, 5.6, 7.6, 9.4.1: no active layer, and no '
        'rules for choosing and managing layers',
        'location': 'Sections 3.4, 5.6, 7.6, 9.4.1',
    },
    'G-assets': {
        'ids': ['F33', 'F38'],
        'title': 'Sections 7.6, 9.2.3: assets that no page refers to any '
        'more after the user deleted content',
        'location': 'Sections 7.6, 9.2.3',
    },
    'G-pdf': {
        'ids': ['F26', 'F44'],
        'title': 'Section 9.2.3: how to detect an encrypted PDF',
        'location': 'Section 9.2.3',
    },
}

# Where the location differs from the heading.
LOCATION = {'F2': 'Sections 4.4, 4.6'}

FOOTER = (
    '_Found while implementing a reader and a writer for ONF 0.5.0 from the '
    'written specification alone._'
)


def parse(path):
    text = path.read_text()
    parts = re.split(r'^(#{2,3} .*)$', text, flags=re.M)
    findings = {}
    for i in range(1, len(parts), 2):
        m = re.match(r'### (F\d+)\. (.+)$', parts[i])
        if m:
            findings[m.group(1)] = (m.group(2).strip(), parts[i + 1])
    return findings


def unwrap(body):
    """Joins hard-wrapped lines; GitHub would show every line break."""
    out = []
    for para in re.split(r'\n\s*\n', body.strip()):
        lines = para.split('\n')
        if lines[0].startswith('- '):
            items = []
            for line in lines:
                if line.startswith('- '):
                    items.append(line[2:].strip())
                else:
                    items[-1] += ' ' + line.strip()
            out.append('\n'.join('- ' + i for i in items))
        else:
            out.append(' '.join(line.strip() for line in lines))
    text = '\n\n'.join(out)
    for old, new in (
        ('- Chosen: ', '- **Reading used in the implementation:** '),
        ('- Suggested fix: ', '- **Suggested fix:** '),
        ('- Not done: ', '- **Not implemented:** '),
    ):
        text = text.replace(old, new)
    return text


def split_heading(fid, heading):
    m = re.match(r'(.+?) \((Sections? [^)]*)\)$', heading)
    if not m:
        raise SystemExit(f'{fid}: heading has no section: {heading}')
    return m.group(1), LOCATION.get(fid, m.group(2))


def build(findings):
    issues = {}
    grouped = {fid for g in GROUPS.values() for fid in g['ids']}
    for fid, (heading, body) in findings.items():
        if fid in SKIP or fid in grouped:
            continue
        text, location = split_heading(fid, heading)
        title = f'{location}: {text}'
        body_md = (
            f'**Location:** {location}\n\n{unwrap(body)}\n\n{FOOTER}\n'
        )
        issues[fid] = (title, body_md, int(fid[1:]))
    for key, g in GROUPS.items():
        names = {fid: f'part {n}' for n, fid in enumerate(g['ids'], 1)}
        chunks = []
        for n, fid in enumerate(g['ids'], 1):
            heading, body = findings[fid]
            text, location = split_heading(fid, heading)
            chunk = f'## Part {n}: {text}\n\n**Location:** {location}\n\n{unwrap(body)}'
            for other, name in names.items():
                chunk = re.sub(rf'\b{other}\b', name, chunk)
            chunks.append(chunk)
        intro = (
            f'**Location:** {g["location"]}\n\n'
            f'This issue has {len(chunks)} parts about the same topic.\n\n'
        )
        body_md = intro + '\n\n'.join(chunks) + f'\n\n{FOOTER}\n'
        issues[key] = (g['title'], body_md, int(g['ids'][0][1:]))
    return dict(sorted(issues.items(), key=lambda kv: kv[1][2]))


def slug(key):
    return key.lower().replace('-', '_')


def write_previews(issues):
    OUT.mkdir(parents=True, exist_ok=True)
    for key, (title, body, order) in issues.items():
        (OUT / f'{order:02d}_{slug(key)}.md').write_text(body)


def load_sent():
    p = OUT / 'sent.json'
    return json.loads(p.read_text()) if p.exists() else {}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--send', action='store_true')
    ap.add_argument('--only', help='comma separated keys, for example F1,F2,G-pdf')
    ap.add_argument('--delay', type=float, default=20.0, help='seconds between issues')
    args = ap.parse_args()

    if not FINDINGS.exists():
        sys.exit('Run this from the repository root.')
    issues = build(parse(FINDINGS))
    if args.only:
        wanted = [k.strip() for k in args.only.split(',')]
        unknown = [k for k in wanted if k not in issues]
        if unknown:
            sys.exit(f'Unknown keys: {unknown}. Known: {list(issues)}')
        issues = {k: issues[k] for k in wanted}
    write_previews(issues)

    sent = load_sent()
    dangling = 0
    print(f'{len(issues)} issues for {REPO}\n')
    for key, (title, body, order) in issues.items():
        marks = []
        refs = sorted(set(re.findall(r'\bF\d+\b', body)))
        if refs:
            marks.append(f'refers to {", ".join(refs)}')
            dangling += 1
        if key in sent:
            marks.append('already sent')
        extra = f'   <-- {"; ".join(marks)}' if marks else ''
        print(f'{key:9} {title}{extra}')
    print(f'\nPreviews: {OUT}/')
    if dangling:
        print(f'{dangling} issue(s) still mention an F number; the spec repo '
              'does not know those. Fix the text before sending.')

    if not args.send:
        print('\nDry run only. Nothing was sent.')
        return
    if dangling:
        sys.exit('Refusing to send while F numbers are left in the text.')

    todo = [k for k in issues if k not in sent]
    if not todo:
        sys.exit('Nothing to send.')
    if subprocess.run(['gh', 'auth', 'status'], capture_output=True).returncode:
        sys.exit('gh is not installed or not logged in (gh auth login).')
    answer = input(f'Create {len(todo)} public issue(s) in {REPO}? Type yes: ')
    if answer.strip().lower() != 'yes':
        sys.exit('Cancelled.')
    for n, key in enumerate(todo):
        title, body, order = issues[key]
        path = OUT / f'{order:02d}_{slug(key)}.md'
        result = subprocess.run(
            ['gh', 'issue', 'create', '--repo', REPO, '--title', title,
             '--body-file', str(path)],
            capture_output=True, text=True,
        )
        if result.returncode:
            sys.exit(f'{key} failed: {result.stderr.strip()}')
        sent[key] = result.stdout.strip()
        (OUT / 'sent.json').write_text(json.dumps(sent, indent=2))
        print(f'{key}: {sent[key]}')
        if n < len(todo) - 1:
            time.sleep(args.delay)


if __name__ == '__main__':
    main()
