# What a software reboot resets on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

After the 0x534 reboot every field `RBOOT` logs reads as cold on the Xe10 (`docs/probes/RBOOT-XE10.TXT`:
`063C=FC 1E8E=FE F8E8F=00 05 B8`); memory switch 5 goes back to 01 when set to initialise
(`docs/probes/XE10CFG-XE10-P6INIT.TXT`, `docs/probes/XE10CFG-XE10-P6INITR.TXT`); port 0x31 reads F3 again
(`docs/probes/XE10CFG-XE10-CFGRB.TXT`). POST rewrites all of these, so this does not tell a reset from a
rewrite. The OPNA and the PCM attenuation are reset, as measured (`docs/probes/XAUD-XE10-decode.txt`, FRESH2
`PAF db=-90.258`; `tb_pc9821_pcm86_reboot`). The ARTIC restart is `todo/interrupts/artic-reboot.md`.

**Unmeasured, and kept by the core across a reboot:** 0xA460 bit 0 (`sound_extend`), `ems_state` (0x043F),
`sys16m_en_q`, `sdip_ctrl` (0x8F1F), `system_port_c` (0x35), the 0x436, 0x439 and 0x63F latches, the 0x6C
border, 0x9A8 and 0x989x. **Unmeasured, and reset with the PCM:** the FIFO, its IRQ12, the select-000 volume,
0xA468 and 0xA46A.

**Xe10 test:** extend `tools/hwprobe/rboot/rboot.s`, core first, same binary.

- `/S` (under cli, with BEFORE saved and SET read back) also moves 0x35, the 0x043F EMS nibble, 0x6C, 0xA460,
  0xA468 and 0xA46A, writes 0x8F1F <- C0, and leaves a PCM tone playing with its IRQ pending.
- `/R` prints the same reads as AFTER, the FIFO status, and plays a tone without writing 0xA466 (recorded).

AFTER = BEFORE: reset or rewritten by POST. AFTER = SET: the reboot and POST both leave it.

**Done when:** both captures are committed; each latch that differs is reset, or left alone, in the core's
0x534 arm with a fail-first bench; and a userdisk run at Boot order Auto prints the Xe10's `RB AFTER` line.
