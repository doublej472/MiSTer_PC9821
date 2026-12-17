# ATA: a mount-state change of the active drive while a transfer is in flight.

- Status: **WORK**
- Theme: storage

`src/pc9821/storage/pc9821_ata.sv`'s mount latch
(`if (!swap_now) begin mounted_seen <= mounted; if (mounted != mounted_seen) begin if (!act_bank) begin if (xfer_state == X_IDLE) begin status_reg <= mounted ? ATA_READY : 8'd0; error_reg <= mounted ? 8'h01 : 8'd0;`,
and its `mounted1_seen` twin just below) advances `mounted_seen` unconditionally, so an eject
that lands while the engine is busy (`xfer_state != X_IDLE`) is never applied. STATUS and ERROR
keep the transfer's end state (an abort's 0x51/ERROR, or the PIO phase's DRQ status until the
last word) instead of reading 0/0 as after an idle eject. A 0->1 edge cannot land mid-transfer
with the drive absent, but an eject followed by a remount inside the engine's wait for a block
(`X_WAIT_BLOCK`) skips the reload `READY`/`01` the same way. **What a guest sees.** Reads of
0x0640-0x064E return 0xFF whenever the live drive is unmounted
(`!device_present && io_addr >= 16'h0640 && io_addr <= 16'h064E`), so STATUS at 0x064E and ERROR
at 0x0642 hide the stale value. It shows only through the alternate status 0x074C
(`16'h074C: io_dout = slave_sel ? 8'h00 : status_reg`), which is outside that mask, and through
the task file after a remount. The disk-change reset (`pc9821_disk_change_reset`, an
`img_mounted` strobe of slot 0 (HDD), or of slot 3 (HDD2, `img_mounted[3]` on the
`hdd1_mounted` input) with `ide_bank1_hdd`; `ata_mounted1` is 0 without
it) restarts the machine within about a frame of either edge and reloads
`mounted_seen <= mounted`, so the window is the guest's reads of 0x074C between the eject and
that reset. No title is known to depend on it. **Expected value.** No capture covers a disk
removed mid-transfer and NP2kai has no live HDD eject (its drive type is fixed at attach); the
rule is the core's idle-eject one (STATUS and ERROR 0/0). NP2kai answers 0xFF at 0x074C for an
absent drive (`ideio_i74c`, `cbus/ideio.c:1444-1457`, via `getidedrv()` returning NULL,
`cbus/ideio.c:50-62`), the same as the 0xFF the core gives 0x0640-0x064E; whether an
idle-ejected live drive should read 0xFF rather than 0x00 at 0x074C is a separate question this
item does not decide. **Fix.** Hold the edge: a pending flag (set on the edge while
`xfer_state != X_IDLE`, one clear-on-use register, the single-cycle event discipline of
`docs/CONTRIBUTING.md`) applied on the engine's return to `X_IDLE`, for both banks, with the
idle-bank branch unchanged. A pending eject followed by a pending remount applies the last state
only. **Done when:** a fail-first bench on the real `pc9821_ata` (the
`tb_pc9821_ata_eject_abort` host model, or a direct `mounted` drive as in
`tb_pc9821_ata_conform`) drops `mounted` during a PIO READ SECTORS (DRQ high, before the last
word) and reads 0x074C = 0x00 and ERROR 0x00 after the transfer ends (bank 1 likewise), and a
second case drops and raises `mounted` during `X_WAIT_BLOCK` and expects STATUS 0x50 and ERROR
0x01 at the end; the expected values are the idle-eject rule above (stated in the bench as a
design rule, not a hardware fact). Or the window is shown unreachable (the reset's latency
against the guest's first 0x074C read).

**The interrupt side of the same edge: an HDD2 eject with its request pending.** When bank 1's
image goes away, `pc9821_ata.sv` swaps its `irq_pend` into `idle_irq`, which only a status read
on a live interface, a swap back or a reset clears, and a held IRQ9 hides every later IDE
completion's edge. Today an HDD2 eject with IDE bank 1 = `HDD` restarts the machine
(`pc9821_disk_change_reset`), and the reset clears `idle_irq`, so no shipped setting reaches it;
it matters if that restart is ever removed. NP2kai sets the IRR per completion, so a removed
drive cannot block another (`cbus/ideio.c:216-226`). This part is done when a swap to an absent
interface drops its pending request, with a fail-first row in `tb_pc9821_ata`.
