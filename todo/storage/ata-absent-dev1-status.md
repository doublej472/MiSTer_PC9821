# A status read with the absent device 1 selected clears device 0's request.

- Status: **WORK**
- Theme: storage

`pc9821_ata.sv`'s 0x064E read clears `irq_pend` on `live_if && !irq_disable` without looking at
the drive select. NP2kai resets the IRQ only when the selected drive exists (`cbus/ideio.c`
`getidedrv`, `ideio_i64e`), and MAME only `if (device_selected())` (`atahle.cpp:628-631`), so
device 0's request comes back when it is reselected. Reached by a slave probe (DEV=1, read
status) while a device-0 command is pending. **Done when:** the clear needs device 0 selected,
with a fail-first row in `tb_pc9821_ata`.
