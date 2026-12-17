# uPD7220 commands the GDCs drop: RDAT, RESET, ZOOM's display zoom, VECTE's T and combined figure types.

- Status: **WORK**
- Theme: video

**WORK** (RESET) / **CAPTURE-PENDING** (RDAT's data, ZOOM DISP, VECTE T). (a)
RDAT (0xA0-0xBF): `src/pc9821/video/pc9821_gdc2.sv` takes it into the WRITE-family arm
(`(p_din & 8'h60) == 8'h20`), whose draw never fires (`(gdc2_wcmd & 8'hE4) == 8'h20`), and its
read-back queue loads only for 0xE0 and 0xC0 (the `case (p_din)` after `if (p_cmd)`), so 0xA2
returns no data; `src/pc9821/video/pc9821_crtc.sv` (the master) has no read path either (the
text GDC never reads VRAM; only the graphics GDC matters). NP2kai takes 0xA0 into the same arm
(`io/gdc.c:275`; `CMD_READ` is unused, `io/gdc_cmd.h:28`). MAME reads DC+1 words from EAD along
DIR into the FIFO as low then high byte (type 0, 0xA0), low only (type 2, 0xB0) or high only
(type 3, 0xB8; type 1 invalid), at most 14/15 FIFO bytes, and sets DATA READY
(`src/devices/video/upd7220.cpp:1537-1545`, `rdat` :483). The Xe10 answers RDAT with data
(`docs/probes/gdc-conformance/xe10-2.5MHz/GDCRDAT.CSV` STEP_DIR0, `GDCRDX.CSV`; the core's rows
under `mister/` read 00), but the bytes do not match the probe's wiring hypothesis (`match=0`),
no status sample shows bit 0 (status0 04/24/44/64 only), the CURD read after each row errors
(`ERR-1`), and the suite did not record the VRAM it read, so which words come back in which
order is open. What the rows do show: `GDCRDX.CSV` word reads start `2D-70` for every DIR at
DC>=1 and end in the same pair across DIR (DC=15: `00-05`; DC=16 adds a DIR-dependent pair then
`CC-86`), while the words between differ per DIR (DC=2: `5A-41`, `4B-0B`, `8F-E4`, `20-C6`,
`86-56`, `29-FC`, `E3-14`, `4A-35` for DIR 0-7); DC=0 returns `00-00`. Whether the first and
last words are VRAM or stale FIFO bytes is open. RDAT_ABORT (STRICT PASS): a new command aborts
unread data. (b) RESET 0x00/0x01/0x09: `pc9821_crtc.sv` only ends the current command
(`// RESET: the uPD7220 datasheet clears the FIFO and blanks the display; not modelled.`),
`pc9821_gdc2.sv` has no arm for it, and both drop the eight SYNC-format bytes that may follow.
MAME clears EAD, MASK, the FIFO and a draw in progress, blanks the display except on RESET3 and
loads the bytes as a SYNC block (`upd7220.cpp:1214-1266`); NP2kai treats RESET as a no-op
(`io/gdc_cmd.tbl:10`). On the Xe10 a RESET ends a draw: `GDCRESET.CSV` RESET_DURING_DRAW status
6E (drawing, bit 3) to 60, then 64 and 24 samples with bit 3 clear for the rest of a 4096-pixel
zero-pattern FIGD, and RESET_RECOVERY (STRICT PASS) reads EAD 08123 after the BIOS restores the
interface. The FIFO-clear and display-blank effects, and what RESET does to EAD and MASK, have
no Xe10 row (RESET_PARTIAL_FIGS only shows status 24 to 64 and 32 samples of 24). (c) ZOOM
(0x46): `pc9821_gdc2.sv` keeps `p_din[3:0]` (`RCV_ZOOM: gdc2_zoom <= p_din[3:0]`, the drawing
zoom) and drops the DISP nibble, which MAME applies by drawing each display line DISP+1 times
(`upd7220.cpp:1361`, :1861, :1902); NP2kai drops it too (`io/gdc_sub.c:317`, `& 15`). (d) VECTE
with FIGS type bit 4 (T) or several type bits: `pc9821_gdc2.sv` picks one figure by priority
(`f_ntype_w`), so T alone plots one dot; NP2kai runs every set type bit in turn (0x08 line, 0x10
T, 0x20 arc, 0x40 rectangle), T as a patterned D-dot run
(`io/gdc.c:211-225`, `io/gdc_sub.c:301`); MAME draws types 0/1/4/8 only
(`upd7220.cpp:1509-1520`); `todo/video/gdc-draw-replay.md`'s captures have no such rows. Software: none known; NP2kai
lacks (a)-(c), so a title tested on it does not depend on them. MAME's RESET comments name two
other PC-9801 titles (`upd7220.cpp:1225`, :1234: a BIOS-startup DMAW and a RESET without SYNC
reprogramming). **Capture needed (a, c, d):** a new probe `tools/hwprobe/gdcrdat/`, modelled on
`tools/hwprobe/gdcfig/` (a byte stream replayed through 0xA2/0xA0 with status waits; run on the
core first, then on the Xe10 with the SAME binary; raw output under `docs/probes/`). Section 1,
RDAT: GRCG off (`out 0x7C,0`), page 0, fill plane 0 (A800) from the CPU with 64 words whose
bytes are all distinct (low = 2i, high = 2i+1, i = 0..63) and log the fill; CSRW (0x49) to word
0x20 of that plane, ZOOM 0, FIGS (0x4C) with P1 = DIR (0..7), DC = n-1; then RDAT 0xA0 (word),
0xB0 (low), 0xB8 (high); after the command byte poll 0xA0 up to 65536 times per byte for status
bit 0, log (status before, polls until bit 0, byte read, status after) for DC = 0, 1, 2, 5, 6,
7; then CSRR (0xE0) and log EAD to see where the address ended, then the same with the pitch
word 0x28 and an unread tail (new command at once). Run it also with plane 1 (B000) holding a
different pattern. Section 2, RESET: queue a FIGD of a long pattern, then 0x00; send 0x09
followed by 8 SYNC bytes and CSRR/status; send 0x00 with 3 FIGS bytes already queued, then a
clean command, log the bytes CSRR returns; log status bit 6/5 and the picture (display blank?)
after 0x00 and 0x09 by eye. Section 3, ZOOM: fill the plane with a 16-line ruler (line n = a
distinct pattern), ZOOM 0x46 + 0x10, then 0x30, then 0x00; photograph the screen each time.
Section 4, VECTE: FIGS P1 = 0x10, 0x18, 0x28 (and 0x38) with DC/D set and a TEXTW pattern of
0xF0F0, FIGD; `gvdump` the plane (`gdcfig_gen.py` already emits FIGS/FIGD streams to extend).
Results: bit 0 seen with a byte stream in VRAM order (word i at EAD +/- stepped by DIR) means
the GDC queues VRAM words low/high with DATA READY, so the core's queue follows MAME; bytes that
never match VRAM (or bit 0 never set) mean the answer is a stale/other source and the core must
reproduce the captured bytes, not MAME's; display lines repeated 2 or 4 times means DISP is
honoured and the display path repeats each graphics line DISP+1 times, unchanged means close as
not honoured; a T row that draws a patterned run (or combined bits that draw both figures) means
NP2kai's behaviour is right, a single dot or one figure means the priority pick is the
hardware's, and the core stays. **Done when:** (RESET, WORK) a bench drives 0x00/0x01/0x09 into
the graphics GDC mid-FIGD and mid-parameter and expects the draw to end (status bit 3 clear, no
more VRAM writes), the FIFO to empty, the stale parameter bytes not to execute, and for 0x09 the
eight bytes to load as SYNC, with the draw end checked against GDCRESET RESET_DURING_DRAW and
the rest against MAME `upd7220.cpp:1214-1266` (EAD and MASK cleared there are MAME-only until
captured); fail-first against today's RTL. (RDAT, after capture) the GDC queues the captured
bytes and DATA READY per the new rows, with a bench whose expected bytes are the capture's over
the same VRAM fill. (ZOOM DISP, VECTE T) benches from the photographs and the plane dump, or the
item's part closed as not honoured with the capture committed.
