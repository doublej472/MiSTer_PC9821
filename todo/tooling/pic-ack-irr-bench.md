# No PIC bench fails when an acknowledge leaves IRR set.

- Status: **WORK**
- Theme: tooling

The mutant `ir_clr = 0` in `src/pc9821/interrupts/pc9821_pic.sv` (an INTA that never clears the
request it acknowledges) survives `tb_pc9821_interrupts`. The 8259A resets the acknowledged IRR
bit on the first INTA (MAME `pic8259.cpp`, `m_irr &= ~mask;`, as `pc9821_inta_bridge.sv` cites).
**Plan:** run the mutant against the PIC's own benches (`tb_pc9821_pic`, `tb_pc9821_pic_cmd`,
`tb_pc9821_pic_ref`, `tb_pc9821_pic_equiv`); if none fails, add a check that reads IRR (OCW3
read-IRR) after an acknowledge of an edge-triggered request and expects the bit clear, with the
expected value from the reference. **Done when:** a bench in the battery fails on the mutant
(proved with `tools/testing/mutate_bench.py`) and passes on the tree.
