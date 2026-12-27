# No battery check pins which INTA strobe feeds the interrupt path.

- Status: **WORK**
- Theme: memory

`pc9821_system.sv` must give `pc9821_interrupts` the CPU's own strobe (`zc_inta`), not `z_inta`, the copy that
the bus bridge masks while an accept is held. With `z_inta` there, the INTA bridge's taken flag would clear
during a held accept, and the INTA would be answered twice: the PIC acknowledged twice, a wrong or spurious
vector. Any interrupt taken at a CPU Speed below Full would be exposed. The wiring is right today, but only
`tb_pc9821_throttle` crosses it, and that tier is outside `tools/bench.py --all`.

**Done when:** `tools/check/check_cpu_domain.py` requires the `.cpu_inta` of `pc9821_interrupts` to be the
z486's `inta` net and to depend on neither `z_inta` nor the bridge's `p_inta`; its `--selftest` plants
`.cpu_inta(z_inta)` and rejects it; one run of `tests/pc9821/run_throttle.sh` on the same mutant also fails;
and the docstring names that tier as the behavioural half.
