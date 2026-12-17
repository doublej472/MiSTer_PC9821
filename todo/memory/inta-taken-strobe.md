# INTA bridge: no battery bench pins the taken flag's CPU-side strobe.

- Status: **WORK**
- Theme: memory

`pc9821_cpu_bus_bridge.sv` (`assign p_inta = c_inta && !acc_pend;`) drops the platform INTA
while an accept is held for a disabled CPU cycle. `pc9821_system.sv` feeds the interrupt path
the CPU's own strobe, not that masked copy
(`.cpu_intr(z_intr), .cpu_inta(zc_inta), .cpu_inta_din(inta_din)` on the `pc9821_interrupts`
instance; `z_inta` is the bridge's `.p_inta` output; it drives the `inta_count` counter
and `gfx_irq_pulse` and masks the memory and I/O requests,
`cpu_mem_valid = z_valid && !z_io && !z_inta` and the iobus
`.cpu_valid(z_valid && z_io && !z_inta)`). `pc9821_interrupts.sv` passes the port to `pc9821_inta_bridge.sv`, whose
`inta_responded <= cpu_inta && (inta_responded | inta_arm)` follows the held strobe, so a
throttled accept wait answers it once. With `z_inta` on that port the flag would clear during
the held accept (`p_inta` low) and re-arm: the INTA would be answered twice (a second
`cpu_inta_ready`, the PIC acknowledged twice, a wrong vector or a spurious one). `pc9821_inta_bridge.sv`'s
`ifdef VERILATOR` `$error` checks (R5/R6, R8) catch this only in a simulation that crosses a
throttled INTA through the whole system. What is missing is a proof in the battery.
`tb_pc9821_inta_bridge` (TB_PC9821_INTA_BRIDGE) drives the bridge alone, with its own
`cpu_inta`, so it cannot see which signal the system connects; the only bench that crosses a
throttled INTA through `pc9821_system`, `tb_pc9821_throttle`, is an integrated tier outside
`tools/bench.py --all`. No hardware fact is involved (the 486 INTA cycle is a CPU-bus level held
for the whole CPU cycle). Affected software: any interrupt taken at CPU Speed below Full while
the bridge holds an accept (every guest, since IRQ0/IRQ1/IRQ2 are INTA cycles); none known
broken today. **Done when:** `tools/check/check_cpu_domain.py` gains a rule: the `pc9821_interrupts`
instance's `.cpu_inta` is driven by the z486 instance's own `inta` net (`zc_inta`, the net on
the z486 `.inta(...)` port) and by neither `z_inta` nor any net that depends on the bridge's
`p_inta` (the rule checks only that connection, so `z_inta`'s request masks stay legal) (use the file's `find_inst`, `wire_rhs` and `depends_on`); `--selftest` plants the
mutant `.cpu_inta(zc_inta)` -> `.cpu_inta(z_inta)` in a temp copy of `pc9821_system.sv` (as the
`nmi-driven` case does) and the check must reject it, passing the unmutated tree. Fail-first
proof: run the mutant against the new rule and show exit 1 (and, once, run
`tests/pc9821/run_throttle.sh` on the same mutant to show the integrated tier's `$error` or
guest result also fails, so the static rule is tied to the behaviour). The expected value is the
protocol in `pc9821_inta_bridge.sv`'s header (one answer per asserted CPU strobe) and the z486
`inta` level semantics, not our RTL's behaviour. Update the `check_cpu_domain.py` docstring item
list and name `tb_pc9821_throttle` as the behavioural half.
