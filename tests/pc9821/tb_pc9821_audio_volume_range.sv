`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_VOLUME_RANGE: pc9821_audio_mix's volume stage is exact over the whole range its instance declares (pc9821_audio_volume's PEAK, read from the instance): with every source at 0 dB, each of the -86, CD-DA and MT32-Pi words alone and all four sources together (the beeper at its full +-1536), at +PEAK, -PEAK, PEAK - 1 and -(PEAK - 1), same signs and opposed signs, come out of mix_dry_l/r as exactly the sum of floor((52429 * 10 * w + 2^18) / 2^19) per source, so no product slice or 20-bit sum wraps anywhere in the declared range (the -86 corner at +524287, inside the old undeclared 20-bit range, read -524287).
//
// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// The gain law at 0 dB: the Q16 ladder's unity at the frame's scale, round(2^19 / 10) = 52429 per
// sample of the ten-cycle frame (held by tb_pc9821_audio_volume_table and
// tb_pc9821_audio_volume_once), applied to each source's word and summed; the beeper's word is
// +-beep_vol * 512 (pc9821_audio_mix's beep_s at vol_spk 3; NP2kai sound/beepg.c:114 `samp <<= (10 - 2);`
// at half swing).
//
// ==== DUT ====
// pc9821_audio_mix as z486_mister.sv instantiates it, every level at 0 dB, beep_vol 3, vol_spk 3.
//
// ==== CHECKS ====
// CHK-1 each source alone at each corner: mix_dry equals the source's word at the gain law.
// CHK-2 every source at its corner together, same and opposed signs: mix_dry equals the sum.

module tb_pc9821_audio_volume_range;
  reg clk_sys = 0, clk_audio = 0;
  always #5.555 clk_sys = ~clk_sys;      // 90 MHz
  always #20.345 clk_audio = ~clk_audio; // 24.576 MHz

  reg  signed [19:0] s86_l = 0, s86_r = 0, cd_l = 0, cd_r = 0, mt_l = 0, mt_r = 0;
  reg                beep_on = 0, speaker = 0;
  wire [19:0] mix_l, mix_r;
  wire        valid;

  // ==== DUT ====
  pc9821_audio_mix dut (
    .clk_sys(clk_sys), .clk_audio(clk_audio),
    .out_level(2'd0),
    .snd86_level(5'd31), .beep_level(5'd31),
    .vol_cd_l(5'd31), .vol_cd_r(5'd31), .vol_mt32(5'd31),
    .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b11),
    .sample_86_l(s86_l), .sample_86_r(s86_r),
    .cdda_l(cd_l), .cdda_r(cd_r), .mt32_in_l(mt_l), .mt32_in_r(mt_r),
    .beep_on(beep_on), .speaker(speaker), .beep_vol(2'd3),
    .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(valid));

  // The declared ranges: slots 7/6 the -86, 3/2 CD-DA, 1/0 MT32-Pi, 9 the beeper.
  longint P86, PCD, PMT;
  localparam integer BEEP = 3 * 512;

  integer errors = 0;
  integer rows = 0;

  function automatic longint law(input longint w);
    law = (64'sd52429 * 64'sd10 * w + 64'sd262144) >>> 19;
  endfunction

  // Drive the words (beep: 0 off, +1 high half, -1 low half), let them settle through whole
  // frames, then compare both mix words with the law.
  task automatic row(input string what, input longint a86, input longint acd, input longint amt, input int beep);
    longint e;
    begin
      @(negedge clk_audio);
      s86_l = 20'(a86);  s86_r = 20'(-a86);
      cd_l  = 20'(acd);  cd_r  = 20'(-acd);
      mt_l  = 20'(amt);  mt_r  = 20'(-amt);
      beep_on = (beep != 0);
      speaker = (beep > 0);
      repeat (60) @(posedge clk_audio);
      @(negedge clk_audio);
      rows++;
      e = law(a86) + law(acd) + law(amt) + law(64'(beep * BEEP));
      if (longint'($signed(mix_l)) != e) begin
        errors++;
        $display("FAIL %0s: mix_dry_l %0d, expected %0d (-86 %0d, CD %0d, MT32 %0d, beep %0d)",
                 what, $signed(mix_l), e, a86, acd, amt, beep * BEEP);
      end
      e = law(-a86) + law(-acd) + law(-amt) + law(64'(beep * BEEP));
      if (longint'($signed(mix_r)) != e) begin
        errors++;
        $display("FAIL %0s: mix_dry_r %0d, expected %0d (-86 %0d, CD %0d, MT32 %0d, beep %0d)",
                 what, $signed(mix_r), e, -a86, -acd, -amt, beep * BEEP);
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    longint c86 [0:3];
    longint ccd [0:3];
    longint cmt [0:3];
    int k, j;
    P86 = longint'(dut.audio_volume_inst.PEAK[7*20 +: 20]);
    PCD = longint'(dut.audio_volume_inst.PEAK[3*20 +: 20]);
    PMT = longint'(dut.audio_volume_inst.PEAK[1*20 +: 20]);
    $display("  declared: -86 %0d, CD-DA %0d, MT32-Pi %0d", P86, PCD, PMT);
    c86[0] = P86; c86[1] = -P86; c86[2] = P86 - 1; c86[3] = -(P86 - 1);
    ccd[0] = PCD; ccd[1] = -PCD; ccd[2] = PCD - 1; ccd[3] = -(PCD - 1);
    cmt[0] = PMT; cmt[1] = -PMT; cmt[2] = PMT - 1; cmt[3] = -(PMT - 1);
    repeat (400) @(posedge clk_audio);    // the level CDC
    // CHK-1
    for (k = 0; k < 4; k++) begin
      row("CHK-1 -86 alone", c86[k], 0, 0, 0);
      row("CHK-1 CD-DA alone", 0, ccd[k], 0, 0);
      row("CHK-1 MT32-Pi alone", 0, 0, cmt[k], 0);
    end
    // CHK-2
    for (k = 0; k < 4; k++)
      for (j = 0; j < 4; j++) begin
        row("CHK-2 all together", c86[k], ccd[j], cmt[j], (k % 2 == 0) ? 1 : -1);
        row("CHK-2 all together", c86[k], ccd[j], cmt[3 - j], (j % 2 == 0) ? 1 : -1);
      end
    // ==== VERDICT ====
    $display("  %0d rows compared", rows);
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_VOLUME_RANGE: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_VOLUME_RANGE: PASS");
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_AUDIO_VOLUME_RANGE: watchdog expired");
  end
endmodule

`default_nettype wire
