`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The -86 board's rhythm against 0xA460 bit 0, as the Xe10 plays it: with the extension closed the snare programmed and keyed through the base bank is never keyed and the output does not move, and with it open the same writes key the snare (docs/probes/PCMVOL3-XE10.TXT, PCMVOL3 on sound board 1: -85 dBFS, the recorder's floor, until 0xA460 <- 01, then -24 dBFS); a rhythm pan written while closed is dropped (docs/probes/RHYEN-XE10.TXT b_pan: L written open, R written closed, keyed after reopening, plays L only); closing the extension does not key a sounding drum off and does not mute it: the snare closed 40 us after its key keeps its key bit and, 1-3 ms after the key, spans on each side within 1/64 (0.14 dB) of the same snare left open (d_close: the cymbal closed 60 ms into it measures as top_ref, the cymbal left open, in every window, docs/probes/RHYEN-steps-XE10.txt SEG 0B, 0D); with extend held from reset (the Speak Board, pc9821_system.sv `.extend(sound_extend || board_spb)`) the snare plays with no 0xA460 write.
//
// EXPECTED VALUES. The silence while closed and the sound once open are the Xe10's
// (docs/probes/PCMVOL3-XE10.TXT: -85 dBFS against -24 dBFS). The pan and the drum at the
// close are kit 10's (docs/probes/RHYEN-XE10.TXT, decoded in
// docs/probes/RHYEN-steps-XE10.txt): b_pan L -24.10 R -83.05 dBFS against sd_l L -24.10
// R -83.13; d_close key+[0,60] ms L -25.56, key+[80,250] ms L -32.06, key+[280,640] ms
// L -40.76, each equal to top_ref's. The internal taps only let the bench see the chip state
// those writes produce. The rhythm image is all zero here, which is NOT silence
// (RHYTHM_ROM.v: an all-zero ADPCM-A nibble steps +2 per sample), so a keyed drum moves the
// output on each side its pan enables.

module tb_pc9821_opna_rhythm_enable;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg        extend = 0;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;
  reg        rhythm_we = 0;
  reg [11:0] rhythm_waddr = 0;
  reg [15:0] rhythm_wdata = 0;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(extend),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  wire        a_cen6   = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.cen6;
  wire [5:0]  a_cur    = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.cur_ch;
  wire [7:0]  a_cmdcpy = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.aon_cmd_cpy;
  wire [7:0]  aon_a    = dut.u_opna.u_jt08.u_jt12.aon_a;
  wire [7:0]  wrq_cnt  = {1'b0, dut.wrq_cnt};

  // The drums the chip's key word started, sampled where the rhythm unit takes it.
  reg  [5:0]  keyed = 6'd0;
  always @(posedge clk)
    if (a_cen6 && a_cur[5] && !a_cmdcpy[7]) keyed <= keyed | a_cmdcpy[5:0];

  // The output's range over a window.
  reg                 watch = 1'b0;
  reg signed [19:0]   lo_l, hi_l, lo_r, hi_r;
  always @(posedge clk)
    if (watch) begin
      if (snd_l < lo_l) lo_l <= snd_l;
      if (snd_l > hi_l) hi_l <= snd_l;
      if (snd_r < lo_r) lo_r <= snd_r;
      if (snd_r > hi_r) hi_r <= snd_r;
    end

  integer errors = 0;
  integer n, k;
  integer ref_sl, ref_sr, cls_sl, cls_sr;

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
      repeat (50) @(negedge clk);
    end
  endtask

  task automatic wait_drain;
    begin
      n = 0;
      while ((wrq_cnt != 8'd0 || dut.dr_state != 2'd0) && n < 400000) begin
        @(posedge clk); n = n + 1;
      end
      if (n >= 400000) fail("the OPNA write queue never drained");
    end
  endtask

  // PCMVOL3's rhythm segment (tools/hwprobe/pcmvol/pcmvol2_decode.py RHY_PROG, RHY_HITS):
  // total level 3F, every instrument DF (both sides, IL 1F), all drums off, then the
  // snare's dump-and-key pair.
  task automatic snare;
    begin
      bus_out(16'h0188, 8'h11); bus_out(16'h018A, 8'h3F);
      for (k = 0; k < 6; k = k + 1) begin
        bus_out(16'h0188, 8'h18 + k[7:0]); bus_out(16'h018A, 8'hDF);
      end
      bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'hBF);
      bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'h82);
      bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'h02);
    end
  endtask

  // Play the snare and watch the output for 2 ms after the writes drain.
  task automatic hit(output [5:0] kd, output integer span);
    begin
      keyed = 6'd0;
      @(posedge clk);
      lo_l = 20'sh7FFFF; hi_l = -20'sh80000; lo_r = 20'sh7FFFF; hi_r = -20'sh80000;
      snare;
      wait_drain;
      watch = 1'b1;
      repeat (100_000) @(posedge clk);
      watch = 1'b0;
      kd   = keyed;
      span = (hi_l - lo_l) > (hi_r - lo_r) ? (hi_l - lo_l) : (hi_r - lo_r);
    end
  endtask

  task automatic expect_silent(input [8*48-1:0] tag);
    reg [5:0] kd; integer span;
    begin
      hit(kd, span);
      $display("%0s: keyed %06b, output span %0d", tag, kd, span);
      if (kd !== 6'd0) begin
        $display("FAIL: %0s: the snare was keyed (%06b) with the extension closed @ %0t", tag, kd, $time);
        errors = errors + 1;
      end
      if (span > 16) begin
        $display("FAIL: %0s: the output moved by %0d with the extension closed @ %0t", tag, span, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_plays(input [8*48-1:0] tag);
    reg [5:0] kd; integer span;
    begin
      hit(kd, span);
      $display("%0s: keyed %06b, output span %0d", tag, kd, span);
      if (kd !== 6'b000010) begin
        $display("FAIL: %0s: the drums keyed are %06b, the snare (000010) expected @ %0t", tag, kd, $time);
        errors = errors + 1;
      end
      if (span < 256) begin
        $display("FAIL: %0s: the output moved only by %0d with the snare keyed @ %0t", tag, span, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic do_reset(input ext);
    begin
      @(negedge clk); reset = 1; extend = ext;
      repeat (40) @(posedge clk);
      @(negedge clk); reset = 0;
      repeat (2000) @(posedge clk);
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    // The all-zero rhythm image, written through the pack port.
    @(negedge clk); rhythm_we = 1;
    for (k = 0; k < 4096; k = k + 1) begin
      rhythm_waddr = k[11:0]; rhythm_wdata = 16'h0000; @(negedge clk);
    end
    rhythm_we = 0;

    // ---- 1. out of reset the extension is closed: the snare stays silent ----
    do_reset(1'b0);
    expect_silent("closed, as found");
    expect_silent("closed, again");

    // ---- 2. 0xA460 <- 01: the same writes play ----------------------------
    extend = 1'b1;
    repeat (20) @(posedge clk);
    expect_plays("after 0xA460 <- 01");
    expect_plays("open, again");

    // ---- 3. d_close: closing does not key the sounding snare off or mute it ----
    // The reference: the same snare, left open, measured in the same window after its key.
    keyed = 6'd0;
    bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'h02);
    wait_drain;
    repeat (2000) @(posedge clk);
    repeat (2) @(posedge clk);
    wait_drain;
    repeat (50_000) @(posedge clk);
    lo_l = 20'sh7FFFF; hi_l = -20'sh80000; lo_r = 20'sh7FFFF; hi_r = -20'sh80000;
    watch = 1'b1; repeat (100_000) @(posedge clk); watch = 1'b0;
    ref_sl = hi_l - lo_l; ref_sr = hi_r - lo_r;
    $display("top_ref (left open): output L %0d..%0d R %0d..%0d", lo_l, hi_l, lo_r, hi_r);
    if (ref_sl < 256 || ref_sr < 256) fail("the reference snare did not sound");
    repeat (4_000_000) @(posedge clk);
    keyed = 6'd0;
    bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'h02);
    wait_drain;
    repeat (2000) @(posedge clk);
    if (keyed !== 6'b000010) fail("the snare was not keyed before the close");
    extend = 1'b0;
    repeat (2) @(posedge clk);
    wait_drain;
    if (aon_a !== 8'h02) begin
      $display("FAIL: the rhythm key word is %02x after the close, the snare's 02 expected @ %0t", aon_a, $time);
      errors = errors + 1;
    end
    // 1 ms past the close (the window the pre-close output path needs to settle), then 2 ms.
    repeat (50_000) @(posedge clk);
    lo_l = 20'sh7FFFF; hi_l = -20'sh80000; lo_r = 20'sh7FFFF; hi_r = -20'sh80000;
    watch = 1'b1; repeat (100_000) @(posedge clk); watch = 1'b0;
    $display("after the close: output L %0d..%0d R %0d..%0d", lo_l, hi_l, lo_r, hi_r);
    cls_sl = hi_l - lo_l; cls_sr = hi_r - lo_r;
    if (cls_sl < 256 || cls_sr < 256) fail("the sounding snare stopped at the close");
    if (cls_sl > ref_sl + ref_sl / 64 || cls_sl < ref_sl - ref_sl / 64 ||
        cls_sr > ref_sr + ref_sr / 64 || cls_sr < ref_sr - ref_sr / 64)
    begin
      $display("FAIL: d_close: the closed snare spans L %0d R %0d, the snare left open L %0d R %0d @ %0t",
               cls_sl, cls_sr, ref_sl, ref_sr, $time);
      errors = errors + 1;
    end
    repeat (4_000_000) @(posedge clk);
    expect_silent("closed again after the close");

    // ---- b_pan: a rhythm pan written while closed is dropped ---------------
    extend = 1'b1;
    repeat (20) @(posedge clk);
    bus_out(16'h0188, 8'h19); bus_out(16'h018A, 8'h9F);
    wait_drain;
    extend = 1'b0;
    repeat (20) @(posedge clk);
    bus_out(16'h0188, 8'h19); bus_out(16'h018A, 8'h5F);
    wait_drain;
    extend = 1'b1;
    repeat (20) @(posedge clk);
    keyed = 6'd0;
    bus_out(16'h0188, 8'h10); bus_out(16'h018A, 8'h02);
    wait_drain;
    lo_l = 20'sh7FFFF; hi_l = -20'sh80000; lo_r = 20'sh7FFFF; hi_r = -20'sh80000;
    watch = 1'b1; repeat (100_000) @(posedge clk); watch = 1'b0;
    $display("b_pan: keyed %06b, output L %0d..%0d R %0d..%0d", keyed, lo_l, hi_l, lo_r, hi_r);
    if (keyed !== 6'b000010) fail("b_pan: the snare was not keyed after reopening");
    if ((hi_l - lo_l) < 256) fail("b_pan: the left output does not carry the snare (pan L written open)");
    if ((hi_r - lo_r) > 16) fail("b_pan: the snare sounds on the right: the pan written closed was kept");

    // ---- 4. extend held from reset (the Speak Board): plays at once --------
    do_reset(1'b1);
    expect_plays("extend held from reset");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_RHYTHM_ENABLE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_RHYTHM_ENABLE: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_RHYTHM_ENABLE: TIMEOUT");
  end
endmodule
