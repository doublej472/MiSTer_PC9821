`default_nettype none

module split_sdram_backend #(
    parameter SYS_CLOCK_HZ = 0,
    parameter ADQM = 1'b0,
    parameter FAST_GRADE = 1'b1,
    parameter integer GATHER_K = 4,
    parameter DQ_IN_DDIO = 1'b0,
    parameter OUT_DDIO = 1'b0,
    parameter integer DBG_CL = 0,
    parameter integer DBG_TRCD_TRP = 0
) (
    input         clk,
    input         reset,         // the clock was lost: full power-up sequence
    input         warm_reset,    // any other reset: requests dropped, SDRAM contents and refresh kept
    input         refresh_allowed,
    input  [1:0]  sdram_size,
    output        busy,

    input         mem0_valid,
    output        mem0_ready,
    input         mem0_write,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] mem0_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  [31:0] mem0_din,
    input  [31:0] mem0_din_hi,
    input         mem0_gath,
    input  [440:0] mem0_gath_extra,
    output [31:0] mem0_dout,
    output        mem0_resp_valid,
    input   [3:0] mem0_be,
    input   [7:0] mem0_burstcount,

    input         mem1_valid,
    output        mem1_ready,
    input         mem1_write,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] mem1_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  [31:0] mem1_din,
    output [31:0] mem1_dout,
    output        mem1_resp_valid,
    input   [3:0] mem1_be,
    input   [7:0] mem1_burstcount,

    input         mem2_valid,
    output        mem2_ready,
    input         mem2_write,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] mem2_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  [31:0] mem2_din,
    output [31:0] mem2_dout,
    output        mem2_resp_valid,
    input   [3:0] mem2_be,
    input   [7:0] mem2_burstcount,

    input         mem3_valid,
    output        mem3_ready,
    input         mem3_write,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] mem3_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  [31:0] mem3_din,
    output [31:0] mem3_dout,
    output        mem3_resp_valid,
    input   [3:0] mem3_be,
    input   [7:0] mem3_burstcount,

    inout  [15:0] sdram_dq,
    output [12:0] sdram_a,
    output  [1:0] sdram_ba,
    output  [1:0] sdram_dqm,
    output        sdram_nwe,
    output        sdram_nras,
    output        sdram_ncas,
    output        sdram_ncs,
    output        sdram_cke
);

  // burst_cnt is 4 bits at the controller (src/memory/sdram.v burst_cnt0, "a read takes up to 15"); the
  // mem*_burstcount ports are 8 bits and accepted up to MEM_BURST_MAX.
  localparam [7:0] MEM_BURST_MAX = 8'd15;
  // The controller's byte address is 27 bits (src/memory/sdram.v addr0); mem*_addr[31:27] must be 0.
  localparam integer MEM_ADDR_W = 27;

  /* verilator lint_off PINCONNECTEMPTY */
  sdram_sync_bridge #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ),
      .ADQM(ADQM),
      .FAST_GRADE(FAST_GRADE),
      .GATHER_K(GATHER_K),
      .DQ_IN_DDIO(DQ_IN_DDIO),
      .OUT_DDIO(OUT_DDIO),
      .DBG_CL(DBG_CL),
      .DBG_TRCD_TRP(DBG_TRCD_TRP)
  ) memory (
      .clk(clk),
      .resetn(~reset),
      .warm_reset(warm_reset),
      .refresh_allowed(refresh_allowed),
      .busy(busy),
      .sdram_size(sdram_size),
      .valid0(mem0_valid),
      .ready0(mem0_ready),
      .wr0(mem0_write),
      .addr0(mem0_addr[26:0]),
      .din0(mem0_din),
      .din0_hi(mem0_din_hi),
      .gath0(mem0_gath),
      .gath0_extra(mem0_gath_extra),
      .dout0(mem0_dout),
      .resp_valid0(mem0_resp_valid),
      .be0(mem0_be),
      .burst_cnt0(mem0_burstcount > MEM_BURST_MAX ? MEM_BURST_MAX[3:0] : mem0_burstcount[3:0]),
      .valid1(mem1_valid),
      .ready1(mem1_ready),
      .wr1(mem1_write),
      .addr1(mem1_addr[26:0]),
      .din1(mem1_din),
      .dout1(mem1_dout),
      .resp_valid1(mem1_resp_valid),
      .be1(mem1_be),
      .burst_cnt1(mem1_burstcount > MEM_BURST_MAX ? MEM_BURST_MAX[3:0] : mem1_burstcount[3:0]),
      .valid2(mem2_valid),
      .ready2(mem2_ready),
      .wr2(mem2_write),
      .addr2(mem2_addr[26:0]),
      .din2(mem2_din),
      .dout2(mem2_dout),
      .resp_valid2(mem2_resp_valid),
      .be2(mem2_be),
      .burst_cnt2(mem2_burstcount > MEM_BURST_MAX ? MEM_BURST_MAX[3:0] : mem2_burstcount[3:0]),
      .valid3(mem3_valid),
      .ready3(mem3_ready),
      .wr3(mem3_write),
      .addr3(mem3_addr[26:0]),
      .din3(mem3_din),
      .dout3(mem3_dout),
      .resp_valid3(mem3_resp_valid),
      .be3(mem3_be),
      .burst_cnt3(mem3_burstcount > MEM_BURST_MAX ? MEM_BURST_MAX[3:0] : mem3_burstcount[3:0]),
      .SDRAM_DQ(sdram_dq),
      .SDRAM_A(sdram_a),
      .SDRAM_DQM(sdram_dqm),
      .SDRAM_BA(sdram_ba),
      .SDRAM_nWE(sdram_nwe),
      .SDRAM_nRAS(sdram_nras),
      .SDRAM_nCAS(sdram_ncas),
      .SDRAM_nCS(sdram_ncs),
      .SDRAM_CKE(sdram_cke)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // synthesis translate_off
  wire [3:0]       a_valid = {mem3_valid, mem2_valid, mem1_valid, mem0_valid};
  wire [3:0][31:0] a_addr  = {mem3_addr, mem2_addr, mem1_addr, mem0_addr};
  always @(posedge clk)
    for (int p = 0; p < 4; p++)
      if (!reset && a_valid[p] && (a_addr[p][31:MEM_ADDR_W] != '0))
        $fatal(1, "split_sdram_backend: mem%0d_addr=%h has bits above the controller's %0d-bit byte address; they would be dropped silently",
               p, a_addr[p], MEM_ADDR_W);
  // synthesis translate_on

`ifdef VERILATOR
  wire [3:1] wr_two  = {mem3_write && (mem3_burstcount == 8'd2),
                        mem2_write && (mem2_burstcount == 8'd2),
                        mem1_write && (mem1_burstcount == 8'd2)};
  always @(posedge clk) begin
    if (mem0_valid && (mem0_burstcount > MEM_BURST_MAX))
      $fatal(1, "split_sdram_backend: mem0_burstcount=%0d exceeds the controller's maximum of 15; it would be truncated silently and the caller would wait forever", mem0_burstcount);
    if (mem1_valid && (mem1_burstcount > MEM_BURST_MAX))
      $fatal(1, "split_sdram_backend: mem1_burstcount=%0d exceeds the controller's maximum of 15; it would be truncated silently and the caller would wait forever", mem1_burstcount);
    if (mem2_valid && (mem2_burstcount > MEM_BURST_MAX))
      $fatal(1, "split_sdram_backend: mem2_burstcount=%0d exceeds the controller's maximum of 15; it would be truncated silently and the caller would wait forever", mem2_burstcount);
    if (mem3_valid && (mem3_burstcount > MEM_BURST_MAX))
      $fatal(1, "split_sdram_backend: mem3_burstcount=%0d exceeds the controller's maximum of 15; it would be truncated silently and the caller would wait forever", mem3_burstcount);
    if (|(wr_two[3:1] & {mem3_valid, mem2_valid, mem1_valid}))
      $fatal(1, "split_sdram_backend: port %0d issued a write with burstcount 2, but only port 0 has an upper payload word (din0_hi) -- the second dword would be written as zero",
             wr_two[3] ? 3 : wr_two[2] ? 2 : 1);
  end
`endif

endmodule

`default_nettype wire
