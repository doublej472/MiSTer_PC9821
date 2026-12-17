# VSYNC IRQ2: a 0x64 write with the request latched while masked, and the first arm.

- Status: **CAPTURE-PENDING**
- Theme: interrupts

The core raises IR2 as one pulse at the VSYNC rise after each 0x64 write
(`pc9821_crtc.sv:683` `if (vsync_irq_arm) vsync_irq_armed <= 1'b1;`,
`pc9821_crtc.sv:687` `assign vsync_irq = vsync_rise & vsync_irq_armed;`, armed by
`pc9821_system.sv:350` `wire gdc_vsync_arm = device_io_wr && gdc_cs && (device_io_addr == 16'h0064);`),
and IR2 is outside the master's withdraw mask (`pc9821_interrupts.sv:65` `.WD_MASK(8'hC3)`), so a
0x64 write never withdraws a request the PIC latched while IR2 was masked. The Xe10 already
shows that without a re-arm the next edge gives nothing and that an arm written inside the
VSYNC pulse neither fires at once nor doubles (`docs/probes/VSYNC.TXT:150-152`, phases VA, VB,
VC; the handler re-arms before its EOI,
`tools/hwprobe/probe2/probe2.s:9241` `re-arm BEFORE the EOI`), as the core does. Open: (a)
whether a 0x64 write withdraws a request latched while IR2 is masked, and whether masked IRR
bit 2 holds or drops at the VSYNC fall; (b) the window row
`docs/probes/VSYNC.TXT:149` `window imr=79 readback=79 (bit2 clear -> IRQ2 unmasked) sync_irqs=0`:
`vs_arm_sync` (`tools/hwprobe/probe2/probe2.s:9355` `vs_arm_sync:`) arms 0x64 and waits for one
rising edge, where the core's rule gives one interrupt and the machine took none, though the
window's first frame then delivered. One reading fits every row: the machine samples the arm at
a VSYNC boundary, so an arm written in the active period fires one frame later than on the core.
No core run of `/VSYNC` is committed. Affected: every title that paces on INT 0Ah (Touhou 1-5;
OP.COM and CLABLOGO.EXE, which probe2 names), and a program that masks IR2 and writes 0x64 to
drop a stale request. **Xe10 test:** probe2 `/VSYNC` (`sec_vsync`): run the same PROBE2.COM on
the core and commit it, which answers (b)'s prediction; add phase VE (IMR bit 2 set, out 0x64,
poll 0xA0 bit 5 until it rises, read IRR under cli, write 0x64, read IRR at once and 20 us later,
then unmask and count deliveries over 1 ms and at the next edge), phase VG (masked and armed;
IRR at the edge, at the bit-5 fall and half a frame later) and a phase that arms at a known
line (in the active period, then inside the pulse) and logs which edge delivers (ARTIC against
the bit-5 rise); rows `VE maskwd irr_pre= irr_post= irr_20us= irqs_unmask= irqs_next=` and
`VG level irr=`, parsed by `tools/hwprobe/probe2/wipe_decode.py` with `--selftest` rows.
`/VSYNC` already carries phase VD (0x64 written before the EOI, the IRR read through OCW3
before and after it), which answers (a) once it runs on the Xe10.
**Done when:** both captures are committed and every difference is a fail-first row in
`tb_pc9821_pic` or a CRTC bench, with expected values from the Xe10 capture.
