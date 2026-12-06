// GVRAM CPU-side port share: CPU plane-window access or the GDC draw-engine visit, one at a time.
// GDC stores take the same GRCG/EGC tile path as CPU stores: NP2kai io/gdc_pset.c dispatch;
// the ITF GVRAM test at BANK4@0xFA70F passes only because a GDC store is served by the GRCG TDW tile write.
`default_nettype none

module pc9821_gvram_share (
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

  reg gdc_own_q;
  reg resp_gdc_q;
  reg visit_taken_q;

  function automatic [3:0] bytes_00(input [31:0] d);
    bytes_00 = {(d[31:24] == 8'h00), (d[23:16] == 8'h00), (d[15:8] == 8'h00), (d[7:0] == 8'h00)};
  endfunction
  function automatic [3:0] bytes_ff(input [31:0] d);
    bytes_ff = {(d[31:24] == 8'hFF), (d[23:16] == 8'hFF), (d[15:8] == 8'hFF), (d[7:0] == 8'hFF)};
  endfunction

  wire grant = gdc_valid && !cpu_req && !gdc_own_q;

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
      gdc_own_q  <= 1'b0;
      resp_gdc_q <= 1'b0;
      visit_taken_q <= 1'b0;
    end else begin
      if (grant)      gdc_own_q <= 1'b1;
      else if (visit_done) gdc_own_q <= 1'b0;
      if (gvr_ready)  resp_gdc_q <= gdc_own_q;
      if (grant)      visit_taken_q <= 1'b0;
      else if (gvr_ready && gdc_own_q) visit_taken_q <= 1'b1;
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
  assign cpu_line_word_valid = gvr_line_word_valid;
  assign cpu_line_word  = gvr_line_word;

`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && gdc_own_q && !visit_taken_q && !gdc_valid)
      $error("pc9821_gvram_share: the GDC visit dropped mem_valid before its ready - the request must hold until accepted (R7)");
    if (!reset && gdc_own_q && !visit_taken_q &&
        ({gdc_write, gdc_route_egc, gdc_route_grcg, gdc_page, gdc_plane, gdc_offset, gdc_din, gdc_be} !=
         {vq_write, vq_route_egc, vq_route_grcg, vq_page, vq_plane, vq_offset, vq_din, vq_be}))
      $error("pc9821_gvram_share: a visit's operands moved between its grant and its accept");
    if (!reset && gdc_own_q && visit_taken_q && gdc_valid)
      $error("pc9821_gvram_share: an accepted visit presented a further request while it still owns the port");
  end
`endif

endmodule

`default_nettype wire
