# What a software reboot resets on the Xe10.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

**NEEDS RE-VERIFICATION** (the core side; the
Xe10 side needs one more capture for the latches below). The machine's answer is captured
(`docs/probes/RBOOT-XE10.TXT`, `RBOOT /S` then `/R`): with 0x063C, 0x1E8E and a 0xF8E90 marker
moved, the 0x534 reboot came back to DOS by itself and every field read as cold
(`063C=FC 1E8E=FE F8E8F=00 05 B8`); memory switch 5 written A1 before it read 01 after it
(memory switch = initialise, `XE10CFG-XE10-P6INIT/P6INITR.TXT`); port 0x31, moved to 12 by a
0x851E write, read F3 again (`XE10CFG-XE10-CFGRB.TXT`). POST rewrites all of these, so the
capture cannot tell a reset from a rewrite. The core's 0x534 write arm
(`pc9821_iobus.sv:1858-1871` `hit[HX_0534]: if (lane_wdata[0]) begin`,
`hit[HX_0534]: if (lane_wdata[0]) begin cpu_reset_req <= 1'b1; a20_enable <= 1'b0; top_bank <= BANK_ITF; ... pci_d8_select <= 8'hFC; win0_sel <= 8'h08; ... top_shadow_en <= 1'b0; soft_reboot <= 1'b1;`)
resets only A20, the top bank, the ROM and RAM gates, the D8 select, the windows and the top
shadow. By that RTL the core gives the same AFTER line, but the core's own `RBOOT /S` -> `/R`
run has not reached `/R`. The ARTIC counter's restart at a reboot is measured and is `todo/interrupts/artic-reboot.md`.
The sound board is a second gap: the 0x534 reboot resets the OPNA, as measured
(`pc9821_system.sv:939` `.clk(clk_sys), .reset(rst_q[R_OPNA] || !cpu_run || soft_reboot),`),
and the -86 PCM, as measured for its select-101 attenuation (`docs/probes/XAUD-XE10-decode.txt`
FRESH2 `PAF db=-90.258`: 0xA466 left at A8 plays at F after `RBOOT /Y`; `tb_pc9821_pcm86_reboot`;
`pc9821_system.sv:1011` `.clk(clk_sys), .reset(rst_q[R_PCM] || !cpu_run || board_spb || soft_reboot),`),
but not `sound_extend`, the 0xA460 bit 0 latch (`pc9821_iobus.sv:1585` `sound_extend <= 1'b0;`,
in the power-up reset only), which survives a reboot on the core; the PCM FIFO, its IRQ12
request, the select-000 volume and the 0xA468/0xA46A settings take the PCM's reset with the
attenuation, and nothing measures them or 0xA460 across a reboot on the Xe10. Left to POST in the core and unmeasured on the Xe10 across a
reboot: `ems_state` (`pc9821_iobus.sv:1532` `ems_state <= 2'd0;` resets it only at power-up;
written through 0x043F), `sys16m_en_q` (:1570 `sys16m_en_q <= 1'b1;`), `sdip_ctrl` (0x8F1F,
:1566 `sdip_ctrl <= 8'd0;`), `system_port_c` (port 0x35, :1544 `system_port_c <= 8'hB8;`,
written :1686 `hit[HX_0035]: system_port_c <= lane_wdata;`), the 0x436/0x439/0x63F configuration
latches, the 0x6C border (`border_6c`) and the 0x9A8 select and 0x989x latch; no bench reads
them across a 0x534 write. **Xe10 test (extend `tools/hwprobe/rboot/rboot.s`, whose `/S` set
today is 053D 043F 0461 0463 063C 1E8E 0432 0642 074C 0534 and 0xF8E8F-0xF8E91):** add to the
set the reads of 0x0035, 0x8F1F and 0x006C, and in `/S` (under cli, before the WIN.COM stub,
after BEFORE is saved and with SET read back and restored like the other latches) move 0x0035 (a
write whose read-back differs from BEFORE), the 0x043F EMS nibble (the same write XE10CFG uses)
and 0x006C (border), write 0x8F1F 0xC0 and leave it so across the reboot; `/R` appends the same
reads as AFTER. Also add 0xA460, 0xA466 (by its effect: a PCM tone after the reboot with no
0xA466 write, recorded), 0xA468, 0xA46A and the FIFO's fill (0xA468 status bits) to the set, a
PCM tone left playing with its IRQ pending across the reboot. Run on the core first, then on the Xe10, same binary. A field AFTER = BEFORE on
the Xe10 means reset or rewritten by POST, to be matched; a field AFTER = SET means the 0x534
path and POST both leave it alone, and the core's 0x534 arm must leave it too. Where the core's
AFTER differs from the Xe10's, reset that latch in the 0x534 arm (or stop resetting it), with a
fail-first bench. **Done when:** a userdisk-tier run at Boot order Auto prints an AFTER line
equal to BEFORE (expected values: the `RB BEFORE` and `RB AFTER` lines of
`docs/probes/RBOOT-XE10.TXT`, not the core), and a core run of the extended
RBOOT that moves `ems_state`, the 0x8F1F control and port 0x35 before the reboot reads them back
after it, compared with the Xe10 capture (a latch the machine shows cold is reset in the 0x534
arm with a fail-first bench; 0xA460 takes the reboot reset if the Xe10 shows it cold).
