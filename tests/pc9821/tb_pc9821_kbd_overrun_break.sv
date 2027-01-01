`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_OVERRUN_BREAK: with the guest not reading 0x41, a full key queue never strands a key down: a key held until typematic repeat has filled the queue and then released, ten taps of distinct keys queued behind an unread byte, and ten keys held at once and then released all drain to a stream in which the first eight taps and the first seven held keys (each set at most 16 bytes, the queue's depth) arrive whole and every key the guest saw made is also broken (its last byte a break, makes and breaks equal per key), with OE still raised for a tap or held key's make the full queue refused and the drain ending on an empty queue, so a model that drops the newest byte even when it is a break - leaving the guest's last byte for the key a make - fails here.

// undoc98vol2 io_kb.txt port 0043h bit 4 (OE): not raised while the keyboard handshake is kept (the keyboard holds bytes until RDY#).
// NP2kai io/serial.c keyboard_send: a byte that does not fit sets status 0x10. Stream grammar: NP2kai keystat.c keystat_down / keystat_up / keyrepeat_proc.

`default_nettype none

module tb_pc9821_kbd_overrun_break;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  reg        lut_we = 0;
  reg  [9:0] lut_waddr = 0;
  reg  [7:0] lut_wdata = 0;
  wire       layer_active_out;

  // ==== DUT ====
  pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'd8), .REPEAT_DELAY(26'd100), .REPEAT_INTERVAL(26'd40)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .a0(a0), .wr(wr), .rd(rd), .din(din), .dout(dout),
      .irq(irq), .ps2_key(ps2_key),
      .lut_we(lut_we), .lut_waddr(lut_waddr), .lut_wdata(lut_wdata),
      .layer_active_out(layer_active_out)
  );

  integer errors = 0;
  integer timeout_count, i, n;
  reg [7:0] value;
  reg toggle = 0;
  integer makes [0:127];
  integer breaks[0:127];
  reg     last_break[0:127];
  reg     seen[0:127];
  reg     oe_seen;

  task fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task require_whole(input string what, input [6:0] code);
    begin
      if (makes[code] != 1 || breaks[code] != 1)
        fail($sformatf("%s: key %02x not delivered whole although the queue had room (%0d makes, %0d breaks)",
                       what, code, makes[code], breaks[code]));
    end
  endtask

  // ==== STIMULUS ====
  task write_port(input control_port, input [7:0] data);
    begin
      @(negedge clk);
      a0 = control_port; din = data; cs = 1; wr = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  task send_key(input pressed, input [7:0] code);
    begin
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, pressed, 1'b0, code};
      @(posedge clk);
      @(negedge clk);
      repeat (6) @(posedge clk);
    end
  endtask

  task status_read(output [7:0] v);
    begin
      @(negedge clk);
      a0 = 1; cs = 1; rd = 1;
      #1 v = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0; rd = 0;
    end
  endtask

  // ==== CHECKS ====
  task drain_and_check(input string what, input want_oe);
    begin
      for (i = 0; i < 128; i = i + 1) begin
        makes[i] = 0; breaks[i] = 0; last_break[i] = 1'b1; seen[i] = 1'b0;
      end
      status_read(value);
      oe_seen = value[4];
      n = 0;
      timeout_count = 0;
      while (timeout_count < 200) begin
        if (irq) begin
          @(negedge clk);
          a0 = 0; cs = 1; rd = 1;
          #1 value = dout;
          @(posedge clk);
          @(negedge clk);
          cs = 0; rd = 0;
          n = n + 1;
          seen[value[6:0]] = 1'b1;
          if (value[7]) begin breaks[value[6:0]] = breaks[value[6:0]] + 1; last_break[value[6:0]] = 1'b1; end
          else begin makes[value[6:0]] = makes[value[6:0]] + 1; last_break[value[6:0]] = 1'b0; end
          timeout_count = 0;
        end else begin
          @(posedge clk);
          timeout_count = timeout_count + 1;
        end
      end
      status_read(value);
      $display("%s: drained %0d bytes, OE=%0d, rxrdy=%0d", what, n, oe_seen, value[1]);
      if (want_oe && !oe_seen) fail({what, ": the full queue refused a byte but OE is clear"});
      if (irq || value[1]) fail({what, ": the queue did not drain"});
      for (i = 0; i < 128; i = i + 1) begin
        if (seen[i] && (!last_break[i] || makes[i] != breaks[i]))
          fail($sformatf("%s: key %02x left down in the guest (%0d makes, %0d breaks, last %0s)",
                         what, i, makes[i], breaks[i], last_break[i] ? "break" : "make"));
      end
      write_port(1'b1, 8'h15);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    repeat (4) @(posedge clk);

    send_key(1'b1, 8'h1D);
    repeat (2000) @(posedge clk);
    send_key(1'b0, 8'h1D);
    drain_and_check("typematic fill", 1'b0);
    if (n < 16) fail("section 1: typematic did not fill the queue");

    send_key(1'b1, 8'h76); send_key(1'b0, 8'h76);
    send_key(1'b1, 8'h16); send_key(1'b0, 8'h16);
    send_key(1'b1, 8'h1E); send_key(1'b0, 8'h1E);
    send_key(1'b1, 8'h26); send_key(1'b0, 8'h26);
    send_key(1'b1, 8'h25); send_key(1'b0, 8'h25);
    send_key(1'b1, 8'h2E); send_key(1'b0, 8'h2E);
    send_key(1'b1, 8'h36); send_key(1'b0, 8'h36);
    send_key(1'b1, 8'h3D); send_key(1'b0, 8'h3D);
    send_key(1'b1, 8'h3E); send_key(1'b0, 8'h3E);
    send_key(1'b1, 8'h46); send_key(1'b0, 8'h46);
    drain_and_check("taps", 1'b1);
    for (i = 0; i < 8; i = i + 1) require_whole("taps", i[6:0]);

    send_key(1'b1, 8'h05); send_key(1'b1, 8'h06); send_key(1'b1, 8'h04); send_key(1'b1, 8'h0C);
    send_key(1'b1, 8'h03); send_key(1'b1, 8'h0B); send_key(1'b1, 8'h83); send_key(1'b1, 8'h0A);
    send_key(1'b1, 8'h01); send_key(1'b1, 8'h09);
    send_key(1'b0, 8'h05); send_key(1'b0, 8'h06); send_key(1'b0, 8'h04); send_key(1'b0, 8'h0C);
    send_key(1'b0, 8'h03); send_key(1'b0, 8'h0B); send_key(1'b0, 8'h83); send_key(1'b0, 8'h0A);
    send_key(1'b0, 8'h01); send_key(1'b0, 8'h09);
    drain_and_check("ten held", 1'b1);
    for (i = 0; i < 7; i = i + 1) require_whole("ten held", 7'h62 + i[6:0]);

    // Section 4: repeated full-FIFO saturation + break recovery leaves zero brk_owed leak
    // (full 8-tap = 16-byte queue capacity remains intact after repeated overruns).
    begin : chk_brk_owed_recovery
      integer round;
      for (round = 0; round < 4; round = round + 1) begin
        send_key(1'b1, 8'h1D);
        repeat (2000) @(posedge clk);
        send_key(1'b0, 8'h1D);
        drain_and_check("brk_owed recovery fill", 1'b0);
      end
      send_key(1'b1, 8'h76); send_key(1'b0, 8'h76);
      send_key(1'b1, 8'h16); send_key(1'b0, 8'h16);
      send_key(1'b1, 8'h1E); send_key(1'b0, 8'h1E);
      send_key(1'b1, 8'h26); send_key(1'b0, 8'h26);
      send_key(1'b1, 8'h25); send_key(1'b0, 8'h25);
      send_key(1'b1, 8'h2E); send_key(1'b0, 8'h2E);
      send_key(1'b1, 8'h36); send_key(1'b0, 8'h36);
      send_key(1'b1, 8'h3D); send_key(1'b0, 8'h3D);
      drain_and_check("brk_owed post-recovery 8 taps", 1'b0);
      for (i = 0; i < 8; i = i + 1) require_whole("brk_owed post-recovery", i[6:0]);
    end

    // Section 5 (fail-first, Bug B): 4+ rapid back-to-back break-less Pause taps (E0:77 -> 0x60)
    // on consecutive clocks while event_valid blocks tap_enqueue must not wrap tap_brk 3->0;
    // every make must receive its matching auto-break 0xE0.
    begin : chk_pause_tap_burst
      integer p;
      for (p = 0; p < 5; p = p + 1) begin
        @(negedge clk);
        toggle  = ~toggle;
        ps2_key = {toggle, 1'b1, 1'b1, 8'h77};
        @(posedge clk);
      end
      repeat (20) @(posedge clk);
      drain_and_check("pause 5-tap burst", 1'b0);
      if (makes[7'h60] != 5 || breaks[7'h60] != 5)
        fail($sformatf("pause 5-tap burst: got %0d makes, %0d breaks for 0x60 (want 5/5)",
                       makes[7'h60], breaks[7'h60]));
    end

    // Section 6 (fail-first, Bug C): 16 simultaneous HOLD_SHIFT (0xA1) keys must not saturate
    // kbd_hold_cnt at 15 and prematurely drop layer_active_out while the 16th key is still held.
    begin : chk_hold_cnt_16
      integer h;
      // Map Set-2 codes 0x10..0x1F to 0xA1 (HOLD_SHIFT) in both Layer 0 and Layer 1.
      for (h = 0; h < 16; h = h + 1) begin
        @(negedge clk);
        lut_we    = 1'b1;
        lut_waddr = {1'b0, 1'b0, 8'h10 + h[7:0]};
        lut_wdata = 8'hA1;
        @(posedge clk);
        @(negedge clk);
        lut_waddr = {1'b1, 1'b0, 8'h10 + h[7:0]};
        lut_wdata = 8'hA1;
        @(posedge clk);
      end
      @(negedge clk);
      lut_we = 1'b0;
      repeat (4) @(posedge clk);

      // Press all 16 HOLD_SHIFT keys.
      for (h = 0; h < 16; h = h + 1) begin
        send_key(1'b1, 8'h10 + h[7:0]);
      end
      repeat (4) @(posedge clk);
      if (!layer_active_out) fail("hold_cnt_16: layer_active_out not high with 16 keys held");

      // Release 15 keys; 16th key (0x1F) is still held so layer_active_out MUST stay 1.
      for (h = 0; h < 15; h = h + 1) begin
        send_key(1'b0, 8'h10 + h[7:0]);
      end
      repeat (4) @(posedge clk);
      if (!layer_active_out)
        fail("hold_cnt_16: layer_active_out dropped after 15 releases with 16th HOLD_SHIFT key still held");

      // Release the 16th key; layer_active_out must now drop cleanly to 0.
      send_key(1'b0, 8'h1F);
      repeat (4) @(posedge clk);
      if (layer_active_out)
        fail("hold_cnt_16: layer_active_out stayed high after all 16 HOLD_SHIFT keys released");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_OVERRUN_BREAK: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_OVERRUN_BREAK: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_KBD_OVERRUN_BREAK: TIMEOUT");
  end

endmodule

`default_nettype wire
