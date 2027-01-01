`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The FM side of 0xA460 bit 0 and of register 0x29 bit 7 (SCH), as the Xe10 plays them (docs/probes/RHYEN-XE10.TXT, kit 10, and docs/probes/ADPCMB-XE10.TXT, kit 11, on sound board 1, both passes each): FM channel 1 keeps its pan while the extension is closed (e_closed, pan L: L only), a base-bank 0xB4 write made while closed is dropped whether played closed (e_cw) or after reopening (e_store), a 0x29 write made while closed is dropped (f_store), with 0x29 bit 7 set a 0x28 key-on F4 plays channel 4 (f_on) and with it clear the same key-on plays channel 1 alone at channel 1's own level (f_off: L only, equal to e_l); a channel-4 voice keyed with bit 7 set keeps sounding after 0x29 <- 00 and a 0x28 <- 04 key-off made then does not reach it (YM2608-LLE fmopna_impl.c:940-944, the die's key match; not captured); channel 4 sounding at the close plays on while closed and after reopening at its open level (g_close), channel 4 keyed with 0x28 <- F4 while closed sounds closed and after opening (g_keyc), channel 4's TL written closed through 0x18C/0x18E is dropped (g_xw), a base-bank 0x22 <- 0D (LFO on) written closed is dropped (l_store: no AM) and an LFO set open keeps modulating while closed (l_closed: AM as l_on).
//
// EXPECTED VALUES. The Xe10 rows of docs/probes/RHYEN-XE10.TXT and their decode
// (docs/probes/RHYEN-steps-XE10.txt): e_l L -18.22 R -90.88 dBFS; e_closed L -18.22 R
// -91.03; e_cw L -18.22 R -90.96; e_store L -18.22 R -90.76; f_on L -18.21 R -18.51; f_off
// L -18.22 R -90.61; f_store L -18.22 R -90.93. The key alias with SCH clear is the YM2608
// die's key-on match (YM2608-LLE fmopna_impl.c:940-944: the key's channel bit 2 counts only
// with reg_sch, which a 0x29 write sets from bit 7 at :603-606 and reset clears at :482).
// Kit 11 (docs/probes/ADPCMB-steps-XE10.txt, both passes): g_on L -18.22 R -18.51 dBFS;
// g_close open, closed and reopened windows each L -18.21/-18.22 R -18.51 (+0.0 dB); g_keyc
// closed and reopened L -18.21 R -18.51; g_xw L -18.21 R -18.51 (the TL-7F write lost);
// l_off AM 0.2 dB, l_on AM 10.6 dB, l_store AM 0.2 dB, l_closed AM 10.5/10.6 dB (0x22 = 0D,
// 0xB4 = F7, operator 1 AM on; tools/hwprobe/adpcmb/adpcmb.s scr_l_*).
// The voice is the probe's (tools/hwprobe/rhyen/rhyen_decode.py fm_prog: algorithm 7, one
// carrier at TL 0, 440 Hz). "Carries" is a swing past +-2048 (one TL-0 carrier is +-4096
// here, tb_pc9821_opna); "silent" is a swing inside +-64. "Modulated" is a peak ratio over
// 26 windows of 4 ms (one 9.6 Hz LFO period) past 6 dB, "steady" under 2 dB.

module tb_pc9821_opna_extend;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg        extend = 0;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(extend),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;
  integer pending_writes = 0;
  integer n, k;
  integer l_lo, l_hi, r_lo, r_hi;
  integer el_peak, ch4_peak;
  integer w, wpk, wmin, wmax;

  // ==== CHECKS ====
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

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

  task automatic opx(input [7:0] r, input [7:0] v);
    begin bus_out(16'h018C, r); bus_out(16'h018E, v); end
  endtask

  // Wait for every queued write (at most 216 cen per FM data write) to drain via cen_out.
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

  // rhyen_decode.py fm_prog(bank, pan): channel 1 (bank 0) or channel 4 (bank 1).
  task automatic fm_prog(input bank, input [7:0] pan);
    begin
      opw(8'h22, 8'h00); opw(8'h27, 8'h00); opw(8'h28, bank ? 8'h04 : 8'h00);
      for (k = 0; k < 4; k = k + 1) if (bank) opx(8'h30 + 4 * k[7:0], 8'h01); else opw(8'h30 + 4 * k[7:0], 8'h01);
      if (bank) begin opx(8'h40, 8'h00); opx(8'h44, 8'h7F); opx(8'h48, 8'h7F); opx(8'h4C, 8'h7F); end
      else      begin opw(8'h40, 8'h00); opw(8'h44, 8'h7F); opw(8'h48, 8'h7F); opw(8'h4C, 8'h7F); end
      for (k = 0; k < 4; k = k + 1) begin
        if (bank) begin
          opx(8'h50 + 4 * k[7:0], 8'h1F); opx(8'h60 + 4 * k[7:0], 8'h00); opx(8'h70 + 4 * k[7:0], 8'h00);
          opx(8'h80 + 4 * k[7:0], 8'h0F); opx(8'h90 + 4 * k[7:0], 8'h00);
        end else begin
          opw(8'h50 + 4 * k[7:0], 8'h1F); opw(8'h60 + 4 * k[7:0], 8'h00); opw(8'h70 + 4 * k[7:0], 8'h00);
          opw(8'h80 + 4 * k[7:0], 8'h0F); opw(8'h90 + 4 * k[7:0], 8'h00);
        end
      end
      if (bank) begin opx(8'hB0, 8'h07); opx(8'hB4, pan); opx(8'hA0, 8'h08); opx(8'hA4, 8'h2A); opx(8'hA0, 8'h08); end
      else      begin opw(8'hB0, 8'h07); opw(8'hB4, pan); opw(8'hA0, 8'h08); opw(8'hA4, 8'h2A); opw(8'hA0, 8'h08); end
      wait_drain;
    end
  endtask

  // Both outputs' range over 6 ms (2.6 periods of 440 Hz), after 1 ms to settle.
  task automatic measure;
    begin
      wait_drain;
      repeat (50_000) @(posedge clk);
      l_lo = 0; l_hi = 0; r_lo = 0; r_hi = 0;
      for (n = 0; n < 300_000; n = n + 1) begin
        @(posedge clk);
        if (snd_l > l_hi) l_hi = snd_l;
        if (snd_l < l_lo) l_lo = snd_l;
        if (snd_r > r_hi) r_hi = snd_r;
        if (snd_r < r_lo) r_lo = snd_r;
      end
    end
  endtask

  // want: 2'b10 L only, 2'b01 R only, 2'b11 both, 2'b00 silent.
  task automatic expect_sides(input [8*56-1:0] tag, input [1:0] want);
    reg carry_l, carry_r, quiet_l, quiet_r;
    begin
      measure;
      $display("%0s: snd_l %0d .. %0d, snd_r %0d .. %0d", tag, l_lo, l_hi, r_lo, r_hi);
      carry_l = (l_hi >= 2048) && (l_lo <= -2048);
      carry_r = (r_hi >= 2048) && (r_lo <= -2048);
      quiet_l = (l_hi < 64) && (l_lo > -64);
      quiet_r = (r_hi < 64) && (r_lo > -64);
      if (want[1] ? !carry_l : !quiet_l) begin
        $display("FAIL: %0s: the left output %0s @ %0t", tag, want[1] ? "does not carry the note" : "is not silent", $time);
        errors = errors + 1;
      end
      if (want[0] ? !carry_r : !quiet_r) begin
        $display("FAIL: %0s: the right output %0s @ %0t", tag, want[0] ? "does not carry the note" : "is not silent", $time);
        errors = errors + 1;
      end
    end
  endtask

  // The left output's peak in each of 26 windows of 4 ms after 1 ms to settle, and the
  // largest over the smallest: 9.6 Hz is one period in 104 ms.
  task automatic expect_am(input [8*56-1:0] tag, input modulated);
    begin
      wait_drain;
      repeat (50_000) @(posedge clk);
      wmin = 32'h7FFF_FFFF; wmax = 0;
      for (w = 0; w < 26; w = w + 1) begin
        wpk = 0;
        for (n = 0; n < 200_000; n = n + 1) begin
          @(posedge clk);
          if (snd_l > wpk) wpk = snd_l;
        end
        if (wpk < wmin) wmin = wpk;
        if (wpk > wmax) wmax = wpk;
      end
      $display("%0s: window peaks %0d .. %0d", tag, wmin, wmax);
      if (wmin < 64) begin
        $display("FAIL: %0s: the note does not sound in every window @ %0t", tag, $time);
        errors = errors + 1;
      end
      else if (modulated ? (wmax * 100 < wmin * 200) : (wmax * 100 > wmin * 126)) begin
        $display("FAIL: %0s: the output is %0s @ %0t", tag, modulated ? "steady, no LFO" : "modulated", $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic all_off;
    begin opw(8'h28, 8'h00); opw(8'h28, 8'h01); opw(8'h28, 8'h02); opw(8'h28, 8'h04); opw(8'h28, 8'h05); opw(8'h28, 8'h06); wait_drain; repeat (200_000) @(posedge clk); end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // ---- e_l, e_closed, e_cw, e_store: channel 1, pan L written open ----
    extend = 1'b1;
    opw(8'h29, 8'h80);
    fm_prog(1'b0, 8'h80);
    opw(8'h28, 8'hF0);
    expect_sides("e_l (pan L, open)", 2'b10);
    el_peak = l_hi;
    extend = 1'b0;
    expect_sides("e_closed (pan L, played closed)", 2'b10);
    opw(8'hB4, 8'h40);
    expect_sides("e_cw (R written closed, played closed)", 2'b10);
    extend = 1'b1;
    expect_sides("e_store (R written closed, played open)", 2'b10);
    all_off;

    // ---- f_on: 0x29 <- 80, channel 4 (extended 0xB4 = C0) keyed F4 ----
    fm_prog(1'b0, 8'h80);
    fm_prog(1'b1, 8'hC0);
    opw(8'h29, 8'h80);
    opw(8'h28, 8'hF4);
    expect_sides("f_on (0x29 = 80, key F4)", 2'b11);
    ch4_peak = l_hi;
    // g_close: channel 4 sounding at the close plays on, closed and reopened, at its level.
    extend = 1'b0;
    expect_sides("g_close (channel 4 while closed)", 2'b11);
    if (l_hi * 10 < ch4_peak * 9) begin
      $display("FAIL: g_close: the closed peak %0d is under the open %0d @ %0t", l_hi, ch4_peak, $time);
      errors = errors + 1;
    end
    extend = 1'b1;
    expect_sides("g_close (channel 4 after reopening)", 2'b11);
    // 0x29 bit 7 cleared under a sounding channel 4: the die model's key match only (not captured).
    opw(8'h29, 8'h00);
    expect_sides("channel 4 after 0x29 <- 00 (LLE)", 2'b11);
    opw(8'h28, 8'h04);
    expect_sides("channel 4 after 0x28 <- 04 with SCH clear (LLE)", 2'b11);
    opw(8'h29, 8'h80);
    all_off;

    // ---- f_off: 0x29 <- 00, key F4 plays channel 1 (pan L) ----
    opw(8'h29, 8'h00);
    opw(8'h28, 8'hF4);
    expect_sides("f_off (0x29 = 00, key F4)", 2'b10);
    if (l_hi * 10 < el_peak * 9 || l_hi * 10 > el_peak * 11) begin
      $display("FAIL: f_off: the left peak %0d is not channel 1's own (%0d) @ %0t", l_hi, el_peak, $time);
      errors = errors + 1;
    end
    opw(8'h28, 8'h00);
    all_off;

    // ---- f_store: 0x29 <- 00 open, 80 written closed, reopened, key F4 ----
    opw(8'h29, 8'h00);
    extend = 1'b0;
    repeat (20) @(posedge clk);
    opw(8'h29, 8'h80);
    wait_drain;
    extend = 1'b1;
    repeat (20) @(posedge clk);
    opw(8'h28, 8'hF4);
    expect_sides("f_store (0x29 = 80 written closed)", 2'b10);
    opw(8'h28, 8'h00);
    all_off;

    // ---- g_keyc: channel 4 programmed open, keyed 0x28 <- F4 while closed ----
    fm_prog(1'b1, 8'hC0);
    opw(8'h29, 8'h80);
    extend = 1'b0;
    repeat (20) @(posedge clk);
    opw(8'h28, 8'hF4);
    expect_sides("g_keyc (keyed and played closed)", 2'b11);
    extend = 1'b1;
    expect_sides("g_keyc (after opening)", 2'b11);
    opw(8'h28, 8'h04);
    all_off;

    // ---- g_xw: channel 4's operator-1 TL <- 7F written closed through 0x18C/0x18E ----
    fm_prog(1'b1, 8'hC0);
    opx(8'h48, 8'h7F);
    extend = 1'b0;
    repeat (20) @(posedge clk);
    opx(8'h40, 8'h7F);
    wait_drain;
    extend = 1'b1;
    repeat (20) @(posedge clk);
    opw(8'h28, 8'hF4);
    expect_sides("g_xw (TL 7F written closed, played open)", 2'b11);
    opw(8'h28, 8'h04);
    all_off;

    // ---- l_on, l_store, l_closed: channel 1, 0xB4 = F7, operator 1 AM on ----
    fm_prog(1'b0, 8'hF7);
    opw(8'h60, 8'h80);
    opw(8'h22, 8'h0D);
    opw(8'h28, 8'hF0);
    expect_am("l_on (0x22 = 0D written open)", 1'b1);
    opw(8'h28, 8'h00);
    all_off;
    fm_prog(1'b0, 8'hF7);
    opw(8'h60, 8'h80);
    extend = 1'b0;
    repeat (20) @(posedge clk);
    opw(8'h22, 8'h0D);
    wait_drain;
    extend = 1'b1;
    repeat (20) @(posedge clk);
    opw(8'h28, 8'hF0);
    expect_am("l_store (0x22 = 0D written closed)", 1'b0);
    opw(8'h28, 8'h00);
    all_off;
    fm_prog(1'b0, 8'hF7);
    opw(8'h60, 8'h80);
    opw(8'h22, 8'h0D);
    extend = 1'b0;
    repeat (20) @(posedge clk);
    opw(8'h28, 8'hF0);
    expect_am("l_closed (0x22 = 0D written open, played closed)", 1'b1);
    opw(8'h28, 8'h00);
    extend = 1'b1;
    opw(8'h22, 8'h00);
    all_off;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_EXTEND: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_EXTEND: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_EXTEND: TIMEOUT");
  end
endmodule
