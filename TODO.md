# TODO - open work on the PC-9821 core

The live list of work we still need to follow up on or verify, one file per theme under
[`todo/`](todo/). This file is the INDEX; [`todo/README.md`](todo/README.md) carries the
status tags and the item -> file -> title table. Known limitations are in `docs/user/troubleshooting.md`; raw
machine captures live in `docs/probes/`.

## Sections

| # | Section | File |
|---|---|---|
| 2 | Probe re-runs | `todo/2-probe-corrections.md` |
| 3 | Capture-pending hardware questions | `todo/3-capture-pending.md` |
| 4 | Re-verification items | `todo/4-reverification.md` |
| 5 | Owner decisions | `todo/5-owner-decisions.md` |
| 6 | Audio: OPNA/SSG/ADPCM | `todo/6-audio.md` |
| 6 | Video: display, GDC/CRTC raster | `todo/6-video.md` |
| 6 | Storage: IDE/ATA, FDC, CD-ROM | `todo/6-storage.md` |
| 6 | Memory: the SDRAM controller and its bridges | `todo/6-memory.md` |
| 6 | CPU: instruction timing against the Xe10 | `todo/6-cpu.md` |

## Next release

The items the next release takes. Every RTL change merges before the release sweep; the release
gate is `AGENTS.md` "Releases".

Release-doc:

- 231 the published-tree hygiene check.
- 140 and 233: `NOTICE` lists their licences as to be confirmed by the authors; not a blocker.

## After the next release

The items taken first once the next release is out.

- Interrupts: 320 (the I/O hold for a PIC write and a line-lowering device access, so a masking OUT
  with IF = 1 never delivers 0x0F).
- Deferred from the next release: floppy 194; IDE/ATA 253; audio 78; bench and tools 98, 281,
  239; video 128; verify 210, 154, 291, 202, 170, 269, 222, 190, 66, 171, 167; titles 193, 220; video 327.

## Finding an item

Item numbers are stable public IDs cited across the tree as `item NN`; never renumber
them. Find item NN in `todo/README.md`'s item table, or:

```
grep -rn '^NN\. \*\*' todo/
```

A closed item is deleted and its number retired (never reused); the retired numbers are
listed in `todo/README.md`, and `python3 tools/check_todo_split.py` fails on any in-tree
`item NN` reference to one.
