// Generic stereo MAC FIR / polyphase filter engine backed by a single M10K delay RAM and an
// external synchronous coefficient ROM.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; resetless — internal delay RAM, state,
//      pointers, `busy`, `done`, and held outputs power up to `0`. Elaboration-guarded parameters:
//      `1 <= TAPS <= 252`, `1 <= STRIDE <= 8`, `SHIFT >= 1`, `SHIFT + OW - 1 < DW + 17`,
//      `1 <= RAM_AW <= 8` with `(1 << RAM_AW) >= TAPS`, `1 <= COEF_AW <= 12`,
//      `0 <= CMIRROR <= 2047` with `CMIRROR < (1 << COEF_AW)`, `DW >= 1`, `OW >= 1`,
//      `SERIAL != 0` requires `HOLD_OUT != 0`, `MIRROR == 0` requires
//      `STRIDE * (TAPS - 1) + (STRIDE - 1) <= CMIRROR`, and `MIRROR != 0` requires
//      `2 * CMIRROR >= STRIDE * TAPS - 1`.
//   2. Handshake:
//      - Delay write (`wr_en`, `wr_addr`, `wr_l`, `wr_r`): synchronous write on `clk`; caller owns
//        ring pointer `wr_addr` and must avoid writing the exact `tap_addr` actively read on the
//        same cycle (or rely on old-data read-during-write semantics).
//      - Run control (`start`, `start_addr`, `phase`, `busy`, `done`): 1-cycle `start` strobe
//        queues a run (1-deep pending slot while `busy == 1`; a second `start` while a run is
//        already pending triggers sim-only `$fatal`). `phase` must be `< STRIDE` on `start`
//        (checked by sim-only `$fatal`). `done` pulses for 1 `clk` when the run finishes.
//      - Coefficient ROM (`coef_addr`, `coef_data`): EXACT 1-`clk` synchronous read latency
//        (`coef_data` on cycle `t+1` must correspond to `coef_addr` presented on cycle `t`).
//   3. Latency / mode asymmetry:
//      - `SERIAL == 0` (parallel L/R): active run takes `TAPS + 3` `clk` cycles; sustained
//        start spacing is `TAPS + 4` cycles (including the 1-cycle idle launch of `pend`), and
//        single-run latency from `start` while idle to `done` is `TAPS + 4` cycles (`start`
//        latches `pend` on edge 0, launches `st <= 1, cyc <= 1` on edge 1, and asserts `done`
//        at `cyc == TAPS + 3` on edge `TAPS + 4`).
//      - `SERIAL == 1` (single-multiplier L then R, requires `HOLD_OUT != 0`): active run takes
//        `2 * (TAPS + 3)` `clk` cycles; sustained start spacing is `2 * (TAPS + 3) + 1` cycles,
//        and single-run latency from `start` while idle to `done` is `2 * (TAPS + 3) + 1` cycles.
//      - `HOLD_OUT == 1`: `out_l`/`out_r` are registered and held across runs.
//      - `HOLD_OUT == 0`: `out_l`/`out_r` are combinational from the accumulators and valid ONLY
//        on the single `done` cycle (and `SERIAL` must be `0`).
//   4. Packing / valid ranges:
//      - Delay-RAM tap order: a run launched with `start_addr` consumes `TAPS` samples in
//        descending ring order `ram[start_addr]`, `ram[start_addr - 1]`, ...,
//        `ram[start_addr - (TAPS - 1)]` modulo `2^RAM_AW` (`start_addr` is the newest sample).
//      - Coefficient indexing: tap `k = 1..TAPS` forms `idx = STRIDE * (k - 1) + phase` and
//        drives `coef_addr = (MIRROR != 0 && idx > CMIRROR) ? (2 * CMIRROR - idx) : idx`.
//      - `wr_l`/`wr_r` are signed `DW`-bit, `coef_data` is signed 18-bit, `phase[2:0]` is
//        unsigned `< STRIDE`, and `out_l`/`out_r` are signed `OW`-bit (rounded with
//        `+2^(SHIFT-1)` and shifted right by `SHIFT`; saturated to signed `OW`-bit rails when
//        `SAT != 0`, asserted non-overflowing by sim-only `$fatal` when `SAT == 0`).
//      - Accumulator range precondition: `acc_l`/`acc_r` are signed `ACCW = DW + 18` bits with no
//        internal clamping; callers must bound `|wr_l/r|`, `|coef_data|`, and tap energy so every
//        partial sum `2^(SHIFT-1) + sum_{k=1..m} (sample_k * coef_k)` stays within
//        `[-2^(ACCW-1), +2^(ACCW-1) - 1]` (enforced by 64-bit sim-only `$fatal`, assuming
//        `DW <= 46` / `ACCW <= 64`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_audio_fir_engine #(
    parameter integer TAPS    = 19,
    parameter integer STRIDE  = 1,
    parameter integer RAM_AW  = 5,
    parameter integer CMIRROR = 9,
    parameter integer COEF_AW = 4,
    parameter integer SHIFT   = 17,
    parameter integer DW      = 20,
    parameter integer OW      = 20,
    parameter integer HOLD_OUT = 1,
    parameter integer SAT      = 1,
    parameter integer MIRROR   = 1,
    parameter integer SERIAL   = 0     // 1: one multiplier, the left run then the right (HOLD_OUT 1)
)(
    input  wire                    clk,

    input  wire                    wr_en,
    input  wire [RAM_AW-1:0]       wr_addr,
    input  wire signed [DW-1:0]    wr_l,
    input  wire signed [DW-1:0]    wr_r,

    input  wire                    start,
    input  wire [RAM_AW-1:0]       start_addr,
    input  wire [2:0]              phase,

    output wire [COEF_AW-1:0]      coef_addr,
    input  wire signed [17:0]      coef_data,

    output wire                    busy,
    output wire                    done,
    output wire signed [OW-1:0]    out_l,
    output wire signed [OW-1:0]    out_r
);

  localparam integer ACCW         = DW + 18;
  localparam integer SAFE_TAPS    = (TAPS >= 1 && TAPS <= 252) ? TAPS : 1;
  localparam integer SAFE_STRIDE  = (STRIDE >= 1 && STRIDE <= 8) ? STRIDE : 1;
  localparam integer SAFE_RAM_AW  = (RAM_AW >= 1 && RAM_AW <= 8) ? RAM_AW : 1;
  localparam integer SAFE_COEF_AW = (COEF_AW >= 1 && COEF_AW <= 12) ? COEF_AW : 1;
  localparam integer SAFE_SHIFT   = (SHIFT >= 1) ? SHIFT : 1;
  localparam integer SAFE_DW      = (DW >= 1) ? DW : 1;
  localparam integer SAFE_OW      = (OW >= 1) ? OW : 1;
  localparam integer SAFE_ACCW    = SAFE_DW + 18;

  generate
    if (TAPS < 1 || TAPS > 252) begin : g_bad_taps
      pc9821_audio_fir_engine_requires_taps_1_to_252 u_err ();
    end
    if (STRIDE < 1 || STRIDE > 8) begin : g_bad_stride
      pc9821_audio_fir_engine_requires_stride_1_to_8 u_err ();
    end
    if (SHIFT < 1) begin : g_bad_shift
      pc9821_audio_fir_engine_requires_shift_ge_1 u_err ();
    end
    if (SHIFT + OW - 1 >= ACCW - 1) begin : g_bad_osb
      pc9821_audio_fir_engine_requires_shift_plus_ow_lt_accw u_err ();
    end
    if (RAM_AW < 1 || RAM_AW > 8 || (1 << SAFE_RAM_AW) < SAFE_TAPS) begin : g_bad_ram_aw
      pc9821_audio_fir_engine_requires_ram_aw_1_to_8_and_depth_ge_taps u_err ();
    end
    if (COEF_AW < 1 || COEF_AW > 12) begin : g_bad_coef_aw
      pc9821_audio_fir_engine_requires_coef_aw_1_to_12 u_err ();
    end
    if (CMIRROR < 0 || CMIRROR > 2047 || CMIRROR >= (1 << SAFE_COEF_AW)) begin : g_bad_cmirror
      pc9821_audio_fir_engine_requires_valid_cmirror u_err ();
    end
    if (DW < 1 || OW < 1) begin : g_bad_width
      pc9821_audio_fir_engine_requires_dw_ow_ge_1 u_err ();
    end
    if (SERIAL != 0 && HOLD_OUT == 0) begin : g_serial_hold
      pc9821_audio_fir_engine_serial_needs_hold_out serial_hold ();
    end
    if (MIRROR == 0 && (SAFE_STRIDE * (SAFE_TAPS - 1) + (SAFE_STRIDE - 1)) > CMIRROR) begin : g_no_mirror
      pc9821_audio_fir_engine_mirror0_needs_every_tap_below_cmirror no_mirror ();
    end
    if (MIRROR != 0 && (2 * CMIRROR < SAFE_STRIDE * SAFE_TAPS - 1)) begin : g_bad_mirror_range
      pc9821_audio_fir_engine_mirror_needs_2x_cmirror_ge_max_idx bad_mirror ();
    end
  endgenerate

  (* ramstyle = "M10K" *) reg [2*DW-1:0] ram [0:(1<<SAFE_RAM_AW)-1];

  integer i;
  initial begin
    for (i = 0; i < (1<<SAFE_RAM_AW); i = i + 1) begin
      ram[i] = '0;
    end
  end

  /* verilator lint_off PROCASSINIT */
  reg [RAM_AW-1:0] base = 0;
  reg [1:0]        st   = 0;
  reg [7:0]        cyc  = 0;
  reg [2:0]        ph   = 0;

  reg              ch        = 0;
  reg              pend      = 0;
  reg [RAM_AW-1:0] pend_addr = 0;
  reg [2:0]        pend_ph   = 0;
  reg              busy_q    = 1'b0;
  reg              done_q    = 1'b0;
  /* verilator lint_on PROCASSINIT */

  assign busy = busy_q;
  assign done = done_q;

  wire [RAM_AW-1:0] tap_addr = base - (cyc[RAM_AW-1:0] - 1'b1);

  localparam [11:0] STRIDE_W = 12'(SAFE_STRIDE);
  localparam [11:0] MID_W    = 12'(CMIRROR);
  wire [11:0] kk   = {4'b0, cyc} - 12'd1;
  wire [11:0] idx  = (STRIDE_W * kk) + {9'b0, ph};
  /* verilator lint_off UNUSEDSIGNAL */
  wire [11:0] midx = (MIRROR != 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;
  /* verilator lint_on UNUSEDSIGNAL */
  assign coef_addr = midx[COEF_AW-1:0];

  reg signed [DW-1:0] q_l, q_r;
  // synthesis translate_off
  always @(posedge clk)
    if (start && ({29'd0, phase} >= STRIDE))
      $fatal(1, "pc9821_audio_fir_engine: run started at phase %0d >= STRIDE %0d", phase, STRIDE);
  // synthesis translate_on
  reg signed [ACCW-1:0] acc_l, acc_r;

  localparam integer RAW_OSB = SAFE_SHIFT + SAFE_OW - 1;
  localparam integer OSB     = (RAW_OSB < SAFE_ACCW - 1) ? RAW_OSB : (SAFE_ACCW - 2);
  localparam integer OVW     = SAFE_ACCW - 1 - OSB;
  localparam signed [SAFE_OW-1:0] RAIL_HI = (SAFE_OW > 1) ? ((SAFE_OW'(1) << (SAFE_OW - 1)) - SAFE_OW'(1)) : '0;
  localparam signed [SAFE_OW-1:0] RAIL_LO = SAFE_OW'(1) << (SAFE_OW - 1);
  localparam [ACCW-1:0] ROUND = ACCW'(1) << (SAFE_SHIFT - 1);
  /* verilator lint_off UNUSEDSIGNAL */  // read only where SAT is set
  wire ovf_l = (acc_l[ACCW-1:OSB+1] != {OVW{acc_l[OSB]}});
  wire ovf_r = (acc_r[ACCW-1:OSB+1] != {OVW{acc_r[OSB]}});
  /* verilator lint_on UNUSEDSIGNAL */
  wire signed [OW-1:0] y_l = (SAT != 0 && ovf_l) ? (acc_l[ACCW-1] ? RAIL_LO : RAIL_HI) : acc_l[OSB -: OW];
  wire signed [OW-1:0] y_r = (SAT != 0 && ovf_r) ? (acc_r[ACCW-1] ? RAIL_LO : RAIL_HI) : acc_r[OSB -: OW];

  // synthesis translate_off
  // Coefficients and input ranges keep the sums inside +/- 2^(ACCW-1).
  localparam longint ACC_LIM = 64'sd1 <<< (SAFE_ACCW - 1);
  wire signed [63:0] acc_nl = (acc_ld ? $signed(64'(ROUND)) : 64'(acc_l)) + 64'(pm_l);
  wire signed [63:0] acc_nr = (acc_ld ? $signed(64'(ROUND)) : 64'(acc_r)) + 64'(pm_r);
  always @(posedge clk) begin
    if (acc_go && (acc_nl >= ACC_LIM || acc_nl < -ACC_LIM || acc_nr >= ACC_LIM || acc_nr < -ACC_LIM))
      $fatal(1, "pc9821_audio_fir_engine: accumulator %0d/%0d past %0d bits", acc_nl, acc_nr, ACCW);
    if (SAT == 0 && st == 2'd1 && cyc == 8'(SAFE_TAPS + 3) && (ovf_l || (SERIAL == 0 && ovf_r)))
      $fatal(1, "pc9821_audio_fir_engine: output word past %0d bits", OW);
  end
  // synthesis translate_on

  /* verilator lint_off PROCASSINIT */
  reg signed [OW-1:0] out_l_q = '0;
  reg signed [OW-1:0] out_r_q = '0;
  /* verilator lint_on PROCASSINIT */
  assign out_l = (HOLD_OUT != 0) ? out_l_q : y_l;
  assign out_r = (HOLD_OUT != 0) ? out_r_q : y_r;

  wire signed [DW-1:0]  q_m  = (SERIAL != 0 && ch) ? q_r : q_l;
  wire signed [DW+17:0] pm_l = q_m * coef_data;
  wire signed [DW+17:0] pm_r = q_r * coef_data;

  wire acc_go = (st == 2'd1) && (cyc >= 8'd2) && (cyc <= 8'(SAFE_TAPS + 1));
  wire acc_ld = (cyc == 8'd2);
  always @(posedge clk)
    if (acc_go) begin
      acc_l <= (acc_ld ? ROUND : acc_l) + ACCW'(pm_l);
      acc_r <= (acc_ld ? ROUND : acc_r) + ACCW'(pm_r);
    end

  always @(posedge clk) begin
    done_q <= 1'b0;

    if (wr_en)
      ram[wr_addr] <= {wr_r, wr_l};

    {q_r, q_l} <= ram[tap_addr];

    case (st)
      2'd0: begin
        if (pend) begin
          base   <= pend_addr;
          ph     <= pend_ph;
          cyc    <= 8'd1;
          st     <= 2'd1;
          busy_q <= 1'b1;
        end
        if (start) begin
          pend_addr <= start_addr;
          pend_ph   <= phase;
        end
        // R2: single next-state expression for pend in idle (launching clears old pend; start sets new pend).
        pend <= start;
      end
      2'd1: begin
        // Active run takes (TAPS+3) cycles in parallel mode, 2*(TAPS+3) in serial mode (+1 idle launch).
        if (start) begin
          // synthesis translate_off
          if (pend)
            $fatal(1, "pc9821_audio_fir_engine: start arrived while a pending run was already queued");
          // synthesis translate_on
          pend      <= 1'b1;
          pend_addr <= start_addr;
          pend_ph   <= phase;
        end
        if (cyc == 8'(SAFE_TAPS + 3) && SERIAL != 0 && !ch) begin
          out_l_q <= y_l;
          ch      <= 1'b1;
          cyc     <= 8'd1;
        end
        else if (cyc == 8'(SAFE_TAPS + 3)) begin
          if (SERIAL != 0) begin
            out_r_q <= y_l;
            ch      <= 1'b0;
          end
          else if (HOLD_OUT != 0) begin
            out_l_q <= y_l;
            out_r_q <= y_r;
          end
          done_q <= 1'b1;
          busy_q <= 1'b0;
          st     <= 2'd0;
        end
        else cyc <= cyc + 8'd1;
      end
      default: st <= 2'd0;
    endcase
  end

endmodule

`default_nettype wire
