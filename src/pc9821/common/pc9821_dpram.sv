// Portable true dual-port synchronous RAM (M10K inference with optional power-up byte init runs).
//
// Port-group contract:
//   1. Clock / reset: independent clocks `clock_a` (Port A) and `clock_b` (Port B). Resetless:
//      memory contents are uninitialized at power-up when `INIT_EN == 0` and `INIT2_EN == 0` (and
//      outside the initialized byte runs when enabled); `q_a` and `q_b` have no reset.
//   2. Handshake: synchronous memory ports with no backpressure. Port A is always active on every
//      `clock_a` posedge (write when `wren_a`, read otherwise). Port B is active when `wren_b || en_b`:
//      `wren_b` overrides `en_b` (writes even when `en_b == 0`); when `!wren_b && !en_b`, `q_b` holds
//      its previous value.
//   3. Latency / mode asymmetry: 1-cycle registered reads (`q_a`/`q_b` update on the posedge following
//      address presentation). Same-port write-through updates `q_a`/`q_b` with the newly written word
//      on the write edge. Cross-port same-address read/write collision is undefined (`no_rw_check`).
//   4. Packing / valid ranges: `AW >= 1`, `DW >= 1`, `0 <= DEPTH <= (1 << AW)` (`DEPTH == 0` selects
//      full `1 << AW` words). When `INIT_EN != 0` or `INIT2_EN != 0`: `DW == 8`, `0 <= INIT_LEN <= 32`
//      (`0 <= INIT2_LEN <= 32`), `0 <= INIT_OFFSET <= RAM_DEPTH - INIT_LEN` (and likewise for
//      `INIT2_*`, elaboration-guarded); `INIT_BYTES`/`INIT2_BYTES` are packed little-endian
//      (`byte i = INIT_BYTES[i*8 +: 8]`); if `INIT` and `INIT2` ranges overlap, `INIT2` overwrites
//      `INIT`. When `DEPTH != 0`, active addresses (`address_a` every `clock_a`; `address_b` when
//      `wren_b || en_b`) must be `< DEPTH` (enforced in simulation).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_dpram #(
    parameter AW = 14,
    parameter DW = 8,
    parameter integer DEPTH = 0,
    parameter         INIT_EN     = 1'b0,
    parameter [255:0] INIT_BYTES  = 256'h0,
    parameter integer INIT_LEN     = 32,
    parameter         INIT_OFFSET  = 0,
    parameter         INIT2_EN     = 1'b0,
    parameter [255:0] INIT2_BYTES  = 256'h0,
    parameter integer INIT2_LEN    = 32,
    parameter         INIT2_OFFSET = 0
) (
    input  wire          clock_a,
    input  wire [AW-1:0] address_a,
    input  wire [DW-1:0] data_a,
    input  wire          wren_a,
    output reg  [DW-1:0] q_a,

    input  wire          clock_b,
    input  wire          en_b,
    input  wire [AW-1:0] address_b,
    input  wire [DW-1:0] data_b,
    input  wire          wren_b,
    output reg  [DW-1:0] q_b
);

  localparam integer SAFE_AW   = (AW >= 1) ? AW : 1;
  localparam integer RAM_DEPTH = ((DEPTH > 0) && (DEPTH <= (1 << SAFE_AW))) ? DEPTH : (1 << SAFE_AW);

  /* verilator lint_off WIDTHEXPAND */  // INIT_OFFSET / INIT2_OFFSET width varies per caller
  localparam integer INIT_OFF_I  = INIT_OFFSET;
  localparam integer INIT2_OFF_I = INIT2_OFFSET;
  generate
    if ((AW < 1) || (DW < 1)) begin : g_bad_geom
      pc9821_dpram_requires_aw_dw_ge_1 bad_geom ();
    end
    if ((DEPTH < 0) || (DEPTH > (1 << SAFE_AW))) begin : g_bad_depth
      pc9821_dpram_depth_out_of_range bad_depth ();
    end
    if (INIT_EN && ((DW != 8) || (INIT_LEN < 0) || (INIT_LEN > 32) ||
                    (INIT_OFF_I < 0) || (INIT_OFF_I > (RAM_DEPTH - INIT_LEN)))) begin : g_bad_init
      pc9821_dpram_bad_init_params bad_init ();
    end
    if (INIT2_EN && ((DW != 8) || (INIT2_LEN < 0) || (INIT2_LEN > 32) ||
                     (INIT2_OFF_I < 0) || (INIT2_OFF_I > (RAM_DEPTH - INIT2_LEN)))) begin : g_bad_init2
      pc9821_dpram_bad_init2_params bad_init2 ();
    end
  endgenerate
  /* verilator lint_on WIDTHEXPAND */

  (* ramstyle = "M10K, no_rw_check" *) reg [DW-1:0] ram[0:RAM_DEPTH-1];

  integer init_i;
  initial begin
    if (INIT_EN) begin
      for (init_i = 0; init_i < INIT_LEN; init_i = init_i + 1)
        /* verilator lint_off WIDTHEXPAND */
        ram[INIT_OFFSET + init_i] = INIT_BYTES[init_i*8 +: 8];
      /* verilator lint_on WIDTHEXPAND */
    end
    if (INIT2_EN) begin
      for (init_i = 0; init_i < INIT2_LEN; init_i = init_i + 1)
        /* verilator lint_off WIDTHEXPAND */
        ram[INIT2_OFFSET + init_i] = INIT2_BYTES[init_i*8 +: 8];
      /* verilator lint_on WIDTHEXPAND */
    end
  end

  always @(posedge clock_a) begin
    if (wren_a) begin
      ram[address_a] <= data_a;
      q_a <= data_a;
    end else begin
      q_a <= ram[address_a];
    end
  end

  always @(posedge clock_b) begin
    if (wren_b) begin
      ram[address_b] <= data_b;
      q_b <= data_b;
    end else if (en_b) begin
      q_b <= ram[address_b];
    end
  end

  // synthesis translate_off
  generate
    if (DEPTH != 0) begin : g_depth_bounds_chk
      always @(posedge clock_a) begin
        if ({1'b0, address_a} >= RAM_DEPTH[AW:0])
          $fatal(1, "pc9821_dpram %m: port A address %0d >= DEPTH %0d", address_a, DEPTH);
      end
      always @(posedge clock_b) begin
        if ((wren_b || en_b) && ({1'b0, address_b} >= RAM_DEPTH[AW:0]))
          $fatal(1, "pc9821_dpram %m: port B address %0d >= DEPTH %0d", address_b, DEPTH);
      end
    end
  endgenerate
  // synthesis translate_on

endmodule

`default_nettype wire
