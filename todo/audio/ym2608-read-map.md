# YM2608: the lost-interrupt state of the kit-1 YM29 run.

- Status: **CAPTURE-PENDING**
- Theme: audio

In one Xe10 run (`docs/probes/KIT1-XE10-YM29.TXT`, after OPNAPRO and PEGCRD in the same boot) the first Timer
A window took one interrupt, whose handler read status 7C (`IRQ v29=1F n=1 st_end=01 st_isr=7C`). Every later
window took none (`n=0`) while the polled flag kept rising (`flags=21`). A fresh-boot run took 21 per window
(`docs/probes/YM29B-XE10.TXT`), and so does the core in the kit-1 order
(`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-YM29.TXT`).

**Hypothesis:** IRQ12 is a level OR of the timer and ADPCM-B flags into an edge-triggered 8259, so a held flag
lets one entry through and no later edge. `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT` (RN29, RO29) shows that
behaviour, and the core has it. OPNAPRO's last open 0x18C read shows BRDY set
(`docs/probes/KIT1-XE10-OPNA.TXT`, STATUS3), so a flag it left is the candidate. Unknown: which program leaves
it, why `BASE st=00` shows none, and why the core does not reproduce it. NP2kai, MAME and ymfm do not model
it.

**Xe10 test** (`tools/hwprobe/ym29`, v4; one program per fresh boot, then YM29: none, OPNAPRO, PEGCRD, OPNAPRO
then PEGCRD; core first):

1. Before the windows, with IR12 masked and 0xA460 bit 0 set for the moment: read 0x188, 0x18C and the slave
   IRR eight times over about 10 ms.
2. Reset every flag (0x27 <- 30, 0x110 <- 80) and read again; then start a timer and check that it sets IRR
   bit 4. The IRR shows only edges since the last acknowledge, not the level.
3. Per window, log `n`, `st_isr` and `ir4`.

If the loss follows OPNAPRO with bit 3 set and the flag reset restores the entries, an ADPCM-B flag held the
line. If it repeats with the line low, bisect the other steps. If it never repeats, run the whole kit-1 list.

**Done when:** the program and the flag are known, and a fail-first bench replays that port sequence and
expects one entry, then none, with the timer flag rising.
