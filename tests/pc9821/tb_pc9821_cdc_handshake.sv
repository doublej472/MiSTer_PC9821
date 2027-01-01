`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CDC_HANDSHAKE: src/common/synchronizer.sv synchronizes held single-bit signals and independent-bit / Gray-coded vectors (never arbitrary multi-bit binary words) with exact 2-edge destination latency, and src/common/cdc_vector_handshake_continuous.sv transfers arbitrary multi-bit vectors (and DATA_WIDTH=1) atomically across asynchronous clock domains (fast->slow 100 MHz to 24.576 MHz, slow->fast 24.576 MHz to 100 MHz, and near-equal skewed 50 MHz to 47.6 MHz) with distinct per-bit input skew delays: cdc_vector_handshake_continuous never exposes a torn multi-bit word even when skewed data_in changes every source cycle during an active handshake, and every settled input value arrives verbatim on data_out within bounded destination cycles.

module tb_pc9821_cdc_handshake;
  // Four independent asynchronous clocks: 100 MHz, 24.576 MHz (~40.690 ns), 50 MHz, and ~47.619 MHz (21 ns).
  reg clk_fast = 1'b0;
  reg clk_slow = 1'b0;
  reg clk_50   = 1'b0;
  reg clk_skew = 1'b0;
  always #5.0    clk_fast = ~clk_fast;
  always #20.345 clk_slow = ~clk_slow;
  always #10.0   clk_50   = ~clk_50;
  always #10.5   clk_skew = ~clk_skew;

  // ==== DUT ====
  reg         sync_in = 1'b0;
  wire        sync_out;
  synchronizer #(.DATA_WIDTH(1)) u_sync1 (
      .clk(clk_slow), .in(sync_in), .out(sync_out)
  );

  // 8-bit synchronizer driven ONLY with single-bit-changing Gray-coded steps and independent bit toggles
  // (per src/common/synchronizer.sv contract: DATA_WIDTH>1 is safe only for independent bits or Gray codes).
  reg  [7:0]  sync8_in = 8'h00;
  wire [7:0]  sync8_out;
  synchronizer #(.DATA_WIDTH(8)) u_sync8 (
      .clk(clk_fast), .in(sync8_in), .out(sync8_out)
  );

  // Codewords carry {~seq, seq} so any bit-tearing between two different inputs breaks hi == ~lo.
  // Inject distinct per-bit routing skew (< half source period, so source setup holds while raw
  // unsynchronized destination sampling would tear) so the tear monitors are genuinely non-tautological.
  reg  [15:0] fs_in = 16'hFF00;
  reg  [15:0] sf_in = 16'hFF00;
  reg  [15:0] sk_in = 16'hFF00;
  wire [15:0] fs_in_skew, sf_in_skew, sk_in_skew;
  genvar gb;
  generate
    for (gb = 0; gb < 16; gb = gb + 1) begin : g_skew
      localparam real D_FAST = 0.2 + 3.8 * ((gb * 7) % 16) / 15.0;  // 0.2..4.0 ns (< 5 ns half clk_fast)
      localparam real D_SLOW = 0.5 + 15.0 * ((gb * 7) % 16) / 15.0; // 0.5..15.5 ns (> 10 ns clk_fast!)
      localparam real D_50   = 0.3 + 7.5 * ((gb * 7) % 16) / 15.0;  // 0.3..7.8 ns (< 10 ns half clk_50)
      assign #(D_FAST) fs_in_skew[gb] = fs_in[gb];
      assign #(D_SLOW) sf_in_skew[gb] = sf_in[gb];
      assign #(D_50)   sk_in_skew[gb] = sk_in[gb];
    end
  endgenerate

  wire [15:0] fs_out;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(16)) u_fast_to_slow (
      .clk_in(clk_fast), .clk_out(clk_slow), .data_in(fs_in_skew), .data_out(fs_out)
  );

  wire [15:0] sf_out;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(16)) u_slow_to_fast (
      .clk_in(clk_slow), .clk_out(clk_fast), .data_in(sf_in_skew), .data_out(sf_out)
  );

  wire [15:0] sk_out;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(16)) u_skew (
      .clk_in(clk_50), .clk_out(clk_skew), .data_in(sk_in_skew), .data_out(sk_out)
  );

  // Minimum legal width (DATA_WIDTH=1) coverage.
  reg  w1_in = 1'b0;
  wire w1_out;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(1)) u_width1 (
      .clk_in(clk_fast), .clk_out(clk_slow), .data_in(w1_in), .data_out(w1_out)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task automatic fail(input string msg);
    begin
      $display("FAIL cdc_handshake: %0s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  function automatic [15:0] mk_word(input [7:0] v);
    mk_word = {~v, v};
  endfunction

  function automatic bit valid_word(input [15:0] w);
    valid_word = (w == 16'h0000) || (w[15:8] == ~w[7:0]);
  endfunction

  function automatic [7:0] to_gray(input [7:0] b);
    to_gray = b ^ {1'b0, b[7:1]};
  endfunction

  // Continuous tear monitors on every destination clock edge.
  always @(posedge clk_slow) begin
    if (!valid_word(fs_out))
      fail($sformatf("fast->slow torn word: %04x", fs_out));
  end
  always @(posedge clk_fast) begin
    if (!valid_word(sf_out))
      fail($sformatf("slow->fast torn word: %04x", sf_out));
  end
  always @(posedge clk_skew) begin
    if (!valid_word(sk_out))
      fail($sformatf("skewed torn word: %04x", sk_out));
  end

  // ==== STIMULUS ====
  integer k, n;
  reg [7:0] g_prev, g_next;

  initial begin
    // Power-up initial values before first clock edge.
    #1;
    if (sync_out !== 1'b0)  fail("synchronizer(1) did not power up at 0");
    if (sync8_out !== 8'h00) fail("synchronizer(8) did not power up at 0");
    if (fs_out !== 16'h0000 || sf_out !== 16'h0000 || sk_out !== 16'h0000 || w1_out !== 1'b0)
      fail("cdc_vector_handshake_continuous did not power up at 0");

    // 1. Synchronizer 2-stage latency check: 1-bit, then 8-bit Gray-coded sequence & independent bit toggles.
    @(negedge clk_slow);
    sync_in = 1'b1;
    @(posedge clk_slow); #1;
    if (sync_out !== 1'b0) fail("synchronizer(1) propagated after 1 edge (expected 2)");
    @(posedge clk_slow); #1;
    if (sync_out !== 1'b1) fail("synchronizer(1) did not propagate after 2 edges");
    @(negedge clk_slow);
    sync_in = 1'b0;
    @(posedge clk_slow); #1;
    if (sync_out !== 1'b1) fail("synchronizer(1) cleared after 1 edge (expected 2)");
    @(posedge clk_slow); #1;
    if (sync_out !== 1'b0) fail("synchronizer(1) did not clear after 2 edges");

    // Gray-coded sequence on u_sync8: each step flips exactly 1 bit, verified after 2 destination edges.
    g_prev = 8'h00;
    for (k = 1; k <= 16; k = k + 1) begin
      g_next = to_gray(k[7:0]);
      @(negedge clk_fast);
      sync8_in = g_next;
      @(posedge clk_fast); #1;
      if (sync8_out !== g_prev)
        fail($sformatf("synchronizer(8) Gray step %0d propagated after 1 edge (got %02x, want %02x)", k, sync8_out, g_prev));
      @(posedge clk_fast); #1;
      if (sync8_out !== g_next)
        fail($sformatf("synchronizer(8) Gray step %0d did not propagate after 2 edges (got %02x, want %02x)", k, sync8_out, g_next));
      g_prev = g_next;
    end
    // Independent single-bit toggle check across all 8 lanes (bit-by-bit, no multi-bit atomic claim).
    @(negedge clk_fast); sync8_in = 8'h00; repeat (3) @(posedge clk_fast); #1;
    for (k = 0; k < 8; k = k + 1) begin
      @(negedge clk_fast);
      sync8_in = (8'd1 << k);
      @(posedge clk_fast); #1;
      if (sync8_out[k] !== 1'b0) fail($sformatf("synchronizer(8) bit %0d propagated after 1 edge", k));
      @(posedge clk_fast); #1;
      if (sync8_out[k] !== 1'b1) fail($sformatf("synchronizer(8) bit %0d did not propagate after 2 edges", k));
      @(negedge clk_fast);
      sync8_in = 8'h00;
      repeat (2) @(posedge clk_fast); #1;
      if (sync8_out[k] !== 1'b0) fail($sformatf("synchronizer(8) bit %0d did not clear after 2 edges", k));
    end

    // 2. Fast->slow with per-bit skew: settled transfer, rapid burst during active ack, then settle.
    for (k = 1; k <= 12; k = k + 1) begin
      @(negedge clk_fast);
      fs_in = mk_word(8'(k * 17));
      n = 0;
      while (fs_out !== mk_word(8'(k * 17)) && n < 40) begin
        @(posedge clk_slow); #1;
        n = n + 1;
      end
      if (fs_out !== mk_word(8'(k * 17)))
        fail($sformatf("fast->slow did not deliver %04x (got %04x)", mk_word(8'(k * 17)), fs_out));
    end
    for (k = 0; k < 40; k = k + 1) begin
      @(negedge clk_fast);
      fs_in = mk_word(8'(8'h40 + k[7:0]));
    end
    @(negedge clk_fast);
    fs_in = mk_word(8'hE7);
    n = 0;
    while (fs_out !== mk_word(8'hE7) && n < 40) begin
      @(posedge clk_slow); #1;
      n = n + 1;
    end
    if (fs_out !== mk_word(8'hE7))
      fail($sformatf("fast->slow post-burst did not converge to %04x (got %04x)", mk_word(8'hE7), fs_out));

    // 3. Slow->fast with 15 ns per-bit skew (> clk_fast period!): settled transfer, rapid burst, settle.
    for (k = 1; k <= 12; k = k + 1) begin
      @(negedge clk_slow);
      sf_in = mk_word(8'(k * 23));
      n = 0;
      while (sf_out !== mk_word(8'(k * 23)) && n < 160) begin
        @(posedge clk_fast); #1;
        n = n + 1;
      end
      if (sf_out !== mk_word(8'(k * 23)))
        fail($sformatf("slow->fast did not deliver %04x (got %04x)", mk_word(8'(k * 23)), sf_out));
    end
    for (k = 0; k < 25; k = k + 1) begin
      @(negedge clk_slow);
      sf_in = mk_word(8'(8'h80 + k[7:0]));
    end
    @(negedge clk_slow);
    sf_in = mk_word(8'h3C);
    n = 0;
    while (sf_out !== mk_word(8'h3C) && n < 160) begin
      @(posedge clk_fast); #1;
      n = n + 1;
    end
    if (sf_out !== mk_word(8'h3C))
      fail($sformatf("slow->fast post-burst did not converge to %04x (got %04x)", mk_word(8'h3C), sf_out));

    // 4. Skewed near-equal clocks with per-bit skew: rapid burst across beating edges, then settle.
    for (k = 0; k < 60; k = k + 1) begin
      @(negedge clk_50);
      sk_in = mk_word(8'(8'h10 + k[7:0]));
    end
    @(negedge clk_50);
    sk_in = mk_word(8'h9A);
    n = 0;
    while (sk_out !== mk_word(8'h9A) && n < 40) begin
      @(posedge clk_skew); #1;
      n = n + 1;
    end
    if (sk_out !== mk_word(8'h9A))
      fail($sformatf("skewed post-burst did not converge to %04x (got %04x)", mk_word(8'h9A), sk_out));

    // 5. DATA_WIDTH=1 check.
    @(negedge clk_fast); w1_in = 1'b1;
    n = 0; while (w1_out !== 1'b1 && n < 40) begin @(posedge clk_slow); #1; n = n + 1; end
    if (w1_out !== 1'b1) fail("DATA_WIDTH=1 did not propagate 1");
    @(negedge clk_fast); w1_in = 1'b0;
    n = 0; while (w1_out !== 1'b0 && n < 40) begin @(posedge clk_slow); #1; n = n + 1; end
    if (w1_out !== 1'b0) fail("DATA_WIDTH=1 did not propagate 0");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CDC_HANDSHAKE: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_CDC_HANDSHAKE: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_CDC_HANDSHAKE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_CDC_HANDSHAKE: TIMEOUT");
  end
endmodule
