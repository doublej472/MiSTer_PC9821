
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT:
// The PIT's tick rate and zero-divisor behaviour, instantiated at the base preset's clk_sys (90 MHz) with the divider derived from the verified 2.4576 MHz input strap, so the counts here are the ones the hardware produces. The read side is pinned against the real 8253/8254 counting element too: a mode-3 read spans 0..N - the full divisor, down by 2 per source clock, QEMU hw/timer/i8254-pc98.c:100-103 `counter = count - ((2*d) % count)` - never the 0..N/2 half-count model; read-back STATUS bit 6 is the LIVE NULL COUNT (set by a control word, cleared by the count byte that COMPLETES the load, 8254 / NP2kai io/pit.c:244-254,307); and mode 0 keeps counting past terminal count, wrapping to 0xFFFF, instead of freezing at 0. A mode-3 count of 1 counts as 65536, read down by 2, while OUT goes low at the count write and stays low, written LSB only or as two bytes, as the Xe10 does on channels 0 and 2 (docs/probes/KIT14-XE10-PITY.TXT PM3C1, PM3L1; MAME pit8253.cpp and NP2kai io/pit.c toggle OUT every 32768 clocks instead), while counts 2 and up keep their own halves; a mode-2 count of 1 alternates 1 with OUT high and 0 with OUT low (PM2C1). FAIL-FIRST: OUT toggled every 32768 clocks at mode 3 and the mode-2 count stood at 1 with OUT low. In BCD (8254 data sheet: a BCD count of 0 is 10^4) a count of 0 runs as 10000, halves of 5000 (MAME pit8253.cpp counts a BCD 0 as 10000), and an odd count's high half is the longer (BCD 1001: 501 then 500).

module tb_pc9821_pit;

  reg clk = 0;
  always #5.5556 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, wr = 0, rd = 0;
  reg  [1:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire out0, out1, out2;

  // ==== DUT ====
  // The base preset's clk_sys (build_profile.py `base`, 90 MHz).
  localparam longint CLK_HZ = 90_000_000;
  localparam longint SRC_LO = (64'd100000 * 64'd2457600) / CLK_HZ;
  pc9821_pit #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
      .clk(clk),
      .rst_n(rst_n),
      .cs(cs),
      .addr(addr),
      .wr(wr),
      .rd(rd),
      .din(din),
      .dout(dout),
      .out0(out0),
      .out1(out1),
      .out2(out2)
  );

  // The same writes into a second PIT with one source clock per two clk, for the 65536-clock periods.
  wire [7:0] f_dout;
  wire [2:0] f_out;
  pc9821_pit #(.SYS_CLOCK_HZ(2 * 2457600))  // time-scaled instance
      fast (
      .clk(clk),
      .rst_n(rst_n),
      .cs(cs),
      .addr(addr),
      .wr(wr),
      .rd(rd),
      .din(din),
      .dout(f_dout),
      .out0(f_out[0]),
      .out1(f_out[1]),
      .out2(f_out[2])
  );

  reg [7:0] lo = 0, hi = 0, st = 0;
  reg [15:0] latched = 0, v1 = 0, v2 = 0, maxv = 0;
  integer errors = 0;
  integer ticks = 0;
  integer cycles;
  integer k;
  // ==== STIMULUS ====

  task write_pit(input [1:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port;
      din  = value;
      cs   = 1;
      wr   = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
    end
  endtask

  task read_pit(input [1:0] port, output [7:0] value);
    begin
      @(negedge clk);
      addr = port;
      cs   = 1;
      rd   = 1;
      @(posedge clk);
      value = dout;
      @(negedge clk);
      cs = 0;
      rd = 0;
    end
  endtask

  // Per channel: source clocks from the count load to the first OUT edge, then between edges.
  // `fast` has SYS_CLOCK_HZ = 2 * INPUT_CLOCK_HZ, so it steps exactly 1 source clock per 2 clk cycles.
  reg     fast_half = 0;
  integer ftick = 0;
  integer f_last [0:2];
  integer f_edges [0:2];
  integer f_width [0:2][0:3];
  reg [2:0] f_prev = 0;
  integer m, c;
  always @(posedge clk) begin
    if (!rst_n) begin
      fast_half <= 1'b0;
      ftick     <= 0;
      f_prev    <= 3'b000;
    end else begin
      fast_half <= ~fast_half;
      if (fast_half) ftick <= ftick + 1;
      f_prev <= f_out;
      for (m = 0; m < 3; m = m + 1) begin
        if (f_out[m] !== f_prev[m]) begin
          if (f_edges[m] < 4) f_width[m][f_edges[m]] <= ftick - f_last[m];
          f_edges[m] <= f_edges[m] + 1;
          f_last[m]  <= ftick;
        end
      end
    end
  end

  // Track dut's source clock via channel 2 programmed to mode 3, divisor 2 (toggles out2 every source tick).
  reg out2_prev = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) out2_prev <= 1'b0;
    else        out2_prev <= out2;
  end

  task f_wait(input integer n);
    integer t0;
    begin
      t0 = ftick;
      while (ftick - t0 < n) @(posedge clk);
    end
  endtask

  // ctl: the control word without its channel bits (RL in bits 5:4).
  task f_control(input [5:0] ctl);
    for (c = 0; c < 3; c = c + 1) write_pit(2'd3, {c[1:0], ctl});
  endtask

  task f_count(input [5:0] ctl, input [15:0] value);
    for (c = 0; c < 3; c = c + 1) begin
      if (ctl[4]) write_pit(c[1:0], value[7:0]);
      if (ctl[5]) write_pit(c[1:0], value[15:8]);
      @(negedge clk);
      @(negedge clk);
      f_edges[c] = 0;
      f_last[c]  = ftick;
    end
  endtask

  // Three halves after a count write: `first` is the half it starts, `second` the other.
  task f_halves(input string name, input integer first, input integer second);
    begin
      f_wait(2 * first + second + 8);
      for (c = 0; c < 3; c = c + 1) begin
        if (f_edges[c] < 3 || f_width[c][0] < first - 2 || f_width[c][0] > first + 2 ||
            f_width[c][1] != second || f_width[c][2] != first) begin
          $display("FAIL: %s channel %0d: edges=%0d halves %0d,%0d,%0d want %0d,%0d,%0d", name, c,
                   f_edges[c], f_width[c][0], f_width[c][1], f_width[c][2], first, second, first);
          errors = errors + 1;
        end
      end
    end
  endtask

  task f_fresh(input string name, input [5:0] ctl, input [15:0] value, input integer high,
               input integer low);
    begin
      f_control(ctl);
      f_count(ctl, value);
      f_halves(name, high, low);
    end
  endtask

  // Two full 65536-clock periods with no OUT edge and OUT low.
  task f_held_low(input string name, input [5:0] ctl);
    begin
      f_control(ctl);
      f_count(ctl, 16'h0001);
      f_wait(2 * 65536 + 8);
      for (c = 0; c < 3; c = c + 1) begin
        if (f_edges[c] != 0 || f_out[c] !== 1'b0) begin
          $display("FAIL: %s channel %0d: %0d OUT edges, OUT=%b; want none and OUT low", name, c, f_edges[c],
                   f_out[c]);
          errors = errors + 1;
        end
      end
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    // Program channel 2 to mode 3, divisor 2 so out2 toggles on every source tick.
    write_pit(2'd3, 8'hB6);
    write_pit(2'd2, 8'h02);
    write_pit(2'd2, 8'h00);

    ticks = 0;
    for (cycles = 0; cycles < 100000; cycles = cycles + 1) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (ticks < SRC_LO || ticks > SRC_LO + 1) begin
      $display("FAIL: PIT source ticks=%0d in 100000 clocks at %0d Hz, want %0d/%0d", ticks, CLK_HZ, SRC_LO, SRC_LO + 1);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h00);
    ticks = 0;
    while (!out0 && ticks <= 65537) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks < 65535 || ticks > 65537) begin
      $display("FAIL: zero divisor terminal count ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end

    write_pit(2'd0, 8'h03);
    write_pit(2'd0, 8'h00);
    if (out0) begin
      $display("FAIL: mode-0 reload did not lower OUT");
      errors = errors + 1;
    end
    ticks = 0;
    while (!out0 && ticks <= 4) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks < 2 || ticks > 4) begin
      $display("FAIL: mode-0 rearm ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h34);
    write_pit(2'd0, 8'h04);
    write_pit(2'd0, 8'h00);
    ticks = 0;
    while (out0 && ticks <= 6) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (out0 || ticks != 4) begin
      $display("FAIL: mode-2 terminal pulse ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end
    ticks = 0;
    while (!out0 && ticks <= 2) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks != 1) begin
      $display("FAIL: mode-2 low width ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h36);
    write_pit(2'd0, 8'h04);
    write_pit(2'd0, 8'h00);
    ticks = 0;
    while (out0 && ticks <= 4) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (out0 || ticks != 2) begin
      $display("FAIL: mode-3 high half ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end
    ticks = 0;
    while (!out0 && ticks <= 4) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks != 2) begin
      $display("FAIL: mode-3 low half ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h36);
    write_pit(2'd0, 8'h05);
    write_pit(2'd0, 8'h00);
    ticks = 0;
    while (out0 && ticks <= 5) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (out0 || ticks != 3) begin
      $display("FAIL: mode-3 odd divisor high half ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end
    ticks = 0;
    while (!out0 && ticks <= 4) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks != 2) begin
      $display("FAIL: mode-3 odd divisor low half ticks=%0d out0=%b", ticks, out0);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'hC0);
    // Verify via public read-back status and subsequent 3/2 odd mode-3 wave that 0xC0 did not disturb ch0.
    write_pit(2'd3, 8'hE2);
    read_pit(2'd0, st);
    if (st[6:0] !== 7'h36) begin
      $display("FAIL: read-back command disturbed channel 0 status (%02x)", st);
      errors = errors + 1;
    end
    ticks = 0;
    while (out0 && ticks <= 5) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (out0 || ticks != 3) begin
      $display("FAIL: read-back command disturbed channel 0 odd high half (ticks=%0d out0=%b)", ticks, out0);
      errors = errors + 1;
    end
    ticks = 0;
    while (!out0 && ticks <= 4) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    if (!out0 || ticks != 2) begin
      $display("FAIL: read-back command disturbed channel 0 odd low half (ticks=%0d out0=%b)", ticks, out0);
      errors = errors + 1;
    end

    // Counter read-back: NP2kai pit_getstat() clears the latch flag on the first read; mode 3 counts 2 per source clock, a read spans 0..N (NP2kai io/pit.c:168-230; QEMU hw/timer/i8254-pc98.c:100-103).
    // Channel 0, LSB-then-MSB access, mode 3, a long reload so the count barely moves.
    write_pit(2'd3, 8'h36);
    write_pit(2'd0, 8'hFF);
    write_pit(2'd0, 8'hFF);
    repeat (6) @(posedge clk);
    write_pit(2'd3, 8'h00);
    read_pit(2'd0, lo);
    read_pit(2'd0, hi);
    latched = {hi, lo};
    if (latched < 16'hFFF0) begin
      $display("FAIL latched 16-bit read gave %04x (want 0xFFF0..0xFFFF)", latched);
      errors = errors + 1;
    end
    ticks = 0;
    while (ticks < 2) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    read_pit(2'd0, lo);
    read_pit(2'd0, hi);
    if ({hi, lo} >= latched || {hi, lo} < 16'hFFF0) begin
      $display("FAIL live 16-bit read gave %02x%02x after latched %04x", hi, lo, latched);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h24);
    write_pit(2'd0, 8'hFF);
    write_pit(2'd0, 8'hFF);
    repeat (6) @(posedge clk);
    write_pit(2'd3, 8'h20);
    read_pit(2'd0, hi);
    if (hi < 8'hFD) begin
      $display("FAIL MSB-only read gave %02x", hi);
      errors = errors + 1;
    end

    write_pit(2'd3, 8'h36);
    write_pit(2'd0, 8'h10);
    write_pit(2'd0, 8'h00);
    maxv = 16'h0000;
    for (k = 0; k < 24; k = k + 1) begin
      ticks = 0;
      while (ticks < 1) begin
        @(posedge clk);
        #1;
        if (out2 !== out2_prev) ticks = ticks + 1;
      end
      write_pit(2'd3, 8'h00);
      read_pit(2'd0, lo);
      read_pit(2'd0, hi);
      if ({hi, lo} > maxv) maxv = {hi, lo};
    end
    if (maxv !== 16'h0010) begin
      $display("FAIL mode-3 read reach: max %04x want 0010 (N, not N/2)", maxv);
      errors = errors + 1;
    end

    // NULL COUNT clears when the load completes: NP2kai io/pit.c:244-254,285-307 (:292-296 returns early on the first byte).
    write_pit(2'd3, 8'h36);
    write_pit(2'd3, 8'hC2);
    read_pit(2'd0, st);
    if (st[6] !== 1'b1) begin
      $display("FAIL status after control word bit6=%b want 1 (%02x)", st[6], st);
      errors = errors + 1;
    end
    write_pit(2'd0, 8'h34);
    write_pit(2'd3, 8'hC2);
    read_pit(2'd0, st);
    if (st[6] !== 1'b1) begin
      $display("FAIL status after first count byte bit6=%b want 1 (%02x)", st[6], st);
      errors = errors + 1;
    end
    write_pit(2'd0, 8'h12);
    write_pit(2'd3, 8'hC2);
    read_pit(2'd0, st);
    if (st[6] !== 1'b0 || st[6:0] !== 7'h36) begin
      $display("FAIL status after count load bit6=%b want 0 (%02x)", st[6], st);
      errors = errors + 1;
    end

    // Mode 0 keeps counting after terminal count: QEMU hw/timer/i8254-pc98.c:97; NP2kai io/pit.c:53.
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h04);
    write_pit(2'd0, 8'h00);
    ticks = 0;
    while (!out0 && ticks <= 8) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    ticks = 0;
    while (ticks < 2) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    write_pit(2'd3, 8'h00);
    read_pit(2'd0, lo);
    read_pit(2'd0, hi);
    v1 = {hi, lo};
    ticks = 0;
    while (ticks < 5) begin
      @(posedge clk);
      #1;
      if (out2 !== out2_prev) ticks = ticks + 1;
    end
    write_pit(2'd3, 8'h00);
    read_pit(2'd0, lo);
    read_pit(2'd0, hi);
    v2 = {hi, lo};
    if (v1 <= 16'hFF00 || v2 <= 16'hFF00 || v2 >= v1) begin
      $display("FAIL mode-0 post-TC count %04x then %04x (want 0xFFFF wrapping down)", v1, v2);
      errors = errors + 1;
    end

    // A mode-3 count of 1 takes OUT low and holds it there on channels 0 and 2, two bytes or LSB only:
    // docs/probes/KIT14-XE10-PITY.TXT:28 `X PITY PM3C1_0 sc=F6 sl=F6 sm=36 cnt=FFEC,FFDA,FFCA`
    // docs/probes/KIT14-XE10-PITY.TXT:30 `X PITY PM3L1_0 sc=D6 sl=16 sm=EE`
    f_held_low("count 1, LSB only", 6'h16);
    f_held_low("count 1, two bytes", 6'h36);
    f_held_low("count 1, two bytes, mode 7", 6'h3E);
    // BCD counts down from 9999 (8254 data sheet): docs/probes/KIT13-XE10-PITX.TXT:34 `X PITX PBCD cnt=0989,0979`
    f_fresh("BCD count 0", 6'h37, 16'h0000, 5000, 5000);
    f_fresh("BCD count 1001", 6'h37, 16'h1001, 501, 500);

    // Its read-back runs 65536 down by 2: even in both halves (QEMU hw/timer/i8254-pc98.c:100-103).
    f_control(6'h36);
    f_count(6'h36, 16'h0001);
    f_wait(1000);
    for (c = 0; c < 3; c = c + 1) begin
      write_pit(2'd3, {c[1:0], 6'h00});
      @(negedge clk);
      addr = c[1:0]; cs = 1; rd = 1;
      #1 lo = f_dout;
      @(negedge clk);
      #1 hi = f_dout;
      @(negedge clk);
      cs = 0; rd = 0;
      if (lo[0] !== 1'b0 || {hi, lo} < 16'd63480 || {hi, lo} > 16'd63540) begin
        $display("FAIL: count 1 read-back channel %0d: %0d after 1000 clocks, want about 63536, even",
                 c, {hi, lo});
        errors = errors + 1;
      end
    end

    // A count of 1 taken in mode 2, then a mode-3 control word alone: NP2kai runs on at 65536, MAME stops.
    f_control(6'h34);
    f_count(6'h34, 16'h0001);
    f_wait(8);
    f_control(6'h36);
    f_wait(8);
    for (c = 0; c < 3; c = c + 1) f_edges[c] = 0;
    f_wait(30000);
    for (c = 0; c < 3; c = c + 1) begin
      if (f_edges[c] != 0) begin
        $display("FAIL: mode-2 count 1 then mode 3 channel %0d: %0d OUT edges in 30000 clocks", c, f_edges[c]);
        errors = errors + 1;
      end
    end

    // Mode 2 with a count of 1: the count reads 1 with OUT high and 0 with OUT low, a period of two clocks:
    // docs/probes/KIT14-XE10-PITY.TXT:32 `X PITY PM2C1_0 n00=120 n01=2 n10=3 n11=131 nx=0`
    f_control(6'h34);
    f_count(6'h34, 16'h0001);
    f_wait(64);
    for (c = 0; c < 3; c = c + 1) begin
      if (f_edges[c] < 60 || f_width[c][1] != 1 || f_width[c][2] != 1 || f_width[c][3] != 1) begin
        $display("FAIL: mode-2 count 1 channel %0d: %0d OUT edges in 64 clocks, widths %0d,%0d,%0d; want one per clock",
                 c, f_edges[c], f_width[c][1], f_width[c][2], f_width[c][3]);
        errors = errors + 1;
      end
    end
    v1 = 0;
    v2 = 0;
    for (k = 0; k < 64; k = k + 1) begin
      write_pit(2'd3, 8'hC2);
      read_pit(2'd0, st);
      read_pit(2'd0, lo);
      read_pit(2'd0, hi);
      if ({hi, lo} == 16'd1 && st[7]) v1 = v1 + 1;
      else if ({hi, lo} == 16'd0 && !st[7]) v2 = v2 + 1;
      else begin
        $display("FAIL: mode-2 count 1 read-back pair %0d: status %02x count %04x; want B4:0001 or 34:0000", k, st,
                 {hi, lo});
        errors = errors + 1;
      end
      repeat (k % 7) @(posedge clk);
    end
    if (v1 == 0 || v2 == 0) begin
      $display("FAIL: mode-2 count 1 read-back: %0d pairs at 1, %0d at 0; want both", v1, v2);
      errors = errors + 1;
    end

    f_fresh("count 2", 6'h36, 16'h0002, 1, 1);
    f_fresh("count 3", 6'h36, 16'h0003, 2, 1);
    f_fresh("count 8, LSB only", 6'h16, 16'h0008, 4, 4);
    f_fresh("count 0100h, MSB only", 6'h26, 16'h0100, 128, 128);
    f_fresh("count 0101h", 6'h36, 16'h0101, 129, 128);
    f_fresh("count FFFFh", 6'h36, 16'hFFFF, 32768, 32767);
    f_fresh("count 0", 6'h36, 16'h0000, 32768, 32768);
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_PIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PIT: TIMEOUT");
  end

endmodule
