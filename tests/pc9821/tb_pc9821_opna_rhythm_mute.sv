`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A rhythm drum whose combined attenuation (instrument level ^ 1F) + (rhythm total level ^ 3F) is 63 or more is silent, as the YM2608 mutes it (YM2608-LLE fmopna_impl.c:2681-2684 and :2698, the multiplier not loaded at tl == 63; ymfm ymfm_adpcm.cpp:226-230 `if (vol >= 63)` returns before the output), while one at 62 still sounds: written through the -86 board's ports, the bass drum keyed with 0x18 = DF and 0x11 = 01 (62) reaches the six-drum bus, and keyed with 0x18 = DF and 0x11 = 00 (63) or 0x18 = DE and 0x11 = 00 (64) leaves the bus at exactly 0 for the whole note. FAIL-FIRST: before the LOCAL FIX (PC-98 core, rhythm mute at 63) in jt08_adpcm_gain only 64 and above were muted, and at 63 the drum reached the bus at about 1/32 of its full level (-47.6 dB).
//
// EXPECTED VALUES. The die's rhythm level path, fmopna_impl.c:2681-2684 `int tl =
// (((chip->rss_params[1] & 0x1f) | 0x20) + chip->rss_tl_l + 1) ^ 63; ... if ((tl & 64) == 0 ||
// !key) tl = 63; else tl &= 63;` and :2698 `int load = chip->rss_cnt1[1] == 5 && tl != 63;`: for
// IL + TL >= 31 that tl equals (IL ^ 1F) + (TL ^ 3F), and below it tl is forced to 63, so the
// multiplier is loaded (the drum sounds) exactly when that sum is 62 or less. ymfm
// adpcm_a_channel::output agrees (ymfm_adpcm.cpp:226 `int vol =
// (m_regs.ch_instrument_level(m_choffs) ^ 0x1f) + (m_regs.total_level() ^ 0x3f);`, :229 `if
// (vol >= 63)` return). The rhythm ROM is left all zero: an all-zero ADPCM-A stream is not
// silent (each code-0 nibble steps the sample +2), so a drum that is not muted reaches the bus.

module tb_pc9821_opna_rhythm_mute;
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

  // FM sample pulse (7.9872 MHz / 144) from public cen_out; with FM/SSG silent, snd_l/snd_r
  // carry the rhythm drum bus directly.
  reg [7:0] cen_div144 = 8'd0;
  wire smp = cen_out && (cen_div144 == 8'd143);
  always @(posedge clk) begin
    if (reset) cen_div144 <= 8'd0;
    else if (cen_out) cen_div144 <= (cen_div144 == 8'd143) ? 8'd0 : (cen_div144 + 8'd1);
  end
  wire signed [19:0] bus_l = snd_l;
  wire signed [19:0] bus_r = snd_r;

  integer errors = 0;
  integer pending_writes = 0;
  integer n;
  integer peak;
  reg     watching = 0;

  // ==== CHECKS ====
  always @(negedge clk) if (watching) begin
    if (bus_l > peak) peak = bus_l; if (-bus_l > peak) peak = -bus_l;
    if (bus_r > peak) peak = bus_r; if (-bus_r > peak) peak = -bus_r;
  end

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

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); wait_drain; end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
        @(negedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  // Key the bass drum at instrument level il and total level tl; return the bus's peak.
  task automatic play(input [7:0] il_reg, input [7:0] tl_reg, output integer pk);
    begin
      opw(8'h10, 8'h81);                    // dump (stop) the bass drum
      samples(64);
      opw(8'h11, tl_reg);
      opw(8'h18, il_reg);
      samples(16);                          // the level reaches the drum's gain slot
      peak = 0;
      watching = 1;
      opw(8'h10, 8'h01);                    // key the bass drum
      samples(3000);
      watching = 0;
      pk = peak;
    end
  endtask

  integer pk62, pk63, pk64;

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    play(8'hDF, 8'h01, pk62);
    play(8'hDF, 8'h00, pk63);
    play(8'hDE, 8'h00, pk64);
    $display("drum-bus peak at combined attenuation 62 / 63 / 64: %0d / %0d / %0d (the die: sounding / 0 / 0)",
             pk62, pk63, pk64);
    if (pk62 == 0) begin
      $display("FAIL: the bass drum at combined attenuation 62 never reached the bus (stimulus)");
      errors = errors + 1;
    end
    if (pk63 != 0) begin
      $display("FAIL: the bass drum at combined attenuation 63 reached the bus (peak %0d); the die mutes it", pk63);
      errors = errors + 1;
    end
    if (pk64 != 0) begin
      $display("FAIL: the bass drum at combined attenuation 64 reached the bus (peak %0d); the die mutes it", pk64);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_RHYTHM_MUTE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_RHYTHM_MUTE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_RHYTHM_MUTE: TIMEOUT");
  end
endmodule
