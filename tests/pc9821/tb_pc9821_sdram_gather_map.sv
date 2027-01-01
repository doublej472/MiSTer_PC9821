`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_GATHER_MAP: at ADQM=0 (the DQM-less wiring; the shipped core builds ADQM=1), the G3 gather-RMW session's slot maps are a pure function of the accepted byte-enable masks, so REGISTERING them at the accept (the Class-2 stage that takes the entry-count -> gk_wmap -> dq_out cone off the clk_sdram critical path) is value-identical: across 1..4-entry sessions with byte, half and full-dword enables, the merged half-WRITE data stream on the pins matches an independent software model of the unregistered (combinational) maps in the same slot order, the auto-precharge rides the last write alone, and a read issued behind the session sees every stored byte (only the internal cycle count may change, never a value).

// ==== DUT ====

module tb_pc9821_sdram_gather_map;
  localparam integer CAS = 2;
  localparam integer GK = 4;
  localparam integer GENT_W = 27 + 32 + 4;

  // ==== DUT ====
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  wire clk = clk_sys;
  reg reset = 1;
  reg resetn = 0;

  reg         valid0 = 0, wr0 = 0, gath0 = 0;
  reg  [26:0] addr0 = 0;
  reg  [31:0] din0 = 0;
  reg   [3:0] be0 = 4'hF;
  reg   [3:0] burst0 = 4'd1;
  reg [440:0] gath0_extra = 441'd0;
  wire        ready0;
  wire [31:0] dout0;
  wire        resp_valid0;

  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_BA, SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS, CKE;
  wire        busy;

  sdram_backend #(
      .SYS_CLOCK_HZ(`TB_SDRAM_FREQ), .FAST_GRADE(1'b0), .GATHER_K(GK)
  ) backend (
      .clk(clk_sys), .reset(~resetn), .warm_reset(1'b0),
      .refresh_allowed(1'b1), .busy(busy), .sdram_size(2'd2),
      .mem0_valid(valid0), .mem0_ready(ready0), .mem0_write(wr0), .mem0_addr(addr0),
      .mem0_din(din0), .mem0_din_hi(32'd0), .mem0_gath(gath0), .mem0_gath_extra(gath0_extra),
      .mem0_dout(dout0), .mem0_resp_valid(resp_valid0),
      .mem0_be(be0), .mem0_burst(burst0),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0), .mem2_addr(27'd0), .mem2_din(32'd0),
      .mem2_dout(), .mem2_resp_valid(), .mem2_be(4'hF),
      .mem3_valid(1'b0), .mem3_ready(), .mem3_addr(27'd0),
      .mem3_dout(), .mem3_resp_valid(), .mem3_burst(4'd1),
      .sdram_dq(DQ), .sdram_a(SDRAM_A), .sdram_dqm(SDRAM_DQM), .sdram_ba(SDRAM_BA),
      .sdram_nwe(nWE), .sdram_nras(nRAS), .sdram_ncas(nCAS), .sdram_ncs(nCS),
      .sdram_cke(CKE)
  );

  sdram_chip_model #(.CAS(CAS), .T_RP(`TB_CHIP_TRP), .T_WR(`TB_CHIP_TWR),
                   .FREQ_HZ(`TB_SDRAM_FREQ), .GRADE(7)) chip (
      .clk(clk_sys), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE), .nCS(nCS)
  );

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: FAIL watchdog (the run did not finish)");
  end

  // ==== CHECKS ====
  integer errors = 0;

  reg        cap_on = 0;
  integer    got_wcnt = 0;
  reg [15:0] got_wdat [0:15];
  reg        got_wap  [0:15];
  always @(posedge clk) begin
    if (cap_on && !nCS && nRAS && !nCAS && !nWE) begin
      got_wdat[got_wcnt] = DQ;
      got_wap[got_wcnt]  = SDRAM_A[10];
      got_wcnt = got_wcnt + 1;
    end
  end

  task automatic capture_start;
    begin
      cap_on = 1'b0;
      @(negedge clk);
      got_wcnt = 0;
      cap_on = 1'b1;
    end
  endtask
  task automatic capture_stop;
    begin
      @(negedge clk);
      cap_on = 1'b0;
    end
  endtask

  function automatic [440:0] pack_extras(
      input [26:0] a1, input [31:0] d1, input [3:0] b1,
      input [26:0] a2, input [31:0] d2, input [3:0] b2,
      input [26:0] a3, input [31:0] d3, input [3:0] b3);
    reg [440:0] x;
    begin
      x = 441'd0;
      x[0*GENT_W +: GENT_W] = {a1, d1, b1};
      x[1*GENT_W +: GENT_W] = {a2, d2, b2};
      x[2*GENT_W +: GENT_W] = {a3, d3, b3};
      pack_extras = x;
    end
  endfunction

  task automatic gath_req(
      input integer n,
      input [26:0] a0, input [31:0] d0, input [3:0] b0,
      input [440:0] extras);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a0; din0 = d0; be0 = b0; burst0 = 4'(n);
      gath0 = 1'b1; gath0_extra = extras; wr0 = 1'b1; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: no accept for a gather of %0d", n);
      @(negedge clk_sys);
      valid0 = 1'b0; gath0 = 1'b0; wr0 = 1'b0;
    end
  endtask

  task automatic wr_single(input [26:0] a, input [31:0] d, input [3:0] b);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a; din0 = d; be0 = b; burst0 = 4'd1;
      gath0 = 1'b0; wr0 = 1'b1; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: no accept for a write");
      @(negedge clk_sys);
      valid0 = 1'b0; wr0 = 1'b0;
    end
  endtask

  task automatic rd32(input [26:0] a, output [31:0] d);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a; be0 = 4'hF; burst0 = 4'd1; gath0 = 1'b0; wr0 = 1'b0; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: no accept for a read");
      @(negedge clk_sys);
      valid0 = 1'b0;
      guard = 0;
      while (!resp_valid0 && guard < 2000) begin @(negedge clk_sys); guard = guard + 1; end
      if (!resp_valid0) $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: no response for a read");
      d = dout0;
      @(negedge clk_sys);
    end
  endtask

  task automatic expect_dword(input [26:0] a, input [31:0] want, input string what);
    reg [31:0] got;
    begin
      rd32(a, got);
      if (got !== want) begin
        errors = errors + 1;
        $display("FAIL sdram_gather_map: %0s at %06x: got %08x want %08x", what, a, got, want);
      end
    end
  endtask

  localparam [26:0] A0 = 27'h000_1000;
  localparam [26:0] A1 = 27'h000_1024;
  localparam [26:0] A2 = 27'h000_1040;
  localparam [26:0] A3 = 27'h000_1080;

  function automatic [26:0] addr_of(input integer j);
    begin
      case (j)
      0: addr_of = A0;
      1: addr_of = A1;
      2: addr_of = A2;
      default: addr_of = A3;
      endcase
    end
  endfunction

  // ==== CHECKS: the independent software model of the pre-change behaviour ====
  reg [31:0] mem [0:3];
  integer    exp_wcnt = 0;
  reg [15:0] exp_wdat [0:15];

  task automatic compute_session(
      input integer n,
      input [31:0] d0, input [31:0] d1, input [31:0] d2, input [31:0] d3,
      input [3:0]  b0, input [3:0]  b1, input [3:0]  b2, input [3:0]  b3);
    integer j, h;
    reg [3:0]  beh, be;
    reg [31:0] oldw, dinw;
    begin
      exp_wcnt = 0;
      for (j = 0; j < n; j = j + 1) begin
        case (j)
        0: begin oldw = mem[0]; dinw = d0; be = b0; end
        1: begin oldw = mem[1]; dinw = d1; be = b1; end
        2: begin oldw = mem[2]; dinw = d2; be = b2; end
        default: begin oldw = mem[3]; dinw = d3; be = b3; end
        endcase
        for (h = 0; h < 2; h = h + 1) begin
          beh = (h == 1) ? be[3:2] : be[1:0];
          if (beh != 2'b00) begin
            if (h == 0)
              exp_wdat[exp_wcnt] = {be[1] ? dinw[15:8] : oldw[15:8],
                                    be[0] ? dinw[7:0]  : oldw[7:0]};
            else
              exp_wdat[exp_wcnt] = {be[3] ? dinw[31:24] : oldw[31:24],
                                    be[2] ? dinw[23:16] : oldw[23:16]};
            exp_wcnt = exp_wcnt + 1;
          end
        end
        if (be[1:0] != 2'b00)
          mem[j][15:0] = {be[1] ? dinw[15:8] : oldw[15:8],
                          be[0] ? dinw[7:0]  : oldw[7:0]};
        if (be[3:2] != 2'b00)
          mem[j][31:16] = {be[3] ? dinw[31:24] : oldw[31:24],
                           be[2] ? dinw[23:16] : oldw[23:16]};
      end
    end
  endtask

  // One full session: derive the expected stream + post-memory from the model, drive
  // the gather, capture the real stream off the pins, compare DATA and ORDER (never
  // the cycle at which a write appears), then read every touched entry back.
  task automatic run_gather(
      input integer n,
      input [31:0] d0, input [3:0] b0,
      input [31:0] d1, input [3:0] b1,
      input [31:0] d2, input [3:0] b2,
      input [31:0] d3, input [3:0] b3,
      input string tag);
    integer k, j;
    begin
      compute_session(n, d0, d1, d2, d3, b0, b1, b2, b3);
      repeat (20) @(posedge clk_sys);
      capture_start;
      gath_req(n, addr_of(0), d0, b0,
               pack_extras(addr_of(1), d1, b1, addr_of(2), d2, b2, addr_of(3), d3, b3));
      repeat (60) @(posedge clk_sys);
      capture_stop;

      if (got_wcnt != exp_wcnt) begin
        errors = errors + 1;
        $display("FAIL sdram_gather_map: %0s expected %0d merged writes, captured %0d",
                 tag, exp_wcnt, got_wcnt);
      end
      for (k = 0; k < exp_wcnt; k = k + 1) begin
        if (got_wdat[k] !== exp_wdat[k]) begin
          errors = errors + 1;
          $display("FAIL sdram_gather_map: %0s write slot %0d data: got %04x want %04x",
                   tag, k, got_wdat[k], exp_wdat[k]);
        end
      end
      for (k = 0; k < exp_wcnt; k = k + 1) begin
        if (got_wap[k] !== (k == exp_wcnt - 1)) begin
          errors = errors + 1;
          $display("FAIL sdram_gather_map: %0s write slot %0d auto-precharge: got %b want %b",
                   tag, k, got_wap[k], (k == exp_wcnt - 1));
        end
      end
      for (j = 0; j < n; j = j + 1)
        expect_dword(addr_of(j), mem[j], tag);
    end
  endtask

  initial begin
    @(negedge clk_sys);
    reset = 0; resetn = 1;
    repeat (30000) @(posedge clk_sys);               // past the controller's 200 us JEDEC init

    wr_single(A0, 32'h1111_2222, 4'hF);
    wr_single(A1, 32'h3333_4444, 4'hF);
    wr_single(A2, 32'h5555_6666, 4'hF);
    wr_single(A3, 32'h7777_8888, 4'hF);
    mem[0] = 32'h1111_2222;
    mem[1] = 32'h3333_4444;
    mem[2] = 32'h5555_6666;
    mem[3] = 32'h7777_8888;

    run_gather(4,
               32'hAAAA_AA0A, 4'h1,
               32'h0000_BB00, 4'h2,
               32'h00CC_0000, 4'h4,
               32'hDD00_0000, 4'h8,
               "check 1 (4-entry byte session)");

    run_gather(3,
               32'hDEAD_BEEF, 4'hF,
               32'h0000_00CC, 4'h1,
               32'hCAFE_0000, 4'hC,
               32'h0000_0000, 4'h0,
               "check 2 (mixed full/byte/half)");

    run_gather(1,
               32'h0000_0077, 4'h1,
               32'h0000_0000, 4'h0,
               32'h0000_0000, 4'h0,
               32'h0000_0000, 4'h0,
               "check 3 (1-entry byte session)");

    run_gather(2,
               32'h0000_1234, 4'h3,
               32'h5678_0000, 4'hC,
               32'h0000_0000, 4'h0,
               32'h0000_0000, 4'h0,
               "check 4 (two full halves)");

    run_gather(2,
               32'h0000_0011, 4'h1,
               32'h0000_0022, 4'h1,
               32'h0000_0000, 4'h0,
               32'h0000_0000, 4'h0,
               "check 5 (gather then read)");
    expect_dword(A2, 32'hCAFE_6666, "check 5 untouched neighbour");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_GATHER_MAP: PASS");
    end else begin
      $fatal(1, "TB_PC9821_SDRAM_GATHER_MAP: FAIL (%0d errors)", errors);
    end
    $finish;
  end

endmodule
