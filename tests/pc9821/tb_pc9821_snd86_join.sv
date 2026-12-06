`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_JOIN: the PC-9801-86 join that feeds z486_mister.sv's sample_86_cdc (pc9821_snd86_join) presents a bus that no source change reaches inside the clk_sys cycle it happens in: with the YM2608 and 86-PCM outputs changed on the falling edge, between two rising edges, the bus never moves before the next rising edge, so the handshake's holding register (which loads the bus on an edge unrelated to the sources) only ever sees a path from a register, never the 86-PCM attenuation multiply - the release c03da744 seed 3 fit had 17 failing setup endpoints from pc9821_pcm86 hold_l through a volume multiply into the holding register, worst -0.79 ns; and the bus is the wide sum opna * gain000(att) + pcm * gain101(att), each source at the gain of its own 0xA466 line present with it (the YM2608 output at the Xe10's measured select-000 step, docs/probes/PCMVOL2-steps-XE10-B1.txt and -B2.txt, 0F no louder than the recording floor's -82.2 dB; the PCM at 93/128, the board's PCM level, docs/probes/SNDTEST-balance-XE10-PCM.txt, times the Xe10's measured select-101 step at the mean of two -86 boards, docs/probes/PCMVOL-steps-XE10-board2.txt) within each step's tolerance and two LSB, of the values present two rising edges earlier, both devices alike, every attenuation, over random values, both ends of the bus's reachable range (+71,863 and -71,865: the clamped FM+ADPCM rail, the AC SSG peak and the PCM rail) and a width stress past it (+255,996 and -239,616, still inside 20 bits) on both channels.

module tb_pc9821_snd86_join;
  localparam real CYCLE_NS = 11.1111;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;

  reg  signed [19:0] opna_l = 0, opna_r = 0;
  reg  signed [15:0] pcm_l = 0, pcm_r = 0;
  reg         [3:0]  pcm_att = 0, opna_att = 0;
  wire signed [19:0] sum_l, sum_r;

  // ==== DUT ====
  pc9821_snd86_join dut (
    .clk(clk), .opna_l(opna_l), .opna_r(opna_r), .pcm_l(pcm_l), .pcm_r(pcm_r), .pcm_att(pcm_att), .opna_att(opna_att),
    .sum_l(sum_l), .sum_r(sum_r)
  );

  // ==== CHECKS ====
  integer errors = 0, comb_moves = 0, value_bad = 0, edges = 0;
  reg signed [19:0] held_l, held_r;
  reg signed [19:0] prev_ol = 0, prev_or = 0;
  reg signed [15:0] prev_pl = 0, prev_pr = 0;
  reg        [7:0]  prev_att = 0;
  // The PCM at 93/128 at A0 (docs/probes/SNDTEST-balance-XE10-PCM.txt, tb_pc9821_snd86_pcm_level)
  // times each step's two-board level and tolerance (docs/probes/PCMVOL-steps-XE10-board2.txt).
  real STEP_DB [0:15] = '{0.0, -0.913, -2.064, -3.500, -5.280, -7.376, -9.721, -12.317,
                          -15.235, -18.309, -21.450, -24.691, -28.075, -36.407, -63.942, -88.653};
  real STEP_TOL [0:15] = '{0.021, 0.009, 0.050, 0.108, 0.127, 0.144, 0.225, 0.316,
                           0.323, 0.332, 0.432, 0.532, 0.524, 0.709, 1.336, 1.288};
  // The YM2608 output at select 000 (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt: the FM and
  // SSG mean over both boards and its tolerance; 0F at the recording floor, at most -82.171 dB).
  real OPNA_DB [0:15] = '{0.0, -0.919, -2.077, -3.519, -5.305, -7.417, -9.765, -12.368,
                          -15.283, -18.351, -21.485, -24.715, -28.108, -36.617, -63.995, -82.171};
  real OPNA_TOL [0:15] = '{0.0, 0.007, 0.030, 0.082, 0.088, 0.100, 0.195, 0.300,
                           0.320, 0.347, 0.468, 0.595, 0.616, 0.763, 1.636, 0.0};
  function automatic void term(input real x, input real gdb, input real tdb, input bit ceil_only,
                      inout real lo, inout real hi);
    real e, r;
    begin
      e = x * (10.0 ** (gdb / 20.0));
      r = (10.0 ** (tdb / 20.0)) - 1.0;
      if (ceil_only) begin
        lo = lo + ((e < 0.0) ? e : 0.0);
        hi = hi + ((e < 0.0) ? 0.0 : e);
      end else begin
        lo = lo + ((e < 0.0) ? e * (1.0 + r) : e * (1.0 - r));
        hi = hi + ((e < 0.0) ? e * (1.0 - r) : e * (1.0 + r));
      end
    end
  endfunction
  function automatic bit join_ok(input signed [19:0] got, input signed [19:0] o,
                                 input signed [15:0] p, input [7:0] a);
    real lo, hi;
    begin
      lo = 0.0; hi = 0.0;
      term(p * (93.0 / 128.0), STEP_DB[a[3:0]], STEP_TOL[a[3:0]], 1'b0, lo, hi);
      term(o, OPNA_DB[a[7:4]], OPNA_TOL[a[7:4]], a[7:4] == 4'hF, lo, hi);
      join_ok = (got >= lo - 2.0) && (got <= hi + 2.0);
    end
  endfunction

  task automatic drive(input signed [19:0] ol, input signed [19:0] or_, input signed [15:0] pl,
                       input signed [15:0] pr, input [7:0] at);
    begin
      @(negedge clk);
      held_l = sum_l; held_r = sum_r;
      opna_l = ol; opna_r = or_; pcm_l = pl; pcm_r = pr; pcm_att = at[3:0]; opna_att = at[7:4];
      #(CYCLE_NS/2 - 0.5);
      if (sum_l !== held_l || sum_r !== held_r) begin
        comb_moves++;
        if (comb_moves <= 4)
          $display("CHK-1 FAIL: bus moved mid-cycle L %0d -> %0d R %0d -> %0d", held_l, sum_l, held_r, sum_r);
      end
      @(posedge clk); #0.1;
      edges++;
      if ($isunknown({sum_l, sum_r}) || !join_ok(sum_l, prev_ol, prev_pl, prev_att) ||
          !join_ok(sum_r, prev_or, prev_pr, prev_att)) begin
        value_bad++;
        if (value_bad <= 4)
          $display("CHK-2 FAIL: att %02x L %0d (opna %0d pcm %0d) R %0d (opna %0d pcm %0d)",
                   prev_att, sum_l, prev_ol, prev_pl, sum_r, prev_or, prev_pr);
      end
      prev_ol = ol; prev_or = or_; prev_pl = pl; prev_pr = pr; prev_att = at;
    end
  endtask

  integer i;
  integer seed = 32'h5EED_86A0;
  initial begin
    repeat (3) @(posedge clk);
    drive(20'sd39096, 20'sd39096, 16'sd32767, 16'sd32767, 4'h0);
    drive(20'sd39096, -20'sd39097, 16'sd32767, -16'sd32768, 4'h0);
    drive(-20'sd39097, 20'sd39096, -16'sd32768, 16'sd32767, 4'h0);
    drive(20'sd223229, -20'sd206848, 16'sd32767, -16'sd32768, 4'h0);
    drive(-20'sd206848, 20'sd223229, -16'sd32768, 16'sd32767, 4'h0);
    drive(20'sd0, 20'sd0, 16'sd0, 16'sd0, 4'h0);
    for (i = 0; i < 20000; i = i + 1) begin
      drive($signed(20'($random(seed))) >>> 1, $signed(20'($random(seed))) >>> 1,
            16'($random(seed)), 16'($random(seed)), 8'($random(seed)));
    end
    for (i = 0; i < 16; i = i + 1) drive(20'sd0, 20'sd0, 16'sd32767, -16'sd32768, 8'(i));
    for (i = 0; i < 16; i = i + 1) drive(20'sd223229, -20'sd206848, 16'sd0, 16'sd0, 8'(i << 4));
    for (i = 0; i < 16; i = i + 1) drive(20'sd0, 20'sd0, 16'sd1 <<< i, -(16'sd1 <<< i), 4'h0);
    for (i = 0; i < 18; i = i + 1) drive(20'sd1 <<< i, -(20'sd1 <<< i), 16'sd0, 16'sd0, 4'h0);
    drive(20'sd0, 20'sd0, 16'sd0, 16'sd0, 4'h0);

    // ==== VERDICT ====
    if (comb_moves != 0)
      begin errors++; $display("FAIL snd86_join: %0d of %0d source changes reached the bus inside their cycle", comb_moves, edges); end
    if (value_bad != 0)
      begin errors++; $display("FAIL snd86_join: %0d of %0d edges with a wrong sum", value_bad, edges); end
    $display("TB_PC9821_SND86_JOIN: %0d source changes, %0d mid-cycle bus moves, %0d wrong sums",
             edges, comb_moves, value_bad);
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_JOIN: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_JOIN: PASS");
    $finish;
  end

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_SND86_JOIN: watchdog expired");
  end
endmodule
