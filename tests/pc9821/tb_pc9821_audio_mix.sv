// tb_pc9821_audio_mix - the -86 card's sample must reach the mixer's master output,
// and the CLK_AUDIO final mix must be the single-clamp sum the references have.
//
// ==== WHAT THIS PROVES ====
// The PC-9801-86's sample reaches AUDIO_L, and the volume stage obeys the law at its three broken points: with the mixer wired exactly as pc9821_audio_mix wires it at the OSD Audio page's 0 dB - the same ten-channel sb_volume concat and the same volumes pc9821_system.sv drives, INCLUDING both vol_cd ends - 5'd31 (the OSD CD audio volume field's 0 dB step) and 5'd0 (its Off step, and the constant without CD audio, pc9821_system.sv CDROM_AUDIO_EN; F6 asked for the muted arm) - a sample on the -86 slot comes out bit-identical at unity through the real pc9821_audio_volume, volume code 0 is TRUE MUTE (a full-scale CD-DA sample at vol_cd 0 contributes EXACTLY zero through the module and at mix_dry, both polarities - NP2kai volume-0 is exact 0, sound/beepg.c:161-163), and MASTER SCALING LANDS BEFORE THE FINAL SATURATION (NP2kai scales every source by vol_master pre-sum, sound/fmboard.c:103-133): at master code 28 (-6 dB) the over-rail sum +40000 comes out +20047 = floor(40000*32846/2^16) UNSATURATED and -40000 comes out -20048, where the old post-clamp master emitted +16422/-16423 of clipped audio turned down. It also pins the final DAC's arithmetic: spk + the -86 stream + CD sum WIDE (20-bit, no wrap) and saturate ONCE at mix_dry on the master-scaled sum - a positive overflow clamps to 0x7FFF (the pre-fix 17-bit mix_tmp wrapped and the saturator emitted 0x8000: wrong rail AND polarity), the sum swept through 65530..65545 stays on the +rail across the wrap boundary, a large negative clamps to 0x8000, and a wide (-86-scale) sample_86 crosses pc9821_audio_volume unclipped at unity to be clipped exactly once at the DAC; and the SHIPPED pc9821_audio_mix, run beside the bench's copy with its own 3072 beeper term (beeper level 31, beep_vol 3, vol_spk 3), meets the same values: true mute at vol_cd 0, 4000 at unity, both rails, the 65530..65545 wrap boundary, an in-rail three-source sum exactly, the single DAC clip of a wide card sum and master -6 dB before the clamp (+/-40000 -> +20047/-20048), so a broken clamp, a narrowed mix_tmp or a post-clamp master in the real block fails here and not only in its copy.
//
// the sum of speaker + the -86 stream + CD is computed WIDE and saturated ONCE,
// symmetrically, at mix_dry - ymfm's clamp16 / NP2kai's _saturation_s16 junction -
//
// ==== WARRANT (the wiring copy is re-sourced, not self-referenced) ====
// framework's sound.v channel order (the sb_volume contract pc9821_audio_mix implements)
// and NP2kai's -86 -> soundout routing (the OPNA/86 mix is the `soundout` sum at the
// COMPUTED from the gain law (volume 31 = unity, documented in the gain table), not
// measured from this tree's outputs. Residual, named: the mixer junction shape itself
// which needs the framework) - the machine's AUDIO_L/R response to a known -86 sample is
// the real Xe10 capture still owed (capture-pending), so the RATIO side of the chain
//
// ==== DUT ====
//
// ==== CHECKS ====
//       FULL-SCALE CD-DA sample must contribute EXACTLY zero through the real
//       pc9821_audio_volume and at mix_dry, both polarities. NP2kai's volume-0
//       paths are exact zeros (sound/beepg.c:161-163 gates on vol,
//       sound/beepg.c:57/113 are linear multipliers, cbus/ideio.c:1737-1745
//       NP2kai has (sound/fmboard.c:103-133 scales every source by vol_master
//
// ==== VERDICT ====
// and the final DAC's golden model holds; FAIL naming where it was lost or distorted,
// with the measured values.

module tb_pc9821_audio_mix;
  reg clk = 0;
  always #5 clk = ~clk;

  integer errors = 0;

  reg  [4:0] vol_master_l = 5'd31;
  reg  [4:0] vol_master_r = 5'd31;
  wire [4:0] vol_voice_l  = 5'd31;
  wire [4:0] vol_voice_r  = 5'd31;
  wire [4:0] vol_midi_l   = 5'd0;
  wire [4:0] vol_midi_r   = 5'd0;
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

  reg signed [19:0] mix_tmp_l = 20'sd0;
  reg signed [19:0] mix_tmp_r = 20'sd0;
  reg        [15:0] mix_dry_l = 16'd0;
  reg        [15:0] mix_dry_r = 16'd0;
  reg        [15:0] core_audio_l_r = 16'd0;
  reg        [15:0] core_audio_r_r = 16'd0;
  wire [15:0] mix_pre_l = mix_dry_l;
  wire [15:0] mix_pre_r = mix_dry_r;

  wire signed [19:0] master_l, master_r, sb_l, sb_r, opl_l, opl_r, cd_l, cd_r, mt32_l, mt32_r;
  wire        sb_volume_valid;

  pc9821_audio_volume #(.NUM_CH(10), .SAMPLE_WIDTH(20)) sb_volume_inst (
    .clk(clk),
    .volumes_in({vol_master_l, vol_master_r,
                 vol_voice_l,  vol_voice_r,
                 vol_midi_l,   vol_midi_r,
                 vol_cd_l,     vol_cd_r,
                 vol_mt32_l,   vol_mt32_r}),
    .samples_in({mix_tmp_l,          mix_tmp_r,
                 sample_86_l,        sample_86_r,
                 20'd0,              20'd0,
                 {4{cdda_l[15]}},    cdda_l,      {4{cdda_r[15]}},    cdda_r,
                 20'd0,              20'd0}),
    .samples_out({master_l, master_r,
                  sb_l,     sb_r,
                  opl_l,    opl_r,
                  cd_l,     cd_r,
                  mt32_l,   mt32_r}),
    .valid(sb_volume_valid)
  );

  wire signed [19:0] snd86_l_swap = sb_l;
  wire signed [19:0] snd86_r_swap = sb_r;

  always @(posedge clk) begin
    if (sb_volume_valid) begin
      mix_tmp_l <= $signed({3'b0, spk_out})
                 + snd86_l_swap
                 + (vol_en_cd_l ? cd_l : 20'sd0);
      mix_tmp_r <= $signed({3'b0, spk_out})
                 + snd86_r_swap
                 + (vol_en_cd_r ? cd_r : 20'sd0);

      mix_dry_l <= (master_l >  20'sd32767) ? 16'h7FFF :
                   (master_l < -20'sd32768) ? 16'h8000 : master_l[15:0];
      mix_dry_r <= (master_r >  20'sd32767) ? 16'h7FFF :
                   (master_r < -20'sd32768) ? 16'h8000 : master_r[15:0];

      core_audio_l_r <= mix_pre_l;
      core_audio_r_r <= mix_pre_r;
    end
  end

  // 31 (0 dB), beep_vol 3 and vol_spk 3 (0 dB) give the beeper's full 3072 (3 x 1024, the
  // beep_vol step NP2kai's beep generator scales by), so `speaker` is on wherever the copy's
  localparam integer SPK_REAL = 3072;
  wire [15:0] real_dry_l, real_dry_r;
  wire        real_valid;
  pc9821_audio_mix u_real (
    .clk_sys(clk), .clk_audio(clk),
    .snd86_level(5'd31), .beep_level(5'd31),
    .vol_cd_l(vol_cd_l), .vol_cd_r(vol_cd_r),
    .vol_master_l(vol_master_l), .vol_master_r(vol_master_r),
    .vol_voice_l(vol_voice_l), .vol_voice_r(vol_voice_r),
    .vol_midi_l(vol_midi_l), .vol_midi_r(vol_midi_r),
    .vol_spk(2'd3), .vol_en_cd({vol_en_cd_l, vol_en_cd_r}),
    .sample_86_l(sample_86_l), .sample_86_r(sample_86_r),
    .vol_mt32(5'd0), .mt32_in_l(16'd0), .mt32_in_r(16'd0), .cdda_l(cdda_l), .cdda_r(cdda_r),
    .speaker(spk_out != 17'd0), .beep_vol(2'd3),
    .mix_dry_l(real_dry_l), .mix_dry_r(real_dry_r), .valid(real_valid)
  );

  task automatic chk_real(input [8*80-1:0] name, input [15:0] got_l, input [15:0] got_r,
                          input [15:0] want);
    begin
      if ((got_l !== want) || (got_r !== want)) begin
        $display("FAIL %0s (shipped pc9821_audio_mix): mix_dry = %04x/%04x, expected %04x (%0d)",
                 name, got_l, got_r, want, $signed(want));
        errors = errors + 1;
      end
    end
  endtask

  task automatic mix_settle;
    begin
      wait (sb_volume_valid === 1'b0);
      wait (sb_volume_valid === 1'b1);
      @(negedge clk);
      wait (sb_volume_valid === 1'b0);
      wait (sb_volume_valid === 1'b1);
      @(negedge clk);
      wait (sb_volume_valid === 1'b0);
      wait (sb_volume_valid === 1'b1);
      @(negedge clk);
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

  task automatic chk(input [8*80-1:0] name, input [15:0] got, input [15:0] want);
    begin
      if (got !== want) begin
        $display("FAIL %0s: mix_dry_l = %04x (%0d), expected %04x (%0d)",
                 name, got, $signed(got), want, $signed(want));
        errors = errors + 1;
      end
    end
  endtask

  integer s;
  integer iv_sb, iv_master;
  integer iv_cd_l, iv_cd_r;

  initial begin
    repeat (30) begin
      wait (sb_volume_valid === 1'b1);
      @(negedge clk);
    end
    mix_settle;
    iv_sb    = sb_l;      // via 32-bit copies: Verilator's %0d mis-renders narrow
    iv_master = master_l;
    $display("  sb_l=%0d master_l=%0d mix_pre_l=%0d (at the valid strobe)",
             iv_sb, iv_master, $signed(mix_pre_l));

    // vol_cd is 5'd0 AS SHIPPED and the CD-DA stream is FULL SCALE: the cd slot
    // and mix_dry must both be EXACTLY zero. NP2kai's volume-0 paths are exact
    // zeros (sound/beepg.c:161-163 gates on vol; sound/beepg.c:57/113 and
    // cbus/ideio.c:1737-1745 are linear multipliers), so code 0 is mute, never a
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
    chk("CHK-0a full-scale CD at vol_cd 0 contributes exactly zero", mix_dry_l, 16'd0);
    chk("CHK-0a full-scale CD at vol_cd 0 contributes exactly zero (R)", mix_dry_r, 16'd0);
    cdda_l = -16'sd32768;  cdda_r = -16'sd32768;
    mix_settle_deep;
    if ((cd_l !== 20'sd0) || (cd_r !== 20'sd0)) begin
      iv_cd_l = cd_l; iv_cd_r = cd_r;
      $display("FAIL CHK-0b volume code 0 must be true mute (negative): cd_l=%0d cd_r=%0d at -32768 cdda (want 0/0)",
               iv_cd_l, iv_cd_r);
      errors = errors + 1;
    end
    chk("CHK-0b negative full-scale CD at vol_cd 0 contributes exactly zero", mix_dry_l, 16'd0);
    chk_real("CHK-0b full-scale CD at vol_cd 0 contributes exactly zero", real_dry_l, real_dry_r, 16'd0);
    cdda_l = 16'sd0;  cdda_r = 16'sd0;
    sample_86_l = 20'sd4000;  sample_86_r = 20'sd4000;
    mix_settle_deep;

    if ((sb_l !== 20'sd4000) || (sb_r !== 20'sd4000)) begin
      $display("FAIL CHK-1 the -86 sample did not survive the sb slot at unity: sb_l=%0d sb_r=%0d (want 4000 bit-identical)",
               $signed(sb_l), $signed(sb_r));
      errors = errors + 1;
    end

    if ((master_l !== 20'sd4000) || (master_r !== 20'sd4000)) begin
      $display("FAIL CHK-2 the mixer's master output is %0d/%0d with a 4000 sb slot (want 4000/4000):", $signed(master_l), $signed(master_r));
      $display("         the card's sample reached AUDIO_L at the wrong value - check the gain or the volume pairing");
      errors = errors + 1;
    end

    chk_real("CHK-2 the -86 sample at unity", real_dry_l, real_dry_r, 16'd4000);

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
    chk("CHK-4 positive overflow clamps high", mix_dry_l, 16'h7FFF);
    chk("CHK-4 positive overflow clamps high (R)", mix_dry_r, 16'h7FFF);
    chk_real("CHK-4 3072 + 32767 + 32767 clamps high", real_dry_l, real_dry_r, 16'h7FFF);
    for (s = 0; s < 16; s = s + 1) begin
      cdda_l = 16'sd16379 + 16'(s);
      cdda_r = cdda_l;
      mix_settle;
      chk("CHK-5 sweep 65530..65545 stays on the +rail", mix_dry_l, 16'h7FFF);
    end
    for (s = 0; s < 16; s = s + 1) begin
      cdda_l = 16'(65530 - SPK_REAL - 32767) + 16'(s);
      cdda_r = cdda_l;
      mix_settle;
      chk_real("CHK-5 sweep 65530..65545 stays on the +rail", real_dry_l, real_dry_r, 16'h7FFF);
    end
    sample_86_l = 20'sd20000;  sample_86_r = 20'sd20000;
    cdda_l      = 16'sd5000;   cdda_r      = 16'sd5000;
    mix_settle;
    chk_real("CHK-5 an in-rail sum of all three sources passes exactly", real_dry_l, real_dry_r,
             16'(SPK_REAL + 20000 + 5000));

    sample_86_l = -20'sd65536; sample_86_r = -20'sd65536;
    cdda_l      = -16'sd32768; cdda_r      = -16'sd32768;
    spk_out     = 17'd0;
    mix_settle;
    chk("CHK-6 negative overflow clamps low", mix_dry_l, 16'h8000);
    chk_real("CHK-6 negative overflow clamps low", real_dry_l, real_dry_r, 16'h8000);

    sample_86_l = 20'sd49147;  sample_86_r = 20'sd49147;
    cdda_l      = 16'sd0;      cdda_r      = 16'sd0;
    spk_out     = 17'd0;
    mix_settle;
    if (sb_l !== 20'sd49147) begin
      $display("FAIL CHK-7 the volume path clipped the wide -86 sum: sb_l = %0d, expected 49147", sb_l);
      errors = errors + 1;
    end
    chk("CHK-7 wide sum saturates once at the DAC", mix_dry_l, 16'h7FFF);
    chk_real("CHK-7 wide sum saturates once at the DAC", real_dry_l, real_dry_r, 16'h7FFF);

    sample_86_l = 20'sd16379;  sample_86_r = 20'sd16379;
    mix_settle;
    chk("CHK-7 cancelling sum passes unclipped", mix_dry_l, 16'sd16379);
    chk_real("CHK-7 cancelling sum passes unclipped", real_dry_l, real_dry_r, 16'sd16379);

    // NP2kai scales every source by vol_master BEFORE the sum and the output
    // clamp (sound/fmboard.c:103-133), so lowering master pulls an over-rail mix
    vol_master_l = 5'd28;      vol_master_r = 5'd28;
    vol_cd_l     = 5'd0;       vol_cd_r     = 5'd0;
    sample_86_l  = 20'sd40000; sample_86_r  = 20'sd40000;
    cdda_l       = 16'sd0;     cdda_r       = 16'sd0;
    spk_out      = 17'd0;
    mix_settle_deep;
    chk("CHK-8 master pre-clamp at -6 dB: +40000 -> +20047", core_audio_l_r, 16'd20047);
    chk("CHK-8 master pre-clamp at -6 dB: +40000 -> +20047 (R)", core_audio_r_r, 16'd20047);
    chk_real("CHK-8 master pre-clamp at -6 dB: +40000 -> +20047", real_dry_l, real_dry_r, 16'd20047);
    sample_86_l = -20'sd40000; sample_86_r = -20'sd40000;
    mix_settle_deep;
    chk("CHK-8b master pre-clamp at -6 dB: -40000 -> -20048", core_audio_l_r, -16'sd20048);
    chk("CHK-8b master pre-clamp at -6 dB: -40000 -> -20048 (R)", core_audio_r_r, -16'sd20048);
    chk_real("CHK-8b master pre-clamp at -6 dB: -40000 -> -20048", real_dry_l, real_dry_r, -16'sd20048);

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
