// tb_pc9821_audio_mix - the -86 card's sample must reach the mixer's output,
// and the CLK_AUDIO final mix must be the wide, unclipped sum the output stage clamps once.
//
// ==== WHAT THIS PROVES ====
// The PC-9801-86's sample reaches AUDIO_L, and the volume stage obeys the law at its two broken points: with the mixer wired exactly as pc9821_audio_mix wires it at the OSD Audio page's 0 dB - the same ten-channel sb_volume concat and the same volumes pc9821_system.sv drives, INCLUDING both vol_cd ends - 5'd31 (the OSD CD audio volume field's 0 dB step) and 5'd0 (its Off step, and the constant without CD audio, pc9821_system.sv CDROM_AUDIO_EN) - a sample on the -86 slot comes out bit-identical at unity through the real pc9821_audio_volume, and volume code 0 is TRUE MUTE (a full-scale CD-DA sample at vol_cd 0 contributes EXACTLY zero through the module and at mix_dry, both polarities - NP2kai volume-0 is exact 0, sound/beepg.c:166). It also pins the mix's arithmetic: the SHIPPED pc9821_audio_mix, with its own +1536 beeper term (the high half of a 3072 peak-to-peak tone: beeper level 31, beep_vol 3, vol_spk 3), sums speaker + the -86 stream + CD WIDE and passes the sum on unclipped - 1536 + 32767 + 32767 = 67070, the sum swept through 65530..65545 across the old 16-bit wrap boundary, an in-rail three-source sum, -65536 - 32768 = -98304 and a wide 49147 -86 sample all come out of mix_dry exactly - so the mix holds no clamp of its own (the one clamp is the output word's, tb_pc9821_audio_out_sat and tb_pc9821_audio_headroom).
//
// The sum is carried wide to the output stage, which saturates once: ymfm's clamp16 / NP2kai's
// _saturation_s16 junction. The expected values are computed from the gain law (volume 31 = unity),
// not measured from this tree's outputs. The machine's AUDIO_L/R response to a known -86 sample is
// a capture still owed, so the ratio side of the chain is not asserted here.
//
// ==== DUT ====
//
// ==== CHECKS ====
// NP2kai's volume-0 paths are exact zeros (sound/beepg.c:166 gates on vol; sound/beepg.c:57/113
// and cbus/ideio.c:1737-1745 are linear multipliers).
//
// ==== VERDICT ====

module tb_pc9821_audio_mix;
  reg clk = 0;
  always #5 clk = ~clk;

  integer errors = 0;

  wire [4:0] vol_voice_l  = 5'd31;
  wire [4:0] vol_voice_r  = 5'd31;
  reg  [4:0] vol_cd_l     = 5'd0;
  reg  [4:0] vol_cd_r     = 5'd0;
  wire [4:0] vol_mt32_l   = 5'd0;
  wire [4:0] vol_mt32_r   = 5'd0;

  reg signed [19:0] sample_86_l = 20'sd4000;
  reg signed [19:0] sample_86_r = 20'sd4000;
  reg signed [15:0] cdda_l      = 16'sd0;
  reg signed [15:0] cdda_r      = 16'sd0;
  reg        [16:0] spk_out     = 17'd0;
  reg               vol_en_cd_l = 1'b1;
  reg               vol_en_cd_r = 1'b1;

  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [19:0] slot8;
  /* verilator lint_on UNUSEDSIGNAL */
  wire signed [19:0] beep, sb_l, sb_r, opl_l, opl_r, cd_l, cd_r, mt32_l, mt32_r;
  wire        sb_volume_valid;

  pc9821_audio_volume #(.NUM_CH(10), .SAMPLE_WIDTH(20), .PEAK({10{20'h3FFFF}})) sb_volume_inst (
    .clk(clk),
    .out_level(2'd0),
    .volumes_in({5'd31,        5'd0,
                 vol_voice_l,  vol_voice_r,
                 5'd0,         5'd0,
                 vol_cd_l,     vol_cd_r,
                 vol_mt32_l,   vol_mt32_r}),
    .samples_in({{3'b0, spk_out},    20'd0,
                 sample_86_l,        sample_86_r,
                 20'd0,              20'd0,
                 {4{cdda_l[15]}},    cdda_l,      {4{cdda_r[15]}},    cdda_r,
                 20'd0,              20'd0}),
    .samples_out({beep,     slot8,
                  sb_l,     sb_r,
                  opl_l,    opl_r,
                  cd_l,     cd_r,
                  mt32_l,   mt32_r}),
    .valid(sb_volume_valid)
  );

  // beep_vol 3 at 0 dB swings the beeper 3072 peak-to-peak (3 x 1024, the beep_vol step NP2kai's
  // beep generator scales by, sound/beepg.c:113-114) symmetrically about zero (:105), so its high
  // half is +1536.
  localparam integer SPK_REAL = 1536;
  wire [19:0] real_dry_l, real_dry_r;
  wire        real_valid;
  pc9821_audio_mix u_real (
    .clk_sys(clk), .clk_audio(clk),
    .out_level(2'd0),
    .snd86_level(5'd31), .beep_level(5'd31),
    .vol_cd_l(vol_cd_l), .vol_cd_r(vol_cd_r),
    .vol_voice_l(vol_voice_l), .vol_voice_r(vol_voice_r),
    .vol_spk(2'd3), .vol_en_cd({vol_en_cd_l, vol_en_cd_r}),
    .sample_86_l(sample_86_l), .sample_86_r(sample_86_r),
    .vol_mt32(5'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0), .cdda_l({{4{cdda_l[15]}}, cdda_l}), .cdda_r({{4{cdda_r[15]}}, cdda_r}),
    .beep_on(spk_out != 17'd0), .speaker(spk_out != 17'd0), .beep_vol(2'd3),
    .mix_dry_l(real_dry_l), .mix_dry_r(real_dry_r), .valid(real_valid)
  );

  task automatic chk_real(input [8*80-1:0] name, input [19:0] got_l, input [19:0] got_r,
                          input integer want);
    begin
      if ((got_l !== 20'(want)) || (got_r !== 20'(want))) begin
        $display("FAIL %0s (shipped pc9821_audio_mix): mix_dry = %0d/%0d, expected %0d",
                 name, $signed(got_l), $signed(got_r), want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic mix_settle;
    begin
      repeat (5) begin
        wait (sb_volume_valid === 1'b0);
        wait (sb_volume_valid === 1'b1);
        @(negedge clk);
      end
    end
  endtask

  task automatic mix_settle_deep;
    begin
      repeat (5) begin
        wait (sb_volume_valid === 1'b0);
        wait (sb_volume_valid === 1'b1);
        @(negedge clk);
      end
    end
  endtask

  integer s;
  integer iv_cd_l, iv_cd_r;

  initial begin
    repeat (30) begin
      wait (sb_volume_valid === 1'b1);
      @(negedge clk);
    end
    mix_settle;

    // vol_cd is 5'd0 and the CD-DA stream is FULL SCALE: the cd slot and mix_dry must both be
    // EXACTLY zero (NP2kai's volume-0 paths are exact zeros, see CHECKS above).
    sample_86_l = 20'sd0;      sample_86_r = 20'sd0;
    spk_out     = 17'd0;
    cdda_l      = 16'sd32767;  cdda_r      = 16'sd32767;
    mix_settle_deep;
    if ((cd_l !== 20'sd0) || (cd_r !== 20'sd0)) begin
      iv_cd_l = cd_l; iv_cd_r = cd_r;
      $display("FAIL CHK-0a volume code 0 must be true mute: cd_l=%0d cd_r=%0d at full-scale cdda (want 0/0)",
               iv_cd_l, iv_cd_r);
      errors = errors + 1;
    end
    chk_real("CHK-0a full-scale CD at vol_cd 0 contributes exactly zero", real_dry_l, real_dry_r, 0);
    cdda_l = -16'sd32768;  cdda_r = -16'sd32768;
    mix_settle_deep;
    if ((cd_l !== 20'sd0) || (cd_r !== 20'sd0)) begin
      iv_cd_l = cd_l; iv_cd_r = cd_r;
      $display("FAIL CHK-0b volume code 0 must be true mute (negative): cd_l=%0d cd_r=%0d at -32768 cdda (want 0/0)",
               iv_cd_l, iv_cd_r);
      errors = errors + 1;
    end
    chk_real("CHK-0b negative full-scale CD at vol_cd 0 contributes exactly zero", real_dry_l, real_dry_r, 0);
    cdda_l = 16'sd0;  cdda_r = 16'sd0;
    sample_86_l = 20'sd4000;  sample_86_r = 20'sd4000;
    mix_settle_deep;

    if ((sb_l !== 20'sd4000) || (sb_r !== 20'sd4000)) begin
      $display("FAIL CHK-1 the -86 sample did not survive the sb slot at unity: sb_l=%0d sb_r=%0d (want 4000 bit-identical)",
               $signed(sb_l), $signed(sb_r));
      errors = errors + 1;
    end

    chk_real("CHK-2 the -86 sample at unity", real_dry_l, real_dry_r, 4000);

    if ((opl_l !== 20'sd0) || (opl_r !== 20'sd0) || (cd_l !== 20'sd0) || (cd_r !== 20'sd0) ||
        (mt32_l !== 20'sd0) || (mt32_r !== 20'sd0)) begin
      $display("FAIL CHK-3 a checked-zero channel is nonzero (swapped concat/channel?): opl=%0d/%0d cd=%0d/%0d mt32=%0d/%0d",
               $signed(opl_l), $signed(opl_r), $signed(cd_l), $signed(cd_r), $signed(mt32_l), $signed(mt32_r));
      errors = errors + 1;
    end

    vol_cd_l    = 5'd31;       vol_cd_r    = 5'd31;
    sample_86_l = 20'sd32767;  sample_86_r = 20'sd32767;
    cdda_l      = 16'sd32767;  cdda_r      = 16'sd32767;
    spk_out     = 17'd16384;
    vol_en_cd_l = 1'b1;        vol_en_cd_r = 1'b1;
    mix_settle;
    chk_real("CHK-4 1536 + 32767 + 32767 passes wide", real_dry_l, real_dry_r, SPK_REAL + 32767 + 32767);
    for (s = 0; s < 16; s = s + 1) begin
      cdda_l = 16'(65530 - SPK_REAL - 32767) + 16'(s);
      cdda_r = cdda_l;
      mix_settle;
      chk_real("CHK-5 sweep 65530..65545 passes exactly", real_dry_l, real_dry_r, 65530 + s);
    end
    sample_86_l = 20'sd20000;  sample_86_r = 20'sd20000;
    cdda_l      = 16'sd5000;   cdda_r      = 16'sd5000;
    mix_settle;
    chk_real("CHK-5 an in-rail sum of all three sources passes exactly", real_dry_l, real_dry_r,
             SPK_REAL + 20000 + 5000);

    sample_86_l = -20'sd65536; sample_86_r = -20'sd65536;
    cdda_l      = -16'sd32768; cdda_r      = -16'sd32768;
    spk_out     = 17'd0;
    mix_settle;
    chk_real("CHK-6 -65536 - 32768 passes wide", real_dry_l, real_dry_r, -65536 - 32768);

    sample_86_l = 20'sd49147;  sample_86_r = 20'sd49147;
    cdda_l      = 16'sd0;      cdda_r      = 16'sd0;
    mix_settle;
    if (sb_l !== 20'sd49147) begin
      $display("FAIL CHK-7 the volume path clipped the wide -86 sample: sb_l = %0d, expected 49147", sb_l);
      errors = errors + 1;
    end
    chk_real("CHK-7 a wide -86 sample passes unclipped", real_dry_l, real_dry_r, 49147);

    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_MIX: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_MIX: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_AUDIO_MIX: TIMEOUT");
  end
endmodule
