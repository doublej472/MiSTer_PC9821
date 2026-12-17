`timescale 1ns/1ps

// tb_pc9821_audio_levels - the OSD Audio page's levels, each on its own source.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_LEVELS: the OSD Audio page's three levels reach the mix through the real pc9821_osd decode and the real pc9821_audio_mix (its clk_sys-to-CLK_AUDIO level crossing, the ten-channel volume stage and its wide sum), on clk_sys 90 MHz and CLK_AUDIO 24.576 MHz, and each acts on its own source only: with the PC-9801-86 board, the beeper and CD audio all sounding at once, every one of the eight positions of each field (0 dB to -12 dB in 2 dB steps, Off) scales that source by 10^(-dB/20) (to within 1.5 LSB per sounding source: the 2 dB table's Q16 entries, scaled to the engine's ten-cycle frame and rounded) while the other two fields sit at other positions and their sources come out at exactly their own levels, on both channels; Off removes exactly that source (the sum is exactly the other two); the -86 level is in series with pc9821_system's vol_voice gain (vol_voice -6 dB and a -N dB level give -(6+N) dB), and all 32 gain codes of each source's level, driven directly, give that source alone the law's gain within 1.5 LSB, code 0 exactly zero (the beeper's high half-swing, beep_vol * 512 of its beep_vol * 1024 peak-to-peak, times it, at each of the three ladder steps).
//
// The law: code 0 is exact mute (G = 0) and code c is G = 10^(-2 * (31 - c) / 20). The beeper swings
// symmetrically about zero (NP2kai sound/beepg.c:105 `samp = (bp->cnt & 0x8000)?1:-1;`) on a linear
// ladder, beep_vol * 1024 peak-to-peak (sound/beepg.c:113-114 `samp *= vol;`).
//

module tb_pc9821_audio_levels;
  localparam real CYCLE_SYS_NS   = 11.1111;
  localparam real CYCLE_AUDIO_NS = 40.6901;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #(CYCLE_SYS_NS/2)   clk_sys   = ~clk_sys;
  always #(CYCLE_AUDIO_NS/2) clk_audio = ~clk_audio;

  // ==== the sources (CLK_AUDIO side), distinct on each channel ====
  localparam integer S86_L = 12345, S86_R = -9876;
  localparam integer CD_L  = 7001,  CD_R  = -6003;
  reg  [1:0] beep_vol = 2'd3;
  reg        speaker  = 1'b1;

  // ==== DUT ====
  reg  [2:0] pos86 = 3'd0, posbp = 3'd0, poscd = 3'd0;
  wire [4:0] code86, codebp, codecd;
  pc9821_osd #(.CD_AUDIO_EN(1'b1)) u_osd (
    .osd_ram_size    (3'd0),
    .osd_gdc_clock   (1'b0),
    .osd_kbd_layout  (1'b0),
    .osd_snd86_level (pos86),
    .osd_beep_level  (posbp),
    .osd_cd_volume   (poscd),
    .ram_size_code   (),
    .gdc_clock_5m    (),
    .kbd_layout_jis  (),
    .snd86_level_code(code86),
    .beep_level_code (codebp),
    .osd_mt32_level(3'd0), .mt32_level_code(), .cd_volume_code  (codecd)
  );

  reg  [4:0] vol_voice  = 5'd31;
  wire [19:0] mix_l, mix_r;
  wire        valid;
  pc9821_audio_mix u_mix (
    .clk_sys     (clk_sys),
    .clk_audio   (clk_audio),
    .out_level(2'd0),
    .snd86_level (code86),
    .beep_level  (codebp),
    .vol_cd_l    (codecd),
    .vol_cd_r    (codecd),
    .vol_voice_l (vol_voice),
    .vol_voice_r (vol_voice),
    .vol_spk     (2'd3),
    .vol_en_cd   (2'b11),
    .sample_86_l (20'(S86_L)),
    .sample_86_r (20'(S86_R)),
    .vol_mt32(5'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0), .cdda_l      (20'(CD_L)),
    .cdda_r      (20'(CD_R)),
    .beep_on     (1'b1),
    .speaker     (speaker),
    .beep_vol    (beep_vol),
    .mix_dry_l   (mix_l),
    .mix_dry_r   (mix_r),
    .valid       (valid)
  );

  reg  [4:0] d86 = 5'd0, dbp = 5'd0, dcd = 5'd0;
  reg  [1:0] bv2 = 2'd0;
  reg        on86 = 0, oncd = 0;
  wire [19:0] mix2_l, mix2_r;
  wire        valid2;
  pc9821_audio_mix u_mix2 (
    .clk_sys     (clk_sys),
    .clk_audio   (clk_audio),
    .out_level(2'd0),
    .snd86_level (d86),
    .beep_level  (dbp),
    .vol_cd_l    (dcd),
    .vol_cd_r    (dcd),
    .vol_voice_l (5'd31),
    .vol_voice_r (5'd31),
    .vol_spk     (2'd3),
    .vol_en_cd   (2'b11),
    .sample_86_l (on86 ? 20'(S86_L) : 20'd0),
    .sample_86_r (on86 ? 20'(S86_R) : 20'd0),
    .vol_mt32(5'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0), .cdda_l      (oncd ? 20'(CD_L) : 20'd0),
    .cdda_r      (oncd ? 20'(CD_R) : 20'd0),
    .beep_on     (1'b1),
    .speaker     (1'b1),
    .beep_vol    (bv2),
    .mix_dry_l   (mix2_l),
    .mix_dry_r   (mix2_r),
    .valid       (valid2)
  );

  // ==== the law ====
  function automatic real gain_db(input integer db);
    gain_db = (db < 0) ? 0.0 : 10.0 ** (-db / 20.0);
  endfunction
  function automatic integer db_of_code(input integer code);
    db_of_code = (code == 0) ? -1 : 2 * (31 - code);
  endfunction
  function automatic integer db_of_pos(input integer pos);
    db_of_pos = (pos == 7) ? -1 : 2 * pos;
  endfunction
  function automatic real scale(input longint s, input real g);
    scale = $itor(s) * g;
  endfunction
  function automatic real tol(input integer n);
    tol = 1.5 * n + 1.0e-6;
  endfunction

  // ==== CHECKS ====
  integer errors = 0, checks = 0;

  task automatic expect_mix(input [8*48-1:0] what, input integer idx,
                            input real want_l, input real want_r, input bit second,
                            input real slack);
    reg [19:0] gl, gr;
    begin
      #3000;
      repeat (3) begin
        do @(posedge clk_audio); while (second ? !valid2 : !valid);
        #1;
        gl = second ? mix2_l : mix_l;
        gr = second ? mix2_r : mix_r;
        checks = checks + 1;
        if ($itor($signed(gl)) - want_l > slack || want_l - $itor($signed(gl)) > slack ||
            $itor($signed(gr)) - want_r > slack || want_r - $itor($signed(gr)) > slack) begin
          errors = errors + 1;
          if (errors <= 20)
            $display("FAIL %0s [%0d]: mix L/R = %0d/%0d, want %0.2f/%0.2f +-%0.1f", what, idx,
                     $signed(gl), $signed(gr), want_l, want_r, slack);
        end
      end
    end
  endtask

  function automatic integer n_on(input integer db86, input integer dbbp, input integer dbcd);
    n_on = (db86 >= 0) + (dbbp >= 0) + (dbcd >= 0);
  endfunction
  function automatic real want_sum(input bit left, input integer db86, input integer dbbp,
                                   input integer dbcd);
    real s;
    begin
      s = scale(left ? S86_L : S86_R, gain_db(db86))
        + scale(longint'(beep_vol) * 512, gain_db(dbbp))
        + scale(left ? CD_L : CD_R, gain_db(dbcd));
      want_sum = s;
    end
  endfunction

  integer p, q, k, d1, d2, d3, b;
  real wl;

  initial begin
    #2000;

    for (p = 0; p < 8; p = p + 1) begin
      pos86 = p[2:0]; posbp = 3'((p + 3) % 8); poscd = 3'((p + 5) % 8);
      d1 = db_of_pos(p); d2 = db_of_pos((p + 3) % 8); d3 = db_of_pos((p + 5) % 8);
      expect_mix(p == 7 ? "CHK-2 PC-9801-86 Off" : "CHK-1 PC-9801-86 position", p,
                 want_sum(1, d1, d2, d3), want_sum(0, d1, d2, d3), 0, tol(n_on(d1, d2, d3)));
    end
    for (p = 0; p < 8; p = p + 1) begin
      posbp = p[2:0]; pos86 = 3'((p + 2) % 8); poscd = 3'((p + 6) % 8);
      d2 = db_of_pos(p); d1 = db_of_pos((p + 2) % 8); d3 = db_of_pos((p + 6) % 8);
      expect_mix(p == 7 ? "CHK-2 Beeper Off" : "CHK-1 Beeper position", p,
                 want_sum(1, d1, d2, d3), want_sum(0, d1, d2, d3), 0, tol(n_on(d1, d2, d3)));
    end
    for (p = 0; p < 8; p = p + 1) begin
      poscd = p[2:0]; pos86 = 3'((p + 4) % 8); posbp = 3'((p + 1) % 8);
      d3 = db_of_pos(p); d1 = db_of_pos((p + 4) % 8); d2 = db_of_pos((p + 1) % 8);
      expect_mix(p == 7 ? "CHK-2 CD audio Off" : "CHK-1 CD audio position", p,
                 want_sum(1, d1, d2, d3), want_sum(0, d1, d2, d3), 0, tol(n_on(d1, d2, d3)));
    end
    pos86 = 0; posbp = 0; poscd = 0;
    expect_mix("CHK-1 all at 0 dB", 0, S86_L + 1536 + CD_L, S86_R + 1536 + CD_R, 0, 0.0);

    vol_voice = 5'd28;
    for (p = 0; p < 8; p = p + 1) begin
      pos86 = p[2:0]; posbp = 3'd1; poscd = 3'd2;
      d1 = (p == 7) ? -1 : 6 + db_of_pos(p);
      expect_mix("CHK-3 vol_voice -6 dB + PC-9801-86 position", p,
                 want_sum(1, d1, 2, 4), want_sum(0, d1, 2, 4), 0, tol(n_on(d1, 2, 4)));
    end
    vol_voice = 5'd31;

    on86 = 1; oncd = 0; bv2 = 2'd0; dbp = 5'd31; dcd = 5'd31;
    for (k = 0; k < 32; k = k + 1) begin
      d86 = k[4:0];
      expect_mix("CHK-5 PC-9801-86 code", k, scale(S86_L, gain_db(db_of_code(k))),
                 scale(S86_R, gain_db(db_of_code(k))), 1, tol(k != 0));
    end
    on86 = 0; oncd = 1; d86 = 5'd31;
    for (k = 0; k < 32; k = k + 1) begin
      dcd = k[4:0];
      expect_mix("CHK-5 CD audio code", k, scale(CD_L, gain_db(db_of_code(k))),
                 scale(CD_R, gain_db(db_of_code(k))), 1, tol(k != 0));
    end
    oncd = 0; dcd = 5'd31;
    for (b = 0; b < 4; b = b + 1) begin
      bv2 = b[1:0];
      for (k = 0; k < 32; k = k + 1) begin
        dbp = k[4:0];
        wl = scale(longint'(b) * 512, gain_db(db_of_code(k)));
        expect_mix("CHK-5 Beeper (ladder step x 32 + code)", b * 32 + k, wl, wl, 1, tol(k != 0 && b != 0));
      end
    end

    // ==== VERDICT ====
    $display("TB_PC9821_AUDIO_LEVELS: %0d strobes checked, %0d differ", checks, errors);
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_LEVELS: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_LEVELS: PASS");
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_AUDIO_LEVELS: watchdog expired");
  end
endmodule
