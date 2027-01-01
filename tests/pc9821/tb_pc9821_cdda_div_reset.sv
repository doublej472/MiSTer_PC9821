// ==== WHAT THIS PROVES ====
// The CDDA block's CLK_AUDIO domain resolves out of reset: the 44.1 kHz divider accumulator, the clk_44100 toggle, the resample flops and the ring pointers are seeded, so the divider does not X-lock in 4-state simulation (run under iverilog for the fail-first X-lock), AUDIO_CE pulses at the divided rate, AUDIO_L/R are never X, and one word written through CDDA_WR comes out of AUDIO_L/R at the full-volume setting.
// ==== THE 4-STATE RUN ====

`timescale 1ns / 1ps

module tb_pc9821_cdda_div_reset;

  localparam CLK_AUDIO_RATE = 88200 * 4;

  reg CLK = 0;
  reg CLK_AUDIO = 0;
  always #5  CLK = ~CLK;
  always #10 CLK_AUDIO = ~CLK_AUDIO;

  reg         CDDA_WR = 0;
  reg  [31:0] CDDA_DATA = 0;
  wire        CDDA_REQ;
  wire        AUDIO_CE;
  wire [15:0] AUDIO_L, AUDIO_R;
  wire        DIV_TOG;
  wire [15:0] DIV_CNT;

  // ==== DUT ====
  cdda #(.CLK_AUDIO_RATE(CLK_AUDIO_RATE)) dut (
      .CLK(CLK),
      .CDDA_REQ(CDDA_REQ),
      .CDDA_REQ4(),
      .CDDA_PLAYED(),
      .CDDA_FLUSH(1'b0),
      .CDDA_WR(CDDA_WR),
      .CDDA_DATA(CDDA_DATA),
      .VOLUME_L(4'hF),
      .VOLUME_R(4'hF),
      .CLK_AUDIO(CLK_AUDIO),
      .AUDIO_CE(AUDIO_CE),
      .AUDIO_L(AUDIO_L),
      .AUDIO_R(AUDIO_R),
      .DIV_TOG(DIV_TOG),
      .DIV_CNT(DIV_CNT)
  );

  integer errors = 0;

  // ==== CHECKS ====
  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer i;
  integer pulses;

  initial begin
    // ==== 4-STATE X-CHECK ====
    repeat (2) @(posedge CLK_AUDIO);
    @(negedge CLK);
    if ($isunknown(DIV_CNT) || $isunknown(DIV_TOG)) begin
      fail("X in the 44.1 kHz divider: DIV_CNT/DIV_TOG never resolve");
    end
    if ($isunknown(AUDIO_CE) || $isunknown(AUDIO_L) || $isunknown(AUDIO_R)) begin
      fail("X in the CLK_AUDIO outputs: AUDIO_CE/AUDIO_L/AUDIO_R never resolve");
    end

    // ==== AUDIO_CE must pulse at the divided rate ====
    pulses = 0;
    for (i = 0; i < 200; i = i + 1) begin
      @(posedge CLK_AUDIO);
      @(negedge CLK);
      if ($isunknown(AUDIO_CE) || $isunknown(AUDIO_L) || $isunknown(AUDIO_R)) begin
        fail("X in the CLK_AUDIO outputs while running");
        i = 200;
      end
      if (AUDIO_CE) pulses = pulses + 1;
    end
    if (pulses == 0) begin
      fail("AUDIO_CE never pulsed: the 44.1 kHz strobe is dead");
    end
    else if (pulses < 24 || pulses > 26) begin
      $display("FAIL: AUDIO_CE pulsed %0d times in 200 CLK_AUDIO ticks, want 25 +-1 (44.1 kHz)", pulses);
      errors = errors + 1;
    end

    // ==== one CDDA word round-trips through the ring ====
    @(negedge CLK);
    CDDA_DATA = 32'h1234_5678;
    CDDA_WR = 1;
    @(negedge CLK);
    CDDA_WR = 0;
    pulses = 0;
    for (i = 0; i < 200 && pulses == 0; i = i + 1) begin
      @(negedge CLK);
      if (AUDIO_CE && AUDIO_L === 16'h5678 && AUDIO_R === 16'h1234) pulses = 1;
    end
    if (pulses == 0) begin
      $display("FAIL: written CDDA word 5678/1234 never reached AUDIO_L/R (got %04x/%04x)",
               AUDIO_L, AUDIO_R);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CDDA_DIV_RESET: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CDDA_DIV_RESET: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_CDDA_DIV_RESET: TIMEOUT");
  end

endmodule
