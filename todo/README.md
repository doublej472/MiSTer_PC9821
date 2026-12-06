# TODO - index

`todo/` holds only work we still need to follow up on or verify: a capture owed on the real
machine whose answer would change what a guest observes, a divergence to fix, a re-check, or an
open owner decision. Known limitations with no plan belong in `docs/user/troubleshooting.md`'s "Known issues";
latency/area trades in `docs/trade-candidates.md`; standing rules in `AGENTS.md`.
A finished item is deleted, not marked done.

## Status tags

| Tag | Meaning |
|---|---|
| **VERIFIED (HW)** | A capture in `docs/probes/` measures it and the RTL disagrees. Ready to implement with a fail-first bench whose expected value comes from the capture. |
| **CAPTURE-PENDING** | No valid measurement exists; a named probe or experiment must run on the machine first. |
| **NEEDS RE-VERIFICATION** | A claim rests on one sample or a suspect derivation and must be re-checked before it is relied on. |
| **UNVERIFIED (INFERRED)** | Implemented from a reference reading only; the item says what would confirm it. |
| **DECISION (OWNER)** | Blocked on a maintainer decision, not on work. |
| **WORK** | A concrete task with no hardware blocker. |

Evidence rules and the gates for any RTL change are in `AGENTS.md`.

---

<!-- TODO-SPLIT:INDEX:BEGIN -->

The repo-root [`TODO.md`](../TODO.md) is the short index.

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

## Items

Item numbers are stable public IDs cited as `item NN` across the tree: never renumber or reuse
one. A closed item is DELETED and its number RETIRED (listed below); reword any `item NN`
reference to it first (`tools/check_todo_split.py` fails on a reference to a retired number).

Retired numbers: 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 29, 30, 32, 33, 34, 36, 37, 38, 39, 40, 41, 44, 45, 46, 47, 48, 49, 50, 51, 52, 54, 55, 56, 57, 58, 60, 61, 62, 63, 64, 65, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 79, 80, 81, 83, 84, 86, 87, 88, 89, 90, 91, 92, 93, 95, 96, 100, 101, 102, 103, 104, 105, 107, 108, 109, 110, 111, 113, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 152, 153, 156, 157, 158, 159, 162, 163, 164, 165, 166, 169, 173, 175, 176, 177, 178, 179, 181, 182, 183, 184, 185, 186, 188, 189, 191, 192, 195, 197, 198, 199, 200, 205, 206, 209, 211, 213, 214, 215, 216, 217, 218, 219, 223, 224, 226, 227, 228, 229, 234, 237, 238, 240, 241, 242, 244, 246, 247, 254, 255, 256, 257, 258, 259, 262, 264, 265, 266, 271, 272, 274, 278, 279, 280, 282, 284, 285, 286, 288, 289, 290, 297, 301, 303, 305, 309

| # | Title | File |
|---|---|---|
| 13 | GDC light-pen (LPEN) read-back: master answers FF FF FF, slave's third byte is F0. | `todo/2-probe-corrections.md` |
| 26 | GDC SCROLL partition walk past partition 2. | `todo/3-capture-pending.md` |
| 27 | IDE bank-select `0x0432`: what the measured rows leave open. | `todo/6-storage.md` |
| 28 | `0x043F` read-back encoding, and the writes that freeze the machine. | `todo/3-capture-pending.md` |
| 31 | `0xE0000` answering nothing: a DMA write in the digital mode. | `todo/3-capture-pending.md` |
| 35 | `0x989x`: bits 0-2 of the latch. | `todo/3-capture-pending.md` |
| 42 | 16-bit word I/O at byte ports: what XE10T `/AUDIT` and `/AUDIT2` leave open. | `todo/4-reverification.md` |
| 43 | DMA bank ports `0x21/0x23/0x25/0x27`: low-nibble width. | `todo/4-reverification.md` |
| 53 | z486 reset-state divergences. | `todo/5-owner-decisions.md` |
| 59 | FDC: an empty powered drive's status bytes. | `todo/6-storage.md` |
| 66 | In-game disk-load latency (Touhou 5 dialogue loads). | `todo/6-storage.md` |
| 78 | PC-9801-86 PCM: the `0xA46A` and `0xA468` reset values. | `todo/6-audio.md` |
| 82 | Xe10 I/O timing: the EGC file's even read and the `out` side. | `todo/3-capture-pending.md` |
| 85 | GDC SYNC raster residuals. | `todo/6-video.md` |
| 94 | Software-DIP store: the machine's post-POST state. | `todo/3-capture-pending.md` |
| 97 | The `0x0461` window above page 9. | `todo/3-capture-pending.md` |
| 98 | `0x043B` bit 3 with no write. | `todo/4-reverification.md` |
| 99 | Machine settings the OSD cannot yet offer. | `todo/3-capture-pending.md` |
| 106 | CD-ROM: what is unverified. | `todo/6-storage.md` |
| 112 | Memory-switch cell `0x79` at a second RAM size. | `todo/3-capture-pending.md` |
| 114 | IRQ15: the line while 0x128 bit 7 is clear. | `todo/3-capture-pending.md` |
| 128 | TXTMODE residuals: CSRR's last two bytes, BDA 0x0716, a CRTC write mid-picture. | `todo/6-video.md` |
| 140 | Licence of the original MiSTer port's surviving code. | `todo/5-owner-decisions.md` |
| 151 | GVRAM store period: the residuals of the Xe10 table. | `todo/6-video.md` |
| 154 | XE10T unified timing capture: the core's run. | `todo/3-capture-pending.md` |
| 155 | OPNA BUSY, write loss and the 0x188 read details. | `todo/6-audio.md` |
| 160 | CPU outlier instructions. | `todo/6-cpu.md` |
| 161 | A DMA byte behind a posted PEGC store. | `todo/6-memory.md` |
| 167 | A second hard disk on IDE bank 1. | `todo/3-capture-pending.md` |
| 168 | CPUSUITE on the Xe10: the silicon differences z486 does not follow. | `todo/3-capture-pending.md` |
| 170 | What a software reboot resets on the Xe10. | `todo/4-reverification.md` |
| 171 | CD-DA ring depth against slow SD-card reads. | `todo/6-storage.md` |
| 172 | The BIOS SETUP items on the machine. | `todo/3-capture-pending.md` |
| 174 | MIDI wire capture of the MPU card. | `todo/6-audio.md` |
| 180 | Port 0xCC bit 4 (the drive's RDY) in the 640K interface mode. | `todo/3-capture-pending.md` |
| 187 | YM2608 register read map: the lost-interrupt state of the kit-1 YM29 run. | `todo/6-audio.md` |
| 190 | FDC VFO timer: the held masked expiry on a card. | `todo/6-storage.md` |
| 193 | Metajo SP from its own FreeDOS(98) hard-disk image stops after the R-FORCE logo. | `todo/4-reverification.md` |
| 194 | Ready change on a floppy insert with the motor stopped. | `todo/6-storage.md` |
| 196 | `cpu_run` fans out raw into the CPU request gating. | `todo/6-memory.md` |
| 201 | uPD4990A TIME SET: the folds no capture row measures. | `todo/3-capture-pending.md` |
| 202 | GDCFIG's last graphics character: plane B only on the Xe10. | `todo/6-video.md` |
| 203 | Two floppy titles stay black on the core: a 15x512 2HD and a 16x256 2DD disk. | `todo/6-storage.md` |
| 204 | FDC write-side and FORMAT rows. | `todo/3-capture-pending.md` |
| 207 | Graphics GDC PITCH and DGD at 5 MHz. | `todo/3-capture-pending.md` |
| 208 | EXECUTE DEVICE DIAGNOSTIC (0x90): the interrupt. | `todo/3-capture-pending.md` |
| 210 | XE10Z on the current core. | `todo/4-reverification.md` |
| 212 | ATAPI MODE SELECT with no data-out phase. | `todo/6-storage.md` |
| 220 | Partial titles whose cause is not established. | `todo/4-reverification.md` |
| 221 | 31 kHz on an analog VGA monitor. | `todo/4-reverification.md` |
| 222 | The Japanese-keyboard Known issue and the Main_MiSTer release. | `todo/4-reverification.md` |
| 225 | INTA bridge: no battery bench pins the taken flag's CPU-side strobe. | `todo/6-memory.md` |
| 230 | Keyboard receive FIFO overrun: which byte is lost. | `todo/5-owner-decisions.md` |
| 231 | Published-tree hygiene: attributions, internal labels and a check. | `todo/5-owner-decisions.md` |
| 232 | Trade rows still Raised: a disposition for each. | `todo/5-owner-decisions.md` |
| 233 | z486 microcode and table data files: their licence. | `todo/5-owner-decisions.md` |
| 235 | Build identification in the OSD. | `todo/5-owner-decisions.md` |
| 236 | `mister_load.sh` and an RBF with no timing record. | `todo/5-owner-decisions.md` |
| 239 | The throttle tiers' runtime runs in the gates. | `todo/4-reverification.md` |
| 243 | Speak Board (Idol Japan) as a selectable sound board. | `todo/6-audio.md` |
| 245 | ATAPI READ CD (0xBE) and READ CD MSF (0xB9). | `todo/6-storage.md` |
| 248 | PIT: a two-byte reload while the counter runs. | `todo/3-capture-pending.md` |
| 249 | Keyboard 0x9C: typematic delay and rate. | `todo/3-capture-pending.md` |
| 250 | Keyboard link byte time. | `todo/3-capture-pending.md` |
| 251 | The PCMKIT capture run on the Xe10: SHBANK and the pad. | `todo/3-capture-pending.md` |
| 252 | IRQ0 withdrawn on an unmasked OUT0 fall. | `todo/3-capture-pending.md` |
| 253 | ATA status answers: the READ NATIVE MAX rewrite, SET MULTIPLE 1, the spec-derived readings and SRST. | `todo/6-storage.md` |
| 260 | EGC shifter rows that rest on NP2kai alone. | `todo/6-video.md` |
| 261 | Graphics GDC drawing cases no capture covers. | `todo/3-capture-pending.md` |
| 263 | FDC: READ DATA's C after RECALIBRATE. | `todo/3-capture-pending.md` |
| 267 | CRTC state when cpu_run falls and rises within one frame. | `todo/4-reverification.md` |
| 268 | IRQ12: back-to-back bubbles against WD_FILTER. | `todo/4-reverification.md` |
| 269 | The PEGC scan's request cone, which no fit has judged. | `todo/4-reverification.md` |
| 270 | Bench policy: reference copies, implementation-detail benches and internal pins. | `todo/5-owner-decisions.md` |
| 273 | `tb_pc9821_cg_window`: the reset-persistence check and two unconnected inputs. | `todo/4-reverification.md` |
| 275 | 0xA8 read-back in analogue mode. | `todo/3-capture-pending.md` |
| 276 | EGC: the FG/BG write gate with the reserved selector 11. | `todo/3-capture-pending.md` |
| 277 | GRCG TCR read: the plane-subset rows of the Xe10 capture, and the compare under 0x7C bit 6. | `todo/3-capture-pending.md` |
| 281 | Comments that state one rule differently. | `todo/4-reverification.md` |
| 283 | ATA: a mount-state change of the active drive while a transfer is in flight. | `todo/6-storage.md` |
| 287 | Top-window shadow: which terms gate a store into the 0xF8000-0xFFFFF shadow (bank, the 0x043F=80 enable, the 0x053D gate). | `todo/3-capture-pending.md` |
| 291 | z486 against the Xe10's CPU (CPUEDGE): the core recapture, the flag rules. | `todo/3-capture-pending.md` |
| 292 | Beeper volume: which software-DIP byte the beeper follows. | `todo/3-capture-pending.md` |
| 293 | SDRAM: a warm reset leaves a row open and the device unrefreshed for 200 us. | `todo/6-memory.md` |
| 294 | CG window read during `IN 0xA9`. | `todo/6-video.md` |
| 295 | Branches kept for a look. | `todo/4-reverification.md` |
| 296 | A hard-disk card with its own option ROM (design B). | `todo/6-storage.md` |
| 298 | The CPU-fed ADPCM-B: a take with no byte written. | `todo/6-audio.md` |
| 299 | Speak Board RAM: wr_room's `!wt_v` term. | `todo/6-audio.md` |
| 300 | XE10N /IDEK misdirected DOS writes on the Xe10's boot CF. | `todo/6-storage.md` |
| 302 | 86-PCM: the status read lag, the odd byte past full, and a start on an empty FIFO. | `todo/6-audio.md` |
| 304 | The `0x09A0` query at 31 kHz: indices 04, 07, 08, 09 and 0x0D. | `todo/6-video.md` |
| 306 | EGC: a byte access loads the whole VRAM word into the pattern register. | `todo/6-video.md` |
| 307 | XAUTO probe rows that need a new or split step before the core can be judged. | `todo/2-probe-corrections.md` |
| 308 | MT32-Pi on the user port: the rest of the hardware run. | `todo/4-reverification.md` |
| 310 | The MPU's IR6 withdrawn while unmasked. | `todo/6-audio.md` |
| 311 | uPD7220 commands the GDCs drop: RDAT, RESET, ZOOM's display zoom, VECTE's T and combined figure types. | `todo/6-video.md` |
| 312 | Mode flip-flop 1 (port 0x68) bits 3 and 5: the 8x8 ANK font and KAC. | `todo/6-video.md` |
| 313 | 8259A poll command (OCW3 P = 1). | `todo/6-memory.md` |
| 314 | DMA above 16 MiB: the extended address registers 0x0E05-0x0E0B. | `todo/6-memory.md` |
| 315 | PC-9801-86: PCM recording mode (0xA468 bit 6) and the 0xA66E output mute. | `todo/6-audio.md` |
| 316 | MPU-PC98II: MIDI IN. | `todo/6-audio.md` |
| 317 | FDC SCAN EQUAL, SCAN LOW OR EQUAL, SCAN HIGH OR EQUAL (0x11, 0x19, 0x1D). | `todo/6-storage.md` |
| 318 | ATAPI READ SUB-CHANNEL formats 02h and 03h (MCN, ISRC). | `todo/6-storage.md` |
| 319 | MPU-PC98II play mode: the points where NP2kai and the Roland firmware disagree. | `todo/6-audio.md` |
| 320 | INTR falls three cycles after a mask or a withdraw: an IF = 1 masking OUT can deliver 0x0F. | `todo/6-memory.md` |
| 321 | SFNM unblocks every master level below IR7 while a slave is in service, once priority is rotated. | `todo/6-memory.md` |
| 322 | The INT5 share can lower IRQ12 for two cycles. | `todo/6-audio.md` |
| 323 | IRQ9 is withdrawn on the IDE status read only while masked. | `todo/6-storage.md` |
| 324 | A status read with the absent device 1 selected clears device 0's request. | `todo/6-storage.md` |
| 325 | ATAPI SRST leaves a pending CD interrupt. | `todo/6-storage.md` |
| 326 | An HDD2 eject with its request pending keeps IRQ9 high until reset. | `todo/6-storage.md` |
| 327 | CSRR answers five bytes; the Xe10 answers three. | `todo/6-video.md` |

## Adding to the list

1. Take the next free number: one more than the highest number in the item table or the
   retired list.
2. Put the item in its theme file as `NN. **Title.** **STATUS TAG.** What is needed. **Done
   when:** what closes it.` - a few lines, no session history.
3. Add a row to the item table above (and to the section map if you made a new file).
4. Run `python3 tools/check_todo_split.py`.

<!-- TODO-SPLIT:INDEX:END -->
