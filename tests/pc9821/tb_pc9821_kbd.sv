`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD:
// MiSTer Set-2 keyboard input, the uPD8251 interface, keyboard commands and the FIFO, including NP2kai keyboard_ctrl()'s control-queue clear: a command sent while an unread command response is pending DISCARDS it (keybrd.ctrls = 0 on the leading FA/FC), so the ITF's back-to-back 0x00-then-0x9F identity burst reads FA A0 80 and its stage-0x27 probe sets the 0x0481 bit-6 extended-keyboard flag. 0x43 reads 80 right after a 0x41 command and TxRDY and TxE are back within 64 us, not before 32 us (docs/probes/XAUTO2-XE10-KBDK.TXT:28-64).

module tb_pc9821_kbd;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  reg        layer_set_we = 0;
  reg        layer_set_val = 0;
  reg        lut_restore = 0;
  reg        lut_we = 0;
  reg  [9:0] lut_waddr = 0;
  reg  [7:0] lut_wdata = 0;
  wire       dbg_rx_en;
  wire       dbg_rts;

  // ==== DUT ====
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'd8)
  ) dut (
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
      .layer_set_we(layer_set_we),
      .layer_set_val(layer_set_val),
      .lut_we(lut_we),
      .lut_waddr(lut_waddr),
      .lut_wdata(lut_wdata),
      .lut_restore(lut_restore),
      .dbg_rx_en(dbg_rx_en),
      .dbg_rts(dbg_rts)
  );

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg toggle = 0;
  // ==== STIMULUS ====

  task fail(input [8*96-1:0] message);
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

  task wait_irq;
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) fail("keyboard receive IRQ timeout");
    end
  endtask

  task read_byte(input [7:0] expected);
    begin
      wait_irq();
      @(negedge clk);
      a0 = 0;
      cs = 1;
      rd = 1;
      #1 value = dout;
      if (value !== expected) begin
        $display("FAIL: keyboard byte got %02x want %02x", value, expected);
        errors = errors + 1;
      end
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
      if (irq) fail("data read did not clear IRQ");
    end
  endtask
  task set_layer(input val);
    begin
      @(negedge clk);
      layer_set_we  = 1'b1;
      layer_set_val = val;
      @(posedge clk);
      @(negedge clk);
      layer_set_we  = 1'b0;
    end
  endtask

  task probe_key(input extended, input [7:0] code, output reg mapped, output reg [7:0] nec_code);
    reg [7:0] brk_val;
    integer t;
    begin
      mapped   = 1'b0;
      nec_code = 8'hFF;
      send_key(1'b1, extended, code);
      t = 0;
      while (!irq && t < 16) begin
        @(posedge clk);
        t = t + 1;
      end
      if (irq) begin
        mapped = 1'b1;
        @(negedge clk);
        a0 = 0;
        cs = 1;
        rd = 1;
        #1 nec_code = dout;
        @(posedge clk);
        @(negedge clk);
        cs = 0;
        rd = 0;
        if (extended && (code == 8'h77)) begin
          t = 0;
          while (!irq && t < 20) begin
            @(posedge clk);
            t = t + 1;
          end
          if (irq) begin
            @(negedge clk);
            a0 = 0;
            cs = 1;
            rd = 1;
            #1 brk_val = dout;
            @(posedge clk);
            @(negedge clk);
            cs = 0;
            rd = 0;
          end
        end else begin
          send_key(1'b0, extended, code);
          if ((nec_code & 8'h7F) != 8'h71 && (nec_code & 8'h7F) != 8'h72) begin
            t = 0;
            while (!irq && t < 20) begin
              @(posedge clk);
              t = t + 1;
            end
            if (irq) begin
              @(negedge clk);
              a0 = 0;
              cs = 1;
              rd = 1;
              #1 brk_val = dout;
              @(posedge clk);
              @(negedge clk);
              cs = 0;
              rd = 0;
            end
          end else begin
            repeat (4) @(posedge clk);
          end
        end
      end else begin
        send_key(1'b0, extended, code);
        repeat (4) @(posedge clk);
      end
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;
    if (dout !== 8'hFF) fail("reset data latch is not FF");
    a0 = 1;
    #1;
    if (dout !== 8'h85) fail("NP2kai reset status is not 85");

    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    if (!dbg_rx_en || dbg_rts) fail("8251 command did not enable RX / clear RTS");

    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);

    send_key(1'b1, 1'b1, 8'h75);
    read_byte(8'h3A);
    send_key(1'b0, 1'b1, 8'h75);
    read_byte(8'hBA);

    // Set-2 0x5D is backslash on a US keyboard, the yen key 0x0D on PC-98; BIOS translation BANK7@0x632B index 0x0D = 0x5C.
    send_key(1'b1, 1'b0, 8'h5D);
    read_byte(8'h0D);
    send_key(1'b0, 1'b0, 8'h5D);
    read_byte(8'h8D);

    // NP2kai lrcnv106 F1 -> 0x62; End (E0 0x69 -> 0x3F) is the ITF POST's SETUP key, BANK4@0x4C3F.
    send_key(1'b1, 1'b0, 8'h05);
    read_byte(8'h62);
    send_key(1'b0, 1'b0, 8'h05);
    read_byte(8'hE2);

    send_key(1'b1, 1'b0, 8'h58);
    read_byte(8'h71);
    send_key(1'b0, 1'b0, 8'h58);
    repeat (4) @(posedge clk);
    if (irq) fail("CAPS release unexpectedly queued a byte");

    // 0x43 after a command: 80, TxRDY back 80 to 158 PIT counts (33-64 us) later (docs/probes/XAUTO2-XE10-KBDK.TXT:28-64).
    write_port(1'b0, 8'h96);
    a0 = 1; #1;
    if (dout !== 8'h80) fail("0x43 right after a command is not 80");
    repeat (32 * 50) @(negedge clk);
    if ((dout & 8'h05) !== 8'h00) fail("TxRDY came back before 32 us");
    repeat (32 * 50) @(negedge clk);
    if ((dout & 8'h05) !== 8'h05) fail("TxRDY is not back 64 us after a command");
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h83);

    write_port(1'b0, 8'h55);
    read_byte(8'hFC);

    // ITF identity burst BANK4@0x1988-0x1992: 0x00 then 0x9F, no read between; NP2kai keyboard_ctrl() clears keybrd.ctrls on the leading FA/FC, so the guest reads FA A0 80 (BANK4@0x1992-0x19C9: 0x80 sets 0x0481 bit 6).
    write_port(1'b0, 8'h00);
    write_port(1'b0, 8'h9F);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h80);

    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h60);
    read_byte(8'hFA);
    read_byte(8'h04);

    send_key(1'b1, 1'b0, 8'h58);
    read_byte(8'hF1);
    send_key(1'b0, 1'b0, 8'h58);
    repeat (4) @(posedge clk);
    if (irq) fail("second CAPS release unexpectedly queued a byte");

    // NP2kai keyboard_callback (io/serial.c) delivers a key whenever the previous byte was read, with no RxE or RTS condition.
    write_port(1'b1, 8'h21);
    send_key(1'b1, 1'b0, 8'h15);
    read_byte(8'h10);
    write_port(1'b1, 8'h05);

    send_key(1'b1, 1'b0, 8'h1D);
    toggle  = ~toggle;
    ps2_key = {toggle, 1'b1, 1'b0, 8'h24};
    @(posedge clk);
    #1;
    read_byte(8'h11);
    read_byte(8'h12);
    send_key(1'b0, 1'b0, 8'h15);  read_byte(8'h90);
    send_key(1'b0, 1'b0, 8'h1D);  read_byte(8'h91);
    send_key(1'b0, 1'b0, 8'h24);  read_byte(8'h92);

    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h76);
    send_key(1'b1, 1'b0, 8'h75);
    send_key(1'b0, 1'b0, 8'h75);
    send_key(1'b1, 1'b0, 8'h16);
    send_key(1'b0, 1'b0, 8'h16);
    send_key(1'b1, 1'b0, 8'h1E);
    send_key(1'b0, 1'b0, 8'h1E);
    send_key(1'b1, 1'b0, 8'h26);
    send_key(1'b0, 1'b0, 8'h26);
    send_key(1'b1, 1'b0, 8'h25);
    send_key(1'b0, 1'b0, 8'h25);
    send_key(1'b1, 1'b0, 8'h2E);
    send_key(1'b0, 1'b0, 8'h2E);
    send_key(1'b1, 1'b0, 8'h36);
    send_key(1'b0, 1'b0, 8'h36);
    send_key(1'b0, 1'b0, 8'h76);
    send_key(1'b1, 1'b0, 8'h58);
    @(posedge clk); @(posedge clk); #1;
    a0 = 1;
    #1;
    if (dout & 8'h10) fail("FIFO overflowed before reaching capacity 16");
    send_key(1'b1, 1'b0, 8'h0B);
    @(posedge clk); @(posedge clk); #1;
    a0 = 1;
    #1;
    if (!(dout & 8'h10)) fail("FIFO overflow was not reported at capacity 16");

    // ITF POST writes 0x3A (BANK4@0x04BEA) then 0x32 (BANK4@0x04BF6): bit 3 1->0 is a keyboard reset in NP2kai io/serial.c keyboard_o43 / keyboard_resetsignal.
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    repeat (16) @(posedge clk);
    a0 = 1;
    #1;
    if (dout & 8'h02) fail("keyboard reset left RXRDY set or queued bytes survived");
    if (irq) fail("keyboard reset left the receive IRQ asserted or queued bytes survived");

    // NP2kai keyboard_resetsignal() calls keystat_ctrlreset(): `keyctrl.reqparam = 0`. Identity probe 0x9F: BANK4@0x1992.
    write_port(1'b1, 8'h05);
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    write_port(1'b1, 8'h05);
    write_port(1'b0, 8'h9F);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h80);

    // External anchors only: ITF POST End -> 0x3F (BANK4@0x4C3F), NP2kai lrcnv106 F1 -> 0x62, BIOS yen BANK7@0x632B[0x0D] = 0x5C.
    begin : kbd_lut
      integer sw_i;
      integer mapped_l0;
      integer mapped_l1;
      reg     is_mapped;
      reg [7:0] got_code;
      reg [7:0] l0_map [0:511];
      reg [7:0] l1_map [0:511];

      // Release keys left down from the FIFO test, clear lock flags, and enable Windows keys (0x95 0x03).
      send_key(1'b0, 1'b0, 8'h58);
      send_key(1'b0, 1'b0, 8'h0B);
      repeat (4) @(posedge clk);
      write_port(1'b0, 8'h9D); read_byte(8'hFA);
      write_port(1'b0, 8'h70); read_byte(8'hFA);
      write_port(1'b0, 8'h95); read_byte(8'hFA);
      write_port(1'b0, 8'h03); read_byte(8'hFA);

      mapped_l0 = 0;
      set_layer(1'b0);
      for (sw_i = 0; sw_i < 512; sw_i = sw_i + 1) begin
        probe_key(sw_i[8], sw_i[7:0], is_mapped, got_code);
        l0_map[sw_i] = is_mapped ? got_code : 8'hFF;
        if (is_mapped) mapped_l0 = mapped_l0 + 1;
      end

      write_port(1'b0, 8'h9D); read_byte(8'hFA);
      write_port(1'b0, 8'h70); read_byte(8'hFA);
      mapped_l1 = 0;
      set_layer(1'b1);
      for (sw_i = 0; sw_i < 512; sw_i = sw_i + 1) begin
        probe_key(sw_i[8], sw_i[7:0], is_mapped, got_code);
        l1_map[sw_i] = is_mapped ? got_code : 8'hFF;
        if (is_mapped) mapped_l1 = mapped_l1 + 1;
      end
      set_layer(1'b0);

      if (l0_map[9'h01C] !== 8'h1D) fail("kbd_lut L0: Set-2 0x1C (A) is not NEC 0x1D");
      if (l0_map[9'h076] !== 8'h00) fail("kbd_lut L0: Set-2 0x76 (Esc) is not NEC 0x00");
      if (l0_map[9'h005] !== 8'h62) fail("kbd_lut L0: F1 is not NEC 0x62 (NP2kai lrcnv106)");
      if (l0_map[9'h169] !== 8'h3F) fail("kbd_lut L0: End is not NEC 0x3F (the ITF's SETUP key)");
      if (l0_map[9'h05D] !== 8'h0D) fail("kbd_lut L0: Set-2 0x5D (US backslash) is not NEC 0x0D");
      if (l1_map[9'h03C] !== 8'h46) fail("kbd_lut L1: Shift Set-2 0x3C (U) is not NEC 0x46 (KP4)");
      if (l0_map[9'h058] !== 8'h71) fail("kbd_lut L0: Caps Lock is not NEC 0x71");
      if (l0_map[9'h015] !== 8'h10) fail("kbd_lut L0: Set-2 0x15 (Q) is not NEC 0x10");
      if (l0_map[9'h175] !== 8'h3A) fail("kbd_lut L0: E0 0x75 (Up) is not NEC 0x3A");
      // NP2kai sdlcnv106.
      if (l0_map[9'h011] !== 8'h51) fail("kbd_lut L0: LAlt is not NEC 0x51 (NFER)");
      if (l0_map[9'h111] !== 8'h35) fail("kbd_lut L0: RAlt is not NEC 0x35 (XFER)");
      if (l0_map[9'h059] !== 8'h70) fail("kbd_lut L0: RShift is not NEC 0x70 (SHIFT)");
      if (l0_map[9'h114] !== 8'h73) fail("kbd_lut L0: RCtrl is not NEC 0x73 (GRPH)");
      if (l0_map[9'h051] !== 8'h33) fail("kbd_lut L0: Set-2 0x51 (RO) is not NEC 0x33");
      if (l0_map[9'h06A] !== 8'h0D) fail("kbd_lut L0: Set-2 0x6A (Yen) is not NEC 0x0D");
      $display("KBD_LUT: %0d mapped keys (Base), %0d (Shift); the cited entries match the firmware/BIOS",
               mapped_l0, mapped_l1);
      if (mapped_l0 != 110) begin
        $display("FAIL: expected 110 mapped keys (Base), found %0d", mapped_l0);
        errors = errors + 1;
      end
      if (mapped_l1 != 110) begin
        $display("FAIL: expected 110 mapped keys (Shift), found %0d", mapped_l1);
        errors = errors + 1;
      end
    end

    write_port(1'b1, 8'h11);
    a0 = 1;
    #1;
    if (dout & 8'h10) fail("8251 error reset did not clear overrun");

    ps2_key = 0;
    @(negedge clk);
    rst_n = 0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    repeat (2500) @(posedge clk);
    if (irq) fail("a key the host never sent was delivered after a reset");

    // R4 colliding-event check: lut_we aborting an in-progress lut_restoring must write ONLY
    // the addressed layer and must not corrupt the opposite layer at lut_waddr[8:0].
    begin : chk_lut_we_abort_restore
      reg       got_mapped;
      reg [7:0] got_code;

      // 1) Write Layer 0 [0x03C] = 0x25 while lut_restoring is active; Layer 1 [0x03C] must stay 0x46 (KP4).
      @(negedge clk); lut_restore = 1'b1;
      @(posedge clk);
      @(negedge clk);
      lut_restore = 1'b0;
      lut_we      = 1'b1;
      lut_waddr   = {1'b0, 9'h03C};
      lut_wdata   = 8'h25;
      @(posedge clk);
      @(negedge clk);
      lut_we      = 1'b0;
      repeat (270) @(posedge clk);

      set_layer(1'b0);
      probe_key(1'b0, 8'h3C, got_mapped, got_code);
      if (!got_mapped || got_code !== 8'h25) begin
        $display("FAIL: R4 lut_we(L0) during restore: L0[0x03C] got %02x, want 25", got_code);
        errors = errors + 1;
      end
      set_layer(1'b1);
      probe_key(1'b0, 8'h3C, got_mapped, got_code);
      if (!got_mapped || got_code !== 8'h46) begin
        $display("FAIL: R4 lut_we(L0) during restore corrupted opposite L1[0x03C]: got %02x, want 46", got_code);
        errors = errors + 1;
      end

      // 2) Mirror: write Layer 1 [0x03C] = 0x26 while lut_restoring is active (after 0x03C restored to 0x16);
      //    Layer 0 [0x03C] must stay 0x16 ('U').
      @(negedge clk); lut_restore = 1'b1;
      @(posedge clk);
      @(negedge clk); lut_restore = 1'b0;
      repeat (70) @(posedge clk);
      @(negedge clk);
      lut_we    = 1'b1;
      lut_waddr = {1'b1, 9'h03C};
      lut_wdata = 8'h26;
      @(posedge clk);
      @(negedge clk);
      lut_we    = 1'b0;
      repeat (270) @(posedge clk);

      set_layer(1'b1);
      probe_key(1'b0, 8'h3C, got_mapped, got_code);
      if (!got_mapped || got_code !== 8'h26) begin
        $display("FAIL: R4 lut_we(L1) during restore: L1[0x03C] got %02x, want 26", got_code);
        errors = errors + 1;
      end
      set_layer(1'b0);
      probe_key(1'b0, 8'h3C, got_mapped, got_code);
      if (!got_mapped || got_code !== 8'h16) begin
        $display("FAIL: R4 lut_we(L1) during restore corrupted opposite L0[0x03C]: got %02x, want 16", got_code);
        errors = errors + 1;
      end
    end
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_KBD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_KBD: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_KBD: TIMEOUT");
  end

endmodule
