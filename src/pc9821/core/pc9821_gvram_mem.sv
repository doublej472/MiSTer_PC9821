`default_nettype none

module pc9821_gvram_mem (
    input  wire        clk,

    input  wire [15:0] a_addr,
    input  wire [31:0] a_din,
    input  wire  [3:0] a_be,
    input  wire        a_we,
    input  wire        a_en,
    output reg  [31:0] a_dout,

    input  wire [15:0] b_addr,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        b_en,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire [31:0] b_dout
);

  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem0 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem1 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem2 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem3 [0:65535];

  wire        wr_any  = a_we;
  wire  [3:0] lane_we = {4{wr_any}} & a_be;

  always @(posedge clk) begin
    if (lane_we[0]) mem0[a_addr] <= a_din[ 7: 0];
    if (lane_we[1]) mem1[a_addr] <= a_din[15: 8];
    if (lane_we[2]) mem2[a_addr] <= a_din[23:16];
    if (lane_we[3]) mem3[a_addr] <= a_din[31:24];
    a_dout <= {mem3[a_addr], mem2[a_addr], mem1[a_addr], mem0[a_addr]};
  end
`ifdef VERILATOR
  always @(posedge clk)
    if (a_we && !a_en)
      $error("pc9821_gvram_mem: a_we without a_en - the port contract the write cone rests on");
`endif

  reg  [31:0] b_rd;
  reg         rdw_hit_q;
  reg  [31:0] rdw_din_q;
  reg   [3:0] rdw_be_q;

  wire rdw_hit = a_we && (a_addr == b_addr);

  always @(posedge clk) begin
    b_rd <= {mem3[b_addr], mem2[b_addr], mem1[b_addr], mem0[b_addr]};
  end

  always @(posedge clk) begin
    rdw_hit_q <= rdw_hit;
    rdw_din_q <= a_din;
    rdw_be_q  <= a_be;
  end

  assign b_dout = rdw_hit_q
                ? { rdw_be_q[3] ? rdw_din_q[31:24] : b_rd[31:24],
                    rdw_be_q[2] ? rdw_din_q[23:16] : b_rd[23:16],
                    rdw_be_q[1] ? rdw_din_q[15: 8] : b_rd[15: 8],
                    rdw_be_q[0] ? rdw_din_q[ 7: 0] : b_rd[ 7: 0] }
                : b_rd;

endmodule

`default_nettype wire
