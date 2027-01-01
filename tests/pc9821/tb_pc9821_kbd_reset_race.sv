// ==== WHAT THIS PROVES ====
// The 8251 bit-3 keyboard reset is a priority fold over the receive side's same-cycle updates (the Single-Cycle Event Discipline): a key event in flight when the reset write lands, and a queued key whose delivery falls on the reset write's own cycle (the write placed on the clk the presentation pace reads zero, a deliver asserted there), and the reset must still win - fifo indices zeroed, no RXRDY/IRQ resurrection with the pre-reset byte, rx_latch untouched - and the next key must still be the next key, while a key held across the reset keeps its dedup state (NP2kai keeps keystat.ref), so a duplicate make stays silent and its break still delivers.
// NP2kai keyboard_resetsignal() clears keybrd.status, ctrls and buffers; keystat.ref is kept.

`timescale 1ns / 1ps

module tb_pc9821_kbd_reset_race;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  reg        lut_restore = 0;
  wire       aux_ready;
  wire [2:0] led_status;

  localparam integer TICK = 50_000_000 / 1280;

  // ==== DUT ====
  pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk),
      .rst_n(rst_n),
      .cs(cs),
      .a0(a0),
      .wr(wr),
      .rd(rd),
      .din(din),
      .dout(dout),
      .irq(irq),
      .ps2_key(ps2_key),
      .lut_restore(lut_restore),
      .aux_ready(aux_ready),
      .led_status(led_status)
  );

  integer cyc = 0;
  always @(posedge clk) cyc <= rst_n ? (cyc + 1) : 0;

  integer errors = 0;
  integer timeout_count;
  integer t_del;
  reg [7:0] value;
  reg [7:0] st;
  reg toggle = 0;

  // ==== CHECKS ====
  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_port(input control_port, input [7:0] data);
    begin
      @(negedge clk);
      a0  = control_port;
      din = data;
      cs  = 1;
      wr  = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
    end
  endtask

  task send_key(input pressed, input extended, input [7:0] code);
    begin
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, pressed, extended, code};
      @(posedge clk);
      @(negedge clk);
    end
  endtask

  task read_status(output [7:0] s);
    begin
      @(negedge clk);
      a0 = 1;
      cs = 1;
      rd = 1;
      #1 s = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task read_data_raw(output [7:0] d);
    begin
      @(negedge clk);
      a0 = 0;
      cs = 1;
      rd = 1;
      #1 d = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task read_byte_budget(input [7:0] expected, input integer budget);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < budget) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: no receive IRQ: byte %02x never arrived @ %0t", expected, $time);
        errors = errors + 1;
      end else begin
        read_data_raw(value);
        if (value !== expected) begin
          $display("FAIL: keyboard byte got %02x want %02x", value, expected);
          errors = errors + 1;
        end
      end
    end
  endtask

  task read_byte(input [7:0] expected);
    begin
      read_byte_budget(expected, 40);
    end
  endtask

  task read_byte_timed(input [7:0] expected, output integer at_cyc);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
        @(posedge clk);
        #1;
        timeout_count = timeout_count + 1;
      end
      at_cyc = cyc;
      if (!irq) begin
        $display("FAIL: no receive IRQ: byte %02x never arrived @ %0t", expected, $time);
        errors = errors + 1;
      end else begin
        read_data_raw(value);
        if (value !== expected) begin
          $display("FAIL: keyboard byte got %02x want %02x", value, expected);
          errors = errors + 1;
        end
      end
    end
  endtask

  // Black-box check that brk_owed == 0: hold RXRDY=1 with a lock key (0 brk_owed), then tap
  // 8 distinct normal keys (16 bytes). All 16 fit without OE (0x43 bit 4) iff brk_owed == 0.
  task check_no_brk_owed_leak(input [8*64-1:0] label);
    reg [7:0] s;
    reg [7:0] probe [0:7];
    integer k;
    begin
      probe[0] = 8'h16; probe[1] = 8'h1E; probe[2] = 8'h26; probe[3] = 8'h25;
      probe[4] = 8'h2E; probe[5] = 8'h36; probe[6] = 8'h3D; probe[7] = 8'h3E;
      write_port(1'b1, 8'h3A);
      write_port(1'b1, 8'h32);
      write_port(1'b1, 8'h05);
      send_key(1'b1, 1'b0, 8'h58);
      repeat (4) @(posedge clk);
      send_key(1'b0, 1'b0, 8'h58);
      repeat (4) @(posedge clk);
      for (k = 0; k < 8; k = k + 1) begin
        send_key(1'b1, 1'b0, probe[k]);
        repeat (2) @(posedge clk);
        send_key(1'b0, 1'b0, probe[k]);
        repeat (2) @(posedge clk);
      end
      repeat (4) @(posedge clk);
      read_status(s);
      if (s[4]) begin
        $display("FAIL: %0s: OE set at 16 queued bytes (brk_owed leaked a FIFO slot) @ %0t", label, $time);
        errors = errors + 1;
      end
      write_port(1'b1, 8'h3A);
      write_port(1'b1, 8'h32);
      write_port(1'b1, 8'h05);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;

    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    write_port(1'b1, 8'h3A);

    send_key(1'b1, 1'b0, 8'h5A);
    write_port(1'b1, 8'h32);

    repeat (6) @(posedge clk);
    read_status(st);
    if (st[1]) fail("RXRDY resurrected by a same-cycle enqueue: the pre-reset byte came back (A)");
    if (irq)   fail("IRQ resurrected by a same-cycle enqueue (A)");
    read_data_raw(value);
    if (value !== 8'hFF) begin
      $display("FAIL: rx_latch = %02x, the pre-reset byte: the reset must discard it (A)", value);
      errors = errors + 1;
    end

    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte_timed(8'h1D, t_del);

    write_port(1'b1, 8'h3A);
    send_key(1'b1, 1'b0, 8'h1D);
    // The 0x1D delivery reloaded the presentation pace at posedge t_del; pace_ready asserts
    // at posedge (t_del + TICK - 1), so 0x11 would deliver at posedge (t_del + TICK). Place
    // the 0x32 reset write on that exact deliver cycle.
    @(negedge clk);
    if (cyc >= t_del + TICK - 1)
      fail("the (B) target deliver cycle already passed");
    while (cyc < t_del + TICK - 1) @(negedge clk);
    a0  = 1'b1;
    din = 8'h32;
    cs  = 1;
    wr  = 1;
    @(posedge clk);
    @(negedge clk);
    cs = 0;
    wr = 0;

    repeat (6) @(posedge clk);
    read_status(st);
    if (st[1]) fail("RXRDY resurrected by a same-cycle deliver: the pre-reset byte came back (B)");
    if (irq)   fail("IRQ resurrected by a same-cycle deliver (B)");
    read_data_raw(value);
    if (value !== 8'h1D) begin
      $display("FAIL: rx_latch = %02x, want 1D (case A's byte): the pre-reset byte 0x11 delivered (B)",
               value);
      errors = errors + 1;
    end

    // NP2kai keeps keystat.ref across keyboard_resetsignal.
    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h1D);
    repeat (8) @(posedge clk); #1;
    if (irq) fail("a duplicate make after the bit-3 reset was delivered: the dedup state did not survive");
    send_key(1'b0, 1'b0, 8'h1D);
    read_byte(8'h91);

    // (C) (#20): a held key's stage-2 release coinciding with kbd_reset_now must still clear
    // key_state and decrement brk_owed so the key does not stick down or leak a FIFO slot.
    // (0x1C is still held from case (A), so brk_owed == 1 here.)
    begin : case_c_release_race
      write_port(1'b1, 8'h3A);
      // Toggle ps2_key for release of 0x1C; stage-2 (ev2_valid && !ev2_pressed) lands after 2 posedges.
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b0, 1'b0, 8'h1C};
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      // Fire kbd_reset_now (0x32) on this exact stage-2 release cycle.
      a0  = 1'b1;
      din = 8'h32;
      cs  = 1'b1;
      wr  = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
      repeat (2) @(negedge clk);
      check_no_brk_owed_leak("(C) release on kbd_reset_now");
      send_key(1'b1, 1'b0, 8'h1C);
      read_byte(8'h1D);
    end

    // (D) (R08): an unheld-key release (ev2_kwe=1, event_valid=0) arriving as the release sweep
    // reaches held key 0x1D must defer rel_rd without colliding on key_state's single write port
    // and still emit 0x9D once. (0x1C -> PC-98 0x1D is currently held from Case (C).)
    begin : case_d_rel_ev2_collide
      integer guard;
      @(negedge clk); lut_restore = 1'b1;
      @(posedge clk); @(negedge clk); lut_restore = 1'b0;
      // Indices 0..0x1B take 2 cycles each (56 cycles); 1 more cycle sets rel_rd=1 at 0x1C.
      // Toggling ps2_key here lands ps_event as rel_idx advances to 0x1D, deferring rel_rd.
      repeat (2 * 28 + 1) @(posedge clk);
      @(negedge clk);
      // Release of unheld key 0x23 (PC-98 0x1F) reaches ev2_kwe=1 with event_valid=0.
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b0, 1'b0, 8'h23};
      @(posedge clk);
      @(negedge clk);
      guard = 0;
      while (!aux_ready && guard < 400) begin
        @(negedge clk); guard = guard + 1;
      end
      if (!aux_ready) fail("(D): release sweep did not finish (aux_ready stayed low)");
      read_byte_budget(8'h9D, TICK + 100);
      check_no_brk_owed_leak("(D) release sweep + ev2_kwe");
    end

    // (E) (R35): a release sweep stalled on rel_need_brk (by tap_enqueue) while ps_event steals
    // k_raddr must re-read key_state next free cycle so the held key's break code is not skipped.
    begin : case_e_rel_stall_ps_event
      integer guard;
      send_key(1'b1, 1'b0, 8'h1C);
      read_byte(8'h1D);
      @(negedge clk); lut_restore = 1'b1;
      @(posedge clk); @(negedge clk); lut_restore = 1'b0;
      // Wait 2*28 cycles for rel_idx == 7'h1C, !rel_rd (T-1): send Pause (ext 0x77 -> 0x60)
      // so tap_enqueue lands at T2 when rel_idx_q == 7'h1D && rel_rd.
      repeat (2 * 28) @(posedge clk);
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b1, 1'b1, 8'h77}; // T-1: Pause make -> ps_event at T0, tap_brk_set at T1, tap_enqueue at T2
      @(negedge clk); // T0: rel_idx_q=1C, rel_rd=1, ps_event=1
      @(negedge clk); // T1: rel_idx=1D, !rel_rd, ev2_valid=1 (Pause), ps_event=0 -> drive unheld 0x23 release
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b0, 1'b0, 8'h23}; // T1: arrives as ps_event at T2, stealing k_raddr
      @(negedge clk); // T2: rel_need_brk=1, tap_enqueue=1 (!rel_can_emit), ps_event=1
      guard = 0;
      while (!aux_ready && guard < 400) begin
        @(negedge clk); guard = guard + 1;
      end
      if (!aux_ready) fail("(E): release sweep did not finish (aux_ready stayed low)");
      // Drain Pause make (0x60), Pause break (0xE0), and 0x1D break (0x9D).
      begin : drain_e
        integer seen_9d, seen_60, seen_e0, drained;
        seen_9d = 0; seen_60 = 0; seen_e0 = 0; drained = 0;
        while (drained < 10) begin
          guard = 0;
          while (!irq && guard < TICK + 200) begin @(posedge clk); guard = guard + 1; end
          if (irq) begin
            read_data_raw(value);
            if (value == 8'h9D)      seen_9d = seen_9d + 1;
            else if (value == 8'h60) seen_60 = seen_60 + 1;
            else if (value == 8'hE0) seen_e0 = seen_e0 + 1;
            drained = drained + 1;
          end else drained = 10;
        end
        if (seen_9d != 1 || seen_60 != 1 || seen_e0 != 1) begin
          $display("FAIL: (E) saw 60=%0d E0=%0d 9D=%0d after stalled sweep + ps_event, want 1/1/1",
                   seen_60, seen_e0, seen_9d);
          errors = errors + 1;
        end
        check_no_brk_owed_leak("(E) stalled sweep + ps_event");
      end
    end

    // (F) (R36): a 0x9D 7x lamp write landing on the exact ev2_valid cycle of a CAPS key press
    // must merge both updates (apply 0x9D 70 base, then XOR LOCK_CAPS) AND emit the scan code
    // matching the post-0x9D base (0x71 make when 0x9D 70 cleared CAPS from 1 -> 0).
    begin : case_f_lock_merge
      // First set CAPS lamp to 1 via 0x9D 74 (and drain the two 0xFA ACKs).
      write_port(1'b0, 8'h9D);
      read_byte(8'hFA);
      write_port(1'b0, 8'h74);
      read_byte(8'hFA);
      repeat (2) @(negedge clk);
      if (led_status !== 3'b001) fail("(F) setup: 0x9D 74 did not set CAPS lamp");
      // Now issue 0x9D opcode (drain its 0xFA), then place 0x70 (clear CAPS) on CAPS press's
      // exact ev2_valid cycle (2 posedges after ps2_key toggle).
      write_port(1'b0, 8'h9D);
      read_byte(8'hFA);
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b1, 1'b0, 8'h58};
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      a0  = 1'b0;
      din = 8'h70; // 0x9D 70: clear all lock lamps
      cs  = 1'b1;
      wr  = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cs = 1'b0;
      wr = 1'b0;
      repeat (2) @(negedge clk);
      if (led_status !== 3'b001) begin
        $display("FAIL: (F) led_status = %03b after same-cycle 0x9D 70 + CAPS, want 001 (CAPS on)", led_status);
        errors = errors + 1;
      end
      // First comes 0xFA ACK for 0x70, then the CAPS scan code which must be 0x71 (post-0x9D base).
      read_byte(8'hFA);
      read_byte_budget(8'h71, TICK + 100);
    end

    // (G): a PS/2 event arriving on the last cycle of !rst_n must be gated out of ev2_valid so it
    // cannot escape reset unrecorded in ps2_state.
    begin : case_g_ev2_reset_edge
      @(negedge clk);
      rst_n = 1'b0;
      repeat (2) @(negedge clk);
      // Toggle ps2_key 1 cycle before rst_n rises so kbd_ev_valid is high on the last !rst_n cycle.
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b1, 1'b0, 8'h1C};
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      rst_n = 1'b1;
      repeat (10) @(posedge clk);
      read_status(st);
      if (irq || st[1]) fail("(G) PS/2 event on last !rst_n cycle escaped reset");
      read_data_raw(value);
      if (value !== 8'hFF) begin
        $display("FAIL: (G) rx_latch = %02x after !rst_n edge PS/2 event, want FF", value);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_RESET_RACE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_RESET_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_KBD_RESET_RACE: TIMEOUT");
  end

endmodule
