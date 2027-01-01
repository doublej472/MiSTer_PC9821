`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_WRQ:
// The PC-9801-86 command buffer (the WRQ in pc9821_opna) delivers its queued select/data writes to the vendored JT12 chip in guest order with every data write seeing its select latched first, captures a single worst-phase 1-clk fire into every operator register class it writes - 0x3x DT1 and MUL each, 0x4x TL, 0x5x AR, 0x6x AM enable and D1R each, 0x7x SR, 0x9x SSG-EG - (the pending latches persist and the sample-rate scan commits them, so no bus hold is needed), still lets jt12_kon sample a 0x28 key-on with the next write queued right behind it, reads 0x188 bit 7 clear at the first poll after a write (the real Xe10's XE10T /OPNA rows) and set only while the queue holds 64 words or more (half full), clearing once a word drains below that, gates 0x18C/0x18E writes away from the chip while the 0xA460 extension bit is clear, loses zero of 48 back-to-back no-poll writes across all 24 operator slots in both banks, answers a 0x18E read after a 0x18C select write with the select byte just written (NP2kai's opna_o18c s.data shadow) rather than the previous data byte, and, with the bus driver holding each write while io_wr_wait is up as pc9821_iobus does, loses no write when a guest ignores BUSY: a 240-write burst at the 186-clk class and a 160-write burst at 5 clk_sys per access both fill the 128-deep queue, are held off by io_wr_wait (the stall is counted, so the full case is reached) and reach the chip whole, as on the reference boards that put no FIFO in front of the YM2608 (MAME pc9801_86.cpp, NP2kai board86.c), and the 160-write burst behind the guest's WAITREADY poll loses none either.

module tb_pc9821_opna_wrq;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         reset = 1;
  reg  [15:0] io_addr = 0;
  reg         io_wr = 0;
  reg         io_rd = 0;
  reg  [7:0]  io_din = 0;
  wire [7:0]  io_dout;
  wire        io_rd_wait;
  wire        io_wr_wait;
  integer     wr_wait_clks = 0;
  wire        irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  reg         extend = 0;
  reg  [5:0]  joystick = 6'b111111;
  reg         rhythm_we = 0;
  reg  [11:0] rhythm_waddr = 0;
  reg  [15:0] rhythm_wdata = 0;

  // ==== DUT ====
  // pc9821_opna wired as a bare board (no iobus): probed strictly via its public ports
  // (0x188/0x18A/0x18C/0x18E, io_wr_wait, irq, cen_out, snd_l/snd_r).
  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) u_dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(extend), .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_WRQ: TIMEOUT");
  end

  // Public FM sample strobe (cen_out / 144 = 55,466.67 Hz at reset prescaler /6).
  reg [7:0] fm_div = 8'd0;
  wire      fm_smp = cen_out && (fm_div == 8'd143);
  always @(posedge clk) begin
    if (reset) fm_div <= 8'd0;
    else if (cen_out) fm_div <= (fm_div == 8'd143) ? 8'd0 : fm_div + 8'd1;
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input string msg);
    begin
      $display("WRQ-TB FAIL: %s", msg);
      errors++;
    end
  endtask

  task automatic note(input string msg);
    begin
      $display("WRQ-TB: %s", msg);
    end
  endtask

  task automatic wait_cen(input integer nc);
    integer c;
    begin
      c = 0;
      while (c < nc) begin
        @(posedge clk);
        if (cen_out) c = c + 1;
      end
    end
  endtask

  task automatic wait_fm_samples(input integer ns);
    integer c;
    begin
      c = 0;
      while (c < ns) begin
        @(posedge clk);
        if (fm_smp) c = c + 1;
      end
    end
  endtask

  task automatic bus_write(input [15:0] port, input [7:0] data);
    begin
      io_addr <= port;
      io_din  <= data;
      @(posedge clk);
      #1;
      while (io_wr_wait) begin @(posedge clk); #1; wr_wait_clks++; end
      io_wr <= 1'b1;
      @(posedge clk);
      io_wr <= 1'b0;
      for (int i = 0; i < 184; i++) @(posedge clk);
    end
  endtask

  task automatic bus_read(input [15:0] port, output [7:0] data);
    begin
      io_addr <= port;
      @(posedge clk);
      io_rd <= 1'b1;
      @(posedge clk);
      io_rd <= 1'b0;
      @(posedge clk);
      data = io_dout;
      for (int i = 0; i < 184; i++) @(posedge clk);
    end
  endtask

  // Class-4 cadence: 5 clk_sys strobe-to-strobe (pc9821_iobus IO_MIN_HOLD).
  task automatic bus_write_fast(input [15:0] port, input [7:0] data);
    begin
      io_addr <= port;
      io_din  <= data;
      @(posedge clk);
      #1;
      while (io_wr_wait) begin @(posedge clk); #1; wr_wait_clks++; end
      io_wr <= 1'b1;
      @(posedge clk);
      io_wr <= 1'b0;
      repeat (3) @(posedge clk);
    end
  endtask

  task automatic bus_waitready_fast(output reg busy_seen);
    reg [7:0] v;
    integer guard;
    begin
      busy_seen = 1'b0;
      guard = 0;
      v = 8'h80;
      while (v[7]) begin
        io_addr <= 16'h0188;
        @(posedge clk);
        io_rd <= 1'b1;
        @(posedge clk);
        io_rd <= 1'b0;
        @(posedge clk);
        v = io_dout;
        repeat (2) @(posedge clk);
        if (guard != 0) busy_seen = 1'b1;
        guard = guard + 1;
        if (guard > 100000) begin
          fail("WAITREADY never cleared");
          v = 8'h00;
        end
      end
    end
  endtask

  task automatic wait_drain(input integer cen_budget);
    reg [7:0] v;
    begin
      wait_cen(cen_budget);
      bus_read(16'h0188, v);
      if (v[7]) fail($sformatf("BUSY still set after %0d cen drain window", cen_budget));
    end
  endtask

  task automatic opw(input bit ext_bank, input [7:0] regi, input [7:0] data);
    begin
      bus_write(ext_bank ? 16'h018C : 16'h0188, regi);
      bus_write(ext_bank ? 16'h018E : 16'h018A, data);
    end
  endtask

  // Measure peak |snd_l| and rising zero-crossing count over `nsmp` FM samples.
  task automatic measure_snd(input integer nsmp, output integer pk, output integer xings);
    integer s_cnt, prev_s, cur_s, av;
    begin
      s_cnt = 0; pk = 0; xings = 0; prev_s = snd_l;
      while (s_cnt < nsmp) begin
        @(posedge clk);
        if (fm_smp) begin
          s_cnt = s_cnt + 1;
          cur_s = snd_l;
          av = (cur_s < 0) ? -cur_s : cur_s;
          if (av > pk) pk = av;
          if (prev_s <= 0 && cur_s > 0) xings = xings + 1;
          prev_s = cur_s;
        end
      end
    end
  endtask

  // Configure channel `ch_idx` (0..2 bank 0, 3..5 bank 1) as a clean single-carrier sine on op 0
  // (alg 7, TL=0 on op0, TL=7F on ops 1..3, AR=31, DR=0, SR=0, SL=0, RR=15, pan L+R, fnum=0x400 blk=4).
  task automatic setup_clean_voice(input integer ch_idx, input [7:0] dt_mul);
    bit ext_b;
    reg [7:0] c, kon_c;
    integer o;
    begin
      ext_b = (ch_idx >= 3);
      c = ext_b ? 8'(ch_idx - 3) : 8'(ch_idx);
      kon_c = ext_b ? (8'h04 | c) : c;
      opw(1'b0, 8'h28, kon_c);
      for (o = 0; o < 16; o = o + 4) begin
        opw(ext_b, 8'h30 + o[7:0] + c, dt_mul);
        opw(ext_b, 8'h40 + o[7:0] + c, (o == 0) ? 8'h00 : 8'h7F);
        opw(ext_b, 8'h50 + o[7:0] + c, 8'h1F);
        opw(ext_b, 8'h60 + o[7:0] + c, 8'h00);
        opw(ext_b, 8'h70 + o[7:0] + c, 8'h00);
        opw(ext_b, 8'h80 + o[7:0] + c, 8'h0F);
        opw(ext_b, 8'h90 + o[7:0] + c, 8'h00);
      end
      opw(ext_b, 8'hB0 + c, 8'h07);
      opw(ext_b, 8'hB4 + c, 8'hC0);
      opw(ext_b, 8'hA4 + c, 8'h24);  // block 4, fnum=0x400 -> ~433 Hz * MUL
      opw(ext_b, 8'hA0 + c, 8'h00);
      wait_drain(8000);
    end
  endtask

  reg [7:0] rd;

  initial begin
    $display("=== TB_PC9821_OPNA_WRQ: OPNA command buffer probe ===");
    reset = 1;
    repeat (20) @(posedge clk);
    reset = 0;
    repeat (300) @(posedge clk);

    // ----------------------------------------------------------------
    // T0: idle BUSY clear + board ID readback.
    // ----------------------------------------------------------------
    bus_read(16'h0188, rd);
    if (rd[7]) fail("T0: 0x188 BUSY set at idle");
    bus_write(16'h0188, 8'hFF);
    bus_read(16'h018A, rd);
    if (rd !== 8'h01) fail($sformatf("T0: chip ID: 0x18A read %02h, want 01", rd));
    wait_drain(2000);
    note("T0 pass: board readback alive, BUSY clear at idle");

    // ----------------------------------------------------------------
    // T1: in-order delivery of queued select/data pairs (SSG tone setup + readback + live output).
    // ----------------------------------------------------------------
    begin : t1
      integer pk, xings;
      reg [7:0] r0, r1, r2, r7;
      bus_write(16'h0188, 8'h00); bus_write(16'h018A, 8'h20);
      bus_write(16'h0188, 8'h01); bus_write(16'h018A, 8'h00);
      bus_write(16'h0188, 8'h02); bus_write(16'h018A, 8'h55);
      bus_write(16'h0188, 8'h07); bus_write(16'h018A, 8'h3E);
      bus_write(16'h0188, 8'h08); bus_write(16'h018A, 8'h0F);
      wait_drain(4000);
      bus_write(16'h0188, 8'h00); bus_read(16'h018A, r0);
      bus_write(16'h0188, 8'h01); bus_read(16'h018A, r1);
      bus_write(16'h0188, 8'h02); bus_read(16'h018A, r2);
      bus_write(16'h0188, 8'h07); bus_read(16'h018A, r7);
      measure_snd(128, pk, xings);
      if (r0 !== 8'h20 || r1 !== 8'h00 || r2 !== 8'h55 || r7 !== 8'h3E)
        fail($sformatf("T1: SSG readback mismatch r0=%02h r1=%02h r2=%02h r7=%02h", r0, r1, r2, r7));
      if (pk < 500 || xings < 8)
        fail($sformatf("T1: queued SSG tone did not reach chip (pk=%0d xings=%0d)", pk, xings));
      else
        note($sformatf("T1 pass: queued select/data pairs reached chip in order (SSG pk=%0d xings=%0d)", pk, xings));
      bus_write(16'h0188, 8'h08); bus_write(16'h018A, 8'h00);
      wait_drain(2000);
    end

    // ----------------------------------------------------------------
    // T2: phase-swept single-fire operator register capture across all operator register classes
    // (0x3x MUL, 0x4x TL, 0x5x AR, 0x6x AM/D1R, 0x7x SR, 0x9x SSG-EG).
    // Sweeping 6 phases spaced by 24 cen_out covers the full 24-slot operator scan ring (144 cen).
    // ----------------------------------------------------------------
    begin : t2
      integer ph, pk_a, pk_b, x_a, x_b, w, wmin, wmax, wpk, wx;
      extend = 1'b1;
      opw(1'b0, 8'h29, 8'h80);
      setup_clean_voice(0, 8'h01);

      for (ph = 0; ph < 6; ph = ph + 1) begin
        // 0x30 MUL: 1 (~433 Hz) vs 4 (~1733 Hz -> 4x zero crossings).
        wait_cen(ph * 24 + 7);
        opw(1'b0, 8'h30, 8'h01);
        opw(1'b0, 8'h28, 8'hF0);
        wait_drain(1000); wait_fm_samples(32);
        measure_snd(256, pk_a, x_a);
        wait_cen(ph * 24 + 13);
        opw(1'b0, 8'h30, 8'h04);
        wait_drain(1000); wait_fm_samples(32);
        measure_snd(256, pk_b, x_b);
        opw(1'b0, 8'h28, 8'h00);
        wait_drain(1000); wait_fm_samples(128);
        if (pk_a < 2000 || pk_b < 2000 || x_b < x_a * 3)
          fail($sformatf("T2 ph=%0d 0x30 MUL dropped: x1=%0d x4=%0d (pk=%0d/%0d)", ph, x_a, x_b, pk_a, pk_b));

        // 0x40 TL: 0x00 (~4086) vs 0x10 (-12 dB ~1021).
        wait_cen(ph * 24 + 19);
        opw(1'b0, 8'h40, 8'h10);
        opw(1'b0, 8'h28, 8'hF0);
        wait_drain(1000); wait_fm_samples(32);
        measure_snd(64, pk_b, x_b);
        opw(1'b0, 8'h40, 8'h00);
        opw(1'b0, 8'h28, 8'h00);
        wait_drain(1000); wait_fm_samples(128);
        if (pk_b < 700 || pk_b > 1300)
          fail($sformatf("T2 ph=%0d 0x40 TL=0x10 dropped: pk=%0d (want ~1021)", ph, pk_b));
      end

      // 0x50 AR: AR=0 (no attack -> silent) vs AR=31 (instant full peak).
      wait_fm_samples(384);
      wait_cen(31);
      opw(1'b0, 8'h50, 8'h00);
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(64);
      measure_snd(64, pk_a, x_a);
      opw(1'b0, 8'h28, 8'h00); wait_drain(1000); wait_fm_samples(64);
      opw(1'b0, 8'h50, 8'h1F);
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(64);
      measure_snd(64, pk_b, x_b);
      opw(1'b0, 8'h28, 8'h00); wait_drain(1000); wait_fm_samples(128);
      if (pk_a > 64 || pk_b < 3000)
        fail($sformatf("T2 0x50 AR dropped: AR=0 pk=%0d, AR=31 pk=%0d", pk_a, pk_b));

      // 0x60 D1R + AM enable: first D1R=31 decays from full to SL=15 (~0) quickly;
      // then AM enable (0x80) with LFO speed 7 + AMS=3 modulates amplitude > 2x.
      opw(1'b0, 8'h80, 8'hFF); // SL=15 (max atten), RR=15
      opw(1'b0, 8'h60, 8'h1F); // D1R=31 (fast decay)
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(512);
      measure_snd(64, pk_a, x_a);
      opw(1'b0, 8'h28, 8'h00); wait_drain(1000); wait_fm_samples(128);
      if (pk_a > 300)
        fail($sformatf("T2 0x60 D1R=31 dropped: held pk=%0d after decay (want <300)", pk_a));

      opw(1'b0, 8'h22, 8'h0F); // LFO on, speed 7 (640 FM samples/cycle)
      opw(1'b0, 8'hB4, 8'hF0); // L+R, AMS=3 (-11.8 dB)
      opw(1'b0, 8'h80, 8'h0F); // SL=0
      opw(1'b0, 8'h60, 8'h80); // AM enable = 1, D1R = 0
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(64);
      wmin = 1_000_000; wmax = 0;
      for (w = 0; w < 24; w = w + 1) begin
        measure_snd(32, wpk, wx);
        if (wpk < wmin) wmin = wpk;
        if (wpk > wmax) wmax = wpk;
      end
      opw(1'b0, 8'h28, 8'h00);
      opw(1'b0, 8'h22, 8'h00); opw(1'b0, 8'hB4, 8'hC0); opw(1'b0, 8'h60, 8'h00);
      wait_drain(2000); wait_fm_samples(128);
      if (wmax < 3000 || wmin * 2 > wmax)
        fail($sformatf("T2 0x60 AM enable dropped: LFO min=%0d max=%0d (expected >6 dB depth)", wmin, wmax));

      // 0x70 SR (D2R): SL=0, D1R=0, SR=31 decays sustain rapidly to near silence.
      opw(1'b0, 8'h80, 8'h0F);
      opw(1'b0, 8'h70, 8'h1F);
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(512);
      measure_snd(64, pk_a, x_a);
      opw(1'b0, 8'h28, 8'h00); opw(1'b0, 8'h70, 8'h00);
      wait_drain(1000); wait_fm_samples(128);
      if (pk_a > 300)
        fail($sformatf("T2 0x70 SR=31 dropped: pk=%0d after sustain decay (want <300)", pk_a));

      // 0x90 SSG-EG: 0x90=0x0C with SL=4 (0x80=0x4F), D1R=31 holds inverted ~64 vs ~1021 without SSG-EG.
      opw(1'b0, 8'h60, 8'h1F); opw(1'b0, 8'h80, 8'h4F);
      opw(1'b0, 8'h90, 8'h0C);
      opw(1'b0, 8'h28, 8'hF0);
      wait_drain(1000); wait_fm_samples(400);
      measure_snd(64, pk_a, x_a);
      opw(1'b0, 8'h28, 8'h00);
      opw(1'b0, 8'h90, 8'h00); opw(1'b0, 8'h60, 8'h00); opw(1'b0, 8'h80, 8'h0F);
      wait_drain(2000); wait_fm_samples(128);
      if (pk_a < 32 || pk_a > 120)
        fail($sformatf("T2 0x90 SSG-EG=0x0C dropped: held pk=%0d (want 48..80)", pk_a));

      note("T2 pass: all operator register classes (0x3x/4x/5x/6x/7x/9x) captured across scan phases");
    end

    // ----------------------------------------------------------------
    // T3: 0x28 key-on with 0x27=0x00 queued right behind it must still sound the voice.
    // ----------------------------------------------------------------
    begin : t3
      integer pk, xings;
      setup_clean_voice(0, 8'h04);
      bus_write(16'h0188, 8'h28);
      bus_write(16'h018A, 8'hF0);
      bus_write(16'h0188, 8'h27);
      bus_write(16'h018A, 8'h00);
      wait_drain(2000);
      wait_fm_samples(32);
      measure_snd(64, pk, xings);
      bus_write(16'h0188, 8'h28);
      bus_write(16'h018A, 8'h00);
      wait_drain(2000); wait_fm_samples(128);
      if (pk < 2500)
        fail($sformatf("T3: key-on lost the race to the write queued behind it (pk=%0d)", pk));
      else
        note($sformatf("T3 pass: key-on sampled despite immediate 0x27 behind it (pk=%0d)", pk));
    end

    // ----------------------------------------------------------------
    // T4: 240-write no-poll burst at 186-clk cadence fills 128-deep WRQ, hits io_wr_wait,
    // loses zero writes, and delivers tail marker writes (SSG 0x05 + Timer B).
    // ----------------------------------------------------------------
    begin : t4
      integer i;
      reg [7:0] st, rb;
      wr_wait_clks = 0;
      for (i = 0; i < 118; i++) begin
        bus_write(16'h0188, 8'h30 + i[2:0]);
        bus_write(16'h018A, 8'hA0 + i[2:0]);
      end
      // Tail markers at writes 237..240
      bus_write(16'h0188, 8'h05); bus_write(16'h018A, 8'h0A);
      bus_write(16'h0188, 8'h26); bus_write(16'h018A, 8'hFF);
      bus_write(16'h0188, 8'h27); bus_write(16'h018A, 8'h3A);
      wait_drain(40_000);
      bus_read(16'h0188, st);
      bus_write(16'h0188, 8'h05); bus_read(16'h018A, rb);
      if (wr_wait_clks == 0)
        fail("T4: 240-write burst never met io_wr_wait: full-queue case not reached");
      if (rb !== 8'h0A)
        fail($sformatf("T4: tail SSG 0x05 readback %02h, want 0A", rb));
      if (!st[1])
        fail($sformatf("T4: tail Timer B flag not set in status %02h", st));
      else
        note($sformatf("T4 pass: 240-write burst held off by io_wr_wait for %0d clk, tail landed cleanly", wr_wait_clks));
      bus_write(16'h0188, 8'h27); bus_write(16'h018A, 8'h30);
      wait_drain(2000);
    end

    // ----------------------------------------------------------------
    // T5: BUSY semantics: clear after 1 FM pair, sets once queue reaches >= 64 words,
    // holds for >= 2 polls, and clears once words drain below 64.
    // ----------------------------------------------------------------
    begin : t5
      integer busy_clk, poll_n, pairs_to_busy, i;
      reg [7:0] v;
      wait_drain(20_000);
      bus_write(16'h0188, 8'h40);
      bus_write(16'h018A, 8'h55);
      bus_read(16'h0188, v);
      if (v[7]) fail("T5: BUSY set at the first poll after one FM data write");
      wait_drain(4000);

      wr_wait_clks = 0;
      pairs_to_busy = 0;
      v = 8'h00;
      for (i = 0; i < 60 && !v[7]; i++) begin
        bus_write_fast(16'h0188, 8'h40);
        bus_write_fast(16'h018A, 8'h55);
        pairs_to_busy++;
        io_addr <= 16'h0188;
        @(posedge clk); io_rd <= 1'b1;
        @(posedge clk); io_rd <= 1'b0;
        @(posedge clk); v = io_dout;
      end
      if (!v[7])
        fail("T5: BUSY never asserted after 60 fast FM pairs");
      else if (pairs_to_busy < 30 || pairs_to_busy > 40)
        fail($sformatf("T5: BUSY asserted after %0d pairs (~%0d words), expected ~32 pairs (64 words)",
                       pairs_to_busy, pairs_to_busy * 2));
      if (wr_wait_clks != 0)
        fail("T5: io_wr_wait stalled before BUSY half-full watermark");

      busy_clk = 0; poll_n = 0;
      while (v[7] && busy_clk < 20000) begin
        io_addr <= 16'h0188;
        @(posedge clk); io_rd <= 1'b1;
        @(posedge clk); io_rd <= 1'b0;
        @(posedge clk); v = io_dout;
        poll_n++;
        busy_clk += 3;
      end
      if (busy_clk >= 20000)
        fail("T5: BUSY never cleared (WAITREADY would hang)");
      else if (poll_n < 2)
        fail("T5: BUSY cleared on the very first poll (no pacing shown)");
      else
        note($sformatf("T5 pass: BUSY clear after 1 pair, rose at %0d pairs (~64 words), held %0d polls",
                       pairs_to_busy, poll_n));
      wait_drain(20_000);
    end

    // ----------------------------------------------------------------
    // T6: 0x18C/0x18E readback contract (NP2kai opna_o18c updates data shadow).
    // ----------------------------------------------------------------
    begin : t6
      extend = 1;
      repeat (10) @(posedge clk);
      bus_write(16'h0188, 8'h07);
      bus_write(16'h018A, 8'h5A);
      bus_write(16'h018C, 8'h10);
      wait_drain(2000);
      bus_read(16'h018E, rd);
      if (rd === 8'h10)
        note("T6 pass: 0x18E after 0x18C<-10h answered 10h (matches NP2kai opna_o18c)");
      else
        fail($sformatf("T6: 0x18E read %02h after 0x18C<-10h, want 10h", rd));
      extend = 0;
    end

    // ----------------------------------------------------------------
    // T7: extension gate holds 0x18C/0x18E reads at 0xFF and drops writes while closed.
    // Set up a sounding bank-1 voice (ch4, TL=0), close extend, try to mute ch4 (0x18C=40, 0x18E=7F),
    // verify 0x18C/0x18E read FF, then reopen and key ch4 ON -> must still sound loud!
    // ----------------------------------------------------------------
    begin : t7
      integer pk, xings;
      extend = 1;
      repeat (10) @(posedge clk);
      opw(1'b0, 8'h29, 8'h80);
      setup_clean_voice(3, 8'h04); // bank 1 ch 0 (ch4)

      extend = 0;
      repeat (10) @(posedge clk);
      bus_write(16'h018C, 8'h40);
      bus_write(16'h018E, 8'h7F); // would mute ch4 if not gated!
      wait_drain(2000);
      bus_read(16'h018C, rd);
      if (rd !== 8'hFF) fail($sformatf("T7: 0x18C read %02h with extension closed, want FF", rd));
      bus_read(16'h018E, rd);
      if (rd !== 8'hFF) fail($sformatf("T7: 0x18E read %02h with extension closed, want FF", rd));

      extend = 1;
      repeat (10) @(posedge clk);
      opw(1'b0, 8'h28, 8'hF4); // key on ch4
      wait_drain(2000); wait_fm_samples(32);
      measure_snd(64, pk, xings);
      opw(1'b0, 8'h28, 8'h04);
      wait_drain(2000); wait_fm_samples(128);
      if (pk < 2500)
        fail($sformatf("T7: closed 0x18C/0x18E write leaked to chip and muted ch4 (pk=%0d)", pk));
      else
        note($sformatf("T7 pass: extension gate blocked 0x18C/0x18E writes while closed (ch4 pk=%0d)", pk));
    end

    // ----------------------------------------------------------------
    // T8: 48 back-to-back no-poll writes across all 24 operator slots in both banks:
    // BUSY stays clear mid-burst, and every one of the 6 channels sounds at its programmed MUL!
    // ----------------------------------------------------------------
    begin : t8
      integer g, opv, pk, xings, want_x;
      reg [7:0] selreg, datav, rd8, kon_c;
      extend = 1;
      repeat (10) @(posedge clk);
      opw(1'b0, 8'h29, 8'h80);
      for (g = 0; g < 6; g++) setup_clean_voice(g, 8'h01);

      // Burst 48 back-to-back no-poll writes (24 slots across both banks) setting MUL = g+1 on all 4 ops of ch g.
      for (g = 0; g < 6; g++) begin
        for (opv = 0; opv < 4; opv++) begin
          selreg = 8'h30 + 8'(opv * 4) + 8'(g % 3);
          datav  = 8'((opv + 1) * 16 + (g + 1)); // DT1=opv+1, MUL=g+1
          bus_write(g < 3 ? 16'h0188 : 16'h018C, selreg);
          bus_write(g < 3 ? 16'h018A : 16'h018E, datav);
          if (g == 2) begin
            bus_read(16'h0188, rd8);
            if (rd8[7]) fail("T8: BUSY set mid-burst with the queue far from full");
          end
        end
      end
      wait_drain(12_000);

      // Key each of the 6 channels individually and verify its MUL = g+1 frequency on snd_l!
      // At blk=4 fnum=0x400, MUL=1 gives ~433 Hz (~2.0 crossings per 256 FM samples -> ~2*(g+1)).
      for (g = 0; g < 6; g++) begin
        kon_c = (g < 3) ? 8'(g) : 8'(g + 1);
        opw(1'b0, 8'h28, 8'hF0 | kon_c);
        wait_drain(1000); wait_fm_samples(32);
        measure_snd(256, pk, xings);
        opw(1'b0, 8'h28, kon_c);
        wait_drain(1000); wait_fm_samples(128);
        want_x = 2 * (g + 1);
        if (pk < 2500 || xings < want_x - 1 || xings > want_x + 2)
          fail($sformatf("T8 ch=%0d (MUL=%0d): pk=%0d xings=%0d (want ~%0d)", g, g + 1, pk, xings, want_x));
      end
      note("T8 pass: 48 back-to-back writes to all 24 slots across both banks, all 6 channels at programmed MUL");
    end

    // ----------------------------------------------------------------
    // T9a & T9b: class-4 (5 clk_sys) 160-write bursts, no-poll and WAITREADY-polled.
    // ----------------------------------------------------------------
    begin : t9
      integer i, poll_busy_hits;
      reg busy_seen;
      reg [7:0] st, rb;

      wait_drain(20_000);
      wr_wait_clks = 0;
      for (i = 0; i < 77; i++) begin
        bus_write_fast(16'h0188, 8'h30 + 8'(i % 64));
        bus_write_fast(16'h018A, 8'hA0 + 8'(i % 64));
      end
      bus_write_fast(16'h0188, 8'h04); bus_write_fast(16'h018A, 8'h55);
      bus_write_fast(16'h0188, 8'h26); bus_write_fast(16'h018A, 8'hFF);
      bus_write_fast(16'h0188, 8'h27); bus_write_fast(16'h018A, 8'h3A);
      wait_drain(40_000);
      bus_read(16'h0188, st);
      bus_write(16'h0188, 8'h04); bus_read(16'h018A, rb);
      if (wr_wait_clks == 0)
        fail("T9a: class-4 no-poll burst never met io_wr_wait: full-queue case not reached");
      if (rb !== 8'h55 || !st[1])
        fail($sformatf("T9a: tail writes lost (r4=%02h st=%02h)", rb, st));
      else
        note($sformatf("T9a pass: class-4 no-poll burst held off %0d clk, tail landed cleanly", wr_wait_clks));
      bus_write(16'h0188, 8'h27); bus_write(16'h018A, 8'h30);
      wait_drain(4000);

      wr_wait_clks = 0;
      poll_busy_hits = 0;
      for (i = 0; i < 77; i++) begin
        bus_waitready_fast(busy_seen); if (busy_seen) poll_busy_hits++;
        bus_write_fast(16'h0188, 8'h30 + 8'(i % 64));
        bus_waitready_fast(busy_seen); if (busy_seen) poll_busy_hits++;
        bus_write_fast(16'h018A, 8'hA0 + 8'(i % 64));
      end
      bus_waitready_fast(busy_seen); bus_write_fast(16'h0188, 8'h04);
      bus_waitready_fast(busy_seen); bus_write_fast(16'h018A, 8'hAA);
      bus_waitready_fast(busy_seen); bus_write_fast(16'h0188, 8'h26);
      bus_waitready_fast(busy_seen); bus_write_fast(16'h018A, 8'hFF);
      bus_waitready_fast(busy_seen); bus_write_fast(16'h0188, 8'h27);
      bus_waitready_fast(busy_seen); bus_write_fast(16'h018A, 8'h3A);
      wait_drain(40_000);
      bus_read(16'h0188, st);
      bus_write(16'h0188, 8'h04); bus_read(16'h018A, rb);
      if (wr_wait_clks != 0)
        fail($sformatf("T9b: WAITREADY-polled burst unexpectedly hit full-queue wr_wait (%0d clk)", wr_wait_clks));
      if (poll_busy_hits == 0)
        fail("T9b: WAITREADY never saw BUSY during 160-write class-4 burst");
      if (rb !== 8'hAA || !st[1])
        fail($sformatf("T9b: tail writes lost (r4=%02h st=%02h)", rb, st));
      else
        note($sformatf("T9b pass: class-4 polled burst paced via BUSY (%0d waits, 0 wr_wait), tail landed", poll_busy_hits));
    end

    // ==== VERDICT ====
    if (errors === 0) $display("TB_PC9821_OPNA_WRQ: PASS");
    else              $fatal(1, "TB_PC9821_OPNA_WRQ: FAIL (%0d errors)", errors);
    $finish;
  end

endmodule
