# ATA: a mount-state change of the active drive while a transfer is in flight.

- Status: **WORK**
- Theme: storage

The mount latch in `pc9821_ata.sv` takes the new state even when the engine is busy (`xfer_state` not
`X_IDLE`), but then skips the STATUS and ERROR update. After an eject in mid-transfer both keep the transfer's
end values instead of 0/0; an eject and remount inside `X_WAIT_BLOCK` skips the reload of 50/01.

**What a guest sees:** only 0x074C, since 0x0640-0x064E read FF without a drive, and the task file after a
remount. `pc9821_disk_change_reset` restarts the machine within about a frame of either edge, so the window is
short. No title is known to depend on it. No capture or reference covers it: NP2kai has no live eject, and
answers FF at 0x074C for an absent drive (`cbus/ideio.c:1444-1457`). The expected value is the core's own
idle-eject rule.

**A second gap, behind the same reset:** when bank 1's image goes away with its request pending, the request
stays in `idle_irq` and holds IRQ9, which hides later completions. The restart clears it today, so it matters
only if that restart is removed. NP2kai raises the IRR per completion (`cbus/ideio.c:216-226`).

**Fix:** a pending flag, set by the edge while busy and applied on the return to `X_IDLE` (the last state
wins), for both banks; and a swap to an absent interface drops its request.

It closes when the window is shown unreachable (the reset against the first 0x074C read), or when a fail-first
bench shows:

- `mounted` dropped during a PIO READ SECTORS: 0x074C = 00 and ERROR 00 after the transfer, on both banks;
- `mounted` dropped and raised in `X_WAIT_BLOCK`: STATUS 50, ERROR 01;
- the HDD2 request dropped (`tb_pc9821_ata`).

**Done when:** either of the two is in the tree.
