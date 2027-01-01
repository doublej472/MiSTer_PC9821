// Shares the GVRAM port between the CPU and the GDC draw engine. GDC stores take the CPU's GRCG/EGC path (NP2kai
// io/gdc_pset.c); the ITF's GVRAM test at BANK4@0xFA70F needs it.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Parameter
//    STARVE_LIMIT (default 15, >= 1, elaboration-guarded) bounds consecutive CPU
//    accepts while gdc_valid waits.
// 2. Handshake:
//    - cpu_*: combinational pass-through to gvr_* when !gdc_own; stalled while
//      gdc_own=1. Receives gvr_resp_valid and gvr_line_word_valid when !resp_gdc_q.
//    - gdc_*: latched into vq_* when granted (gdc_own<=1). GDC MUST hold gdc_valid
//      and all operands stable from grant through gdc_ready, then drop gdc_valid
//      while owning the port; ownership persists through gdc_resp_valid on reads
//      and releases on gvr_ready on writes. GDC has no line_read or tcr (forced 0).
//    - gvr_*: single-owner valid/ready downstream port with MAX_OUTSTANDING_READS=1
//      and MIN_RESP_LATENCY=1 (single 1-bit resp_gdc_q owner tag). Downstream MUST
//      NOT assert gvr_ready for a second read, line fill, or opposite-owner request
//      while a prior read or 4-beat line fill is still outstanding, except on the
//      exact R4 coincident gvr_resp_valid cycle completing the prior single read
//      (enforced via sim-only $fatal).
// 3. Latency & mode asymmetry:
//    - 0-cycle combinational pass-through for cpu_ready, gdc_ready, cpu_resp_valid,
//      gdc_resp_valid, cpu_line_word_valid, and response data; active-high gate_*
//      control outputs (gvr_gate_tcr forced 0 during GDC visits).
//    - CPU has priority until cpu_streak reaches STARVE_LIMIT, when GDC is granted
//      on the gvr_ready edge.
//    - GDC writes release gdc_own on gvr_ready; GDC reads hold gdc_own through
//      gvr_resp_valid && resp_gdc_q.
//    - gvr_din_z[3:0] / gvr_din_f[3:0]: per-byte == 8'h00 and == 8'hFF flags of
//      gvr_din (pre-registered for GDC visits, combinational for CPU).
// 4. Packing & valid ranges:
//    - cpu_plane/gdc_plane/gvr_plane: 2-bit plane index 0..3; *_offset: 15-bit byte
//      offset within 32 KiB plane; *_be: 4-bit byte enables.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gvram_share #(
    parameter integer STARVE_LIMIT = 15
) (
    input wire clk,
    input wire reset,

    input  wire        cpu_req,
    input  wire        cpu_write,
    input  wire        cpu_line_read,
    input  wire        cpu_page,
    input  wire  [1:0] cpu_plane,
    input  wire [14:0] cpu_offset,
    input  wire [31:0] cpu_din,
    input  wire  [3:0] cpu_be,

    input  wire        gate_egc,
    input  wire        gate_grcg,
    input  wire        gate_tcr,

    output wire        cpu_ready,
    output wire        cpu_resp_valid,
    output wire [31:0] cpu_dout,
    output wire        cpu_line_word_valid,
    output wire [31:0] cpu_line_word,
    output wire        gdc_own,

    input  wire        gdc_valid,
    input  wire        gdc_write,
    input  wire        gdc_route_egc,
    input  wire        gdc_route_grcg,
    input  wire        gdc_page,
    input  wire  [1:0] gdc_plane,
    input  wire [14:0] gdc_offset,
    input  wire [31:0] gdc_din,
    input  wire  [3:0] gdc_be,
    output wire        gdc_ready,
    output wire        gdc_resp_valid,
    output wire [31:0] gdc_rdata,

    output wire        gvr_valid,
    output wire        gvr_write,
    output wire        gvr_line_read,
    output wire        gvr_page,
    output wire  [1:0] gvr_plane,
    output wire [14:0] gvr_offset,
    output wire [31:0] gvr_din,
    output wire  [3:0] gvr_din_z,
    output wire  [3:0] gvr_din_f,
    output wire  [3:0] gvr_be,
    output wire        gvr_gate_egc,
    output wire        gvr_gate_grcg,
    output wire        gvr_gate_tcr,
    input  wire        gvr_ready,
    input  wire        gvr_resp_valid,
    input  wire [31:0] gvr_dout,
    input  wire        gvr_line_word_valid,
    input  wire [31:0] gvr_line_word
);

  generate if (STARVE_LIMIT < 1) begin : g_bad_starve_limit
    pc9821_gvram_share_requires_positive_starve_limit bad_starve_limit ();
  end endgenerate

  // Downstream gvr_* read-response contract (resp_gdc_q is a single 1-bit owner tag).
  localparam integer MAX_OUTSTANDING_READS = 1;
  localparam integer MIN_RESP_LATENCY      = 1;
  localparam integer STREAK_W = ($clog2(STARVE_LIMIT + 1) < 1) ? 1 : $clog2(STARVE_LIMIT + 1);

  reg gdc_own_q;
  reg resp_gdc_q;
  reg visit_taken_q;
  reg [STREAK_W-1:0] cpu_streak;

  function automatic [3:0] bytes_00(input [31:0] d);
    bytes_00 = {(d[31:24] == 8'h00), (d[23:16] == 8'h00), (d[15:8] == 8'h00), (d[7:0] == 8'h00)};
  endfunction
  function automatic [3:0] bytes_ff(input [31:0] d);
    bytes_ff = {(d[31:24] == 8'hFF), (d[23:16] == 8'hFF), (d[15:8] == 8'hFF), (d[7:0] == 8'hFF)};
  endfunction

  wire gdc_starved = (cpu_streak == STREAK_W'(STARVE_LIMIT));
  wire grant = gdc_valid && !gdc_own_q && (!cpu_req || (gdc_starved && gvr_ready));

  reg        vq_valid, vq_write, vq_route_egc, vq_route_grcg, vq_page;
  reg  [1:0] vq_plane;
  reg [14:0] vq_offset;
  reg [31:0] vq_din;
  reg  [3:0] vq_din_z, vq_din_f, vq_be;
  always @(posedge clk) begin
    if (reset) vq_valid <= 1'b0;
    else if (grant) vq_valid <= 1'b1;
    else if (gdc_own_q && gvr_ready) vq_valid <= 1'b0;
    if (!gdc_own_q) begin
      vq_write      <= gdc_write;
      vq_route_egc  <= gdc_route_egc;
      vq_route_grcg <= gdc_route_grcg;
      vq_page       <= gdc_page;
      vq_plane      <= gdc_plane;
      vq_offset     <= gdc_offset;
      vq_din        <= gdc_din;
      vq_din_z      <= bytes_00(gdc_din);
      vq_din_f      <= bytes_ff(gdc_din);
      vq_be         <= gdc_be;
    end
  end

  wire visit_done = gdc_own_q && (vq_write ? gvr_ready : (gvr_resp_valid && resp_gdc_q));

  always @(posedge clk) begin
    if (reset) begin
      gdc_own_q     <= 1'b0;
      resp_gdc_q    <= 1'b0;
      visit_taken_q <= 1'b0;
      cpu_streak    <= {STREAK_W{1'b0}};
    end else begin
      if (grant)      gdc_own_q <= 1'b1;
      else if (visit_done) gdc_own_q <= 1'b0;
      if (gvr_ready)  resp_gdc_q <= gdc_own_q;
      if (grant)      visit_taken_q <= 1'b0;
      else if (gvr_ready && gdc_own_q) visit_taken_q <= 1'b1;
      if (!gdc_valid || gdc_own_q || grant) cpu_streak <= {STREAK_W{1'b0}};
      else if (cpu_req && gvr_ready && !gdc_starved) cpu_streak <= cpu_streak + STREAK_W'(1);
    end
  end

  assign gvr_valid      = gdc_own_q ? vq_valid : cpu_req;
  assign gvr_write      = gdc_own_q ? vq_write : cpu_write;
  assign gvr_line_read  = gdc_own_q ? 1'b0 : cpu_line_read;
  assign gvr_page       = gdc_own_q ? vq_page : cpu_page;
  assign gvr_plane      = gdc_own_q ? vq_plane : cpu_plane;
  assign gvr_offset     = gdc_own_q ? vq_offset : cpu_offset;
  assign gvr_din        = gdc_own_q ? vq_din : cpu_din;
  assign gvr_din_z      = gdc_own_q ? vq_din_z : bytes_00(cpu_din);
  assign gvr_din_f      = gdc_own_q ? vq_din_f : bytes_ff(cpu_din);
  assign gvr_be         = gdc_own_q ? vq_be : cpu_be;
  assign gvr_gate_egc   = gdc_own_q ? vq_route_egc : gate_egc;
  assign gvr_gate_grcg  = gdc_own_q ? vq_route_grcg : gate_grcg;
  assign gvr_gate_tcr   = gdc_own_q ? 1'b0 : gate_tcr;

  assign cpu_ready      = gvr_ready && !gdc_own_q;
  assign gdc_ready      = gvr_ready && gdc_own_q;
  assign cpu_resp_valid = gvr_resp_valid && !resp_gdc_q;
  assign gdc_resp_valid = gvr_resp_valid && resp_gdc_q;
  assign cpu_dout       = gvr_dout;
  assign gdc_rdata      = gvr_dout;
  assign cpu_line_word_valid = gvr_line_word_valid && !resp_gdc_q;
  assign cpu_line_word  = gvr_line_word;
  assign gdc_own        = gdc_own_q;

  // synthesis translate_off
  reg       sim_req_active;
  reg       sim_req_wr;
  reg       sim_req_line;
  reg       sim_rd_pend;
  reg       sim_rd_owner;
  reg [2:0] sim_line_left;
  wire sim_acc_valid = gvr_ready && (gvr_valid || sim_req_active);
  wire sim_acc_wr    = sim_req_active ? sim_req_wr   : gvr_write;
  wire sim_acc_line  = sim_req_active ? sim_req_line : gvr_line_read;
  wire sim_rd_acc    = sim_acc_valid && !sim_acc_wr && !sim_acc_line;
  wire sim_line_acc  = sim_acc_valid && !sim_acc_wr && sim_acc_line;
  wire sim_line_fin  = (sim_line_left == 3'd1) && gvr_line_word_valid;
  wire sim_line_busy = (sim_line_left != 3'd0) && !sim_line_fin;
  always @(posedge clk) begin
    if (reset) begin
      sim_req_active <= 1'b0;
      sim_req_wr     <= 1'b0;
      sim_req_line   <= 1'b0;
      sim_rd_pend    <= 1'b0;
      sim_rd_owner   <= 1'b0;
      sim_line_left  <= 3'd0;
    end else begin
      if (gdc_own_q && !visit_taken_q && !gdc_valid)
        $fatal(1, "pc9821_gvram_share: the GDC visit dropped mem_valid before its ready - the request must hold until accepted (R7)");
      if (gdc_own_q && !visit_taken_q &&
          ({gdc_write, gdc_route_egc, gdc_route_grcg, gdc_page, gdc_plane, gdc_offset, gdc_din, gdc_be} !=
           {vq_write, vq_route_egc, vq_route_grcg, vq_page, vq_plane, vq_offset, vq_din, vq_be}))
        $fatal(1, "pc9821_gvram_share: a visit's operands moved between its grant and its accept");
      if (gdc_own_q && visit_taken_q && gdc_valid)
        $fatal(1, "pc9821_gvram_share: an accepted visit presented a further request while it still owns the port");
      if (gvr_resp_valid && !sim_rd_pend && sim_rd_acc)
        $fatal(1, "pc9821_gvram_share: 0-cycle read response violates MIN_RESP_LATENCY=%0d", MIN_RESP_LATENCY);
      if (gvr_resp_valid && !sim_rd_pend && !sim_rd_acc)
        $fatal(1, "pc9821_gvram_share: orphan gvr_resp_valid with no outstanding read");
      if (gvr_line_word_valid && (sim_line_left == 3'd0))
        $fatal(1, "pc9821_gvram_share: orphan gvr_line_word_valid with no outstanding line fill");
      if (sim_acc_valid && sim_rd_pend && !gvr_resp_valid && (gdc_own_q != sim_rd_owner))
        $fatal(1, "pc9821_gvram_share: opposite-owner request accepted while read response is still outstanding (would misroute resp_gdc_q)");
      if (sim_rd_acc && sim_rd_pend && !gvr_resp_valid)
        $fatal(1, "pc9821_gvram_share: second read accepted while one is outstanding (MAX_OUTSTANDING_READS=%0d)", MAX_OUTSTANDING_READS);
      if (sim_acc_valid && sim_line_busy)
        $fatal(1, "pc9821_gvram_share: gvr_ready accepted a request while a 4-beat line fill is still outstanding (%0d beats left)", sim_line_left);
      if (sim_line_acc && sim_rd_pend && !gvr_resp_valid)
        $fatal(1, "pc9821_gvram_share: line fill accepted while a single read is still outstanding (MAX_OUTSTANDING_READS=%0d)", MAX_OUTSTANDING_READS);

      if (gvr_valid && !gvr_ready) begin
        sim_req_active <= 1'b1;
        sim_req_wr     <= gvr_write;
        sim_req_line   <= gvr_line_read;
      end else if (gvr_ready || grant) begin
        sim_req_active <= 1'b0;
      end
      // R4: coincident response clears old pending read while new read accept sets new pending read.
      sim_rd_pend <= (sim_rd_pend & ~gvr_resp_valid) | sim_rd_acc;
      if (sim_rd_acc) sim_rd_owner <= gdc_own_q;
      if (sim_line_acc)
        sim_line_left <= 3'd4;
      else if (gvr_line_word_valid && (sim_line_left != 3'd0))
        sim_line_left <= sim_line_left - 3'd1;
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
