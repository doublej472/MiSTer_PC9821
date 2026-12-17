# Interface-range contracts: audit every datapath that relies on its driver's range.

- Status: **WORK**
- Theme: tooling

[`docs/dev/policies.md`](../../docs/dev/policies.md#the-rules-that-bind-every-change), "Interfaces state
what they accept": a module is correct over its ports' full range or declares a narrower accepted
range, held by a simulation assertion, a producer-side proof and (where cheap) a fix that makes it
correct for its whole input range. The audio chain is done
([`docs/dev/pc9821-port-status.md`](../../docs/dev/pc9821-port-status.md#audio-interface-ranges):
`pc9821_pcm86_dac`, `pc9821_snd86_analog`, `pc9821_audio_interp` and its CD phase from `cdda`,
`pc9821_audio_mix`/`pc9821_audio_volume`, `pc9821_audio_out`, `pc9821_audio_fir_engine`;
`tools/formal/check_fir_acc_bound.py`, `tools/formal/check_cd_phase_range.py`). **Plan:** merge the work in hand (branch
`lane/contracts-all` carries contracts and proofs for the seven families below) and apply the rule to
every other datapath that carries a width with headroom or relies on its driver to stay in range,
one module family per lane, each with the declared range at its ports, the assertion and the proof:

- the SDRAM requester bridges and arbiter (burst lengths, address and byte-enable ranges each
  requester may present, `src/memory/`);
- the GDC, EGC and GRCG address and pattern arithmetic (draw counters, the EGC shifter's bit
  address and length, plane and window offsets);
- the PIT, DMA and FDC counters (count and terminal-count widths, the DMA address/count carry at
  the 64 KiB and 16 MiB edges, FDC sector and track ranges);
- the CRTC and video geometry (GDC SYNC parameters into the raster counters, scanout and line
  doubler indexes, the PEGC scan addresses);
- the I/O bus decode (the port ranges each device claims against `pc9821_ports_pkg`);
- the MPU queues (depths and counts, `pc9821_mpu`);
- the CD path beyond the phase (the `cdda` ring's fill count, the ATAPI byte counts and the MSF
  converter).

The work suits formal methods: the modules are small and well
defined, and once each interface states its range, a range proof is a property over one module.
Proof tools: yosys `sat -prove` for combinational ranges and `sat -tempinduct` for register
invariants over the real text (as `tools/formal/check_cd_phase_range.py`, `tools/formal/check_*_inv.py` and
`tools/equiv/` do), arithmetic bounds read from the RTL as
`tools/formal/check_fir_acc_bound.py` does, and SymbiYosys (`sby`) if it is added for the larger
induction depths. **Done when:** each family above has its declared ranges, assertions and a
proof in the gate, or a recorded finding that its ports' full range is already correct.
