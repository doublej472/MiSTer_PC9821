# First Queen: the Xe10 draws wrong tiles because of the i486 prefetch queue, not V30 opcodes.

- Status: **WORK**
- Theme: cpu

**Title.** First Queen (KSK, 1988), two self-booting 2HD disks of 26 × 256-byte sectors. The boot sector points
INT 5 and INT 6 at an IRET at 0:0100 and loads track 0 sectors 2-25 to 1000:0100 (the intro). The main program
runs at 3000:0100.

**On the Xe10** (owner's screenshots, 2026-12-21, not in the tree): ESC stops the game and holds the screen. In the
overworld, the lower halves of trees show a yellow and green floor pattern, and the castle floor and walls show other
tiles' patterns. CPU MODE Low changes nothing. The disks match the image sector for sector.

**Findings** (MAME 0.289, the Disk A/B image, scripted keys):

- **No V30-only instruction runs.** A `pc9801vm` (V30) trace from power-on through the intro, the castle hall, the
  walk out to the overworld and an ESC pause logged no `0F`-prefixed NEC instruction (TEST1 to BRKEM), no
  REPC/REPNC and no undefined opcode. On `pc9821` (486) no INT 0, 5, 6, 0Ch or 0Dh was taken over the same path.
  In the main program, `0F 1x` bytes occur only in data tables.
- **ESC is the game's pause.** 3000:03D4 reads key group 0 bit 0 (ESC) with INT 18h AH=04 and jumps to a loop at
  3000:9D82 that polls group 3 bit 4 (RETURN). On both MAME machines, RETURN resumes the game. The Xe10 is expected to
  do the same, but this has not been checked.
- **The tile damage is self-modifying code.** The tile loader at 3000:9828 picks the first sector to read by patching
  the imm16 of `ADD AX,imm16` at 3000:989E (`05 00 00`). For a block whose index mod 4 is 2, the store at 3000:9884,
  `MOV WORD CS:[989F],1` (`2E C7 06 9F 98 01 00`), lands 20 bytes ahead with no branch between. On the Intel486, "if
  the instruction was prefetched before the write, the old version of the instruction could be the one executed"
  (Intel SDM Vol. 3A, "Self-Modifying Code"). The CPU then adds 0, and the block's two sectors are read one sector
  too early. The V30's queue is 6 bytes (MAME `src/devices/cpu/nec/nec.cpp:149`
  `nec_common_device(mconfig, V30, tag, owner, clock, true, 6, 2, V30_TYPE, true)`), so it runs the new value. The
  V30 trace ran this store 25 times on the way to the overworld.
- **Reproduced.** MAME models no stale prefetch, so both machines draw correct tiles. With the store at 3000:9884
  replaced by NOPs on entry to 3000:0100, both draw the Xe10's damage: the same floor pattern, the same half-trees
  and the same red and yellow wall strips.
- **The core's CPU runs the new bytes.** A real-mode z486 program built on the vendored tree's `tb_protected_mode`
  patches an `ADD AX,imm16` from 20 to 60 bytes ahead, with no branch between. It runs the stored value at every
  distance, like the V30. So the core should draw First Queen correctly, unlike the Xe10.

**What a V30 option would cover** (none of it is needed by this title; references are MAME's NEC core):

- The `0F` set: TEST1/CLR1/SET1/NOT1 (`0F 10`-`1F`), ADD4S/SUB4S/CMP4S (`0F 20/22/26`), ROL4/ROR4 (`0F 28/2A`),
  INS/EXT (`0F 31/33/39/3B`), BRKEM (`0F FF`, the 8080 mode) (`necinstr.hxx:165` `OP( 0x0f, i_pre_nec  )`).
- REPNC/REPC prefixes `64`/`65` (`necinstr.hxx:413` `OP( 0x64, i_repnc    )`). `63`, `66`, `67` and `F1` run as
  no-ops with no trap (`necinstr.h:108` `&nec_common_device::i_invalid,      /* 0x66 */`), and `D6` is SETALC.
- AAM and AAD ignore their immediate and use base 10 (`necinstr.hxx:712`
  `OP( 0xd4, i_aam    ) { fetch(); Breg(AH) = Breg(AL) / 10;`).
- Shift and rotate counts from CL are not masked (`necinstr.hxx:682` `c=Breg(CL);`).
- PUSH SP pushes the decremented SP (`necinstr.hxx:363` with `necpriv.ipp:90`
  `#define PUSH(val) { Wreg(SP) -= 2;`).
- A 6-byte prefetch window for self-modifying code, as above.

**Decision (owner, 2026-12-21):** keep the core. It runs a store into prefetched code at once, which the V30 does
too. A V30 option and a model of the Intel486's stale prefetch window are not wanted. The difference is in
`docs/dev/known-differences.md`. The fork README's "Differences from the i486" gets the same line with the next fork
change.

**The check on the core.** `mister_regress.py` cannot run this disk: `--fdd0` builds a FAT manifest and the runner
boots a hard disk. Use the loader and the key tool on a card:

1. `MISTER_FDD0=fq-a-zreg.d88 MISTER_FDD1=fq-b-zreg.d88 tools/mister/mister_load.sh --no-image`, with zreg-named
   copies of Disk A and Disk B (a test core writes only zreg names). With no hard disk, the floppy boots.
2. Wait for the castle hall with the MENU window, about 200 s, or skip the intro with SPACE. Then
   `ztype.py '\n'` (TEAM SELECT START).
3. Walk out with the keypad, one key per step, for example `ztype.py --gap 160 '~k77;~k77;~k77;~k77;'` (6 = `77`,
   2 = `80`, 4 = `75`, 8 = `72`). On MAME's 486 these steps worked: 6 ×4, 2 ×60, 8 ×3, 4 ×17, 2 ×120. Taps can
   be lost, so check a screenshot (`echo screenshot > /dev/MiSTer_cmd`) after each leg. Answer
   "カーディック城に進みます。" with RETURN.
4. Screenshot the courtyard. It must show blue brick floor and whole trees. The Xe10 shows a yellow and green floor
   pattern and half-trees.
5. `ztype.py '~E'` (ESC), then 6 ×5: the hero must not move. Then RETURN, then 6 ×5: the hero must move.

**Music.** The game plays FM music only when memory switch 4 bit 3 (0xA3FEE, "expansion ROM at CC000") is set
(intro 1000:0ADE, main 3000:950A). On the Xe10, 2026-12-21: with SETUP's memory switch on initialise, POST resets
it to 00 and the game is silent; with keep, and the bit written through port 0x68 = 0x0D, it survives a warm
reboot and the music plays. ESC pauses and RETURN resumes on the Xe10 as on MAME.

6. With OSD **Memory switch** on Keep and switch 4 bit 3 set in the guest, the castle music plays.

**Done when:** steps 4 to 6 pass on the core, and the screenshots are checked by eye.
