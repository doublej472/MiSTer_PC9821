`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608's LFO amplitude modulation has the die's polarity, through the -86 board's ports: an operator with AM on (0x60 bit 7) in a channel with AMS 1, 2 or 3 (0xB4 bits 5-4) is attenuated by (am << 1) >> {7, 3, 1, 0}[AMS] with am = 63 - cnt[5:0] while LFO counter bit 6 is clear and cnt[5:0] while it is set (YM2608-LLE fmopna_impl.c:1300-1303, :1649-1655; ymfm_opn.cpp:229-234), so with the LFO off (0x22 = 00, the counter held at 0) such an operator sits 126 / 63 / 15 attenuation steps (11.8 / 5.9 / 1.4 dB) below the same operator with AM off (ymfm_opn.cpp:205-210 `m_lfo_am = IsOpnA ? 0x3f : 0x00;`), and when the LFO is switched on the added attenuation starts at its maximum and falls, as the Xe10 plays it (docs/probes/XAUTO2-XE10-AUDENV-decode.txt ENVF OAMK: depth_a=0.02 over the LFO-off half and the peak at t_peak=0.577, 0.077 s after the 0x22 <- 0B write at 0.500 s, which is 64 steps of 67 samples). FAIL-FIRST: before the LOCAL FIX (PC-98 core, LFO AM polarity) in jt12_eg_final the AM value was cnt[5:0] in the counter's first half, so an AM-on operator with the LFO off took no attenuation at all.
//
// EXPECTED VALUES. The AM term is the die's: fmopna_impl.c:1300-1303 `if (chip->lfo_cnt_load &
// 64) chip->lfo_am = chip->lfo_cnt_load & 63; else chip->lfo_am = (chip->lfo_cnt_load & 63) ^ 63;`,
// :1649-1655 `eg_am_shift[4] = {7, 3, 1, 0}` and `lfo_add = (chip->eg_am_l[1] << 1) >>
// eg_am_shift[...]`, `eg_output += lfo_add`, the sum railed at 1023 on carry (:1657, :1839-1840). The
// counter is held at 0 while 0x22 bit 3 is clear (:1287 `lfo_cnt_rst = (chip->reg_lfo[0] & 8) ==
// 0`, :1212). ymfm agrees (ymfm_opn.cpp:205-210 for the LFO-off case, :229-234 for the running
// one). The bench checks the attenuation the envelope stage hands on (jt12_eg_final's
// eg_limited) against that law for every slot at every clock, and counts how many AM-on slots
// it saw with the LFO off and at which LFO counter values with it on.

module tb_pc9821_opna_lfo_am;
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

  wire       smp = dut.u_opna.u_jt08.u_jt12.clk_en && dut.u_opna.u_jt08.u_jt12.zero;
  wire [6:0] lfo = dut.u_opna.u_jt08.u_jt12.gen_lfo.u_lfo.lfo_mod;

  // The envelope stage's AM junction (inputs and output of one slot at a time).
  wire [6:0] f_lfo    = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.lfo_mod;
  wire       f_amsen  = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.amsen;
  wire [1:0] f_ams    = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.ams;
  wire [6:0] f_tl     = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.tl;
  wire [9:0] f_eg     = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.eg_pure_in;
  wire       f_ssginv = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.ssg_inv;
  wire [9:0] f_out    = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.eg_limited;

  integer errors = 0;
  integer n, i;

  // ==== CHECKS ====
  // The die's AM term for counter value c and sensitivity s (fmopna_impl.c:1300-1303, :1649-1655).
  function automatic integer die_am_add(input [6:0] c, input en, input [1:0] s);
    integer am, sh;
    begin
      am = c[6] ? c[5:0] : (c[5:0] ^ 6'd63);
      case (s) 2'd0: sh = 7; 2'd1: sh = 3; 2'd2: sh = 1; default: sh = 0; endcase
      die_am_add = en ? ((am << 1) >> sh) : 0;
    end
  endfunction

  integer base, add, want, bad = 0;
  reg     checking = 0, lfo_on = 0;
  integer off_seen [0:3];            // AM-on slots seen unsaturated with the LFO off, per AMS
  reg     on_seen [0:127];           // LFO counter values seen on an AMS-3 AM-on slot, LFO on
  integer on_am [0:127];            // the AM term seen at each LFO counter value, AMS 3, LFO on
  integer on_steps = 0;
  reg [6:0] lfo_prev;

  initial begin
    for (i = 0; i < 4; i = i + 1) off_seen[i] = 0;
    for (i = 0; i < 128; i = i + 1) begin on_seen[i] = 0; on_am[i] = -1; end
  end

  always @(negedge clk) if (checking) begin
    base = f_tl * 8 + (f_ssginv ? (10'h200 - f_eg) : f_eg);
    add  = die_am_add(f_lfo, f_amsen, f_ams);
    want = (base + add > 1023) ? 1023 : base + add;
    if (f_out !== want[9:0]) begin
      if (bad < 6)
        $display("FAIL: lfo=%0d amsen=%0b ams=%0d tl=%0d eg=%0d: attenuation %0d, the die's %0d (AM term %0d) @ %0t",
                 f_lfo, f_amsen, f_ams, f_tl, f_eg, f_out, want, add, $time);
      bad = bad + 1;
    end
    if (f_amsen && f_ams != 0 && base + 126 <= 1023) begin
      if (!lfo_on && f_lfo == 0) off_seen[f_ams] = off_seen[f_ams] + 1;
      if (lfo_on && f_ams == 3) begin
        on_seen[f_lfo] = 1;
        on_am[f_lfo] = f_out - base;
      end
    end
  end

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
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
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

    opw(8'h22, 8'h00);                       // LFO off
    // Channels 1-3, operator 1: MUL 1, TL 0, AR 31, AM on with DR 0, SR 0, SL 0 / RR 15.
    for (i = 0; i < 3; i = i + 1) begin
      opw(8'h30 + i[7:0], 8'h01);
      opw(8'h40 + i[7:0], 8'h00);
      opw(8'h50 + i[7:0], 8'h1F);
      opw(8'h60 + i[7:0], 8'h80);
      opw(8'h70 + i[7:0], 8'h00);
      opw(8'h80 + i[7:0], 8'h0F);
      opw(8'hB0 + i[7:0], 8'h07);
      opw(8'hA4 + i[7:0], 8'h22);
      opw(8'hA0 + i[7:0], 8'h69);
    end
    opw(8'hB4, 8'hF0);                       // channel 1: L R, AMS 3
    opw(8'hB5, 8'hD0);                       // channel 2: L R, AMS 1
    opw(8'hB6, 8'hE0);                       // channel 3: L R, AMS 2
    opw(8'h28, 8'h10); opw(8'h28, 8'h11); opw(8'h28, 8'h12);
    wait_drain;
    samples(64);                             // the attack (AR 31) reaches 0

    checking = 1;
    samples(256);
    $display("LFO off: AM-on slots seen unsaturated at AMS 1/2/3: %0d / %0d / %0d",
             off_seen[1], off_seen[2], off_seen[3]);
    for (i = 1; i < 4; i = i + 1)
      if (off_seen[i] == 0) begin
        $display("FAIL: no AM-on slot at AMS %0d was seen with the LFO off (stimulus)", i);
        errors = errors + 1;
      end

    // Switch the LFO on at speed 7 (5 samples a step) and watch two full cycles.
    opw(8'h22, 8'h0F);
    lfo_on = 1;
    wait_drain;
    samples(2 * 128 * 5 + 16);
    checking = 0;
    n = 0;
    for (i = 0; i < 128; i = i + 1) if (on_seen[i]) n = n + 1;
    $display("LFO on: %0d of 128 counter values seen on an AMS-3 AM-on slot; AM term at counter 0/1/63/64/127: %0d/%0d/%0d/%0d/%0d (the die's 126/124/0/0/126)",
             n, on_am[0], on_am[1], on_am[63], on_am[64], on_am[127]);
    if (n != 128) begin
      $display("FAIL: only %0d of the 128 LFO counter values reached an AMS-3 AM-on slot (stimulus)", n);
      errors = errors + 1;
    end
    if (on_am[0] != 126 || on_am[1] != 124 || on_am[63] != 0 || on_am[64] != 0 || on_am[127] != 126) begin
      $display("FAIL: the AM term does not start at its maximum at counter 0 and fall to 0 at mid-cycle");
      errors = errors + 1;
    end
    if (bad != 0) begin
      $display("FAIL: %0d slot-clocks whose attenuation is not the die's", bad);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_LFO_AM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_LFO_AM: FAIL (%0d errors)", errors);
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_OPNA_LFO_AM: TIMEOUT");
  end
endmodule
