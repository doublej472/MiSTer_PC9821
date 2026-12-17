`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// With the -86 card's sample bus crossing from clk_sys (50 MHz) to CLK_AUDIO (24.576 MHz) through the change-flagged handshake z486_mister.sv instantiates (pc9821_sample_cdc: a new value is held, a request toggles, and the destination loads the held word when the synchronised request arrives, the source sending again only after the acknowledge returns), every 86-PCM sample pair driven on the bus arrives at the destination intact and in order - including the full-scale 0x7FFFF and 0x80000 OF THE 20-BIT BUS and a walk of every bit - and the destination never holds a value whose L and R halves differ, which is the old/new bit-mix a per-bit or unsynchronised crossing produces; and each value arrives a FIXED time after it changes: the spread of the latencies over the walk is at most one CLK_AUDIO period plus one clk_sys period (the two clocks' own grids), so the crossing adds no timing of its own to a held source's steps. FAIL-FIRST: the continuous handshake, which re-samples the bus at its own loop period, spread the latency over its loop. The L/R-halves check can only see a LOGIC-level mix (a half registered on another strobe); a 2-state zero-delay simulation cannot produce a metastable capture, so the unsynchronised-crossing case it names is argued from the structure, not observed.

module tb_pc9821_pcm86_cdc;
  localparam integer CYCLE_SYS_NS   = 20;
  localparam real    CYCLE_AUDIO_NS = 40.6901;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #(CYCLE_SYS_NS/2)   clk_sys   = ~clk_sys;
  always #(CYCLE_AUDIO_NS/2) clk_audio = ~clk_audio;

  // ==== DUT ====
  localparam integer W = 20;
  reg  [2*W-1:0] data_in  = 0;
  wire [2*W-1:0] data_out;

  pc9821_sample_cdc #(.DATA_WIDTH(2*W)) sample_86_cdc (
      .clk_in  (clk_sys),
      .clk_out (clk_audio),
      .data_in (data_in),
      .data_out(data_out)
  );

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input [1023:0] what);
    begin
      errors = errors + 1;
      $display("FAIL pcm86_cdc: %0s", what);
    end
  endtask

  integer half_mix = 0;
  always @(negedge clk_audio) begin
    if (data_out[2*W-1:W] !== data_out[W-1:0]) half_mix = half_mix + 1;
  end

  integer distinct = 0;
  reg [2*W-1:0] data_out_q = 0;
  always @(posedge clk_audio) begin
    if (data_out !== data_out_q) distinct = distinct + 1;
    data_out_q <= data_out;
  end

  // ==== STIMULUS ====
  localparam integer N = W + 7;
  reg [W-1:0] vals [0:N-1];
  time       t0;
  integer    i, guard, arrived = 0;
  real       max_lat_ns = 0.0;
  real       min_lat_ns = 1.0e9;

  localparam integer CEIL_N = 24;
  integer    p, ceil_p = 0, opna_distinct = 0, fast_distinct = 0;
  integer    sweep [0:20];

  initial begin
    vals[0] = 20'h00000;
    for (i = 0; i < W; i = i + 1) vals[i+1] = 20'd1 << i;
    vals[W+1] = 20'h7FFFF;
    vals[W+2] = 20'h80000;
    vals[W+3] = 20'hFFFFF;
    vals[W+4] = 20'hAAAAA;
    vals[W+5] = 20'h55555;
    vals[W+6] = 20'h12345;

    @(posedge clk_sys);
    for (i = 0; i < N; i = i + 1) begin
      @(posedge clk_sys);
      data_in = {vals[i], vals[i]};
      t0 = $time;
      guard = 0;
      while ((data_out !== data_in) && (guard < 400)) begin
        @(posedge clk_audio);
        guard = guard + 1;
      end
      if (data_out !== data_in) begin
        fail("an 86-PCM sample pair never arrived at the CLK_AUDIO side");
        $display("       driven=%h  destination=%h", data_in, data_out);
      end else begin
        arrived = arrived + 1;
        if (($time - t0) > max_lat_ns) max_lat_ns = $time - t0;
        if (i != 0 && ($time - t0) < min_lat_ns) min_lat_ns = $time - t0;
      end
      repeat (20) @(posedge clk_sys);
    end

    // ==== CHECK 6: THE DROP CEILING ====
    sweep[0]=4; sweep[1]=5; sweep[2]=6; sweep[3]=7; sweep[4]=8; sweep[5]=9; sweep[6]=10;
    sweep[7]=11; sweep[8]=12; sweep[9]=13; sweep[10]=14; sweep[11]=16; sweep[12]=18;
    sweep[13]=20; sweep[14]=22; sweep[15]=24; sweep[16]=28; sweep[17]=32; sweep[18]=36;
    sweep[19]=38; sweep[20]=40;
    for (p = 0; p <= 20; p = p + 1) begin
      @(posedge clk_sys);
      data_in = {20'h3FFFF, 20'h3FFFF};
      repeat (40) @(posedge clk_sys);
      distinct = 0;
      for (i = 0; i < CEIL_N; i = i + 1) begin
        repeat (sweep[p]) @(posedge clk_sys);
        data_in = {20'h100 + i[19:0], 20'h100 + i[19:0]};
      end
      repeat (40) @(posedge clk_sys);
      if (distinct >= CEIL_N && ceil_p == 0) ceil_p = sweep[p];
      if (sweep[p] == 38) opna_distinct = distinct;
      if (sweep[p] == 4)  fast_distinct = distinct;
    end

    if (opna_distinct < CEIL_N) begin
      fail("the crossing dropped a value at the OPNA's own 1.3312 MHz register rate (P=38)");
      $display("       %0d/%0d values delivered at P=38", opna_distinct, CEIL_N);
    end
    if (fast_distinct >= CEIL_N) begin
      fail("a 12.5 MHz source was delivered whole -- the ack loop is not bounding the rate");
      $display("       %0d/%0d values delivered at P=4", fast_distinct, CEIL_N);
    end

    if (max_lat_ns - min_lat_ns > CYCLE_AUDIO_NS + CYCLE_SYS_NS + 0.01) begin
      fail("the crossing's latency moves by more than one CLK_AUDIO plus one clk_sys period");
      $display("       latency %0.1f .. %0.1f ns", min_lat_ns, max_lat_ns);
    end

    // ==== VERDICT ====
    if (half_mix != 0) begin
      fail("the destination held a value with differing L/R halves -- a mid-flight capture");
      $display("       %0d half-mixed captures", half_mix);
    end

    $display("TB_PC9821_PCM86_CDC: %0d/%0d sample pairs arrived intact, order preserved",
             arrived, N);
    $display("TB_PC9821_PCM86_CDC: crossing latency %0.1f .. %0.1f ns (%0.1f CLK_AUDIO cycles at most)",
             min_lat_ns, max_lat_ns, max_lat_ns / CYCLE_AUDIO_NS);
    $display("TB_PC9821_PCM86_CDC: %0d/%0d delivered at P=38 (the OPNA's 1.3312 MHz rate)",
             opna_distinct, CEIL_N);
    $display("TB_PC9821_PCM86_CDC: %0d/%0d delivered at P=4 (10x that rate) -- no back-pressure",
             fast_distinct, CEIL_N);
    $display("TB_PC9821_PCM86_CDC: fastest whole-delivery period %0d clk_sys = %0.2f MHz source",
             ceil_p, ceil_p ? (1000.0 / (ceil_p * CYCLE_SYS_NS)) : 0.0);
    if (errors != 0) $fatal(1, "TB_PC9821_PCM86_CDC: FAIL (%0d errors)", errors);
    $display("TB_PC9821_PCM86_CDC: PASS");
    $finish;
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PCM86_CDC: watchdog expired");
  end
endmodule
