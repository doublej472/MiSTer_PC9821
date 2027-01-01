// CPU-vs-DMA arbiter wrapping the PEGC register block (pc9821_pegc).
//
// Port-group contract:
// 1. Clock/Reset:
//    - Single clock clk, active-high synchronous reset.
//    - Reset clears dma_owns (peg_dma_q=0, CPU-owned), bank_a=4'd0, bank_b=4'd0,
//      plane_mode=1'b0, vram_en=1'b0, cpu_dout=32'd0, cpu/dma ready/resp_valid=1'b0,
//      and returns u_pegc to S_IDLE (idle=1'b1).
// 2. Handshake & caller obligations:
//    - CPU port (`cpu_req`/`cpu_write`/`cpu_line_read`/`cpu_addr`/`cpu_din`/`cpu_be` ->
//      `cpu_ready`/`cpu_resp_valid`/`cpu_dout`) and DMA port (`dma_valid`/`dma_write`/`dma_addr`/
//      `dma_din`/`dma_be` -> `dma_ready`/`dma_resp_valid`, sharing `cpu_dout`) share `u_pegc`.
//    - `cpu_req` and `dma_valid` are HELD LEVELS that must stay asserted until their respective
//      1-cycle `cpu_ready`/`dma_ready` accept pulse (a 1-cycle non-owner pulse at idle only flips
//      `peg_dma_q` and is dropped if released before `u_pegc` accepts).
//    - Arbitration & owner switching: when both `cpu_req` and `dma_valid` assert at idle, the
//      current `peg_dma_q` owner wins; owner switching occurs only when `idle && !peg_req` (no
//      mid-transaction preemption).
//    - Late write sampling: `u_pegc` latches `*_write`/`*_line_read`/`*_addr` at `S_IDLE` accept,
//      then samples `*_din` and `*_be` one cycle later on the `*_ready` edge (`S_ACCEPT`); callers
//      MUST hold `*_din` and `*_be` stable from `*_req`/`*_valid` through the `*_ready` edge.
//    - Mandatory turnaround release: every transaction ends with a 1-cycle `S_HOLD` turnaround
//      before returning to `S_IDLE`; callers MUST deassert `*_req`/`*_valid` after `*_ready` so a
//      stale request is not re-accepted.
//    - Status/register outputs:
//      * `bank_a[3:0]`: `0xA8000` window bank select (`0xE0004[3:0]`, reset `4'd0`).
//      * `bank_b[3:0]`: `0xB0000` window bank select (`0xE0006[3:0]`, reset `4'd0`).
//      * `plane_mode`: `0xE0100` bit 0 (`1`=plane mode, `0`=packed mode, reset `1'b0`).
//      * `vram_en`: `0xE0102` bit 0 (`1`=`0xF00000` 512 KiB aperture enabled, reset `1'b0`).
//      * `idle`: combinational (`u_pegc` in `S_IDLE`, reset `1'b1`).
//      * `dma_owns`: registered owner latch `peg_dma_q` (`1`=DMA owns `u_pegc`, `0`=CPU owns, reset `1'b0`).
// 3. Latency & mode asymmetry:
//    - Same-owner transaction (`peg_dma_q` already matches the requesting port at `idle`):
//      * Write (`*_write=1`): `*_ready` at cycle +2, returns to `idle` at cycle +3; no `*_resp_valid`.
//      * Single read (`*_write=0`, `line_read=0`): `*_ready` at cycle +2, 1-cycle `*_resp_valid` +
//        `cpu_dout` at cycle +3, returns to `idle` at cycle +4.
//      * CPU 4-beat line read (`cpu_write=0`, `cpu_line_read=1`): `cpu_ready` at cycle +2, 4
//        consecutive `cpu_resp_valid` beats for `{addr[14:4], 2'd0..2'd3, 2'b00}` at cycles
//        +4..+7, returns to `idle` at cycle +8.
//    - Owner-switch turnaround (+1 cycle): when `peg_dma_q` must flip (`idle && !peg_req`),
//      `u_pegc` sees `cpu_valid=0` on the switch edge and accepts one cycle later:
//      * Write: `*_ready` at cycle +3, `idle` at cycle +4.
//      * Single read: `*_ready` at cycle +3, `*_resp_valid` at cycle +4, `idle` at cycle +5.
//      * CPU 4-beat line read: `cpu_ready` at cycle +3, 4 beats at cycles +5..+8, `idle` at +9.
//    - DMA transactions never issue line reads (`cpu_line_read` forced to 0 when `dma_owns=1`).
//    - Write takes priority over `cpu_line_read` when both are asserted.
// 4. Packing & valid ranges:
//    - cpu_addr[14:0] and dma_addr[14:0] are byte offsets inside the 32 KiB 0xE0000-0xE7FFF PEGC
//      register window (aligned down to dword via & 15'h7FFC); *_be[3:0] are little-endian byte
//      enables.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pegc_arb (
    input  wire        clk,
    input  wire        reset,

    input  wire        cpu_req,
    input  wire        cpu_write,
    input  wire        cpu_line_read,
    input  wire [14:0] cpu_addr,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    output wire        cpu_ready,
    output wire        cpu_resp_valid,
    output wire [31:0] cpu_dout,

    input  wire        dma_valid,
    input  wire        dma_write,
    input  wire [14:0] dma_addr,
    input  wire [31:0] dma_din,
    input  wire [3:0]  dma_be,
    output wire        dma_ready,
    output wire        dma_resp_valid,

    output wire [3:0]  bank_a,
    output wire [3:0]  bank_b,
    output wire        plane_mode,
    output wire        vram_en,
    output wire        idle,
    output wire        dma_owns
);

  reg  peg_dma_q;
  wire peg_rdy, peg_rv;
  wire peg_req = peg_dma_q ? dma_valid : cpu_req;

  always @(posedge clk) begin
    if (reset)                    peg_dma_q <= 1'b0;
    else if (idle && !peg_req)    peg_dma_q <= dma_valid;
  end

  assign cpu_ready      = peg_rdy && !peg_dma_q;
  assign cpu_resp_valid = peg_rv  && !peg_dma_q;
  assign dma_ready      = peg_rdy &&  peg_dma_q;
  assign dma_resp_valid = peg_rv  &&  peg_dma_q;
  assign dma_owns       = peg_dma_q;

  pc9821_pegc u_pegc (
      .clk(clk), .reset(reset),
      .cpu_valid(peg_req),
      .cpu_write(peg_dma_q ? dma_write : cpu_write),
      .cpu_line_read(peg_dma_q ? 1'b0 : cpu_line_read),
      .cpu_addr(peg_dma_q ? dma_addr : cpu_addr),
      .cpu_din(peg_dma_q ? dma_din : cpu_din),
      .cpu_be(peg_dma_q ? dma_be : cpu_be),
      .cpu_dout(cpu_dout),
      .cpu_ready(peg_rdy), .cpu_resp_valid(peg_rv),
      .bank_a(bank_a), .bank_b(bank_b),
      .plane_mode(plane_mode), .vram_en(vram_en),
      .idle(idle)
  );

endmodule

`default_nettype wire
