`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608 keeps two block/F-number high latches, one for the channel registers 0xA4-0xA6 and one for the CH3 per-operator registers 0xAC-0xAE (YM2608-LLE fmopna_impl.c:782-785, reg_a4 feeding reg_freq and reg_ac feeding reg_freq_3ch; NP2kai sound/opngenc.c:575-591, keyfunc[0] for 0xA4 and keyfunc[chpos + 1] for 0xAC), so a CH3 operator high byte written between a channel's high and low bytes leaves that channel's block and F-number alone, and the mirror order leaves the CH3 operator's alone: written through the -86 board's ports, A4 = 2B, AD = 11, A0 = 55 gives channel 1 block 5 / F-number 0x355, and AC = 1A, A5 = 0C, A8 = 66, A1 = 77 gives the CH3 operator block 3 / F-number 0x266 and channel 2 block 1 / F-number 0x477. FAIL-FIRST: before the LOCAL FIX (PC-98 core, CH3 F-number latch) in jt12_mmr one latch served both register groups, so channel 1 took block 2 / F-number 0x155 and the CH3 operator block 1 / F-number 0x466.
//
// EXPECTED VALUES. The die's register file: fmopna_impl.c:782-785 `chip->reg_a4[0] =
// chip->fm_isa4 ? (chip->fm_data[1] & 0x3f) : chip->reg_a4[1]; chip->reg_freq[0][0] =
// chip->fm_isa0 ? (chip->fm_data[1] & 0xff) | (chip->reg_a4[1] << 8) ...; chip->reg_ac[0] =
// chip->fm_isac ? ... chip->reg_freq_3ch[0][0] = chip->fm_isa8 ? (chip->fm_data[1] & 0xff) |
// (chip->reg_ac[1] << 8)`, the address decode at :919-922 (0xA0, 0xA4, 0xA8, 0xAC each a
// group of its own). NP2kai's opngenc.c:575-591 keeps the two groups' high bytes apart as well.
// The values are {high[5:3], high[2:0], low}: 2B -> block 5, F-number 0x3xx; 11 -> block 2,
// 0x1xx; 1A -> block 3, 0x2xx; 0C -> block 1, 0x4xx. The bench reads the register file the
// writes produce (jt12_reg_ch's per-channel block/F-number and jt12_mmr's CH3 operator copy).

module tb_pc9821_opna_fnum_latch;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  wire        smp      = dut.u_opna.u_jt08.u_jt12.clk_en && dut.u_opna.u_jt08.u_jt12.zero;
  wire [ 2:0] ch1_blk  = dut.u_opna.u_jt08.u_jt12.u_mmr.u_reg.u_regch.reg_block[0];
  wire [10:0] ch1_fnum = dut.u_opna.u_jt08.u_jt12.u_mmr.u_reg.u_regch.reg_fnum[0];
  wire [ 2:0] ch2_blk  = dut.u_opna.u_jt08.u_jt12.u_mmr.u_reg.u_regch.reg_block[1];
  wire [10:0] ch2_fnum = dut.u_opna.u_jt08.u_jt12.u_mmr.u_reg.u_regch.reg_fnum[1];
  wire [ 2:0] op3_blk  = dut.u_opna.u_jt08.u_jt12.u_mmr.block_ch3op3;
  wire [10:0] op3_fnum = dut.u_opna.u_jt08.u_jt12.u_mmr.fnum_ch3op3;

  integer errors = 0;
  integer n;

  // ==== CHECKS ====
  task automatic expect_bf(input [8*24-1:0] what, input [2:0] blk, input [10:0] fnum,
                           input [2:0] want_blk, input [10:0] want_fnum);
    begin
      $display("%0s: block %0d F-number 0x%03x (the die's block %0d F-number 0x%03x)",
               what, blk, fnum, want_blk, want_fnum);
      if (blk !== want_blk || fnum !== want_fnum) begin
        $display("FAIL: %0s holds block %0d F-number 0x%03x, the die's block %0d F-number 0x%03x",
                 what, blk, fnum, want_blk, want_fnum);
        errors = errors + 1;
      end
    end
  endtask

  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    begin
      n = 0;
      while ((dut.wrq_cnt != 0 || dut.dr_state != 2'd0) && n < 2_000_000) begin
        @(posedge clk); n = n + 1;
      end
      if (n >= 2_000_000) begin
        $display("FAIL: the OPNA write queue never drained @ %0t", $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 5_000_000 && k < count; n = n + 1) begin
        @(negedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // A channel's high byte, then a CH3 operator's, then the channel's low byte.
    opw(8'hA4, 8'h2B); wait_drain;
    opw(8'hAD, 8'h11); wait_drain;
    opw(8'hA0, 8'h55); wait_drain;
    samples(4);
    expect_bf("channel 1", ch1_blk, ch1_fnum, 3'd5, 11'h355);

    // A CH3 operator's high byte, then a channel's, then the operator's low byte and the channel's.
    opw(8'hAC, 8'h1A); wait_drain;
    opw(8'hA5, 8'h0C); wait_drain;
    opw(8'hA8, 8'h66); wait_drain;
    opw(8'hA1, 8'h77); wait_drain;
    samples(4);
    expect_bf("CH3 operator (A8)", op3_blk, op3_fnum, 3'd3, 11'h266);
    expect_bf("channel 2", ch2_blk, ch2_fnum, 3'd1, 11'h477);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_FNUM_LATCH: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_FNUM_LATCH: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_OPNA_FNUM_LATCH: TIMEOUT");
  end
endmodule
