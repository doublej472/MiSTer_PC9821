# Bus-mouse IRQ13: rate, phase and pulse shape rest on references.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

`pc9821_mouse.sv` raises a one-cycle IRQ13 pulse per tick of its own timer while
the interrupt is enabled, restarts the timer whenever the enable rises
(`pc9821_mouse.sv:99-101` `wire tick_arm  = ~tick_armed && int_en;`) and pulses `irq_r` only on
a tick (`pc9821_mouse.sv:139-142` `irq_r <= tick_fire;`), at the rate the 0xBFDB write selects,
after NP2kai and MAME. No Xe10 capture times the line: its period, its phase against the enable
write, whether it is a pulse or a level held until a read, and whether a 0x7FD9-0x7FDF read
clears it. The calendar tick (`todo/capture-pending/irq15-line-masked.md`, `docs/dev/calendar.md`) is
the lesson here: the references'
timer model was wrong there in phase and in what a write restarts. Software: every mouse driver
in the game list (QMOUSE, MOUSE.COM) paces on IRQ13. **Xe10 test:** a new `/MOUSEI` section: IRQ13
masked, IF = 0, the rate set to each 0xBFDB value, the slave IRR bit 5 sampled
for 100 ms after the enable write (rises, falls and their ARTIC times), then a 0x7FD9 read at a
pending request and the IRR read again; the same binary on the core. **Done when:** the capture
is committed under `docs/probes/`, and a fail-first bench (extend `tb_pc9821_mouse`) asserts the
period, the first rise after the enable write and the pulse width or held level from its rows.
