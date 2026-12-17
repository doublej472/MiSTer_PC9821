# `0x043F` read-back encoding, and the writes that freeze the machine.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Core now: `pc9821_iobus.sv` answers `hit[HX_043F]: lane_rdata = 8'hC4;` for every value and
history (the write side decodes only the 0x2 nibble for the EMS window and the 0xE nibble for
the bank, `next_ems_state` / `next_bank_043f`); no bench pins a read other than the as-found
`C4`. Machine: the read is value-dependent but under-determined. `docs/probes/EMS.TXT` (probe2
sec_ems, writes with NO put-back between them): `20`,`20`, `80`,`82`,`C4` read back
`C4 C4 C5 C7 CB`; `docs/probes/SHADOWW.TXT` lists `043F=5A -> C8` (a written 5A and the read).
The kit-2 sweep `docs/probes/KIT2-XE10-RISKY-43F.TXT` (RISKY `/43F`, a put-back of `043F <- 20`,
`043D <- 02` after each row) read `20`/`21`/`24`/`25` -> `C4` and `22` -> `C5` (`R43F 22 C5 C5`,
line 9), each with the F8000 ROM window and the B0000 word unchanged and `C4` after the
put-back. So after a put-back the same value gives `C4`/`C5`, while the unrestored EMS.TXT chain
reaches `C7`/`CB`: the read may depend on the earlier writes (a latch of written bits), not only
the last value. Low nibble seen so far: 0x20->4, 0x22->5, 0x80->5, 0x82->7, 0xC4->B, 0x5A->8;
the rule is NOT known (no reference models a 0x043F read: NP2kai
`io/epsonio.c:51` `epsonio_o043f` is write-only (Epson bank-I/O enable), MAME `pc9801.cpp:813`
maps 0x043F write-only (`cbus_43f_bank_w`, :344-358) with `cbus_43f_bank_w` handling only `(data & 0xf0) == 0x20`, qemu
`pc98-mem.c:684-701` the 0x20/0xE0 writes). The writes `23` and, resumed, `26` froze the machine
(`ROW 43F 23` has no `R43F` line, `ROW 43F 26` is the file's last line); both needed a power
cycle (a video of the run shows only the step banner). The core never freezes
(`docs/probes/core/KIT2-CORE-RISKY-43F.TXT`); a freeze is not modelled. Affected software: none
known (firmware writes only 20/22/80/A0/C4/Ex, and the first-touch read is `C4`). **Xe10 test:**
run `tools/hwprobe/risky` `RISKY /43F /O <the kit-2 file>` again from plain DOS after a power
cycle. The sweep order is nibbles 2, 8, E, A, C, 0, 1, 3-7, 9, B, D, F (`risky.s` `ord43f`), and
the resume reads the last `ROW 43F vv` in the file and continues AFTER it, so 23 and 26 are
skipped automatically and the run starts at 27. Each further hang costs a power cycle and a
re-run with the same file; the file's last ROW is the hanging value. Record per row
`R43F vv r1 r2 f8w f8sum b0w | put-back read`. Then add and run a second section (a new
`/43FSEQ`, same file format) that repeats the EMS.TXT chain WITHOUT the put-back, reading 0x043F
after each write: `20 20 80 82 C4`, then `80 82 80`, `22 80 22`, `A0 80`, `E4`, `C4 C4`, and
each of 80/82/A0/C4 alone after a `20`, with `r1`,`r2` (twice-read) per step and a final
`043F <- 20`, `043D <- 02` put-back. Meaning: if the sequence reads differ from the same value
after a put-back, the read is a latch of written history (model a write-accumulated register);
if they match the sweep, the read is a pure function of the last write (tabulate it); a hang
value in the 8x/Ex/Ax/Cx nibbles changes the ordering risk for the rest and is reported as such.
The existing `/43F` evidence is weaker than its rows look: `risky.s`'s `rom_view` samples the
EMS window as the one word at B000:0000, which reads 0000 both in GVRAM and in the RAM page 0x22
maps there, so a bank switch is invisible (the core switches B0000 on 0x22 and its own capture
logs no change, `docs/probes/core/KIT2-CORE-RISKY-43F.TXT`); and "the write hung" covers the
whole cli section after the ROW line (the OUT, WBINVD, the reads, the 32 KiB F8000 sum and the
put-back), not the OUT alone (plausible). The new sweep writes a marker into B000:0000 and logs
the B0000 dword and a 64 KiB sum after the write and after the put-back, and records a step code
in a fixed text-VRAM cell so a hang names its step.
The committed RISKY capture's B0000 word is one word and cannot show an EMS bank switch, and the
23/26 freezes stopped between the ROW commit and the R43F line, which does not prove the write
froze the machine; RISKY `/43F` now sums B0000 and prints a step digit, so the rows are
re-captured.
**Done when:** the sweep and the sequence section have run on the machine and their captures are
committed under `docs/probes/`, the read-back rule (or the explicit table for the values taken,
hung values listed as not taken) is implemented in `pc9821_iobus.sv`, and a bench in
`tests/pc9821/` asserts every captured read (including the EMS.TXT chain `C4 C4 C5 C7 CB` and
`22 -> C5`) against the capture rows, failing on the constant `C4` before the change.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_mem.txt: io_mem.txt 'I/O 043Fh' lists the documented WRITE encodings and says READ is 'none': 001000n0 (20/22) = VRAM/EMS select at B0000;
