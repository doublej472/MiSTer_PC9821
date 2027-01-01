// tb_pc9821_snd86_vstep - a 0xA466 attenuation change eases in as the Xe10's does.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_VSTEP: pc9821_snd86_analog eases each 0xA466 attenuation change in as the Xe10's line out does (docs/probes/XUNI-XE10-decode.txt "Line out" VSTEP): the Xe10's 10-90 % rises under the decode's one-period demodulation (PCM 689 Hz A0 -> A4 -> A8 -> A0 at select 101: 3.00, 2.33, 2.59 ms; FM 440 Hz 0 -> 4 -> 8 -> 0 at select 000: 3.57, 2.77, 3.33 ms), less what that demodulation reads on the core's instant step (1.27, 1.29, 1.25; 1.50, 2.02, 2.00 ms) over the 0.8-period reading of an ideal step, are each a first-order approach with a time constant of 0.82 to 1.53 ms; on a 689 Hz PCM tone and a 440 Hz YM2608 tone stepped the same way, each gain the round multiplies by reaches 63.2 % of its step within that range of the attenuation's change, and each gain settles exactly on its attenuation's table value and each step's output on its attenuation law within 0.05 dB (-5.280, -9.954, +15.235 dB); the output words move only on the round's commit, at most once per strobe. FAIL-FIRST: the instant gain reaches 63.2 % within one strobe (0.002 ms).
//
// ==== DUT ====
// pc9821_snd86_analog: the PCM hold pair driven with a 689 Hz sine (a = b, no hold slope) or the
// YM2608 input with a 440 Hz sine on pc9821_opna's clock enable; the other source silent.
//
// ==== CHECKS ====
// Per step: the time the multiplied gain takes to reach 63.2 % of its step, against the range the
// Xe10's rises give, and the settled level ratio against the attenuation law.
//
// ==== VERDICT ====
// TB_PC9821_SND86_VSTEP: PASS
`timescale 1ns/1ps
module tb_pc9821_snd86_vstep;
  localparam real    HALF_SYS = 5.556;
  localparam real    TWO_PI   = 6.283185307179586;
  localparam [63:0]  CEN_STEP = (64'd4294967296 * 64'd7987200) / 64'd90000000;
  localparam real    FS       = 7987200.0 / 16.0;
  localparam integer SEG      = 25000;             // strobes per attenuation (50 ms)
  localparam integer NSEG     = 4;

  reg clk = 0;
  always #(HALF_SYS) clk = ~clk;
  reg  [31:0] acen = 0;
  wire [32:0] acen_sum = {1'b0, acen} + {1'b0, CEN_STEP[31:0]};
  always @(posedge clk) acen <= acen_sum[31:0];
  wire cen = acen_sum[32];

  integer pass_no = 0;       // 0 PCM sine, 1 FM sine, 2 PCM DC step, 3 FM DC step
  integer seg = 0;
  reg  [3:0] att_o = 4'd0, att_p = 4'd0;
  reg  signed [17:0] pa = 0;
  reg  signed [19:0] yo = 0;
  real tone;
  integer ncen = 0, ns = 0;
  wire signed [19:0] out_l, out_r;
  pc9821_snd86_analog u_dut (
      .clk(clk), .cen(cen), .pcm_a_l(pa), .pcm_a_r(-pa), .pcm_b_l(pa), .pcm_b_r(-pa), .pcm_phase(12'd0),
      .opna_l(yo), .opna_r(-yo), .opna_att(att_o), .pcm_att(att_p), .out_l(out_l), .out_r(out_r));

  // The stimulus: the strobe count since the pass began sets the tone's phase.
  integer cdiv = 0;
  wire stb_t = cen && (cdiv == 15);
  always @(posedge clk) begin
    if (cen) cdiv <= (cdiv + 1) % 16;
    if (cen) begin
      ncen = ncen + 1;
      if (pass_no == 1 && ncen % 144 == 0)
        yo <= 20'($rtoi(60000.0 * $sin(TWO_PI * 440.0 * ncen / 7987200.0) + 1000000.5) - 1000000);
      else if (pass_no == 3)
        yo <= 20'sd65536;
    end
    if (pass_no == 0 && stb_t)
      pa <= 18'($rtoi(30000.0 * $sin(TWO_PI * 689.0 * ns / FS) + 1000000.5) - 1000000);
    else if (pass_no == 2 && stb_t)
      pa <= 18'sd32768;
  end

  // ==== CHECKS ====
  real y [0:SEG*NSEG-1];
  integer errors = 0;
  integer prev_out_n = 0;
  reg signed [19:0] out_p = 0;
  integer moves_off = 0;
  integer step_n = 0;
  reg [4:0] stp;
  always @(posedge clk) begin
    // the output moves only on the commit: never twice between strobes
    if (out_l !== out_p) begin
      if (prev_out_n == ns) moves_off = moves_off + 1;
      prev_out_n = ns;
      out_p <= out_l;
    end
    if (stb_t) begin
      y[ns] = $itor(out_l);
      ns = ns + 1;
      if (ns % SEG == 0 && ns < SEG * NSEG) begin
        seg = ns / SEG;
        if (pass_no == 0 || pass_no == 2) att_p <= (seg == 1) ? 4'd4 : (seg == 2) ? 4'd8 : 4'd0;
        else                              att_o <= (seg == 1) ? 4'd4 : (seg == 2) ? 4'd8 : 4'd0;
      end
    end
  end

  // One-period complex demodulation, centred.
  function automatic real env(input integer c, input real f);
    integer k, w;
    real i, q;
    begin
      w = $rtoi(FS / f);
      i = 0.0; q = 0.0;
      for (k = c - w / 2; k < c - w / 2 + w; k = k + 1) begin
        i = i + y[k] * $cos(TWO_PI * f * k / FS);
        q = q + y[k] * $sin(TWO_PI * f * k / FS);
      end
      env = 2.0 * $sqrt(i * i + q * q) / w;
    end
  endfunction

  real law [0:2];
  // Expected DC-settled out_l for pa=32768 (pcm_gain >>> 2) and yo=65536 (opna_gain >>> 1).
  integer dc_exp [0:5];
  initial begin
    law[0] = -5.280; law[1] = -9.954; law[2] = 15.235;
    dc_exp[0] = 51854 >> 2;  dc_exp[1] = 16483 >> 2;  dc_exp[2] = 95232 >> 2;   // pcm_gain(4, 8, 0)
    dc_exp[3] = 71369 >> 1;  dc_exp[4] = 22686 >> 1;  dc_exp[5] = 131072 >> 1;  // opna_gain(4, 8, 0)
  end
  localparam real TAU_LO = 0.82, TAU_HI = 1.53;

  task automatic judge_sine(input integer p);
    integer s;
    real f, a0, a1, d;
    begin
      f = (p == 0) ? 689.0 : 440.0;
      for (s = 1; s < NSEG; s = s + 1) begin
        a0 = env(s * SEG - 2000, f);
        a1 = env((s + 1) * SEG - 2000, f);
        d = 20.0 * $log10(a1 / a0);
        $display("TB_PC9821_SND86_VSTEP: %s sine step %0d: %0.3f dB (law %0.3f)",
                 (p == 0) ? "PCM" : "FM", s, d, law[s - 1]);
        if (d < law[s - 1] - 0.05 || d > law[s - 1] + 0.05) begin
          $display("FAIL: %s step %0d settles at %0.3f dB, the law %0.3f", (p == 0) ? "PCM" : "FM", s, d, law[s - 1]);
          errors = errors + 1;
        end
      end
    end
  endtask

  task automatic judge_dc(input integer p);
    integer s, c, t63, settled;
    real g0, g1, tau;
    begin
      for (s = 1; s < NSEG; s = s + 1) begin
        g0 = y[s * SEG - 10];
        g1 = y[(s + 1) * SEG - 10];
        t63 = -1;
        for (c = s * SEG - 10; c < (s + 1) * SEG; c = c + 1)
          if (t63 < 0 && ((g1 > g0) ? y[c] - g0 >= 0.632 * (g1 - g0) : g0 - y[c] >= 0.632 * (g0 - g1))) t63 = c;
        tau = (t63 - s * SEG) / FS * 1000.0;
        settled = $rtoi(g1);
        $display("TB_PC9821_SND86_VSTEP: %s DC step %0d: out %0.0f -> %0.0f (exp %0d), 63.2 %% at %0.3f ms (Xe10 %0.2f-%0.2f)",
                 (p == 0) ? "PCM" : "FM", s, g0, g1, dc_exp[p * 3 + s - 1], tau, TAU_LO, TAU_HI);
        if (tau < TAU_LO || tau > TAU_HI) begin
          $display("FAIL: %s step %0d reaches 63.2 %% at %0.3f ms, outside the Xe10's %0.2f-%0.2f ms", (p == 0) ? "PCM" : "FM", s, tau, TAU_LO, TAU_HI);
          errors = errors + 1;
        end
        if (settled < dc_exp[p * 3 + s - 1] - 1 || settled > dc_exp[p * 3 + s - 1] + 1) begin
          $display("FAIL: %s step %0d settles at %0d, not its attenuation's %0d", (p == 0) ? "PCM" : "FM", s, settled, dc_exp[p * 3 + s - 1]);
          errors = errors + 1;
        end
      end
    end
  endtask

  initial begin
    wait (ns == SEG * NSEG);
    judge_sine(0);
    @(posedge clk);
    pass_no = 1; ns = 0; att_p = 4'd0; att_o = 4'd0; pa = 0;
    repeat (16 * 144 * 4) @(posedge clk);   // let the PCM leave the filters
    ns = 0;
    wait (ns == SEG * NSEG);
    judge_sine(1);
    @(posedge clk);
    pass_no = 2; ns = 0; att_p = 4'd0; att_o = 4'd0; yo = 0; pa = 18'sd32768;
    repeat (16 * 144 * 4) @(posedge clk);   // settle DC in the filters
    ns = 0;
    wait (ns == SEG * NSEG);
    judge_dc(0);
    @(posedge clk);
    pass_no = 3; ns = 0; att_p = 4'd0; att_o = 4'd0; pa = 0; yo = 20'sd65536;
    repeat (16 * 144 * 4) @(posedge clk);   // settle DC in the filters
    ns = 0;
    wait (ns == SEG * NSEG);
    judge_dc(1);
    if (moves_off != 0) begin
      $display("FAIL: the output moved %0d times between strobes", moves_off);
      errors = errors + 1;
    end
    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_VSTEP: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_VSTEP: PASS");
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_SND86_VSTEP: watchdog expired");
  end
endmodule
