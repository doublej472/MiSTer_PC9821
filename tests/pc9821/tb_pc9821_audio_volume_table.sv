// tb_pc9821_audio_volume_table — the 32-entry gain table, read from its ROM, is the ladder at the frame's scale.
//
// ==== WHAT THIS PROVES ====
// The 32-entry volume gain table, read from its 32x17 M10K ROM, holds for every one of the 32 volume codes 0..31 the documented Q16 2 dB ladder (code 0 = 0 (true mute), code 31 = 0x10000 (unity), the -60 dB..-2 dB entries 0x00042..0x0CB59) scaled to the engine's ten-cycle frame sum: round(ladder * 8 / 10) in Q19 (code 31 reads 52429, a frame's ten unity samples summing back to the sample); and the guarded wire drives the DSP multiply: at unity a 0x4000 sample held through the frame passes through unchanged and at code 0 it contributes exactly zero.
//
// ==== THE 4-STATE RUN ====
// tools/bench.py runs Verilator (2-state); the X-lock fail-first for the sequencer's seeds is
// tb_pc9821_audio_volume_x's 4-state run (tools/testing/check_4state_xlock.py).
`timescale 1ns / 1ps

module tb_pc9821_audio_volume_table;

  localparam integer NUM_CH = 10;
  localparam integer SAMPLE_WIDTH = 16;

  reg clk = 0;
  always #5 clk = ~clk;

  reg  [NUM_CH*5-1:0]            volumes_in;
  reg  [NUM_CH*SAMPLE_WIDTH-1:0] samples_in;
  wire [NUM_CH*SAMPLE_WIDTH-1:0] samples_out;
  wire                           valid;

  // ==== DUT ====
  pc9821_audio_volume #(
      .NUM_CH(NUM_CH), .SAMPLE_WIDTH(SAMPLE_WIDTH), .PEAK({NUM_CH{16'h7FFF}})
  ) dut (
      .clk(clk),
      .out_level(2'd0),
      .volumes_in(volumes_in),
      .samples_in(samples_in),
      .samples_out(samples_out),
      .valid(valid)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  function [16:0] ladder(input [4:0] code);
    case (code)
      5'd0:  ladder = 17'h00000;
      5'd1:  ladder = 17'h00042;
      5'd2:  ladder = 17'h00053;
      5'd3:  ladder = 17'h00068;
      5'd4:  ladder = 17'h00083;
      5'd5:  ladder = 17'h000A5;
      5'd6:  ladder = 17'h000CF;
      5'd7:  ladder = 17'h00105;
      5'd8:  ladder = 17'h00148;
      5'd9:  ladder = 17'h0019E;
      5'd10: ladder = 17'h00209;
      5'd11: ladder = 17'h0028F;
      5'd12: ladder = 17'h00339;
      5'd13: ladder = 17'h0040F;
      5'd14: ladder = 17'h0051C;
      5'd15: ladder = 17'h0066E;
      5'd16: ladder = 17'h00818;
      5'd17: ladder = 17'h00A31;
      5'd18: ladder = 17'h00CD5;
      5'd19: ladder = 17'h01027;
      5'd20: ladder = 17'h01456;
      5'd21: ladder = 17'h0199A;
      5'd22: ladder = 17'h0203A;
      5'd23: ladder = 17'h02893;
      5'd24: ladder = 17'h03314;
      5'd25: ladder = 17'h0404E;
      5'd26: ladder = 17'h050F4;
      5'd27: ladder = 17'h065EA;
      5'd28: ladder = 17'h0804E;
      5'd29: ladder = 17'h0A186;
      5'd30: ladder = 17'h0CB59;
      5'd31: ladder = 17'h10000;
      default: ladder = 17'h00000;
    endcase
  endfunction

  function [16:0] expected_gain(input [4:0] code);
    expected_gain = 17'((ladder(code) * 8 + 5) / 10);
  endfunction

  function automatic signed [15:0] expected_out(input [4:0] code, input signed [15:0] samp);
    longint g, p;
    begin
      g = longint'(expected_gain(code));
      p = g * 64'sd10 * longint'(samp) + 64'sd262144;
      expected_out = 16'(p >>> 19);
    end
  endfunction

  // Ten distinct test stimuli across the 10 channels (including +32767 and -32767 whose
  // complementary rounding thresholds uniquely pin the 17-bit gain word to 1 LSB).
  localparam signed [15:0] PROBE_S [0:NUM_CH-1] = '{
    16'sd32767, -16'sd32767, 16'sd16384, -16'sd16384, 16'sd24576,
   -16'sd24576,  16'sd28672, -16'sd28672, 16'sd20000, -16'sd20000
  };

  integer i;

  task automatic chk_code(input [4:0] code);
    reg signed [15:0] want, got;
    integer c;
    begin
      @(negedge clk);
      for (c = 0; c < NUM_CH; c = c + 1) begin
        volumes_in[c*5 +: 5] = code;
        samples_in[c*SAMPLE_WIDTH +: SAMPLE_WIDTH] = PROBE_S[c];
      end
      // Wait 3 full frames so every channel's 10-cycle accumulator settles on PROBE_S[c].
      repeat (3 * NUM_CH + 2) @(posedge clk);
      @(negedge clk);
      for (c = 0; c < NUM_CH; c = c + 1) begin
        want = expected_out(code, PROBE_S[c]);
        got  = $signed(samples_out[c*SAMPLE_WIDTH +: SAMPLE_WIDTH]);
        if (got !== want) begin
          $display("FAIL: code %0d ch %0d (in=%0d): samples_out=%0d, expected %0d (gain=%05x)",
                   code, c, PROBE_S[c], got, want, expected_gain(code));
          errors = errors + 1;
        end
      end
    end
  endtask

  task automatic chk_out(input [4:0] code, input [15:0] want);
    integer c;
    begin
      @(negedge clk);
      for (c = 0; c < NUM_CH; c = c + 1) begin
        volumes_in[c*5 +: 5] = code;
        samples_in[c*SAMPLE_WIDTH +: SAMPLE_WIDTH] = 16'h4000;
      end
      repeat (3 * NUM_CH + 2) @(posedge clk);
      @(negedge clk);
      if (samples_out[SAMPLE_WIDTH-1:0] !== want) begin
        $display("FAIL: samples_out for code %0d = %04x, expected %04x",
                 code, samples_out[SAMPLE_WIDTH-1:0], want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    integer c;
    volumes_in = '0;
    for (c = 0; c < NUM_CH; c = c + 1)
      samples_in[c*SAMPLE_WIDTH +: SAMPLE_WIDTH] = 16'h4000;

    repeat (3) @(posedge clk);

    for (i = 0; i < 32; i = i + 1) begin
      chk_code(i[4:0]);
    end

    chk_out(5'd31, 16'h4000);
    chk_out(5'd0,  16'h0000);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_VOLUME_TABLE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_VOLUME_TABLE: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_AUDIO_VOLUME_TABLE: TIMEOUT");
  end

endmodule
