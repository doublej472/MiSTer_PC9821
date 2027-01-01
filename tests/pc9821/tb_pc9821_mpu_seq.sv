`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_SEQ: the MPU-PC98II plays in intelligent mode as NP2kai's sequencer does (cbus/mpu98ii.c midiint :353-376, tr_nextsearch :293-351, sendmpudata :932-1016, sendmpucond :875-930, mpucmd_md :428-469): after 0xEC, 0xB8 and 0x0A a polled host that answers each track request 0xF0+n with a timing byte and a message or mark (running status included) reads the requests at the clock ticks NP2kai gave the same driver and the MIDI line carries the same messages, marks and 0xFC (one track: F0 at ticks 1 4 7 9 11 11 12 13 13 then FC at 15; a 0xF8 timing overflow: the next request 240 ticks later and 0xA1 reading the counted-down step 0xDD and 0xB8 zeroing it, and a track's overflow taking no event; a pass held up by a host slower than a tick still runs, one per tick); with the conductor (0x8F) and three tracks its 0xF9 requests change the tempo and the request and MIDI order is NP2kai's, and 0x05 stops play with no request left; a track's data end gives the host 0xFC at once and stops the search, with the conductor on or off, as NP2kai does (tr_nextsearch :321-326; Star Cruiser 2's NMD.COM stops its song on that 0xFC); where NP2kai and the Roland MPU-401 1.5A firmware (run in MAME's mpu401 device) differ on a conductor 0xF8 timing overflow, the firmware's search is kept and the tracks play on; an empty data read repeats the request last read (mpu98ii_i0 :1094-1096); 0x04 and 0x08 (mpucmd_xx) neither stop nor start play - FAIL-FIRST, the model had no sequencer: 0x0A started nothing and no request was ever read.

module tb_pc9821_mpu_seq;

  // ==== DUT ====
  localparam integer SYS_HZ = 1_000_000;
  localparam integer BIT_CYCLES = SYS_HZ / 31250;
  localparam integer TICK = SYS_HZ / 200;   // 5 ms: tempo 100, timebase 120 (setdefaultcondition :186-189)

  reg         clk = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  wire        uart_tx;
  /* verilator lint_off UNUSEDSIGNAL */   // this host polls; the IRQ protocol is tb_pc9821_mpu_nmd's
  wire        irq;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // The MIDI line, decoded at 31250 baud.
  reg  [7:0]  stream [0:255];
  integer     stream_len = 0;
  integer     k;
  reg  [7:0]  rx_byte;
  initial begin : rx_loop
    wait (!reset);
    repeat (2) @(posedge clk);
    forever begin
      while (uart_tx !== 1'b0) @(posedge clk);
      repeat (BIT_CYCLES + BIT_CYCLES/2) @(posedge clk);
      for (k = 0; k < 8; k = k + 1) begin
        rx_byte[k] = uart_tx;
        repeat (BIT_CYCLES) @(posedge clk);
      end
      if (stream_len < 256) begin
        stream[stream_len] = rx_byte;
        stream_len = stream_len + 1;
      end
      while (uart_tx !== 1'b1) @(posedge clk);
    end
  end

  // ==== STIMULUS ====
  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic bus_rd(input [15:0] a, output [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; rd = 1'b1; wr = 1'b0;
      #1;
      b = dout;
      @(negedge clk);
      rd = 1'b0; cs = 1'b0;
    end
  endtask

  // Every byte the host reads, with the cycle it was read at.
  reg  [7:0]  got   [0:255];
  integer     got_t [0:255];
  integer     n_got = 0;
  integer     t0 = 0;

  task automatic rbyte(output integer ok, output [7:0] b);
    reg [7:0] st;
    begin
      ok = 0; b = 8'h00;
      bus_rd(16'hE0D2, st);
      if (!st[7]) begin
        bus_rd(16'hE0D0, b);
        ok = 1;
        if (n_got < 256) begin
          got[n_got]   = b;
          got_t[n_got] = cyc - t0;
        end
        n_got = n_got + 1;
      end
    end
  endtask

  task automatic wdrr;
    reg [7:0] st;
    integer n;
    begin
      st = 8'h40;
      for (n = 0; n < 65535 && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
    end
  endtask

  task automatic dat(input [7:0] d);
    begin
      wdrr;
      bus_wr(16'hE0D0, d);
    end
  endtask

  task automatic cmdn(input [7:0] c);
    begin
      wdrr;
      bus_wr(16'hE0D2, c);
    end
  endtask

  // The reference driver's answer lists (one per request: tracks 0-7, conductor 8); past the end the last entry repeats.
  reg  [7:0]  lbuf  [0:8][0:127];
  integer     lpos  [0:8][0:15];
  integer     llen  [0:8][0:15];
  integer     nent  [0:8];
  integer     lfill [0:8];
  integer     lcnt  [0:8];
  integer     fcact = 0;
  integer     n_fc = 0;

  task automatic clear_lists;
    integer j;
    begin
      for (j = 0; j < 9; j = j + 1) begin
        nent[j] = 0; lfill[j] = 0; lcnt[j] = 0;
      end
    end
  endtask

  // One entry: n bytes, right-aligned in v (ent(0, 4, 32'h03903C40) is 03 90 3C 40).
  task automatic ent(input integer id, input integer n, input [8*14-1:0] v);
    integer j;
    begin
      lpos[id][nent[id]] = lfill[id];
      llen[id][nent[id]] = n;
      for (j = 0; j < n; j = j + 1) begin
        lbuf[id][lfill[id]] = v[8*(n-1-j) +: 8];
        lfill[id] = lfill[id] + 1;
      end
      nent[id] = nent[id] + 1;
    end
  endtask

  task automatic onbyte(input [7:0] b);
    integer id, e, j;
    begin
      id = -1;
      if (b == 8'hFC) begin
        n_fc = n_fc + 1;
        if (fcact != 0) begin
          cmdn(8'h8E); cmdn(8'h05);
          fcact = 0;
        end
      end
      else if (b == 8'hF9) id = 8;
      else if (b >= 8'hF0 && b <= 8'hF7) id = int'(b) - 8'hF0;
      if (id >= 0 && nent[id] != 0) begin
        e = (lcnt[id] < nent[id]) ? lcnt[id] : nent[id] - 1;
        lcnt[id] = lcnt[id] + 1;
        for (j = 0; j < llen[id][e]; j = j + 1) dat(lbuf[id][lpos[id][e] + j]);
      end
    end
  endtask

  // The reference driver's cmd: DRR poll, the write, then bytes read until the 0xFE (others go to onbyte).
  task automatic cmd(input [7:0] c);
    reg [7:0] b;
    integer ok, n;
    begin
      cmdn(c);
      b = 8'h00;
      for (n = 0; n < 100000 && b != 8'hFE; n = n + 1) begin
        rbyte(ok, b);
        if (ok == 0) b = 8'h00;
        else if (b != 8'hFE) onbyte(b);
      end
      if (b != 8'hFE) begin
        errors = errors + 1;
        $display("FAIL command %02h not ACKed", c);
      end
    end
  endtask

  task automatic cmd_dat(input [7:0] c, input [7:0] d);
    begin
      cmd(c);
      dat(d);
    end
  endtask

  task automatic serve(input integer cycles);
    reg [7:0] b;
    integer ok, te;
    begin
      te = cyc + cycles;
      while (cyc < te) begin
        rbyte(ok, b);
        if (ok != 0) onbyte(b);
      end
    end
  endtask

  // 0xFF, its all-notes-off burst let out, then the logs start empty.
  task automatic fresh;
    begin
      cmd(8'hFF);
      repeat (20000) @(posedge clk);
      stream_len = 0;
      n_got = 0;
      n_fc = 0;
      clear_lists;
    end
  endtask

  // 0x0A, the tick origin at its write.
  task automatic play;
    begin
      t0 = cyc + 2;
      n_got = 0;
      cmd(8'h0A);
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;

  task automatic show(input string what);
    integer j;
    begin
      $write("%s read:", what);
      for (j = 0; j < n_got && j < 256; j = j + 1) $write(" %02h@%0d", got[j], got_t[j] / TICK);
      $display("");
      $write("%s MIDI:", what);
      for (j = 0; j < stream_len; j = j + 1) $write(" %02h", stream[j]);
      $display("");
    end
  endtask

  // Bytes read (with the tick each was read in, -1 = any) against NP2kai's.
  task automatic check_in(input string what, input integer n, input [8*32-1:0] bytes, input integer ticks [0:31]);
    integer j;
    begin
      if (n_got != n) begin
        errors = errors + 1;
        $display("FAIL %s: the host read %0d bytes, NP2kai's driver %0d", what, n_got, n);
      end
      for (j = 0; j < n && j < n_got; j = j + 1)
        if (got[j] != bytes[8*(n-1-j) +: 8] || (ticks[j] >= 0 && got_t[j] / TICK != ticks[j])) begin
          errors = errors + 1;
          $display("FAIL %s: read %0d is %02h at tick %0d, NP2kai %02h at tick %0d", what, j, got[j], got_t[j] / TICK,
                   bytes[8*(n-1-j) +: 8], ticks[j]);
        end
    end
  endtask

  task automatic check_midi(input string what, input integer n, input [8*32-1:0] bytes);
    integer j;
    begin
      if (stream_len != n) begin
        errors = errors + 1;
        $display("FAIL %s: %0d MIDI bytes, NP2kai %0d", what, stream_len, n);
      end
      for (j = 0; j < n && j < stream_len; j = j + 1)
        if (stream[j] != bytes[8*(n-1-j) +: 8]) begin
          errors = errors + 1;
          $display("FAIL %s: MIDI byte %0d is %02h, NP2kai %02h", what, j, stream[j], bytes[8*(n-1-j) +: 8]);
        end
    end
  endtask

  integer tk [0:31];
  integer j0, nf0, nf2, nf9, last_f9, f9_gap, fc_at;

  initial begin : run
    integer j;
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);

    // ---- one track (NP2kai run seq1): FE, then F0 at ticks 1 4 7 9 11 11 12 13 13, FC at 15 ----
    fresh;
    cmd_dat(8'hEC, 8'h01); cmd(8'hB8);
    ent(0, 4, 32'h03903C40); ent(0, 3, 24'h033E40); ent(0, 2, 16'h02F8); ent(0, 2, 16'h02F9);
    ent(0, 3, 24'h00C005);   ent(0, 2, 16'h0106);   ent(0, 4, 32'h01E00040); ent(0, 3, 24'h003C00);
    ent(0, 2, 16'h02FC);
    play;
    serve(200 * TICK / 5);
    show("seq1");
    tk[0] = 0; tk[1] = 1; tk[2] = 4; tk[3] = 7; tk[4] = 9; tk[5] = 11; tk[6] = 11; tk[7] = 12; tk[8] = 13; tk[9] = 13;
    tk[10] = 15;
    check_in("one track", 11, 88'hFE_F0_F0_F0_F0_F0_F0_F0_F0_F0_FC, tk);
    check_midi("one track", 19, 152'h90_3C_40_90_3E_40_F8_F9_C0_05_C0_06_E0_00_40_E0_3C_00_FC);

    // ---- a timing overflow (NP2kai run ovf): F1 at tick 1, 0xA1 after tick 20 reads 0xDD, F1 at 241 and 246, FC ----
    fresh;
    cmd_dat(8'hEC, 8'h02);
    ent(1, 1, 8'hF8); ent(1, 4, 32'h05914040); ent(1, 2, 16'h00FC);
    play;
    serve(20 * TICK + TICK / 2 - (cyc - t0));
    cmd(8'hA1);
    serve(250 * TICK - (cyc - t0));
    show("ovf");
    tk[0] = 0; tk[1] = 1; tk[2] = 20; tk[3] = 20; tk[4] = 241; tk[5] = 246; tk[6] = 246;
    check_in("timing overflow", 7, 56'hFE_F1_FE_DD_F1_F1_FC, tk);
    check_midi("timing overflow", 4, 32'h91_40_40_FC);

    // ---- the conductor and three tracks (NP2kai run cond): request and MIDI order, then 0x05 ----
    fresh;
    cmd(8'hC2); cmd_dat(8'hE0, 8'h78); cmd_dat(8'hEC, 8'h85); cmd(8'h8F); cmd(8'hB8);
    ent(8, 3, 24'h02E050); ent(8, 2, 16'h01F8); ent(8, 3, 24'h03E120); ent(8, 2, 16'h00F8); ent(8, 2, 16'h04F8);
    ent(0, 4, 32'h01904040); ent(0, 3, 24'h014140); ent(0, 4, 32'h02804000); ent(0, 2, 16'h06F8);
    ent(2, 4, 32'h00923040); ent(2, 4, 32'h03B20764); ent(2, 3, 24'h020830); ent(2, 2, 16'h05F8);
    ent(7, 4, 32'h02975040); ent(7, 3, 24'h025000); ent(7, 2, 16'h07F8);
    play;
    serve(400 * TICK / 5 - (cyc - t0));
    cmd(8'h05);
    serve(5 * TICK / 5);
    show("cond");
    // NP2kai's ticks (its trace time / 5 ms); reads 3-6 and 9 come late there behind a host that takes about 1 ms per byte, so any tick.
    tk[0] = 0;  tk[1] = 2;  tk[2] = 2;  tk[3] = -1; tk[4] = -1; tk[5] = -1; tk[6] = -1; tk[7] = 7;  tk[8] = 7;  tk[9] = -1;
    tk[10] = 10; tk[11] = 10; tk[12] = 13; tk[13] = 13; tk[14] = 19; tk[15] = 26; tk[16] = 26; tk[17] = 51; tk[18] = 51;
    tk[19] = 51; tk[20] = 57; tk[21] = 76; tk[22] = 80;
    check_in("conductor", 23, 184'hFE_F9_F0_F2_F2_F7_F0_F9_F0_F7_F9_F2_F0_F7_F2_F9_F9_F9_F0_F2_F7_F9_FE, tk);
    check_midi("conductor", 27, 216'h92_30_40_90_40_40_90_41_40_97_50_40_B2_07_64_80_40_00_97_50_00_B2_08_30_F8_F8_F8);

    // ---- a track's data end: two tracks, track 0 ends first; the host reads 0xFC at once and the search stops (NP2kai tr_nextsearch :321-326) ----
    fresh;
    cmd_dat(8'hEC, 8'h05); cmd(8'hB8);
    ent(0, 4, 32'h01903040); ent(0, 2, 16'h00FC);
    ent(2, 4, 32'h02923140); ent(2, 4, 32'h02923240); ent(2, 4, 32'h02923340); ent(2, 2, 16'h00FC);
    play;
    serve(30 * TICK);
    show("track end");
    nf2 = 0; fc_at = -1;
    for (j = 0; j < n_got; j = j + 1) begin
      if (got[j] == 8'hF2) nf2 = nf2 + 1;
      if (got[j] == 8'hFC && fc_at < 0) fc_at = j;
    end
    if (n_fc != 1 || fc_at != n_got - 1 || nf2 != 1) begin
      errors = errors + 1;
      $display("FAIL track end: %0d 0xFC read (want 1), the first at read %0d of %0d, %0d F2 requests (want 1: the search stops at track 0's end)",
               n_fc, fc_at, n_got, nf2);
    end
    // track 0's note at tick 1, then its data end; track 2's first note (tick 2) is never reached
    check_midi("track end", 4, 32'h90_30_40_FC);

    // ---- the conductor on: track 0's data end still gives the host 0xFC and stops the search (NP2kai :321-326; Star Cruiser 2's NMD.COM stops its song on it) ----
    fresh;
    cmd_dat(8'hEC, 8'h05); cmd(8'h8F); cmd(8'hB8);
    ent(0, 4, 32'h01903040); ent(0, 2, 16'h00FC);
    ent(2, 4, 32'h02923140); ent(2, 2, 16'h00FC);
    for (j = 0; j < 8; j = j + 1) ent(8, 2, 16'h01F8);
    ent(8, 2, 16'h00FC); ent(8, 2, 16'h01F8);
    play;
    serve(6 * TICK);
    if (n_fc != 1) begin
      errors = errors + 1;
      $display("FAIL conductor on: %0d 0xFC read after track 0's data end, NP2kai 1", n_fc);
    end
    serve(6 * TICK);
    show("conductor end");
    if (n_fc != 1) begin
      errors = errors + 1;
      $display("FAIL conductor on: %0d 0xFC read in all, NP2kai 1 (the search stopped at track 0's end)", n_fc);
    end

    // ---- a conductor timing overflow: tracks play on; the next F9 240 ticks later (1.5A in MAME run seq2; NP2kai stalls) ----
    fresh;
    cmd_dat(8'hEC, 8'h01); cmd(8'h8F); cmd(8'hB8);
    ent(8, 1, 8'hF8); ent(8, 2, 16'h01F8);
    ent(0, 2, 16'h01F8);
    play;
    serve(250 * TICK);
    nf0 = 0; nf9 = 0; last_f9 = 0; f9_gap = 0;
    for (j = 0; j < n_got; j = j + 1) begin
      if (got[j] == 8'hF0) nf0 = nf0 + 1;
      if (got[j] == 8'hF9) begin
        nf9 = nf9 + 1;
        if (nf9 == 2) f9_gap = got_t[j] / TICK - last_f9;
        last_f9 = got_t[j] / TICK;
      end
    end
    $display("conductor overflow: %0d F0 requests, %0d F9, the second F9 %0d ticks after the first", nf0, nf9, f9_gap);
    if (nf0 < 240 || nf9 < 2 || f9_gap != 240) begin
      errors = errors + 1;
      $display("FAIL conductor overflow: the tracks stalled or the next F9 was not 240 ticks later");
    end

    // ---- a track's 0xF8 timing overflow takes no event: the conductor's next bytes are the conductor's (sendmpudata :945-955) ----
    fresh;
    cmd_dat(8'hEC, 8'h01); cmd(8'h8F); cmd(8'hB8);
    ent(0, 1, 8'hF8);
    ent(8, 2, 16'h01F8); ent(8, 2, 16'h01F8); ent(8, 2, 16'h01F8); ent(8, 2, 16'h00FC); ent(8, 2, 16'h01F8);
    play;
    serve(4 * TICK + TICK / 2);
    show("track overflow");
    // FE, F9 and F0 at tick 1, F9 at 2, 3 and 4, the conductor's FC, and its step 0 asks again at once (sendmpucond :910-920)
    tk[0] = 0; tk[1] = 1; tk[2] = 1; tk[3] = 2; tk[4] = 3; tk[5] = 4; tk[6] = 4; tk[7] = 4;
    check_in("track overflow", 8, 64'hFE_F9_F0_F9_F9_F9_FC_F9, tk);

    // ---- 0xB8 zeroes the play counters: a track waiting out a 0xF8 overflow is asked again at the next tick (mpucmd_b8 :590-599) ----
    fresh;
    cmd_dat(8'hEC, 8'h01);
    ent(0, 1, 8'hF8); ent(0, 1, 8'hF8);
    play;
    serve(5 * TICK + TICK / 2 - (cyc - t0));
    cmd(8'hA0);
    cmd(8'hB8);
    cmd(8'hA0);
    serve(7 * TICK - (cyc - t0));
    show("0xB8");
    // An empty read returns the last byte read, a request's included (NP2kai mpu98ii_i0 :1094-1096 keeps mpu98.data).
    begin : latch
      reg [7:0] x;
      bus_rd(16'hE0D0, x);
      if (x != 8'hF0) begin
        errors = errors + 1;
        $display("FAIL an empty read after the 0xF0 request returned %02h, NP2kai F0", x);
      end
    end
    tk[0] = 0; tk[1] = 1; tk[2] = 5; tk[3] = 5; tk[4] = 5; tk[5] = 5; tk[6] = 5; tk[7] = 6;
    check_in("0xB8", 8, 64'hFE_F0_FE_EC_FE_FE_00_F0, tk);

    // ---- a host slower than a tick: the passes it held up still run (remainstep, midiint :368-374, tr_nextsearch :340-345) ----
    fresh;
    cmd_dat(8'hEC, 8'h01); cmd(8'hB8);
    play;
    begin : slow
      reg [7:0] b;
      integer ok, n;
      n = 0;
      while (cyc - t0 < 20 * TICK + TICK / 2) begin
        rbyte(ok, b);
        if (ok != 0 && b == 8'hF0) begin
          n = n + 1;
          // the second request is answered 3.5 ticks late, every other at once
          if (n == 2) repeat (3 * TICK + TICK / 2) @(posedge clk);
          dat(8'h01); dat(8'hF8);
        end
      end
      if (n != 20) begin
        errors = errors + 1;
        $display("FAIL slow host: %0d requests in 20 ticks, NP2kai 20 (one pass per tick, the late ones run back to back)", n);
      end
    end

    // ---- 0x08 and 0x04 are mpucmd_xx (NP2kai mpucmds :636; the 1.5A firmware ignores both, MAME run seq6) ----
    fresh;
    cmd_dat(8'hEC, 8'h01);
    ent(0, 2, 16'h01F8);
    n_got = 0;
    cmd(8'h08);
    serve(5 * TICK);
    if (n_got != 1) begin
      errors = errors + 1;
      $display("FAIL 0x08 started play: %0d byte(s) read", n_got);
    end
    play;
    serve(3 * TICK);
    j0 = n_got;
    cmd(8'h04);
    serve(3 * TICK);
    if (n_got < j0 + 3) begin
      errors = errors + 1;
      $display("FAIL 0x04 stopped play: %0d byte(s) read after it", n_got - j0);
    end
    cmd(8'h05);
    j0 = n_got;
    serve(3 * TICK);
    if (n_got != j0) begin
      errors = errors + 1;
      $display("FAIL 0x05 left play on: %0d byte(s) read after it", n_got - j0);
    end

    // ---- H2: 0x0A (ex_start) while run==1 must not underflow remainstep to 0xFF at ev_end ----
    // Answering 0xF0 with (0x01, 0xF8) sets run=1 for ~8 cycles while scanning tracks 1..7 to ev_end;
    // landing 0x0A across offsets 0..4 cycles after dat(0xF8) hits run==1 before ev_end. An
    // underflow of remainstep to 0xFF would trigger 255 immediate back-to-back phantom 0xF0 requests.
    begin : h2_ex_start_mid_scan
      integer off, t_end, ok, f0_cnt, got_f0;
      reg [7:0] b;
      for (off = 0; off < 5; off = off + 1) begin
        fresh;
        cmd_dat(8'hEC, 8'h01); cmd(8'hB8);
        play;
        got_f0 = 0;
        t_end = cyc + 2 * TICK;
        while (cyc < t_end && !got_f0) begin
          rbyte(ok, b);
          if (ok != 0 && b == 8'hF0) got_f0 = 1;
        end
        if (!got_f0) begin
          errors = errors + 1;
          $display("FAIL H2 setup (off=%0d): never received initial 0xF0", off);
        end else begin
          dat(8'h01);
          dat(8'hF8);
          repeat (off) @(posedge clk);
          bus_wr(16'hE0D2, 8'h0A);
          f0_cnt = 0;
          t_end = cyc + 3 * TICK;
          while (cyc < t_end) begin
            rbyte(ok, b);
            if (ok != 0 && b == 8'hF0) begin
              f0_cnt = f0_cnt + 1;
              dat(8'h01); dat(8'hF8);
            end
          end
          if (f0_cnt > 4) begin
            errors = errors + 1;
            $display("FAIL H2 (off=%0d): %0d phantom 0xF0 requests in 3 ticks after mid-scan 0x0A", off, f0_cnt);
          end
        end
      end
    end

    // ---- M11: 0x94 cancels a same-cycle hclk_tick_now (NP2kai mpucmd_9x clears CLKTOHOST before tick) ----
    fresh;
    cmd(8'h95);
    begin : m11_hclk_cancel
      integer k, ok, saw_fd, t1, t2, period;
      reg [7:0] b;
      // Drain 0x95's initial kick 0xFD, then calibrate exact periodic 0xFD timing via public `irq`.
      repeat (6) begin @(posedge clk); rbyte(ok, b); end
      k = 0;
      @(negedge clk);
      while (!irq && k < 200 * TICK) begin @(negedge clk); k = k + 1; end
      t1 = cyc;
      bus_rd(16'hE0D0, b);
      k = 0;
      @(negedge clk);
      while (!irq && k < 200 * TICK) begin @(negedge clk); k = k + 1; end
      t2 = cyc;
      bus_rd(16'hE0D0, b);
      period = t2 - t1;
      if (period <= 0) begin
        errors = errors + 1;
        $display("FAIL M11 setup: failed to calibrate periodic H.CLK tick");
      end
      // Land 0x94 on the exact hclk_tick_now cycle (`t2 + period - 1`).
      @(negedge clk);
      while (cyc < t2 + period - 1) @(negedge clk);
      cs = 1'b1; wr = 1'b1; addr = 16'hE0D2; din = 8'h94;
      @(posedge clk);
      @(negedge clk); cs = 1'b0; wr = 1'b0;
      saw_fd = 0;
      for (k = 0; k < 20; k = k + 1) begin
        @(posedge clk);
        rbyte(ok, b);
        if (ok != 0 && b == 8'hFD) saw_fd = 1;
      end
      if (saw_fd) begin
        errors = errors + 1;
        $display("FAIL M11: 0x94 did not suppress same-cycle hclk_tick_now 0xFD");
      end
    end

    // ---- M12: rqd_pend must not drop request response byte when response queue is full ----
    fresh;
    // Fill response queue completely (RQ_DEPTH=128), then issue 0xAC (version=0x01) while rq_full==1.
    repeat (128) begin
      @(negedge clk); cs = 1'b1; wr = 1'b1; addr = 16'hE0D2; din = 8'h08;
      @(posedge clk);
    end
    @(negedge clk); din = 8'hAC;
    @(posedge clk);
    @(negedge clk); cs = 1'b0; wr = 1'b0;
    repeat (4) @(posedge clk);
    begin : m12_rqd_full
      integer k, ok, saw_ver;
      reg [7:0] b;
      saw_ver = 0;
      for (k = 0; k < 140; k = k + 1) begin
        @(posedge clk);
        rbyte(ok, b);
        if (ok != 0 && b == 8'h01) saw_ver = 1;
      end
      if (!saw_ver) begin
        errors = errors + 1;
        $display("FAIL M12: 0xAC version byte 0x01 dropped while response queue was full");
      end
    end

    // ---- M13: 0x3F UART mode entry clears active play, hclk_on, and pending 0xAx response ----
    fresh;
    cmd_dat(8'hEC, 8'h01); cmd(8'h95); play;
    // Issue 0xAC (queues rqd_pend=0x01 behind 0xFE ACK), immediately followed next cycle by 0x3F.
    @(negedge clk); cs = 1'b1; wr = 1'b1; addr = 16'hE0D2; din = 8'hAC;
    @(posedge clk);
    @(negedge clk); din = 8'h3F;
    @(posedge clk);
    @(negedge clk); cs = 1'b0; wr = 1'b0;
    begin : m13_uart_clean
      integer k, ok, saw_leak;
      reg [7:0] b;
      // Drain the 0xFE ACKs of 0xAC and 0x3F; 0x01 must have been cancelled by 0x3F.
      saw_leak = 0;
      for (k = 0; k < 16; k = k + 1) begin
        @(posedge clk);
        rbyte(ok, b);
        if (ok != 0 && b == 8'h01) saw_leak = 1;
      end
      for (k = 0; k < 3 * TICK; k = k + 1) begin
        @(posedge clk);
        rbyte(ok, b);
        if (ok != 0 && (b == 8'hFD || b == 8'hF0 || b == 8'hF9 || b == 8'h01)) saw_leak = 1;
      end
      if (saw_leak) begin
        errors = errors + 1;
        $display("FAIL M13: 0x3F UART entry left play/hclk/rqd_pend active (leaked 0xFD/0xF0/0x01)");
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_SEQ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_SEQ: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_MPU_SEQ: timeout");
  end

endmodule
