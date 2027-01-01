`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_VOLUME_ONCE: the mix's CD-DA and MT32-Pi channels (pc9821_audio_mix's volume stage, ONCE: the interpolator writes each of their words once per 10-cycle frame) carry each frame the word present at the channel's slot, at unity exactly round(52429 * 10 * w / 2^19), at one fixed frame lag, on every frame of each of the four sources with a random word inside the channel's accepted range (pc9821_audio_mix's PEAK_INTP) changed in the middle of the channel's ten-cycle window; a frame sum that blends the two words a window spans (the per-channel boxcar, whose weighting gave the CD words -0.001 dB (L) and -0.0027 dB (R) at 20 kHz) fails.
//
// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// The gain law the mix's volume stage applies (pc9821_audio_volume's ladder at the frame's scale,
// held by tb_pc9821_audio_volume_table and tb_pc9821_audio_mix) and the one-word-per-frame cadence of
// pc9821_audio_interp's four outputs (each written once per 10-cycle frame, at a fixed slot); the
// expectation is the word itself at unity: round(52429 * 10 * w / 2^19).
//
// ==== DUT ====
// pc9821_audio_mix as z486_mister.sv instantiates it, CD and MT32 at 0 dB, the -86 and the beeper
// silent.
//
// ==== STIMULUS ====
// One source at a time (CD L, CD R, MT32 L, MT32 R): a random word in [-PEAK_INTP, PEAK_INTP] each
// frame, changed in the middle of the channel's ten-cycle window (five cycles after the slot the
// volume stage reads it in).
//
// ==== CHECKS ====
// CHK-1 each frame's mix word equals round(52429 * 10 * w / 2^19) for the word present at the slot's
//       read, at one fixed frame lag, on every frame of every source.
// CHK-2 the frame sum of a channel whose word moved mid-window is not a blend of two words.

module tb_pc9821_audio_volume_once;
  reg clk_sys = 0, clk_audio = 0;
  always #5.555 clk_sys = ~clk_sys;      // 90 MHz
  always #20.345 clk_audio = ~clk_audio; // 24.576 MHz

  reg  [19:0] cd_l = 0, cd_r = 0, mt_l = 0, mt_r = 0;
  wire [19:0] mix_l, mix_r;
  wire        valid;

  // ==== DUT ====
  pc9821_audio_mix dut (
    .clk_sys(clk_sys), .clk_audio(clk_audio),
    .out_level(2'd0),
    .snd86_level(5'd0), .beep_level(5'd0),
    .vol_cd_l(5'd31), .vol_cd_r(5'd31), .vol_mt32(5'd31),
    .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd0), .vol_en_cd(2'b11),
    .sample_86_l(20'd0), .sample_86_r(20'd0),
    .cdda_l(cd_l), .cdda_r(cd_r), .mt32_in_l(mt_l), .mt32_in_r(mt_r),
    .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd0),
    .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(valid));

  // Reconstruct the 10-cycle frame slot from public `valid` (valid pulses when slot 0 advances to 1).
  reg [3:0] ch = 4'd0;
  always @(posedge clk_audio) begin
    if (valid) ch <= 4'd2;
    else ch <= (ch == 4'd9) ? 4'd0 : ch + 4'd1;
  end
  localparam integer PEAK = 81920;   // public contract peak for cdda_l/r and mt32_in_l/r

  integer errors = 0;
  int     seed = 32'h0CE0_86A1;
  function automatic signed [19:0] expect_w(input signed [19:0] w);
    longint p;
    begin
      p = 64'sd52429 * 64'sd10 * longint'(w) + 64'sd262144;
      expect_w = 20'(p >>> 19);
    end
  endfunction

  // ==== CHECKS ====
  localparam int NFR = 2000;
  // src: 0 CD L (slot 3, mix L), 1 CD R (slot 2, mix R), 2 MT32 L (slot 1, mix L), 3 MT32 R (slot 0).
  task automatic run_src(input int src);
    int slot, nrd, nmix, lag, k, bad, best;
    reg signed [19:0] rd [0:NFR+8];
    reg signed [19:0] mx [0:NFR+8];
    reg signed [19:0] w;
    begin
      slot = (src == 0) ? 3 : (src == 1) ? 2 : (src == 2) ? 1 : 0;
      nrd = 0; nmix = 0;
      while (nmix < NFR + 8) begin
        @(posedge clk_audio);
        // the value the volume stage reads at the channel's slot (sampled before this edge)
        if (ch == 4'(slot) && nrd < NFR + 8) begin
          rd[nrd] = (src == 0) ? cd_l : (src == 1) ? cd_r : (src == 2) ? mt_l : mt_r;
          nrd++;
        end
        if (valid) begin
          @(negedge clk_audio);
          mx[nmix] = (src == 0 || src == 2) ? mix_l : mix_r;
          nmix++;
        end else
          @(negedge clk_audio);
        // a new word once a frame, mid-window
        if (ch == 4'((slot + 5) % 10)) begin
          w = 20'($signed(32'($unsigned($random(seed)) % (2 * PEAK + 1))) - PEAK);
          case (src)
            0: cd_l = w; 1: cd_r = w; 2: mt_l = w; default: mt_r = w;
          endcase
        end
      end
      best = -1;
      for (lag = 0; lag <= 4 && best < 0; lag++) begin
        bad = 0;
        for (k = 8; k < NFR; k++) if (mx[k + lag] !== expect_w(rd[k])) bad++;
        if (bad == 0) best = lag;
      end
      if (best < 0) begin
        errors++;
        bad = 0;
        for (k = 8; k < NFR; k++) if (mx[k] !== expect_w(rd[k])) bad++;
        $display("FAIL CHK-1 source %0d: no fixed lag gives the word at unity (%0d of %0d frames differ at lag 0; frame 20: mix %0d, word %0d -> %0d, previous word %0d)",
                 src, bad, NFR - 8, mx[20], rd[20], expect_w(rd[20]), rd[19]);
      end else
        $display("  source %0d: %0d frames, every one the slot's word at unity, %0d frame(s) on", src, NFR - 8, best);
      repeat (12) @(negedge clk_audio);
      cd_l = 0; cd_r = 0; mt_l = 0; mt_r = 0;
      repeat (40) @(posedge clk_audio);
    end
  endtask

  initial begin
    repeat (400) @(posedge clk_audio);    // the level CDC
    run_src(0);
    run_src(1);
    run_src(2);
    run_src(3);
    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_VOLUME_ONCE: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_VOLUME_ONCE: PASS");
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_AUDIO_VOLUME_ONCE: watchdog expired");
  end
endmodule

`default_nettype wire
