`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_NMD: Star Cruiser 2's MIDI driver (NMD.COM, NEW MIDI-Driver 1.27b) plays on the MPU-PC98II model as on NP2kai: a host that drives it as NMD does - its init (0x8E9: 0xFF, 0xC2, 0xEC 0x03, 0xB9, sixteen 0xD0 controller messages, 0x96, 0x8F, 0xB8, 0x0A), commands written after a BUSY poll with interrupts off and their 0xFE awaited by polling (0x14F1, other bytes to the handler 0xCF3), and an IRQ handler that reads ONE byte per interrupt with no status check (0x15EE) and answers the conductor 0xF9 (tempo 0xE0 0x78, a 0xDF system exclusive, 0xE1 0x30, then 00 B8 00 FC) and tracks 0xF0/0xF1 with the lists NP2kai's run of the same protocol used, and 0xFC with 0x8E 0x05 - reads the same 24 requests in the same order (FE F9 F9 F0 F1 F1 F9 F0 F9 F0 F0 F9 F1 F1 F9 F9 F0 F1 F1 F9 F0 F9 FC, then the two ACKs), the first 0xF9 one 12.5 ms clock after 0x0A (tempo 100, timebase 48), every request raising its own interrupt edge so none is missed and no stale byte is answered, and the MIDI line carries NP2kai's bytes (the reset's all-notes-off, the sixteen messages, then 34 sequenced bytes ending in 0xFC), with nothing pending and the IRQ low after the stop; and with clock-to-host on during play, the request queued behind each 0xFD gets its own interrupt edge when the handler reads the 0xFD (NP2kai mpu98ii_i0 :1101-1102), so one request per clock is answered - FAIL-FIRST, the model had no sequencer: no request was ever raised after 0x0A.

module tb_pc9821_mpu_nmd;

  // ==== DUT ====
  localparam integer SYS_HZ = 1_000_000;
  localparam integer BIT_CYCLES = SYS_HZ / 31250;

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
  wire        irq;

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // The 8259's edge-triggered request latch for IR6: set on a rising edge, taken when the handler starts.
  reg  irq_q = 1'b0;
  reg  irr = 1'b0;
  reg  irr_take = 1'b0;
  integer n_edges = 0;
  always @(posedge clk) begin
    irq_q <= irq;
    if (irq && !irq_q) begin
      irr <= 1'b1;
      n_edges <= n_edges + 1;
    end
    else if (irr_take) irr <= 1'b0;
  end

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

  // Every byte read while one was pending (status bit 7 clear), with its cycle; a handler read with none pending is stale.
  reg  [7:0]  got   [0:255];
  integer     got_t [0:255];
  integer     n_got = 0;
  integer     n_stale = 0;
  integer     n_isr = 0;
  integer     t0 = 0;
  integer     ifl = 1;
  integer     stop_seen = 0;

  task automatic logread(input [7:0] b, input fresh);
    begin
      if (fresh) begin
        if (n_got < 256) begin
          got[n_got]   = b;
          got_t[n_got] = cyc - t0;
        end
        n_got = n_got + 1;
      end
    end
  endtask

  // 0x1572: BUSY poll (0xFFFF bound), then the data write.
  task automatic dat(input [7:0] d);
    reg [7:0] st;
    integer n;
    begin
      st = 8'h40;
      for (n = 0; n < 65535 && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
      if (st[6]) begin errors = errors + 1; $display("FAIL data %02h: BUSY for 0xFFFF polls", d); end
      bus_wr(16'hE0D0, d);
    end
  endtask

  // NMD's answer lists (NP2kai run nmd): tracks 0, 1 and the conductor (8); past the end the last entry repeats.
  reg  [7:0]  lbuf  [0:8][0:127];
  integer     lpos  [0:8][0:15];
  integer     llen  [0:8][0:15];
  integer     nent  [0:8];
  integer     lfill [0:8];
  integer     lcnt  [0:8];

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

  // 0x14F1: BUSY poll, CLI, the command, then status bit 7 polled and bytes read until 0xFE (others to 0xCF3), STI.
  task automatic cmd(input [7:0] c);
    reg [7:0] st, b;
    integer n, done;
    begin
      st = 8'h40;
      for (n = 0; n < 65535 && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
      ifl = 0;
      bus_wr(16'hE0D2, c);
      done = 0;
      for (n = 0; n < 65535 && (done == 0); n = n + 1) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          bus_rd(16'hE0D0, b);
          logread(b, 1'b1);
          if (b == 8'hFE) done = 1;
          else handler(b);
        end
      end
      if (done == 0) begin errors = errors + 1; $display("FAIL command %02h: no 0xFE in 0xFFFF polls", c); end
      ifl = 1;
    end
  endtask

  // 0x14F1 called from the handler: the same routine; a byte other than 0xFE here would be handed to 0xCF3 again, which this protocol never sees.
  task automatic cmd_in(input [7:0] c);
    reg [7:0] st, b;
    integer n, done;
    begin
      st = 8'h40;
      for (n = 0; n < 65535 && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
      bus_wr(16'hE0D2, c);
      done = 0;
      for (n = 0; n < 65535 && (done == 0); n = n + 1) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          bus_rd(16'hE0D0, b);
          logread(b, 1'b1);
          if (b == 8'hFE) done = 1;
          else begin errors = errors + 1; $display("FAIL command %02h from the handler read %02h before its 0xFE", c, b); end
        end
      end
      if (done == 0) begin errors = errors + 1; $display("FAIL command %02h: no 0xFE in 0xFFFF polls", c); end
    end
  endtask

  // 0xCF3, the byte's handler.
  task automatic handler(input [7:0] b);
    integer id, e, j;
    begin
      id = -1;
      if (b == 8'hFC) begin
        stop_seen = stop_seen + 1;
        cmd_in(8'h8E);
        cmd_in(8'h05);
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

  // The IRQ handler (0x15EE: one byte from 0xE0D0, no status check), then the EOI; a request latched meanwhile runs it again.
  task automatic isr;
    reg [7:0] st, b;
    begin
      @(negedge clk);
      irr_take = 1'b1;
      @(negedge clk);
      irr_take = 1'b0;
      n_isr = n_isr + 1;
      bus_rd(16'hE0D2, st);           // the bench's own look: was a byte pending?
      bus_rd(16'hE0D0, b);
      logread(b, !st[7]);
      if (st[7] && b != 8'hFE) begin
        n_stale = n_stale + 1;
        $display("FAIL the handler read a stale %02h (nothing pending) at cycle %0d", b, cyc - t0);
      end
      handler(b);
    end
  endtask

  task automatic idle(input integer cycles);
    integer te;
    begin
      te = cyc + cycles;
      while (cyc < te) begin
        if (irr && ifl != 0) isr;
        else @(negedge clk);
      end
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;

  localparam integer NREF = 25;
  reg [7:0] ref_in [0:NREF-1];
  initial begin
    ref_in[0]  = 8'hFE; ref_in[1]  = 8'hF9; ref_in[2]  = 8'hF9; ref_in[3]  = 8'hF0; ref_in[4]  = 8'hF1;
    ref_in[5]  = 8'hF1; ref_in[6]  = 8'hF9; ref_in[7]  = 8'hF0; ref_in[8]  = 8'hF9; ref_in[9]  = 8'hF0;
    ref_in[10] = 8'hF0; ref_in[11] = 8'hF9; ref_in[12] = 8'hF1; ref_in[13] = 8'hF1; ref_in[14] = 8'hF9;
    ref_in[15] = 8'hF9; ref_in[16] = 8'hF0; ref_in[17] = 8'hF1; ref_in[18] = 8'hF1; ref_in[19] = 8'hF9;
    ref_in[20] = 8'hF0; ref_in[21] = 8'hF9; ref_in[22] = 8'hFC; ref_in[23] = 8'hFE; ref_in[24] = 8'hFE;
  end

  // NP2kai's MIDI after the sixteen controller messages.
  localparam integer NMIDI = 34;
  reg [8*NMIDI-1:0] ref_midi = {
      8'h91, 8'h30, 8'h50, 8'hF0, 8'h41, 8'h10, 8'h42, 8'h12, 8'h40, 8'h00, 8'h7F, 8'h00, 8'h41, 8'hF7,
      8'h90, 8'h40, 8'h64, 8'hF8, 8'h90, 8'h40, 8'h00, 8'hF8, 8'h91, 8'h30, 8'h00, 8'hF8, 8'hF8,
      8'h91, 8'h30, 8'h50, 8'h90, 8'h40, 8'h64, 8'hFC};

  initial begin : run
    integer i, j;
    reg [7:0] st, want;
    for (i = 0; i < 9; i = i + 1) begin nent[i] = 0; lfill[i] = 0; lcnt[i] = 0; end
    ent(8, 3, 24'h00E078); ent(8, 2, 16'h01DF);
    ent(8, 13, 104'hF0_41_10_42_12_40_00_7F_00_41_F7_01_F8);
    ent(8, 2, 16'h01F8); ent(8, 2, 16'h01F8); ent(8, 3, 24'h00E130); ent(8, 2, 16'h01F8); ent(8, 2, 16'h01F8);
    ent(8, 4, 32'h00B800FC);
    for (i = 0; i < 3; i = i + 1) begin
      ent(0, 4, 32'h01904064); ent(0, 2, 16'h01F8); ent(0, 3, 24'h004000); ent(0, 2, 16'h02F8);
      ent(1, 4, 32'h00913050); ent(1, 2, 16'h03F8); ent(1, 3, 24'h003000); ent(1, 2, 16'h01F8);
    end

    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);

    // NMD's init, 0x8E9-0x97A.
    cmd(8'hFF); idle(10);
    cmd(8'hC2); idle(10);
    cmd(8'hEC); dat(8'h03); idle(10);
    cmd(8'hB9); idle(10);
    for (i = 0; i < 16; i = i + 1) begin
      cmd(8'hD0); dat(8'hA0 | 8'(15 - i)); dat(8'h00); dat(8'h40); idle(10);
    end
    cmd(8'h96); idle(10);
    cmd(8'h8F); idle(10);
    cmd(8'hB8); idle(10);
    n_got = 0;
    t0 = cyc + 2;
    cmd(8'h0A);
    idle(150_000);

    $write("read:");
    for (i = 0; i < n_got && i < 256; i = i + 1) $write(" %02h@%0d", got[i], got_t[i]);
    $display("");
    $display("%0d IRQ edges, %0d handler runs, %0d stale reads, %0d 0xFC", n_edges, n_isr, n_stale, stop_seen);
    if (n_got != NREF) begin
      errors = errors + 1;
      $display("FAIL NMD read %0d bytes, NP2kai's run %0d", n_got, NREF);
    end
    for (i = 0; i < NREF && i < n_got; i = i + 1)
      if (got[i] != ref_in[i]) begin
        errors = errors + 1;
        $display("FAIL read %0d is %02h, NP2kai %02h", i, got[i], ref_in[i]);
      end
    // The first 0xF9: one clock after 0x0A at l = 100 * 2 * 2 = 400, 12.5 ms (makeintclock :140-151).
    if (n_got > 1 && (got_t[1] < 12_500 || got_t[1] > 12_500 + 200)) begin
      errors = errors + 1;
      $display("FAIL the first 0xF9 came %0d cycles after 0x0A, want 12500", got_t[1]);
    end
    errors = errors + n_stale;

    // The line: the reset's all-notes-off (Bn 7B 00), the sixteen D0 messages (An 00 40, n from 15 down), then NP2kai's sequence.
    $write("MIDI:");
    for (i = 0; i < stream_len; i = i + 1) $write(" %02h", stream[i]);
    $display("");
    if (stream_len != 48 + 48 + NMIDI) begin
      errors = errors + 1;
      $display("FAIL %0d MIDI bytes, NP2kai %0d", stream_len, 48 + 48 + NMIDI);
    end
    for (i = 0; i < stream_len && i < 48 + 48 + NMIDI; i = i + 1) begin
      j = i % 3;
      if (i < 48)       want = (j == 0) ? (8'hB0 | 8'(i / 3)) : (j == 1) ? 8'h7B : 8'h00;
      else if (i < 96)  want = (j == 0) ? (8'hA0 | 8'(15 - (i - 48) / 3)) : (j == 1) ? 8'h00 : 8'h40;
      else              want = ref_midi[8*(NMIDI-1-(i-96)) +: 8];
      if (stream[i] != want) begin
        errors = errors + 1;
        $display("FAIL MIDI byte %0d is %02h, NP2kai %02h", i, stream[i], want);
      end
    end

    // After 0x8E 0x05: nothing pending, the IRQ low.
    bus_rd(16'hE0D2, st);
    if (!st[7] || irq) begin
      errors = errors + 1;
      $display("FAIL after the stop: status %02h irq %0d (want nothing pending)", st, irq);
    end

    // A request behind a queued byte: with clock-to-host on (0x95, 0xE7 0x04) every clock queues 0xFD and then asks track 0;
    // the handler reads the 0xFD (and ignores it), and the request left behind raises its own interrupt (NP2kai mpu98ii_i0 :1101-1102).
    cmd(8'hFF); idle(20_000);
    nent[0] = 0; lfill[0] = 0; lcnt[0] = 0;
    ent(0, 2, 16'h01F8);
    cmd(8'hEC); dat(8'h01);
    cmd(8'hE7); dat(8'h04);
    cmd(8'h95);
    n_got = 0;
    t0 = cyc + 2;
    cmd(8'h0A);
    idle(10 * 5000 + 2500);
    begin : fdreq
      integer nfd, nf0;
      nfd = 0; nf0 = 0;
      for (i = 0; i < n_got && i < 256; i = i + 1) begin
        if (got[i] == 8'hFD) nfd = nfd + 1;
        if (got[i] == 8'hF0) nf0 = nf0 + 1;
      end
      $display("clock-to-host with play: %0d 0xFD, %0d 0xF0 read in 10 clocks", nfd, nf0);
      if (nf0 != 10 || nfd < 10) begin
        errors = errors + 1;
        $display("FAIL clock-to-host with play: %0d track requests answered in 10 clocks, NP2kai 10 (each 0xFD read leaves the request's IRQ)", nf0);
      end
    end
    errors = errors + n_stale;
    cmd(8'h05); cmd(8'h94);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_NMD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_NMD: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_MPU_NMD: timeout");
  end

endmodule
