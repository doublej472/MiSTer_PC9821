# FIGD with A and L set draws the arc on the Xe10; the core draws the line.

- Status: **CAPTURE-PENDING**
- Theme: video

**Settled and followed** (`docs/probes/LNX-XE10-GDCGC.TXT`, batch XL0; `tb_pc9821_gdc2_raw_xe10`): a GC line
counts by D1 and ends when its count is 0 (D1 = 0, or D1 = -2 from an odd D, draws until a RESET), the lines
after the first are D2 long, DM's sign picks the side the area grows to, FIGD with GC alone draws one GC line, and
RESET's C/R parameter byte sets the draw pitch (P_38; SYNC 0E/0F's is not captured). `docs/dev/gdc.md` states
the rules. Two parts rest on one row
each: DM = 0 against DM = 3FFF (the sign bit and "DM = 0" are not told apart), and the slanted turn's side.

**Open: the figure-type order.** Kit 15 (`XE15O /VECTI`, `docs/probes/KIT15-XE10-VECTI.TXT`) T28_K and T38_K
(P1 28 and 38: A with L, DC 31, D 3FE1, D2 3FC2, D1 0, DM 3FFF, FIGD) end with no dot after 32 diagonal moves
(EAD 076D6: 32 x 38 words plus 2); T18_K (GC and L) runs the line. The arc rule of `docs/dev/gdc.md` gives 32
diagonal steps for those parameters (D + D1 < 0 at every step), and DM = 3FFF writes no arc dot, so FIGD takes A
before L. The core tests L, then A, R and GC (`pc9821_gdc2.sv:347` `f_ntype_w`) and draws T28 and T38 as lines.
A guest sending FIGD with P1 28 or 38 is not known.

**Open: the firmware's arcs and D2.** The arc takes D1 as sent (`docs/probes/LNX-XE10-GDCRAW.TXT`
RAW_ARC_02, RAW_ARC_03), but those rows and their _DS rows decide alike with the D2 sent and with 2D, so the
core takes D2 as 2D. NP2kai's INT 18h sends D2 = (r - 1) >> 1 (`bios/bios18.c:906` `data >>= 1;`) and draws a
circle from D alone; `tb_pc9821_gdc2_figure` holds the core to that circle. The machine's own INT 18h arc
parameters are not captured. Two captures settle D2: the bytes the firmware's circle call writes to 0xA2, and
a GDCRAW arc row whose D2 differs from 2D enough to change a step's decision.

**Open: rectangle DM against D.** A rectangle's odd sides after the first count from DM in the core. Every
captured rectangle (GDCDRAW.CSV `RECT_*`, `docs/probes/LNX-XE10-GDCRAW.TXT` RAW_RECT_01-03) has DM = D, and
RAW_RECT_02 and 03 never end their first side, so no row tells DM from D; MAME and NP2kai take D. A RAW_RECT row
with DC 3 and DM other than D settles it, and a SYNC 0E/0F row with a C/R byte other than PITCH settles SYNC's
draw pitch.

**Not run:** kit 16's ST (FIFO FULL after the figure command; kit 15 read 0A where the core reads 0C or 04) and RN
(steps against time, the 1.407 us step period kit 15 fitted), which time the GDC and do not fit the Linux runner,
and A_DM0.

**Xe10 test:** none needed for the order: T28_K and T38_K are the reference. For ST and RN, a DOS row in XE16P.

**Done when:** FIGD takes A before L with a `tb_pc9821_gdc2_raw_xe10` or `tb_pc9821_gdc2_figure_xe10` row built
from T28_K, and ST and RN are run or recorded as not worth a row.
