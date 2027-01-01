// Paces the PEGC packed bank as the Xe10 does when OSD CPU IO port timing is Xe10: a word load takes 600-790 ns and a store
// 135-183 (docs/probes/XE10X-XE10-RDLAT1.TXT PKR/PKW rows, XE10W-XE10-MIS2RUN1.TXT). The 0xF00000 aperture costs the
// same: docs/probes/XE10Y-XE10-RUN3-APER2.TXT:40 `R CELLS PAR_2PA`,
// docs/probes/XE10Y-XE10-RUN3-APER2.TXT:32 `R CELLS PAW_2PA`.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Parameter
//    SYS_CLOCK_HZ defaults to 0 and MUST be overridden > 0 (elaboration-guarded).
// 2. Handshake: combinational valid/ready pass-through gate (in_valid/in_ready <->
//    out_valid/out_ready). Caller MUST hold in_packed and in_write stable while
//    in_valid && !in_ready; timing_xe10 is sampled only when !in_valid || accept so a
//    held request never loses out_valid when timing mode toggles.
// 3. Latency & mode asymmetry:
//    - Non-packed (in_packed=0) or Fast mode (timing_xe10_q=0): 0-cycle transparent
//      pass-through.
//    - Packed Xe10 reads (!in_write && in_packed): pre-accept pacing — rd_armed loads
//      rd_left on presentation and stalls out_valid/in_ready until rd_left==0.
//      XE10_PK_CPU_CYC (18) fixed core round-trip cycles are subtracted from the table.
//    - Packed Xe10 writes (in_write && in_packed): post-accept pacing — first store
//      passes when st_left==0, then accept loads st_left to pace the following store.
// 4. Packing & valid ranges:
//    - xe10_mode: 0=24k/16c, 1=31k/16c, 2=31k/256c, 3=24k/256c.
//    - gfx_scan_on: 1 during active graphics scanlines, 0 during blanking.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pegc_xe10_pace #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       timing_xe10,
    input  wire       gfx_scan_on,
    input  wire [1:0] xe10_mode,
    input  wire       in_valid,
    input  wire       in_write,
    input  wire       in_packed,
    output wire       in_ready,
    output wire       out_valid,
    input  wire       out_ready
);
  import pc9821_xe10_timing_pkg::*;

  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sysclk
    pc9821_pegc_xe10_pace_requires_nonzero_sys_clock_hz bad_sysclk ();
  end endgenerate

  // Measured on the core: docs/probes/core/XE10X-CORE-h6-85942c3c-s3-FAST-RDLAT1.TXT:114-120, PKR_24O, 17.3-18.3
  // clocks.
  localparam integer XE10_PK_CPU_CYC = 18;
  localparam [63:0]  PK_MAX  = (64'(SYS_CLOCK_HZ) * 64'(XE10_PK_MAX_NS_X10) + 64'd5_000_000_000) /
                               64'd10_000_000_000;
  localparam integer PK_BITS = ($clog2(PK_MAX + 1) < 1) ? 1 : $clog2(PK_MAX + 1);

  reg        timing_xe10_q, gfx_scan_q;
  reg  [1:0] mode_q;
  wire [2:0] pk_sel = {mode_q, 1'b0} + {2'b00, gfx_scan_q};
  wire [2*PK_BITS-1:0] pk_ld;
  genvar pc;
  generate
    for (pc = 0; pc < 2; pc = pc + 1) begin : g_pk_row
      localparam integer BASE = XE10_PK_RD + XE10_PER_CLASS * pc;
      localparam integer SUBI = (pc == 0) ? (XE10_PK_CPU_CYC + 1) : 1;
      localparam [63:0]  SUB  = 64'(SUBI);
      wire [XE10_PER_CLASS*16-1:0] e;
      genvar pe;
      for (pe = 0; pe < XE10_PER_CLASS; pe = pe + 1) begin : g_e
        localparam [63:0] C = (64'(SYS_CLOCK_HZ) * {48'd0, XE10_NS_X10[16 * (BASE + pe) +: 16]} + 64'd5_000_000_000) / 64'd10_000_000_000;
        assign e[16 * pe +: 16] = 16'((C > SUB) ? (C - SUB) : 64'd0);
      end
      reg [PK_BITS-1:0] ld;
      always @(posedge clk) ld <= PK_BITS'(e[16 * pk_sel +: 16]);
      assign pk_ld[PK_BITS * pc +: PK_BITS] = ld;
    end
  endgenerate

  reg  [PK_BITS-1:0] st_left;
  reg  [PK_BITS-1:0] rd_left;
  reg                rd_armed;
  wire priced  = timing_xe10_q && in_packed;
  wire rd_pres = in_valid && !in_write && in_packed;
  wire pass    = !priced || (in_write ? (st_left == {PK_BITS{1'b0}})
                                      : (rd_armed && (rd_left == {PK_BITS{1'b0}})));
  assign out_valid = in_valid && pass;
  assign in_ready  = out_ready && pass;
  wire accept      = in_valid && in_ready;

  always @(posedge clk) begin
    if (reset) begin
      timing_xe10_q <= 1'b0;
      gfx_scan_q    <= 1'b0;
      mode_q        <= 2'd0;
      st_left       <= {PK_BITS{1'b0}};
      rd_left       <= {PK_BITS{1'b0}};
      rd_armed      <= 1'b0;
    end else begin
      // A held request keeps its price.
      if (!in_valid || accept) timing_xe10_q <= timing_xe10;
      gfx_scan_q    <= gfx_scan_on;
      mode_q        <= xe10_mode;
      if (accept && in_write && in_packed && timing_xe10_q) st_left <= pk_ld[PK_BITS +: PK_BITS];
      else if (st_left != {PK_BITS{1'b0}})                  st_left <= st_left - 1'b1;
      if (accept || !rd_pres)              rd_armed <= 1'b0;
      else if (!rd_armed && timing_xe10_q) rd_armed <= 1'b1;
      if (rd_pres && !rd_armed && !accept)    rd_left <= pk_ld[0 +: PK_BITS];
      else if (rd_left != {PK_BITS{1'b0}})    rd_left <= rd_left - 1'b1;
    end
  end

  // synthesis translate_off
  reg       sim_held_q;
  reg [1:0] sim_attr_q;
  always @(posedge clk) begin
    if (reset) begin
      sim_held_q <= 1'b0;
      sim_attr_q <= 2'd0;
    end else begin
      if (sim_held_q && in_valid && ({in_packed, in_write} != sim_attr_q))
        $fatal(1, "pc9821_pegc_xe10_pace: in_packed/in_write changed while in_valid held without in_ready");
      sim_held_q <= in_valid && !in_ready;
      if (in_valid && !in_ready) sim_attr_q <= {in_packed, in_write};
    end
  end
  // synthesis translate_on
endmodule

`default_nettype wire
