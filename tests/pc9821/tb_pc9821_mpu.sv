`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU: The MPU-PC98II register model answers the read side the driver hangs on (idle status 0x80, the ACK 0xFE per command with bit 7 clearing while it is queued, the data register's last-read latch), raises one IRQ edge per response byte (an enqueue onto a non-empty queue and a read that leaves a byte each re-raise, the drain does not), frames the intelligent-mode transfers it receives (0xD0 + 3 bytes emitted as one complete 0x90 40 7F message, a 0xD0 message sent under running status without its status byte re-emitted with the full status byte as 0x91 3C 00, 0xDF + F0..F7 byte-identically), emits the 0xFF reset's 16-channel all-notes-off burst in order, produces no MIDI bytes for a follow-byte command, enters UART mode on 0x3F and leaves it on 0xFF with no ACK (the MPU-401 manual's one unacknowledged command: status bit 7 stays set, no request, no byte on the line) while the next intelligent-mode command is ACKed, raises the H.CLK 0xFD after 0x95, and loses no byte from a writer that polls BUSY (status bit 6, the MPU-401's DRR) before every write - every byte reaches the line in order across the 0x3F burst, the 32-byte queue filling and a 63-byte 0xDF system exclusive behind the 0xFF burst and a 600-byte one that stays open past 512 bytes and closes only at its F7, and BUSY reads set whenever a byte is parked waiting for room - all at the real 31250-baud line rate, which a two-clock probe measures as the SAME 32 us bit time and 320 us byte time at 50 and 100 MHz.

module tb_pc9821_mpu;

  // ==== DUT ====
  localparam integer BIT_CYCLES = 1600;

  reg         clk = 1'b0;
  reg         clk100 = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;
  always #5  clk100 = ~clk100;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  wire        uart_tx;
  wire        irq;

  pc9821_mpu #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  reg  [7:0]  stream [0:1023];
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
      if (stream_len < 1024) begin
        stream[stream_len] = rx_byte;
        stream_len = stream_len + 1;
      end
      while (uart_tx !== 1'b1) @(posedge clk);
    end
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic chk(input condition, input string msg);
    begin
      if (!condition) begin
        errors = errors + 1;
        $display("FAIL %s", msg);
        $fatal(1, "MPU check failed: %s", msg);
      end
    end
  endtask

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

  task automatic idle_cycles(input integer n);
    integer j;
    begin
      for (j = 0; j < n; j = j + 1) @(posedge clk);
    end
  endtask

  integer parked_polls = 0;
  task automatic poll_ready;
    reg [7:0] st;
    reg       parked;
    integer   n;
    begin
      n = 0;
      st = 8'h40;
      while (st[6]) begin
        @(negedge clk);
        cs = 1'b1; addr = 16'hE0D2; rd = 1'b1; wr = 1'b0;
        #1;
        st = dout;
        parked = dut.pend_valid;
        @(negedge clk);
        rd = 1'b0; cs = 1'b0;
        if (parked) parked_polls = parked_polls + 1;
        chk(!parked || st[6],
            "BUSY (status bit 6) reads clear while a byte is parked waiting for room");
        n = n + 1;
        chk(n < 2_000_000, "BUSY never cleared for a polling writer");
      end
    end
  endtask

  task automatic polled_cmd(input [7:0] c);
    reg [7:0] st, d;
    begin
      poll_ready();
      bus_wr(16'hE0D2, c);
      bus_rd(16'hE0D2, st);
      chk(st[7] == 1'b0, "a polled command was not ACKed");
      while (!st[7]) begin
        bus_rd(16'hE0D0, d);
        bus_rd(16'hE0D2, st);
      end
    end
  endtask

  task automatic polled_uart_exit;
    begin
      poll_ready();
      bus_wr(16'hE0D2, 8'hFF);
    end
  endtask

  task automatic polled_dat(input [7:0] b);
    begin
      poll_ready();
      bus_wr(16'hE0D0, b);
    end
  endtask

  task automatic wait_line_idle;
    integer idle, base;
    begin
      idle = 0;
      base = stream_len;
      while (idle < 4 * 10 * BIT_CYCLES) begin
        @(posedge clk);
        if (stream_len != base) begin base = stream_len; idle = 0; end
        else idle = idle + 1;
      end
    end
  endtask

  reg [7:0] b0, b1;
  integer   t0;

  reg       irq_q = 1'b0;
  integer   irq_rises = 0;
  always @(posedge clk) begin
    irq_q <= irq;
    if (irq && !irq_q) irq_rises <= irq_rises + 1;
  end

  wire [31:0] rate50_bit_ns, rate100_bit_ns, rate50_byte_ns, rate100_byte_ns;

  initial begin
    fork
      begin
        #400_000_000;
        $fatal(1, "tb_pc9821_mpu did not finish in 400 ms of simulated time");
      end
      begin
        reset = 1'b1;
        idle_cycles(20);
        reset = 1'b0;
        idle_cycles(20);

        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "idle status is not 0x80 (bit 7 = response register empty)");
        chk(irq == 1'b0, "IRQ asserted with an empty response queue");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the data register of an empty queue does not return the latch");

        bus_rd(16'hE0D0, b0);
        bus_rd(16'hE0D2, b1);
        chk((b0 & b1) != 8'hFF, "the presence probe's AND reads all ones: no board");

        bus_wr(16'hE0D2, 8'h94);
        bus_rd(16'hE0D2, b0);
        chk(b0[7] == 1'b0, "status bit 7 stayed set with an ACK queued");
        chk(irq == 1'b1, "IRQ not asserted with an ACK queued");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the ACK is not 0xFE");
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "status did not return to 0x80 after the queue drained");
        chk(irq == 1'b0, "IRQ stayed asserted after the queue drained");

        stream_len = 0;
        bus_wr(16'hE0D2, 8'hE7);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0xE7 was not ACKed");
        bus_wr(16'hE0D0, 8'h04);
        idle_cycles(100_000);
        chk(stream_len == 0, "a follow-byte command put bytes on the MIDI line");

        stream_len = 0;
        bus_wr(16'hE0D2, 8'hD0);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0xD0 was not ACKed");
        bus_wr(16'hE0D0, 8'h90);
        bus_wr(16'hE0D0, 8'h40);
        idle_cycles(100_000);
        chk(stream_len == 0, "an incomplete short message reached the line");
        bus_wr(16'hE0D0, 8'h7F);
        idle_cycles(60_000);
        chk(stream_len == 3, "the completed short message did not put exactly 3 bytes out");
        chk(stream[0] == 8'h90, "short message byte 0 is wrong");
        chk(stream[1] == 8'h40, "short message byte 1 is wrong");
        chk(stream[2] == 8'h7F, "short message byte 2 is wrong");

        // 0xD0 running status: NP2kai cbus/mpu98ii.c (5939e0c) :803-816 stores rstat and re-emits it; sendmpushortmsg :230-231 writes every byte.
        stream_len = 0;
        bus_wr(16'hE0D2, 8'hD0);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the first 0xD0 of the running-status pair was not ACKed");
        bus_wr(16'hE0D0, 8'h91);
        bus_wr(16'hE0D0, 8'h3C);
        bus_wr(16'hE0D0, 8'h40);
        bus_wr(16'hE0D2, 8'hD0);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the second 0xD0 of the running-status pair was not ACKed");
        bus_wr(16'hE0D0, 8'h3C);
        bus_wr(16'hE0D0, 8'h00);
        idle_cycles(120_000);
        chk(stream_len == 6, "0xD0 + a running-status message did not put 6 bytes out");
        chk(stream[0] == 8'h91 && stream[1] == 8'h3C && stream[2] == 8'h40,
            "the full message before the running-status one is wrong");
        chk(stream[3] == 8'h91, "the running-status message did not re-emit its status 0x91");
        chk(stream[4] == 8'h3C, "the running-status message's note is not 0x3C");
        chk(stream[5] == 8'h00, "the running-status message's velocity is not 0x00");

        stream_len = 0;
        bus_wr(16'hE0D2, 8'hDF);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0xDF was not ACKed");
        bus_wr(16'hE0D0, 8'hF0);
        bus_wr(16'hE0D0, 8'h43);
        bus_wr(16'hE0D0, 8'h75);
        bus_wr(16'hE0D0, 8'h00);
        bus_wr(16'hE0D0, 8'h01);
        bus_wr(16'hE0D0, 8'hF7);
        idle_cycles(100_000);
        chk(stream_len == 6, "the system exclusive put the wrong number of bytes out");
        chk(stream[0] == 8'hF0 && stream[1] == 8'h43 && stream[2] == 8'h75 &&
            stream[3] == 8'h00 && stream[4] == 8'h01 && stream[5] == 8'hF7,
            "the system exclusive is not byte-identical");

        bus_wr(16'hE0D2, 8'h95);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0x95 was not ACKed");
        bus_rd(16'hE0D2, b0);
        chk(b0[7] == 1'b0, "no H.CLK byte in the response queue after 0x95");
        chk(irq == 1'b1, "IRQ not asserted for the H.CLK byte");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "the H.CLK byte is not 0xFD");
        t0 = 0;
        while (irq == 1'b0 && t0 < 600_000) begin
          @(posedge clk);
          t0 = t0 + 1;
        end
        chk(irq == 1'b1, "the H.CLK tick did not repeat within 12 ms");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "the repeated H.CLK byte is not 0xFD");
        chk((t0 > 200_000) && (t0 < 300_000),
            "the H.CLK period is not the reference's stepclock (250_000 cycles)");
        // The queue is empty again (the next tick is 5 ms away): a data read now answers the
        // LAST byte read, 0xFD, not the reset 0xFE - NP2kai cbus/mpu98ii.c:1084-1110 returns
        // mpu98.data, which only a pop (or an intreq) moves.
        bus_rd(16'hE0D2, b0);
        chk(b0[7] == 1'b1, "the response queue is not empty after the H.CLK byte was read");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "an empty-queue data read after the 0xFD pop does not return the latch 0xFD");

        bus_wr(16'hE0D2, 8'h94);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0x94 was not ACKed");
        idle_cycles(600_000);
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "the H.CLK tick continued after 0x94");

        bus_rd(16'hE0D2, b0);
        chk(b0[6] == 1'b0, "BUSY is set with an idle output queue");
        stream_len = 0;
        bus_wr(16'hE0D2, 8'hFF);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0xFF was not ACKed");
        idle_cycles(1000);
        bus_rd(16'hE0D2, b0);
        // The Xe10's card takes the next command with no BUSY poll: docs/probes/MPUTEST-XE10.TXT:36.
        chk(b0[6] == 1'b0, "BUSY is set by the 0xFF reset's own all-notes-off burst");
        idle_cycles(900_000);
        bus_rd(16'hE0D2, b0);
        chk(b0[6] == 1'b0, "BUSY stayed set after the reset burst drained");
        chk(stream_len == 48, "the reset did not put 48 bytes on the line");
        begin : burst_chk
          integer i;
          for (i = 0; i < 16; i = i + 1) begin
            chk(stream[i*3 + 0] == (8'hB0 + i[7:0]), "the reset burst's channel status is wrong");
            chk(stream[i*3 + 1] == 8'h7B, "the reset burst's controller byte is not 0x7B");
            chk(stream[i*3 + 2] == 8'h00, "the reset burst's value byte is not 0x00");
          end
        end

        stream_len = 0;
        bus_wr(16'hE0D2, 8'h3F);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0x3F was not ACKed");
        idle_cycles(900_000);
        chk(stream_len == 48, "UART mode did not send the all-notes-off burst");
        stream_len = 0;
        bus_wr(16'hE0D0, 8'h5A);
        idle_cycles(60_000);
        chk(stream_len == 1 && stream[0] == 8'h5A,
            "a UART-mode data write did not pass straight through");
        bus_wr(16'hE0D2, 8'h94);
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "a command was ACKed in UART mode");
        // 0xFF in UART mode is not ACKed: Roland MPU-401 Technical Reference Manual 5.3 and 4.1;
        // docs/probes/MPUTEST-XE10.TXT and MPUTEST-XE10-BYTES.TXT (`ack=--`, 4 of 4); NP2kai ACKs it.
        stream_len = 0;
        t0 = irq_rises;
        bus_wr(16'hE0D2, 8'hFF);
        idle_cycles(2000);
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "0xFF leaving UART mode was acknowledged (status bit 7 cleared)");
        chk(irq == 1'b0 && irq_rises == t0,
            "0xFF leaving UART mode raised a request (an ACK was queued)");
        chk(dut.rq_cnt == 5'd0, "0xFF leaving UART mode queued a response byte");
        idle_cycles(60_000);
        chk(stream_len == 0, "0xFF leaving UART mode put bytes on the line");
        bus_wr(16'hE0D2, 8'h94);
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h00, "the command after leaving UART mode was not ACKed (still in UART mode?)");
        chk(irq_rises == t0 + 1, "the intelligent-mode ACK after leaving UART mode raised no request");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the intelligent-mode ACK after leaving UART mode is not 0xFE");
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "a byte other than the one ACK followed the intelligent-mode command");

        // The 0xFF above set the clock-to-host divider to sethclk(240)'s 60 clocks (NP2kai
        // cbus/mpu98ii.c:192); 0xE7 0x04 gives one 0xFD per 5 ms clock again.
        bus_wr(16'hE0D2, 8'hE7);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0xE7 was not ACKed");
        bus_wr(16'hE0D0, 8'h04);
        bus_wr(16'hE0D2, 8'h95);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0x95's own ACK is not 0xFE");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "the 0x95 kick's H.CLK is not 0xFD");
        t0 = 0;
        while (irq == 1'b0 && t0 < 600_000) begin
          @(posedge clk);
          t0 = t0 + 1;
        end
        chk(irq == 1'b1, "the periodic H.CLK tick did not arrive within 12 ms");
        bus_wr(16'hE0D2, 8'h94);
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "the H.CLK queued ahead of the ACK is not 0xFD");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the ACK queued behind the H.CLK is not 0xFE");

        bus_wr(16'hE0D2, 8'h95);
        cs = 1'b1; addr = 16'hE0D2; din = 8'h94; wr = 1'b1; rd = 1'b0;
        @(negedge clk);
        wr = 1'b0; cs = 1'b0;
        // The 0x94 ACK and the kick in one cycle: both are queued (NP2kai mpu98ii.c:364 and :1054, one byte per event), the ACK first.
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "0x95's ACK is not the first byte");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFE, "the same-cycle 0x94 ACK is not the second byte");
        bus_rd(16'hE0D0, b0);
        chk(b0 == 8'hFD, "the kick that coincided with the 0x94 ACK was lost");
        bus_rd(16'hE0D2, b0);
        chk(b0 == 8'h80, "a byte other than the two ACKs and the kick's 0xFD was queued");

        // ---- 12. one request per response byte (NP2kai mpu98ii.c:1101-1102 re-raises after a
        //         read that leaves a byte; :1054-1059 raises on every ACK enqueue) -------------
        // An ISR that reads ONE byte per interrupt must be interrupted again for the next one.
        idle_cycles(4);
        t0 = irq_rises;
        bus_wr(16'hE0D2, 8'h94);
        idle_cycles(4);
        chk(irq_rises == t0 + 1, "the first ACK raised no request");
        bus_wr(16'hE0D2, 8'h94);
        idle_cycles(4);
        chk(irq_rises == t0 + 2, "an ACK queued behind another raised no new request");
        bus_rd(16'hE0D0, b0);
        idle_cycles(4);
        chk(b0 == 8'hFE, "the first queued ACK is not 0xFE");
        chk(irq == 1'b1, "the line is low with a byte still queued");
        chk(irq_rises == t0 + 3, "a read that left a byte queued raised no new request");
        bus_rd(16'hE0D0, b0);
        idle_cycles(4);
        chk(b0 == 8'hFE, "the second queued ACK is not 0xFE");
        chk(irq == 1'b0, "the line stayed high after the queue drained");
        chk(irq_rises == t0 + 3, "the draining read raised a request");

        // BUSY handshake: Roland MPU-401 Technical Reference Manual section 9A (DRR, status bit 6); NP2kai cbus/mpu98ii.c :1028, :1128, :399-400.
        stream_len = 0;
        polled_cmd(8'h3F);
        for (t0 = 0; t0 < 120; t0 = t0 + 1) polled_dat(t0[7:0]);
        wait_line_idle();
        chk(stream_len == 48 + 120,
            "a BUSY-polled UART-mode writer lost or gained bytes across the 0x3F burst");
        for (t0 = 0; t0 < 48; t0 = t0 + 1)
          chk(stream[t0] == ((t0 % 3 == 0) ? (8'hB0 + 8'(t0 / 3)) :
                             (t0 % 3 == 1) ? 8'h7B : 8'h00),
              "the 0x3F burst is not 16 x Bn 7B 00 ahead of the polled bytes");
        for (t0 = 0; t0 < 120 && 48 + t0 < stream_len; t0 = t0 + 1)
          chk(stream[48 + t0] == t0[7:0],
              "a BUSY-polled UART-mode byte is missing or out of order");
        polled_uart_exit();
        wait_line_idle();

        stream_len = 0;
        polled_cmd(8'hFF);
        polled_cmd(8'hDF);
        polled_dat(8'hF0);
        polled_dat(8'h7D);
        for (t0 = 0; t0 < 60; t0 = t0 + 1) polled_dat(t0[7:0]);
        polled_dat(8'hF7);
        wait_line_idle();
        chk(stream_len == 48 + 63,
            "a BUSY-polled 0xDF writer lost or gained bytes across the 0xFF burst");
        chk(stream[48] == 8'hF0 && stream[49] == 8'h7D && stream[48 + 62] == 8'hF7,
            "the BUSY-polled system exclusive is not framed F0 7D .. F7 after the burst");
        for (t0 = 0; t0 < 60; t0 = t0 + 1)
          chk(stream[50 + t0] == t0[7:0],
              "a BUSY-polled system exclusive byte is missing or out of order");
        chk(parked_polls > 0,
            "no poll ever met a parked byte: the BUSY-while-parked check never ran");

        // A system exclusive longer than 512 bytes: NP2kai sendmpumsg (cbus/mpu98ii.c:834-838) leaves MPUCMDP_LONG only on `data == 0xf7`; MPU98_EXCVBUFS (512) bounds only what it stores (:829-832); the MPU-401 Technical Reference Manual ends a DF exclusive at F7.
        wait_line_idle();
        stream_len = 0;
        polled_cmd(8'hDF);
        polled_dat(8'hF0);
        for (t0 = 0; t0 < 600; t0 = t0 + 1) polled_dat(8'(t0 % 128));
        polled_dat(8'hF7);
        polled_dat(8'h55);
        wait_line_idle();
        chk(stream_len == 602,
            "a 0xDF system exclusive of 600 data bytes did not reach the line whole up to its F7");
        chk(stream[0] == 8'hF0 && stream[601] == 8'hF7,
            "the long system exclusive is not framed F0 .. F7");
        for (t0 = 0; t0 < 600; t0 = t0 + 1)
          chk(stream[1 + t0] == 8'(t0 % 128),
              "a long system exclusive byte is missing or out of order");

        t0 = 0;
        while ((rate50_byte_ns == 32'd0 || rate100_byte_ns == 32'd0) && t0 < 2_000_000) begin
          @(posedge clk);
          t0 = t0 + 1;
        end
        chk(t0 < 2_000_000, "the two-clock rate probes did not complete");
        chk(rate50_bit_ns  == 32'd32_000, "the 50 MHz MIDI bit time is not 32 us");
        chk(rate100_bit_ns == 32'd32_000, "the 100 MHz MIDI bit time is not 32 us");
        chk(rate50_byte_ns  == 32'd320_000, "the 50 MHz MIDI byte time (start edge to the next byte's start edge) is not 320 us");
        chk(rate100_byte_ns == 32'd320_000, "the 100 MHz MIDI byte time (start edge to the next byte's start edge) is not 320 us");

        // ==== VERDICT ====
        $display("TB_PC9821_MPU: PASS");
        $finish;
      end
    join
  end

  tb_mpu_rate_probe #(.HZ(50_000_000)) rate50 (
      .clk(clk), .reset(reset), .bit_ns(rate50_bit_ns), .byte_ns(rate50_byte_ns));
  tb_mpu_rate_probe #(.HZ(100_000_000)) rate100 (
      .clk(clk100), .reset(reset), .bit_ns(rate100_bit_ns), .byte_ns(rate100_byte_ns));

endmodule

// ==== THE LINE-RATE PROBE ====
module tb_mpu_rate_probe #(parameter integer HZ = 50_000_000) (
    input  wire        clk,
    input  wire        reset,
    output reg  [31:0] bit_ns,
    output reg  [31:0] byte_ns
);
  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  wire        uart_tx;
  wire        irq;
  integer     c;
  localparam integer NS_PER_CYCLE = 1_000 / (HZ / 1_000_000);

  pc9821_mpu #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  initial begin
    bit_ns = 32'd0;
    byte_ns = 32'd0;
    wait (!reset);
    repeat (10) @(posedge clk);
    bus_wr(16'hE0D2, 8'hD0);
    bus_wr(16'hE0D0, 8'h91);
    bus_wr(16'hE0D0, 8'h7F);
    bus_wr(16'hE0D0, 8'h7F);
    while (uart_tx !== 1'b1) @(posedge clk);
    while (uart_tx !== 1'b0) @(posedge clk);
    c = 0;
    while (uart_tx === 1'b0) begin
      @(posedge clk);
      c = c + 1;
    end
    bit_ns = c * NS_PER_CYCLE;
    // Into the first frame's stop bit (bit 9 of 10), then the next falling edge is the second byte's start.
    while (c < 19 * (32_000 / NS_PER_CYCLE) / 2) begin
      @(posedge clk);
      c = c + 1;
    end
    if (uart_tx !== 1'b1) $fatal(1, "MPU rate probe: the line is not in a stop bit 9.5 bit times after the start edge");
    while (uart_tx !== 1'b0) begin
      @(posedge clk);
      c = c + 1;
    end
    byte_ns = c * NS_PER_CYCLE;
  end
endmodule
