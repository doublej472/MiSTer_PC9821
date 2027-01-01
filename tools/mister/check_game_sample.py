#!/usr/bin/env python3
"""check_game_sample.py: docs/dev/game-sample.md lists real titles and covers every category.

Every title in the sample's table must be the first cell of a row in docs/user/compatibility.md,
and the sample must carry each category listed in docs/dev/game-sample.md (see also docs/dev/releasing.md).

    python3 tools/mister/check_game_sample.py             # exit 0 clean, 1 on a problem
    python3 tools/mister/check_game_sample.py --selftest
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DOCS_ROOT = os.environ.get('PC9821_DOCS', os.path.join(os.path.dirname(ROOT), 'PC9821_docs'))
SAMPLE = os.path.join(DOCS_ROOT, 'docs', 'dev', 'game-sample.md')
COMPAT = os.path.join(ROOT, 'docs', 'user', 'compatibility.md')
REQUIRED = ['hdd', 'cd', 'floppy', 'mouse', 'cd-audio', '256-colour', 'win95', 'change', 'lead']


def rows(text):
    out = []
    for line in text.splitlines():
        if line.startswith('|') and not line.startswith('|---'):
            out.append([c.strip() for c in line.strip().strip('|').split('|')])
    return out


def check(sample_text, compat_text):
    bad = []
    titles = {r[0] for r in rows(compat_text)}
    seen_titles = set()
    cats = set()
    body = [r for r in rows(sample_text) if r[0] != 'Title']
    for r in body:
        if len(r) != 3:
            bad.append('row with %d cells (want Title, Categories, Setup): %s' % (len(r), r))
            continue
        if r[0] in seen_titles:
            bad.append('listed twice: %s' % r[0])
        seen_titles.add(r[0])
        if r[0] not in titles:
            bad.append('not in docs/user/compatibility.md: %s' % r[0])
        cats.update(c.strip() for c in r[1].split(','))
    for c in REQUIRED:
        if c not in cats:
            bad.append('no title in category %s' % c)
    for c in sorted(cats - set(REQUIRED)):
        bad.append('unknown category %s' % c)
    if not body:
        bad.append('no title rows found')
    return bad


def selftest():
    compat = '| Title | M | S | N |\n|---|---|---|---|\n| A | HDD | works | |\n| B | CD | works | |\n'
    good = ''.join('| %s | %s | x |\n' % (t, c) for t, c in [('A', ', '.join(REQUIRED))])
    failures = []
    if check(good, compat):
        failures.append('a complete sample was rejected: %s' % check(good, compat))
    if not any('not in' in b for b in check(good + '| Z | hdd | x |\n', compat)):
        failures.append('an unlisted title was accepted')
    if not any('no title in category lead' in b for b in check(good.replace('lead', 'hdd'), compat)):
        failures.append('a missing category was accepted')
    if not any('listed twice' in b for b in check(good + '| A | hdd | x |\n', compat)):
        failures.append('a duplicate was accepted')
    if not any('unknown category' in b for b in check(good + '| B | zzz | x |\n', compat)):
        failures.append('an unknown category was accepted')
    print('\n'.join(failures) or 'check_game_sample selftest: PASS')
    return 1 if failures else 0


def main():
    if sys.argv[1:] == ['--selftest']:
        return selftest()
    if not os.path.isfile(SAMPLE):
        print('GAME SAMPLE: SKIP - %s not found (set PC9821_DOCS to the PC9821_docs checkout)' % SAMPLE)
        return 2
    if not os.path.isfile(COMPAT):
        print('GAME SAMPLE: FAIL - %s not found' % COMPAT)
        return 1
    with open(SAMPLE, encoding='utf-8') as f, open(COMPAT, encoding='utf-8') as g:
        sample_text, compat_text = f.read(), g.read()
    bad = check(sample_text, compat_text)
    n = len([r for r in rows(sample_text) if r[0] != 'Title'])
    print('\n'.join(bad) or 'GAME SAMPLE: PASS (%d titles, every one in the compatibility list)' % n)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
