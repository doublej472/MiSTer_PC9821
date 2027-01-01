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
  wire       io_rd_wait, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq), .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // FM sample cadence (7.9872 MHz / 144 = 55,466.67 Hz) from public cen_out.
  localparam real FS_FM = 7987200.0 / 144.0;
  reg [7:0] cen_div144 = 8'd0;
  wire smp = cen_out && (cen_div144 == 8'd143);
  always @(posedge clk) begin
    if (reset) cen_div144 <= 8'd0;
    else if (cen_out) cen_div144 <= (cen_div144 == 8'd143) ? 8'd0 : (cen_div144 + 8'd1);
  end

  integer errors = 0;
  integer pending_writes = 0;
  integer n;

  // ==== CHECKS ====
  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      pending_writes = pending_writes + 1;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    integer need_cen;
    begin
      need_cen = (pending_writes + 2) * 230;
      n = 0;
      while (n < need_cen) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
      pending_writes = 0;
    end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
        @(posedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  // Program one single-carrier sine voice (alg 7, MUL=4, AR=31, DR=0, SR=0, RR=15) on ch (0..2)
  // with only slot `op_off` (0, 4, 8, 12) audible at TL=0.
  task automatic setup_voice(input [7:0] ch, input [7:0] op_off);
    integer o;
    begin
      opw(8'h28, ch);
      for (o = 0; o < 16; o = o + 4) begin
        opw(8'h30 + o[7:0] + ch, 8'h04);
        opw(8'h40 + o[7:0] + ch, (o[7:0] == op_off) ? 8'h00 : 8'h7F);
        opw(8'h50 + o[7:0] + ch, 8'h1F);
        opw(8'h60 + o[7:0] + ch, 8'h00);
        opw(8'h70 + o[7:0] + ch, 8'h00);
        opw(8'h80 + o[7:0] + ch, 8'h0F);
        opw(8'h90 + o[7:0] + ch, 8'h00);
      end
      opw(8'hB0 + ch, 8'h07);
      opw(8'hB4 + ch, 8'hC0);
      wait_drain;
    end
  endtask

  // Measure the sounding tone frequency on public snd_l via rising zero-crossings over `ncycles` periods.
  // YM2608 carrier frequency: F = MUL * Fnum * fs / 2^(21 - block), here MUL = 4.
  task automatic expect_pitch(input [8*24-1:0] what, input [2:0] want_blk, input [10:0] want_fnum,
                              input integer ncycles);
    real exp_hz, got_hz;
    integer s_cnt, edges, s0, s1, prev_s, cur_s, pk;
    begin
      exp_hz = (4.0 * real'(want_fnum) * FS_FM) / real'(1 << (21 - want_blk));
      samples(128);
      s_cnt = 0; edges = 0; s0 = 0; s1 = 0; prev_s = snd_l; pk = 0;
      while (edges <= ncycles && s_cnt < 30000) begin
        @(posedge clk);
        if (smp) begin
          s_cnt = s_cnt + 1;
          cur_s = snd_l;
          if (cur_s > pk) pk = cur_s;
          if (prev_s <= 0 && cur_s > 0) begin
            if (edges == 0) s0 = s_cnt;
            s1 = s_cnt;
            edges = edges + 1;
          end
          prev_s = cur_s;
        end
      end
      if (pk < 1000 || edges <= ncycles) begin
        $display("FAIL: %0s did not produce a clean tone (peak=%0d edges=%0d)", what, pk, edges);
        errors = errors + 1;
      end else begin
        got_hz = (real'(ncycles) * FS_FM) / real'(s1 - s0);
        $display("%0s: %0.2f Hz (expected %0.2f Hz for block %0d F-number 0x%03x)",
                 what, got_hz, exp_hz, want_blk, want_fnum);
        if (got_hz < exp_hz * 0.98 || got_hz > exp_hz * 1.02) begin
          $display("FAIL: %0s sounded at %0.2f Hz, expected %0.2f Hz (block %0d F-number 0x%03x)",
                   what, got_hz, exp_hz, want_blk, want_fnum);
          errors = errors + 1;
        end
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // Prepare voices: channel 1 (op1 = +0), channel 2 (op1 = +0), channel 3 in 3CH mode (op3/S3 = +4, 0xA8/0xAC).
    opw(8'h27, 8'h40);
    setup_voice(8'd0, 8'd0);
    setup_voice(8'd1, 8'd0);
    setup_voice(8'd2, 8'd4);

    // A channel's high byte, then a CH3 operator's, then the channel's low byte.
    opw(8'hA4, 8'h2B); wait_drain;
    opw(8'hAD, 8'h11); wait_drain;
    opw(8'hA0, 8'h55); wait_drain;
    opw(8'h28, 8'hF0); wait_drain;
    expect_pitch("channel 1", 3'd5, 11'h355, 16);
    opw(8'h28, 8'h00); wait_drain;
    samples(400);

    // A CH3 operator's high byte, then a channel's, then the operator's low byte and the channel's.
    opw(8'hAC, 8'h1A); wait_drain;
    opw(8'hA5, 8'h0C); wait_drain;
    opw(8'hA8, 8'h66); wait_drain;
    opw(8'hA1, 8'h77); wait_drain;

    // Sound CH3 operator (A8/AC -> block 3, F-number 0x266, 259.8 Hz).
    opw(8'h28, 8'hF2); wait_drain;
    expect_pitch("CH3 operator (A8)", 3'd3, 11'h266, 8);
    opw(8'h28, 8'h02); wait_drain;
    samples(400);

    // Sound channel 2 (A1/A5 -> block 1, F-number 0x477, 120.9 Hz).
    opw(8'h28, 8'hF1); wait_drain;
    expect_pitch("channel 2", 3'd1, 11'h477, 6);
    opw(8'h28, 8'h01); wait_drain;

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
