# The ARTIC counter restarts at a software reboot: hardware check.

- Status: **WORK**
- Theme: interrupts

On the Xe10 the ARTIC restarts at each reboot: after `RBOOT /Y` it reads the boot's own length at the next
boot's first AUTOEXEC command (`docs/probes/KIT1-XE10-BOOTLOG.TXT`). The core does the same at a 0x0534 write
(`tb_pc9821_artic_reboot`).

Not separated by the capture: whether the machine restarts it at the 0x0534 write or at `out 0xF0`, because
both ran. Software that depends on it: none known.

**Done when:** a BOOTLOG run on the core reads the boot's own length after `RBOOT /Y`.
