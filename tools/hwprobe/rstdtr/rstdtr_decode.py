#!/usr/bin/env python3
"""rstdtr_decode.py - decode RSTDTR captures: IDTR/GDTR right after a CPU-only reset
(todo/owner-decisions/z486-reset-state.md).

    rstdtr_decode.py RSTDTR.TXT [OTHER.TXT]     one capture, or two (core vs machine) side by side
    rstdtr_decode.py --selftest

The 486 manuals give IDTR limit 03FF after reset (Intel486 PRM 1992 Table 10-1); NP2kai
(i386c/ia32/interface.c) sets FFFF for both. The DOS-prompt values (XE10CFG's CPU line) went
through the POST; these did not (rstdtr.s header). A capture with a `set` field loaded sentinels
right before the reset (rstdtr.s "SENTINELS"): a reset value equal to the sentinel means the reset
left the register alone. An older capture without it cannot tell 'reset loads X' from 'unchanged'
when the DOS-prompt value is X.
"""
from __future__ import annotations

import re
import sys

LINE = re.compile(r'RSTDTR pre idt=(?P<pre_idt>[0-9A-F]{4}):(?P<pre_idt_base>[0-9A-F]{8}) '
                  r'gdt=(?P<pre_gdt>[0-9A-F]{4}):(?P<pre_gdt_base>[0-9A-F]{8}) cr0=(?P<pre_cr0>[0-9A-F]{8}) '
                  r'(?:set idt=(?P<set_idt>[0-9A-F]{4}):(?P<set_idt_base>[0-9A-F]{8}) '
                  r'gdt=(?P<set_gdt>[0-9A-F]{4}):(?P<set_gdt_base>[0-9A-F]{8}) )?'
                  r'\| reset idt=(?P<idt>[0-9A-F]{4}):(?P<idt_base>[0-9A-F]{8}) '
                  r'gdt=(?P<gdt>[0-9A-F]{4}):(?P<gdt_base>[0-9A-F]{8}) cr0=(?P<cr0>[0-9A-F]{8}) '
                  r'edx=(?P<edx>[0-9A-F]{8}) a20=(?P<a20>[01])')


def parse(text: str) -> dict | None:
    for ln in text.splitlines():
        m = LINE.match(ln.strip())
        if m:
            return dict(m.groupdict(), done='END:RSTDTR' in text)
    return None


def loaded(d: dict, reg: str) -> str:
    """whether the reset loaded the register: against the sentinel when the capture has one"""
    if d.get(f'set_{reg}') is None:
        if (d[reg], d[f'{reg}_base']) == (d[f'pre_{reg}'], d[f'pre_{reg}_base']):
            return 'loaded or unchanged: no sentinel, equal to the DOS prompt'
        return 'loaded'
    if (d[reg], d[f'{reg}_base']) == (d[f'set_{reg}'], d[f'set_{reg}_base']):
        return 'UNCHANGED: the sentinel survived'
    return 'loaded by the reset'


def verdict(d: dict) -> str:
    def name(lim):
        return {'03FF': 'the manuals\' 03FF', 'FFFF': 'NP2kai\'s FFFF'}.get(lim, lim)
    return (f'after the reset: IDTR limit {d["idt"]} ({name(d["idt"])}; {loaded(d, "idt")}),'
            f' GDTR limit {d["gdt"]} ({name(d["gdt"])}; {loaded(d, "gdt")});'
            f' DOS prompt: {d["pre_idt"]}/{d["pre_gdt"]}; reset EDX {d["edx"]}, CR0 {d["cr0"]}'
            + (f', A20 {d["a20"]}' if d["a20"] != '0' else ''))


def selftest() -> int:
    t = ('BEGIN:RSTDTR\r\nRSTDTR pre idt=FFFF:00000000 gdt=FFFF:00000011 cr0=00000032 | reset idt=03FF:00000022 '
         'gdt=FFFF:00000033 cr0=00000030 edx=00000435 a20=1\r\nEND:RSTDTR\r\n')
    d = parse(t)
    ok = d is not None and d['done'] and (
        d['pre_idt'], d['pre_gdt'], d['pre_gdt_base'], d['pre_cr0'], d['idt'], d['idt_base'],
        d['gdt'], d['gdt_base'], d['cr0'], d['edx'], d['a20']) == (
        'FFFF', 'FFFF', '00000011', '00000032', '03FF', '00000022', 'FFFF', '00000033',
        '00000030', '00000435', '1')
    ok &= "manuals' 03FF" in verdict(d) and "NP2kai's FFFF" in verdict(d) and 'A20 1' in verdict(d)
    ok &= 'IDTR limit 03FF (the manuals\' 03FF; loaded)' in verdict(d)
    ok &= 'GDTR limit FFFF (NP2kai\'s FFFF; loaded)' in verdict(d)
    u = parse(t.replace('reset idt=03FF:00000022', 'reset idt=FFFF:00000000'))
    ok &= 'IDTR limit FFFF (NP2kai\'s FFFF; loaded or unchanged: no sentinel' in verdict(u)
    s = ('RSTDTR pre idt=FFFF:00000000 gdt=FFFF:00000000 cr0=00000032 set idt=1234:00000000 '
         'gdt=2345:00ABCDE0 | reset idt=FFFF:00000000 gdt=2345:00ABCDE0 cr0=00000030 edx=00000432 a20=0\r\n')
    e = parse(s)
    ok &= e is not None and not e['done'] and e['set_gdt'] == '2345'
    ok &= 'IDTR limit FFFF (NP2kai\'s FFFF; loaded by the reset)' in verdict(e)
    ok &= 'GDTR limit 2345 (2345; UNCHANGED: the sentinel survived)' in verdict(e)
    ok &= parse('nothing') is None
    print('SELFTEST', 'PASS' if ok else 'FAIL')
    return 0 if ok else 1


def main(argv) -> int:
    if argv[1:] == ['--selftest']:
        return selftest()
    if len(argv) < 2:
        print(__doc__)
        return 2
    for p in argv[1:]:
        d = parse(open(p, 'rb').read().decode('ascii', 'replace'))
        print(f'{p}: ' + ('no RSTDTR line (a hang in the reset path?)' if d is None else verdict(d)
                          + ('' if d['done'] else ' [no END line]')))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
