`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_SHARE_RESP_TAG: pc9821_gvram_share routes 1-cycle and multi-cycle CPU/GDC interleaved reads, writes, CPU line reads, and starvation-bounded grants to their exact owner, and enforces its single-outstanding-read / min-1-cycle-latency contract via simulation assertions (verified in negative modes +NEG_OWNER_SWITCH, +NEG_ZERO_CYCLE, +NEG_ORPHAN_RESP, and +NEG_TWO_OUTSTANDING).

module tb_pc9821_gvram_share_resp_tag;

  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg reset = 1'b1;

  reg         cpu_req       = 1'b0;
  reg         cpu_write     = 1'b0;
  reg         cpu_line_read = 1'b0;
  reg         cpu_page      = 1'b0;
  reg   [1:0] cpu_plane     = 2'd0;
  reg  [14:0] cpu_offset    = 15'd0;
  reg  [31:0] cpu_din       = 32'd0;
  reg   [3:0] cpu_be        = 4'hF;

  reg         gdc_valid      = 1'b0;
  reg         gdc_write      = 1'b0;
  reg         gdc_route_egc  = 1'b0;
  reg         gdc_route_grcg = 1'b0;
  reg         gdc_page       = 1'b0;
  reg   [1:0] gdc_plane      = 2'd0;
  reg  [14:0] gdc_offset     = 15'd0;
  reg  [31:0] gdc_din        = 32'd0;
  reg   [3:0] gdc_be         = 4'hF;

  wire        cpu_ready;
  wire        cpu_resp_valid;
  wire [31:0] cpu_dout;
  wire        cpu_line_word_valid;
  wire [31:0] cpu_line_word;
  wire        gdc_own;
  wire        gdc_ready;
  wire        gdc_resp_valid;
  wire [31:0] gdc_rdata;

  wire        gvr_valid;
  wire        gvr_write;
  wire        gvr_line_read;
  wire        gvr_page;
  wire  [1:0] gvr_plane;
  wire [14:0] gvr_offset;
  wire [31:0] gvr_din;
  wire  [3:0] gvr_din_z;
  wire  [3:0] gvr_din_f;
  wire  [3:0] gvr_be;
  wire        gvr_gate_egc;
  wire        gvr_gate_grcg;
  wire        gvr_gate_tcr;
  reg         gvr_ready           = 1'b0;
  reg         gvr_resp_valid      = 1'b0;
  reg  [31:0] gvr_dout            = 32'd0;
  reg         gvr_line_word_valid = 1'b0;
  reg  [31:0] gvr_line_word       = 32'd0;

  // ==== DUT ====
  pc9821_gvram_share dut (
      .clk(clk),
      .reset(reset),
      .cpu_req(cpu_req),
      .cpu_write(cpu_write),
      .cpu_line_read(cpu_line_read),
      .cpu_page(cpu_page),
      .cpu_plane(cpu_plane),
      .cpu_offset(cpu_offset),
      .cpu_din(cpu_din),
      .cpu_be(cpu_be),
      .gate_egc(1'b0),
      .gate_grcg(1'b0),
      .gate_tcr(1'b0),
      .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .cpu_dout(cpu_dout),
      .cpu_line_word_valid(cpu_line_word_valid),
      .cpu_line_word(cpu_line_word),
      .gdc_own(gdc_own),
      .gdc_valid(gdc_valid),
      .gdc_write(gdc_write),
      .gdc_route_egc(gdc_route_egc),
      .gdc_route_grcg(gdc_route_grcg),
      .gdc_page(gdc_page),
      .gdc_plane(gdc_plane),
      .gdc_offset(gdc_offset),
      .gdc_din(gdc_din),
      .gdc_be(gdc_be),
      .gdc_ready(gdc_ready),
      .gdc_resp_valid(gdc_resp_valid),
      .gdc_rdata(gdc_rdata),
      .gvr_valid(gvr_valid),
      .gvr_write(gvr_write),
      .gvr_line_read(gvr_line_read),
      .gvr_page(gvr_page),
      .gvr_plane(gvr_plane),
      .gvr_offset(gvr_offset),
      .gvr_din(gvr_din),
      .gvr_din_z(gvr_din_z),
      .gvr_din_f(gvr_din_f),
      .gvr_be(gvr_be),
      .gvr_gate_egc(gvr_gate_egc),
      .gvr_gate_grcg(gvr_gate_grcg),
      .gvr_gate_tcr(gvr_gate_tcr),
      .gvr_ready(gvr_ready),
      .gvr_resp_valid(gvr_resp_valid),
      .gvr_dout(gvr_dout),
      .gvr_line_word_valid(gvr_line_word_valid),
      .gvr_line_word(gvr_line_word)
  );

  // ==== STIMULUS ====
  integer errors = 0;

  task automatic fail(input [8*96-1:0] msg);
    begin
      $display("FAIL: %0s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  task automatic do_cpu_read(input [14:0] off, input integer lat, input [31:0] rdata);
    integer k;
    begin
      @(negedge clk);
      cpu_req       = 1'b1;
      cpu_write     = 1'b0;
      cpu_line_read = 1'b0;
      cpu_offset    = off;
      gvr_ready     = 1'b1;
      #1;
      if (!cpu_ready || !gvr_valid || gvr_write || gvr_offset !== off)
        fail("cpu_read: accept handshake mismatch");
      @(posedge clk);
      @(negedge clk);
      cpu_req   = 1'b0;
      gvr_ready = 1'b0;
      for (k = 1; k < lat; k = k + 1) @(posedge clk);
      @(negedge clk);
      gvr_resp_valid = 1'b1;
      gvr_dout       = rdata;
      #1;
      if (!cpu_resp_valid || gdc_resp_valid || cpu_dout !== rdata)
        fail("cpu_read: response misrouted or data mismatch");
      @(posedge clk);
      @(negedge clk);
      gvr_resp_valid = 1'b0;
    end
  endtask

  task automatic do_gdc_read(input [14:0] off, input integer lat, input [31:0] rdata);
    integer k;
    begin
      @(negedge clk);
      gdc_valid  = 1'b1;
      gdc_write  = 1'b0;
      gdc_offset = off;
      gvr_ready  = 1'b0;
      @(posedge clk); // grant GDC -> gdc_own <= 1
      @(negedge clk);
      gvr_ready = 1'b1;
      #1;
      if (!gdc_ready || !gdc_own || !gvr_valid || gvr_write || gvr_offset !== off)
        fail("gdc_read: accept handshake mismatch");
      @(posedge clk);
      @(negedge clk);
      gdc_valid = 1'b0;
      gvr_ready = 1'b0;
      for (k = 1; k < lat; k = k + 1) @(posedge clk);
      @(negedge clk);
      gvr_resp_valid = 1'b1;
      gvr_dout       = rdata;
      #1;
      if (!gdc_resp_valid || cpu_resp_valid || gdc_rdata !== rdata)
        fail("gdc_read: response misrouted or data mismatch");
      @(posedge clk);
      @(negedge clk);
      gvr_resp_valid = 1'b0;
    end
  endtask

  // ==== CHECKS ====
  integer cyc, cpu_cnt, gdc_cnt, beat;
  reg neg_owner_switch;
  reg neg_zero_cycle;
  reg neg_orphan_resp;
  reg neg_two_out;

  initial begin
    neg_owner_switch = $test$plusargs("NEG_OWNER_SWITCH");
    neg_zero_cycle   = $test$plusargs("NEG_ZERO_CYCLE");
    neg_orphan_resp  = $test$plusargs("NEG_ORPHAN_RESP");
    neg_two_out      = $test$plusargs("NEG_TWO_OUTSTANDING");

    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;

    if (neg_owner_switch) begin
      // Accept a CPU read on cycle T, grant GDC on cycle T (by driving cpu_req=0 on T+1? Wait:
      // starve GDC or drop cpu_req after T so GDC grants on T+1 and accepts on T+2 BEFORE CPU resp!).
      @(negedge clk);
      cpu_req    = 1'b1;
      cpu_write  = 1'b0;
      cpu_offset = 15'h0010;
      gvr_ready  = 1'b1;
      @(posedge clk); // CPU read accepted -> resp_gdc_q <= 0, sim_rd_pend <= 1 (CPU)
      @(negedge clk);
      cpu_req    = 1'b0;
      gvr_ready  = 1'b0;
      gdc_valid  = 1'b1;
      gdc_write  = 1'b0;
      gdc_offset = 15'h0020;
      @(posedge clk); // GDC granted -> gdc_own <= 1 (CPU read still pending!)
      @(negedge clk);
      gvr_ready  = 1'b1; // ILLEGAL: slave accepts GDC read while CPU read response is still outstanding!
      @(posedge clk); // Must trip DUT $fatal here!
      @(negedge clk);
      gdc_valid      = 1'b0;
      gvr_ready      = 1'b0;
      gvr_resp_valid = 1'b1;
      gvr_dout       = 32'h1234_5678; // Would silently misroute CPU response to GDC!
      @(posedge clk);
      fail("NEG_OWNER_SWITCH: DUT did not trap owner switch while read response was outstanding");
    end else if (neg_zero_cycle) begin
      // Slave asserts gvr_resp_valid on the exact same cycle as gvr_ready (0-cycle latency).
      @(negedge clk);
      cpu_req        = 1'b1;
      cpu_write      = 1'b0;
      cpu_offset     = 15'h0030;
      gvr_ready      = 1'b1;
      gvr_resp_valid = 1'b1;
      gvr_dout       = 32'hAAAA_BBBB;
      @(posedge clk); // Must trip DUT $fatal here!
      @(negedge clk);
      cpu_req        = 1'b0;
      gvr_ready      = 1'b0;
      gvr_resp_valid = 1'b0;
      fail("NEG_ZERO_CYCLE: DUT did not trap 0-cycle read response");
    end else if (neg_orphan_resp) begin
      // Slave pulses gvr_resp_valid with no read pending.
      @(negedge clk);
      gvr_resp_valid = 1'b1;
      gvr_dout       = 32'h5555_6666;
      @(posedge clk); // Must trip DUT $fatal here!
      @(negedge clk);
      gvr_resp_valid = 1'b0;
      fail("NEG_ORPHAN_RESP: DUT did not trap orphan read response");
    end else if (neg_two_out) begin
      // Slave accepts a second CPU read before returning the first CPU read's response.
      @(negedge clk);
      cpu_req    = 1'b1;
      cpu_write  = 1'b0;
      cpu_offset = 15'h0040;
      gvr_ready  = 1'b1;
      @(posedge clk); // Read 1 accepted
      @(negedge clk);
      cpu_offset = 15'h0044;
      @(posedge clk); // ILLEGAL: Read 2 accepted with no gvr_resp_valid for Read 1!
      @(negedge clk);
      cpu_req   = 1'b0;
      gvr_ready = 1'b0;
      fail("NEG_TWO_OUTSTANDING: DUT did not trap second outstanding read");
    end else begin
      // -----------------------------------------------------------------------
      // Positive Mode 1: Interleaved 1-cycle and multi-cycle CPU/GDC reads & writes.
      // -----------------------------------------------------------------------
      do_cpu_read(15'h0100, 1, 32'h1111_0001);
      do_gdc_read(15'h0200, 1, 32'h2222_0002);
      do_cpu_read(15'h0104, 3, 32'h1111_0003);
      do_gdc_read(15'h0204, 3, 32'h2222_0004);

      // -----------------------------------------------------------------------
      // Positive Mode 2: Pipelined back-to-back CPU reads (old gvr_resp_valid coincides with new gvr_ready).
      // -----------------------------------------------------------------------
      @(negedge clk);
      cpu_req    = 1'b1;
      cpu_write  = 1'b0;
      cpu_offset = 15'h0300;
      gvr_ready  = 1'b1;
      @(posedge clk); // Read A accepted
      @(negedge clk);
      cpu_offset     = 15'h0304;
      gvr_ready      = 1'b1; // Read B accepted on exact same cycle Read A responds!
      gvr_resp_valid = 1'b1;
      gvr_dout       = 32'hAAAA_0001;
      #1;
      if (!cpu_resp_valid || gdc_resp_valid || cpu_dout !== 32'hAAAA_0001)
        fail("pipelined cpu->cpu: Read A response mismatch");
      @(posedge clk);
      @(negedge clk);
      cpu_req        = 1'b0;
      gvr_ready      = 1'b0;
      gvr_resp_valid = 1'b1;
      gvr_dout       = 32'hAAAA_0002;
      #1;
      if (!cpu_resp_valid || gdc_resp_valid || cpu_dout !== 32'hAAAA_0002)
        fail("pipelined cpu->cpu: Read B response mismatch");
      @(posedge clk);
      @(negedge clk);
      gvr_resp_valid = 1'b0;

      // -----------------------------------------------------------------------
      // Positive Mode 3: CPU line read (4 gvr_line_word_valid beats, no gvr_resp_valid) followed by GDC read.
      // -----------------------------------------------------------------------
      @(negedge clk);
      cpu_req       = 1'b1;
      cpu_write     = 1'b0;
      cpu_line_read = 1'b1;
      cpu_offset    = 15'h0400;
      gvr_ready     = 1'b1;
      #1;
      if (!cpu_ready || !gvr_line_read)
        fail("cpu_line_read: accept handshake mismatch");
      @(posedge clk);
      @(negedge clk);
      cpu_req       = 1'b0;
      cpu_line_read = 1'b0;
      gvr_ready     = 1'b0;
      for (beat = 0; beat < 4; beat = beat + 1) begin
        @(negedge clk);
        gvr_line_word_valid = 1'b1;
        gvr_line_word       = 32'hC0DE_0000 | beat[31:0];
        #1;
        if (!cpu_line_word_valid || cpu_line_word !== (32'hC0DE_0000 | beat[31:0]))
          fail("cpu_line_read: beat routing mismatch");
        @(posedge clk);
      end
      @(negedge clk);
      gvr_line_word_valid = 1'b0;
      do_gdc_read(15'h0410, 2, 32'h3333_0005);

      // -----------------------------------------------------------------------
      // Positive Mode 4: Starvation bound (cpu_streak == 15 -> GDC granted on 16th CPU accept)
      //                  with pipelined CPU->GDC read handoff on exact response cycle.
      // -----------------------------------------------------------------------
      cpu_cnt = 0;
      gdc_cnt = 0;
      for (cyc = 0; cyc < 40; cyc = cyc + 1) begin
        @(negedge clk);
        cpu_req    = 1'b1;
        // Make the 16th CPU request a read so GDC is granted on its accept cycle!
        cpu_write  = (cpu_cnt < 15);
        cpu_offset = 15'h0500 + cyc[14:0];
        gdc_valid  = 1'b1;
        gdc_write  = 1'b0;
        gdc_offset = 15'h0600;
        gvr_ready  = 1'b1;
        #1;
        if (cpu_ready) cpu_cnt = cpu_cnt + 1;
        if (gdc_ready) gdc_cnt = gdc_cnt + 1;
        @(posedge clk);
        if (cpu_cnt == 16 && gdc_cnt == 0) begin
          // On the very next cycle: CPU's 16th read returns gvr_resp_valid WHILE GDC read is accepted!
          @(negedge clk);
          gvr_resp_valid = 1'b1;
          gvr_dout       = 32'hFACE_1016;
          gvr_ready      = 1'b1;
          #1;
          if (!cpu_resp_valid || gdc_resp_valid || cpu_dout !== 32'hFACE_1016)
            fail("starvation handoff: 16th CPU read response misrouted");
          if (!gdc_ready || !gdc_own)
            fail("starvation handoff: GDC read not accepted on handoff cycle");
          gdc_cnt = 1;
          @(posedge clk);
          @(negedge clk);
          cpu_req        = 1'b0;
          gdc_valid      = 1'b0;
          gvr_ready      = 1'b0;
          gvr_resp_valid = 1'b1;
          gvr_dout       = 32'hBEEF_9999;
          #1;
          if (!gdc_resp_valid || cpu_resp_valid || gdc_rdata !== 32'hBEEF_9999)
            fail("starvation handoff: GDC read response misrouted");
          @(posedge clk);
          @(negedge clk);
          gvr_resp_valid = 1'b0;
          cyc = 40;
        end
      end
      if (cpu_cnt != 16 || gdc_cnt != 1) begin
        $display("FAIL: starvation bound counts cpu=%0d gdc=%0d (want 16/1)", cpu_cnt, gdc_cnt);
        errors = errors + 1;
      end

      // -----------------------------------------------------------------------
      // Positive Mode 5 (FAIL-FIRST): Stalled CPU read cancelled before gvr_ready,
      // followed by a granted GDC write accepted at gvr_ready, then a normal CPU read.
      // Pre-fix: stale sim_req_active misclassified the GDC write as a read, latching
      // a phantom sim_rd_pend and tripping $fatal on the subsequent legal CPU read.
      // -----------------------------------------------------------------------
      @(negedge clk);
      cpu_req       = 1'b1;
      cpu_write     = 1'b0;
      cpu_line_read = 1'b0;
      cpu_offset    = 15'h0700;
      gvr_ready     = 1'b0;
      @(posedge clk); // stalled CPU read presented -> sim_req_active <= 1, sim_req_wr <= 0
      @(negedge clk);
      cpu_req    = 1'b0; // CPU cancels stalled read while gvr_ready=0
      gdc_valid  = 1'b1;
      gdc_write  = 1'b1; // GDC WRITE granted
      gdc_offset = 15'h0710;
      gdc_din    = 32'h55AA_1234;
      gvr_ready  = 1'b0;
      @(posedge clk); // GDC granted -> gdc_own_q <= 1
      @(negedge clk);
      gvr_ready  = 1'b1; // GDC WRITE accepted! Must NOT latch sim_rd_pend!
      #1;
      if (!gdc_ready || !gvr_valid || !gvr_write)
        fail("cancelled-read->gdc-write: GDC write accept mismatch");
      @(posedge clk);
      @(negedge clk);
      gdc_valid = 1'b0;
      gvr_ready = 1'b0;
      // Follow with a normal legal CPU read; pre-fix trips $fatal on phantom sim_rd_pend!
      do_cpu_read(15'h0720, 1, 32'h9988_7766);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_SHARE_RESP_TAG: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GVRAM_SHARE_RESP_TAG: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_GVRAM_SHARE_RESP_TAG: TIMEOUT");
  end

endmodule

`default_nettype wire
