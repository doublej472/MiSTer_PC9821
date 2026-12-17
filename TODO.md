# TODO - open work on the PC-9821 core

The live list of work we still need to follow up on or verify, one file per item under
[`todo/`](todo/), in one directory per theme. [`todo/README.md`](todo/README.md) carries the
status tags, the rules for adding and closing items and the index of every item. Known
limitations are in `docs/user/troubleshooting.md`; raw machine captures live in `docs/probes/`.

## Themes

<!-- todo-index:begin -->

| Theme | Directory | Open items |
|---|---|---|
| Probe re-runs | [`todo/probe-corrections/`](todo/probe-corrections/README.md) | 6 |
| Capture-pending hardware questions | [`todo/capture-pending/`](todo/capture-pending/README.md) | 60 |
| Re-verification items | [`todo/reverification/`](todo/reverification/README.md) | 19 |
| Owner decisions | [`todo/owner-decisions/`](todo/owner-decisions/README.md) | 11 |
| Audio: OPNA/SSG/ADPCM | [`todo/audio/`](todo/audio/README.md) | 25 |
| Video: display, GDC/CRTC raster | [`todo/video/`](todo/video/README.md) | 21 |
| Storage: IDE/ATA, FDC, CD-ROM | [`todo/storage/`](todo/storage/README.md) | 27 |
| Memory: the SDRAM controller and its bridges | [`todo/memory/`](todo/memory/README.md) | 7 |
| CPU: instruction timing against the Xe10 | [`todo/cpu/`](todo/cpu/README.md) | 7 |
| Interrupts, timers and DMA: the PICs, the PIT, the calendar tick, the DMAC | [`todo/interrupts/`](todo/interrupts/README.md) | 19 |
| Tooling, benches and the published tree | [`todo/tooling/`](todo/tooling/README.md) | 12 |

<!-- todo-index:end -->

## Next release

The items the next release takes. Every RTL change merges before the release sweep; the release
gate is `AGENTS.md` "Releases".

- `todo/cpu/six-stage-merge.md`: the six-stage CPU goes in this release; the fork's `main` follows
  the merge.
- `todo/tooling/load-wedge-deploy-gate.md`: the chosen seed passes the load screen
  (`docs/dev/fitting.md`) before it is deployed.
- `todo/audio/pcm86-status.md` (a): the game sample includes a -86 PCM title that fills the FIFO
  by polling the status, run under the default Fast I/O.
- `todo/owner-decisions/original-port-licence.md`: `NOTICE` lists its licence as to be
  confirmed by the authors; not a blocker.

## After the next release

The items taken first once the next release is out, in order.

- The CPU differences the second CPUEDGE run on the Xe10 measured: the real-mode write through a
  read-only segment first (`todo/capture-pending/cpu-segment-edges.md`), then opcode F1's #DB and the
  double fault's CR2 (`todo/capture-pending/cpuedge-core-recapture.md`); CPU changes are made in the fork (`AGENTS.md`, "The CPU: fork first").
- The published-tree hygiene check, `todo/tooling/published-tree-hygiene.md`, with the decision
  `todo/owner-decisions/hygiene-vendored-cpu.md` (is `src/z486/` scanned).
- The cleanup lane that retires the reference copies, `todo/tooling/bench-reference-copies.md`, then
  a faster battery (`todo/tooling/faster-battery.md`) and the snapshot runs
  (`todo/tooling/system-tier-snapshots.md`).
- One Xe10 session: XUNI2 (`todo/capture-pending/keyboard-typematic.md` /KBDR,
  `todo/capture-pending/port-0cc-rdy.md` /M640), `/MEMRW` at a second RAM size
  (`todo/capture-pending/memsw-0x79-ram-size.md`), ONSET at rate indexes 0-7 and DRAIN CAL at rate
  7 (`todo/audio/line-out-shaping.md`); with the core-side runs of PCMST LATG
  (`todo/audio/pcm86-status.md` (a)) and BOOTC/BOOTW (`todo/audio/pcm86-reset-values.md`).
- One line-out audio session on the Xe10, every segment with the SNDTEST FM reference in the same
  take: `todo/audio/pcm86-headroom.md` (headroom), `todo/capture-pending/beeper-level.md` (the beeper's
  BEEPLVL row), `todo/audio/pcm86-reset-values.md`;
  then the CD-DA session with a known-good ATAPI drive: `todo/capture-pending/cdda-line-level.md`,
  `todo/storage/cdrom-unverified.md` (b), the READ CAPACITY, swap and byte-count rows,
  `todo/storage/atapi-mode-select.md`, `todo/storage/atapi-subchannel.md`.
- The interface-range audit beyond the audio chain: `todo/tooling/interface-range-contracts.md`.
- Bench-and-fix work the existing captures already settle:
  `todo/capture-pending/printer-dc1-select.md`, `todo/probe-corrections/gdc-lpen-readback.md`,
  `todo/capture-pending/keyboard-byte-time.md`, `todo/video/gdc-draw-replay.md` (the arc and mask
  replays), `todo/interrupts/dma-above-16m.md`, `todo/interrupts/irq15-128-rewrite.md`,
  `todo/interrupts/artic-reboot.md`, `todo/storage/fdc-empty-drive.md` (a),
  `todo/interrupts/irq12-bubbles.md`, `todo/storage/ata-absent-dev1-status.md`,
  `todo/storage/atapi-srst-irq.md`, `todo/storage/fdc-scan.md` (1), `todo/video/cg-read-in-a9.md`,
  `todo/video/gvram-store-period.md` (EGCD_31V), `todo/video/egc-shifter-np2kai.md` step 1.
- Medium, on the Xe10: `todo/capture-pending/software-dip-store.md` and
  `todo/capture-pending/upd4990a-time-set.md` (the backup battery first),
  `todo/video/egc-shifter-np2kai.md`,
  `todo/video/gdc-figure-start.md`, `todo/video/egc-byte-ope-1200.md`,
  `todo/capture-pending/irq0-control-word.md`, `todo/audio/mpu-ir6-withdraw.md`,
  `todo/audio/ym2608-read-map.md`, `todo/storage/fdc-ready-insert.md`, `todo/storage/xe10n-idek.md`
  (and the core's `/IDEK` run), `todo/capture-pending/ide-second-disk.md`,
  `todo/audio/speak-board.md` and `todo/audio/ym2608-dac-adc.md`,
  `todo/reverification/software-reboot-reset.md`, `todo/interrupts/intr-fall-delay.md`,
  `todo/video/display-latch-frame.md`, `todo/video/analog-rgb-dac.md`,
  `todo/capture-pending/fdc-write-format.md` (part B),
  `todo/capture-pending/ata-execute-diagnostic.md`.
- Deferred from the next release: IDE/ATA `todo/storage/ata-status-answers.md`; bench and tools
  `todo/reverification/port-043b-bit3.md`, `todo/reverification/comments-one-rule.md`; video `todo/video/txtmode-residuals.md`; verify
  `todo/reverification/xe10z-current-core.md`, `todo/capture-pending/xe10t-core-run.md`,
  `todo/capture-pending/cpuedge-core-recapture.md`, `todo/reverification/pegc-scan-cone.md`,
  `todo/reverification/jp-keyboard-known-issue.md`, `todo/storage/fdc-vfo-timer.md`,
  `todo/storage/cdda-ring-depth.md`; titles `todo/reverification/metajo-sp-hdd.md`,
  `todo/reverification/partial-titles.md`, `todo/reverification/titles-no-input.md`.

## Finding an item

Every item is a file, `todo/<theme>/<slug>.md`, and is cited by that path across the tree. An
`item NN` number in git history or a raw capture resolves through
[`todo/numbers.md`](todo/numbers.md).
