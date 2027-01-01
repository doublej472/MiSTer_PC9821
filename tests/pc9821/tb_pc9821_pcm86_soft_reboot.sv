`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_SOFT_REBOOT: a soft_reboot pulse (port 0x0534/0x00F0, which resets PCM86 without resetting sdram_backend) swept across every active SDRAM Port 2 state of pc9821_pcm86_buf (B_WR stalled on mem_ready, B_WR on the exact mem_ready cycle, B_RD stalled on mem_ready, B_RD on mem_ready, B_RWAIT waiting on mem_resp_valid, and B_RWAIT on the exact mem_resp_valid cycle) over mem_byte_port and the REAL sdram_backend + sdram.v + sdram_chip_model never violates Port 2's request-hold contract (sdram_backend.sv:148), never orphans a read response into mem_byte_port or pc9821_pcm86_buf, resets the PCM86 registers and discards queued FIFO writes/reads, and leaves the buffer clean for post-reboot playback.

`default_nettype none

module tb_pc9821_pcm86_soft_reboot;
  localparam integer CLK_HZ = 90_000_000;
  localparam real    TCK_NS = 1e9 / CLK_HZ;
  localparam [26:0]  BUF_BASE = 27'h0254_8000;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  reg reset = 1'b1;
  reg soft_reboot = 1'b0;

  // ==== DUT ====
  reg  [15:0] io_addr = 16'hA468;
  reg         io_wr   = 1'b0;
  reg   [7:0] io_din  = 8'h00;
  wire  [7:0] io_dout;
  wire        io_wr_wait;
  wire signed [15:0] snd_l, snd_r;
  wire  [3:0] snd_att, snd_att_opna;
  wire [14:0] snd_phase;
  wire        irq;
  wire [15:0] dbg_count;

  wire        pcm_mem_valid, pcm_mem_ready, pcm_mem_write, pcm_mem_resp_valid;
  wire [14:0] pcm_mem_addr;
  wire  [7:0] pcm_mem_wdata, pcm_mem_rdata;

  wire        mem2_valid, mem2_ready, mem2_write, mem2_resp_valid;
  wire [26:0] mem2_addr;
  wire [31:0] mem2_din, mem2_dout;
  wire  [3:0] mem2_be;

  // Port 0 contender to stall Port 2 cleanly in B_WR / B_RD.
  reg         mem0_valid = 1'b0;
  wire        mem0_ready;
  wire [31:0] mem0_dout;
  wire        mem0_resp_valid;
  reg  [26:0] mem0_addr  = 27'h0000_1000;
  reg   [3:0] mem0_burst = 4'd15;

  wire        sdram_busy;
  wire [15:0] dq;
  wire [12:0] sa;
  wire  [1:0] sba, sdqm;
  wire        nwe, nras, ncas, ncs, cke;

  sdram_backend #(
      .SYS_CLOCK_HZ(CLK_HZ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)
  ) u_sdram (
      .clk(clk), .reset(reset), .warm_reset(1'b0), .refresh_allowed(1'b1),
      .sdram_size(2'd2), .busy(sdram_busy),
      .mem0_valid(mem0_valid), .mem0_ready(mem0_ready), .mem0_write(1'b0),
      .mem0_addr(mem0_addr), .mem0_din(32'd0), .mem0_din_hi(32'd0),
      .mem0_gath(1'b0), .mem0_gath_extra(441'd0),
      .mem0_dout(mem0_dout), .mem0_resp_valid(mem0_resp_valid),
      .mem0_be(4'hF), .mem0_burst(mem0_burst),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
      .mem2_valid(mem2_valid), .mem2_ready(mem2_ready), .mem2_write(mem2_write),
      .mem2_addr(mem2_addr), .mem2_din(mem2_din), .mem2_dout(mem2_dout),
      .mem2_resp_valid(mem2_resp_valid), .mem2_be(mem2_be),
      .mem3_valid(1'b0), .mem3_ready(), .mem3_addr(27'd0),
      .mem3_dout(), .mem3_resp_valid(), .mem3_burst(4'd1),
      .sdram_dq(dq), .sdram_a(sa), .sdram_ba(sba), .sdram_dqm(sdqm),
      .sdram_nwe(nwe), .sdram_nras(nras), .sdram_ncas(ncas), .sdram_ncs(ncs),
      .sdram_cke(cke)
  );

  sdram_chip_model #(.CAS(2), .FREQ_HZ(CLK_HZ), .GRADE(7)) u_chip (
      .clk(clk), .DQ(dq), .A(sa), .BA(sba), .nRAS(nras), .nCAS(ncas), .nWE(nwe), .nCS(ncs)
  );

  mem_byte_port #(.AW(15)) u_pcm_mem (
      .clk(clk), .reset(reset), .base_addr(BUF_BASE),
      .req_valid(pcm_mem_valid), .req_ready(pcm_mem_ready), .req_write(pcm_mem_write),
      .req_addr(pcm_mem_addr), .req_wdata(pcm_mem_wdata),
      .resp_rdata(pcm_mem_rdata), .resp_valid(pcm_mem_resp_valid),
      .sdram_valid(mem2_valid), .sdram_ready(mem2_ready), .sdram_write(mem2_write),
      .sdram_addr(mem2_addr), .sdram_din(mem2_din), .sdram_dout(mem2_dout),
      .sdram_resp_valid(mem2_resp_valid), .sdram_be(mem2_be)
  );

  pc9821_pcm86 #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
      .clk(clk), .reset(reset), .soft_reset(soft_reboot),
      .reg_sel(io_addr[3:1]), .io_wr(io_wr), .io_din(io_din), .io_dout(io_dout),
 .io_wr_wait(io_wr_wait),
      .snd_l(snd_l), .snd_r(snd_r), .snd_att(snd_att), .snd_att_opna(snd_att_opna),
      .snd_phase(snd_phase), .irq(irq), .dbg_count(dbg_count),
      .mem_valid(pcm_mem_valid), .mem_ready(pcm_mem_ready), .mem_write(pcm_mem_write),
      .mem_addr(pcm_mem_addr), .mem_wdata(pcm_mem_wdata),
      .mem_rdata(pcm_mem_rdata), .mem_resp_valid(pcm_mem_resp_valid)
  );

  integer errors = 0;

  task automatic fail(input string msg);
    begin
      $display("FAIL pcm86_soft_reboot: %s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  task automatic iow(input [15:0] a, input [7:0] d);
    begin
      @(negedge clk);
      while ((a == 16'hA46C) && io_wr_wait) @(negedge clk);
      io_addr = a; io_din = d; io_wr = 1'b1;
      @(posedge clk); #1;
      io_wr = 1'b0;
    end
  endtask

  task automatic pulse_soft_reboot();
    begin
      @(negedge clk); soft_reboot = 1'b1;
      @(posedge clk); #1;
      soft_reboot = 1'b0;
    end
  endtask

  task automatic check_reset_state(input string tag);
    begin
      @(negedge clk);
      io_addr = 16'hA468; #1;
      if (io_dout !== 8'h08) fail($sformatf("%s: A468=%02x want 08", tag, io_dout));
      io_addr = 16'hA46A; #1;
      if (io_dout !== 8'hB0) fail($sformatf("%s: A46A=%02x want B0", tag, io_dout));
      if (snd_att !== 4'hF)  fail($sformatf("%s: snd_att=%h want F", tag, snd_att));
      if (dbg_count !== 16'd0) fail($sformatf("%s: dbg_count=%0d want 0", tag, dbg_count));
      if (irq !== 1'b0) fail($sformatf("%s: irq=%b want 0", tag, irq));
    end
  endtask

  // Keep Port 0 busy with a 15-dword read whenever stall_p0 is enabled.
  reg stall_p0 = 1'b0;
  always @(posedge clk) begin
    if (reset) begin
      mem0_valid <= 1'b0;
    end else if (stall_p0) begin
      if (!mem0_valid) mem0_valid <= 1'b1;
      else if (mem0_ready) mem0_valid <= 1'b0;
    end else if (mem0_ready) begin
      mem0_valid <= 1'b0;
    end
  end

  integer guard;
  // Track in-flight memory protocol states purely on public pcm_mem_* ports:
  //   B_WR    <=> pcm_mem_valid && pcm_mem_write
  //   B_RD    <=> pcm_mem_valid && !pcm_mem_write
  //   B_RWAIT <=> rd_in_flight
  reg     rd_in_flight = 1'b0;
  integer post_wr_cnt  = 0;
  integer post_rd_cnt  = 0;
  always @(posedge clk) begin
    if (reset) begin
      rd_in_flight <= 1'b0;
      post_wr_cnt  <= 0;
      post_rd_cnt  <= 0;
    end else begin
      if (pcm_mem_valid && !pcm_mem_write && pcm_mem_ready && !pcm_mem_resp_valid)
        rd_in_flight <= 1'b1;
      else if (pcm_mem_resp_valid)
        rd_in_flight <= 1'b0;

      if (soft_reboot) begin
        post_wr_cnt <= 0;
        post_rd_cnt <= 0;
      end else begin
        if (pcm_mem_valid && pcm_mem_ready && pcm_mem_write)  post_wr_cnt <= post_wr_cnt + 1;
        if (pcm_mem_valid && pcm_mem_ready && !pcm_mem_write) post_rd_cnt <= post_rd_cnt + 1;
      end
    end
  end

  // ==== CHECKS ====
  initial begin
    repeat (6) @(posedge clk);
    reset = 1'b0;
    guard = 0;
    while (sdram_busy && guard < 40000) begin @(posedge clk); guard = guard + 1; end
    if (sdram_busy) $fatal(1, "TB_PC9821_PCM86_SOFT_REBOOT: SDRAM never left init");
    repeat (20) @(posedge clk);

    // Case 1: soft_reboot while u_buf is in B_WR (stalled on mem_ready) with 3 extra writes queued.
    @(negedge clk); stall_p0 = 1'b1;
    // Wait until Port 0 has an active burst in SDRAM so Port 2 stalls in B_WR.
    while (!mem0_ready) @(posedge clk);
    iow(16'hA466, 8'hA0); // volume 0 dB
    iow(16'hA468, 8'h08); // FIFO reset
    iow(16'hA468, 8'h00);
    iow(16'hA46C, 8'h11);
    iow(16'hA46C, 8'h22);
    iow(16'hA46C, 8'h33);
    iow(16'hA46C, 8'h44);
    guard = 0;
    while (!(pcm_mem_valid && pcm_mem_write && !pcm_mem_ready) && guard < 100) begin
      @(negedge clk); guard = guard + 1;
    end
    if (!(pcm_mem_valid && pcm_mem_write)) fail("Case 1 setup: never entered B_WR");
    pulse_soft_reboot();
    @(negedge clk); stall_p0 = 1'b0;
    repeat (60) @(posedge clk);
    check_reset_state("Case 1 (B_WR stalled)");
    // Only the 1 already-issued in-flight write may drain; the 3 queued writes must be discarded.
    if (post_wr_cnt != 1 || pcm_mem_valid || io_wr_wait)
      fail($sformatf("Case 1: post_wr_cnt=%0d mem_valid=%b wr_wait=%b (want 1, 0, 0)",
                     post_wr_cnt, pcm_mem_valid, io_wr_wait));

    // Case 2: soft_reboot during B_RD (stalled on mem_ready) and Case 3: soft_reboot during B_RWAIT.
    // Fill 8 bytes of 16-bit stereo (format 3 = 4 bytes/frame) at fastest rate (idx 0 = 44.1 kHz) and start playback.
    for (int phase_case = 0; phase_case < 2; phase_case = phase_case + 1) begin
      iow(16'hA468, 8'h08);
      iow(16'hA468, 8'h00);
      iow(16'hA46A, 8'h30); // 16-bit stereo
      iow(16'hA46C, 8'h5A); iow(16'hA46C, 8'hA5);
      iow(16'hA46C, 8'h3C); iow(16'hA46C, 8'hC3);
      iow(16'hA46C, 8'h7E); iow(16'hA46C, 8'hE7);
      iow(16'hA46C, 8'h12); iow(16'hA46C, 8'h34);
      repeat (100) @(posedge clk);
      if (phase_case == 0) begin
        // Stall Port 0 so B_RD holds mem2_valid without mem2_ready.
        @(negedge clk); stall_p0 = 1'b1;
      end
      iow(16'hA468, 8'h80); // play at 44.1 kHz
      guard = 0;
      if (phase_case == 0) begin
        while (!(pcm_mem_valid && !pcm_mem_write && !pcm_mem_ready) && guard < 10000) begin
          @(negedge clk); guard = guard + 1;
        end
        if (!(pcm_mem_valid && !pcm_mem_write)) fail("Case 2 setup: never entered B_RD stalled");
      end else begin
        while (!(rd_in_flight && !pcm_mem_resp_valid) && guard < 10000) begin
          @(negedge clk); guard = guard + 1;
        end
        if (!rd_in_flight) fail("Case 3 setup: never entered B_RWAIT");
      end
      pulse_soft_reboot();
      @(negedge clk); stall_p0 = 1'b0;
      repeat (80) @(posedge clk);
      check_reset_state(phase_case == 0 ? "Case 2 (B_RD stalled)" : "Case 3 (B_RWAIT)");
      // Case 2 allows the 1 in-flight B_RD handshake to complete; Case 3 must launch 0 new reads.
      if (pcm_mem_valid || rd_in_flight || snd_l !== 16'sd0 || snd_r !== 16'sd0 ||
          post_rd_cnt > (phase_case == 0 ? 1 : 0))
        fail($sformatf("Case %0d: stale read activity after soft_reboot (mem_valid=%b rd_in_flight=%b post_rd=%0d snd=%04x/%04x)",
                       phase_case + 2, pcm_mem_valid, rd_in_flight, post_rd_cnt, snd_l, snd_r));
    end

    // Case 3b: same-cycle collision — soft_reboot on exact mem_ready in B_WR, and exact mem_resp_valid in B_RWAIT.
    iow(16'hA468, 8'h08); iow(16'hA468, 8'h00);
    iow(16'hA46C, 8'hAA); iow(16'hA46C, 8'hBB);
    guard = 0;
    while (!(pcm_mem_valid && pcm_mem_write && pcm_mem_ready) && guard < 200) begin
      @(negedge clk); guard = guard + 1;
    end
    if (!(pcm_mem_valid && pcm_mem_write && pcm_mem_ready)) fail("Case 3b setup: never saw B_WR && mem_ready");
    soft_reboot = 1'b1; @(posedge clk); #1; soft_reboot = 1'b0;
    repeat (40) @(posedge clk);
    check_reset_state("Case 3b (B_WR && mem_ready collision)");
    if (post_wr_cnt != 0 || pcm_mem_valid || io_wr_wait)
      fail($sformatf("Case 3b: queued write leaked after B_WR&&mem_ready collision (post_wr=%0d mem_valid=%b wr_wait=%b)",
                     post_wr_cnt, pcm_mem_valid, io_wr_wait));

    iow(16'hA468, 8'h08); iow(16'hA468, 8'h00);
    iow(16'hA46A, 8'h30);
    iow(16'hA46C, 8'h41); iow(16'hA46C, 8'h42);
    iow(16'hA46C, 8'h43); iow(16'hA46C, 8'h44);
    repeat (80) @(posedge clk);
    iow(16'hA468, 8'h80);
    guard = 0;
    while (!(rd_in_flight && pcm_mem_resp_valid) && guard < 10000) begin
      @(negedge clk); guard = guard + 1;
    end
    if (!(rd_in_flight && pcm_mem_resp_valid)) fail("Case 3c setup: never saw B_RWAIT && mem_resp_valid");
    soft_reboot = 1'b1; @(posedge clk); #1; soft_reboot = 1'b0;
    repeat (40) @(posedge clk);
    check_reset_state("Case 3c (B_RWAIT && mem_resp_valid collision)");
    if (pcm_mem_valid || rd_in_flight || post_rd_cnt != 0 || snd_l !== 16'sd0 || snd_r !== 16'sd0)
      fail($sformatf("Case 3c: stale state after B_RWAIT&&mem_resp_valid collision (mem_valid=%b rd_in_flight=%b post_rd=%0d)",
                     pcm_mem_valid, rd_in_flight, post_rd_cnt));

    // Case 4: post-reboot fresh playback produces the new sample cleanly (also catches any stuck rd_drop from Case 3c).
    iow(16'hA466, 8'hA0);
    iow(16'hA468, 8'h08);
    iow(16'hA468, 8'h00);
    iow(16'hA46A, 8'h30); // 16-bit stereo
    iow(16'hA46C, 8'h12); iow(16'hA46C, 8'h34);
    iow(16'hA46C, 8'h56); iow(16'hA46C, 8'h78);
    iow(16'hA468, 8'h80);
    guard = 0;
    while ((snd_l !== 16'sh1234 || snd_r !== 16'sh5678) && guard < 10000) begin
      @(posedge clk); guard = guard + 1;
    end
    if (snd_l !== 16'sh1234 || snd_r !== 16'sh5678)
      fail($sformatf("Case 4 post-reboot playback: got L=%04x R=%04x want 1234 5678", snd_l, snd_r));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_SOFT_REBOOT: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_PCM86_SOFT_REBOOT: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PCM86_SOFT_REBOOT: watchdog expired");
  end
endmodule

`default_nettype wire
