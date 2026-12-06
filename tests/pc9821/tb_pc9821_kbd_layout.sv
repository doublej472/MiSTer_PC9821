`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// In the JIS layout the JIS ] key (set-2 0x5D) gives the PC-98 ] key 0x28, @ (0x54) gives 0x1A, [ (0x5B) gives 0x1B and half/full-width (0x0E) gives nothing (NP2kai sdlcnv106); in the US layout [ gives 0x1B, ] gives 0x28, \ gives the YEN key 0x0D and ` gives 0x1A (NP2 winkbd.cpp key106[] by US virtual key); in both, KEY_YEN gives 0x0D, KEY_RO and KEY_102ND give 0x33, muhenkan/henkan give NFER/XFER, katakana/hiragana toggles KANA, F11/F12 give VF1/VF2 and NumLock/ScrollLock give keypad = and keypad ,; and a layout key held across a layout change breaks as the key it made, its re-sent make stays silent, and the next press uses the new layout.
// Expected bytes: NP2kai keystat.tbl, sdl/kbtrans.c sdlcnv106 (JIS), x/gtk2/gtk_keyboard.c xkeyconv_misc; qemu-pc98 at_set1_to_pc98;
// NP2 windows/winkbd.cpp key106[] (US); set-2 codes from Main_MiSTer input.cpp ev2ps2[].

`default_nettype none

module tb_pc9821_kbd_layout;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  reg        layout_jis = 0;

  // ==== DUT ====
  pc9821_kbd #(.XFER_TICK_CYCLES(26'd8)) dut (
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
      .layout_jis(layout_jis)
  );

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg toggle = 0;

  // ==== STIMULUS ====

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

  task read_byte(input [7:0] expected, input [8*48-1:0] who);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: %0s: got nothing, wanted %02x", who, expected);
        errors = errors + 1;
      end else begin
        @(negedge clk);
        a0 = 0;
        cs = 1;
        rd = 1;
        #1 value = dout;
        if (value !== expected) begin
          $display("FAIL: %0s: got %02x want %02x", who, value, expected);
          errors = errors + 1;
        end
        @(posedge clk);
        @(negedge clk);
        cs = 0;
        rd = 0;
        #1;
      end
    end
  endtask

  task expect_silent(input [8*48-1:0] who);
    begin
      repeat (12) @(posedge clk);
      if (irq) begin
        @(negedge clk);
        a0 = 0;
        cs = 1;
        rd = 1;
        #1 value = dout;
        $display("FAIL: %0s produced %02x, the reference expects nothing", who, value);
        errors = errors + 1;
        @(posedge clk);
        @(negedge clk);
        cs = 0;
        rd = 0;
      end
    end
  endtask

  task tap(input extended, input [7:0] code, input [7:0] nec, input [8*48-1:0] who);
    begin
      send_key(1'b1, extended, code);
      if (nec == 8'hFF) expect_silent(who); else read_byte(nec, who);
      send_key(1'b0, extended, code);
      if (nec == 8'hFF) expect_silent(who); else read_byte(nec | 8'h80, who);
    end
  endtask

  // ==== CHECKS ====
  integer pass;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);

    layout_jis = 1'b1;
    tap(1'b0, 8'h5d, 8'h28, "JIS ] (0x5D)");
    tap(1'b0, 8'h54, 8'h1a, "JIS @ (0x54)");
    tap(1'b0, 8'h5b, 8'h1b, "JIS [ (0x5B)");
    tap(1'b0, 8'h0e, 8'hff, "JIS half/full-width (0x0E)");
    layout_jis = 1'b0;
    tap(1'b0, 8'h5d, 8'h0d, "US \\ (0x5D)");
    tap(1'b0, 8'h54, 8'h1b, "US [ (0x54)");
    tap(1'b0, 8'h5b, 8'h28, "US ] (0x5B)");
    tap(1'b0, 8'h0e, 8'h1a, "US ` (0x0E)");

    for (pass = 0; pass < 2; pass = pass + 1) begin
      layout_jis = pass[0];
      tap(1'b0, 8'h6a, 8'h0d, "KEY_YEN (0x6A)");
      tap(1'b0, 8'h51, 8'h33, "KEY_RO (0x51)");
      tap(1'b0, 8'h61, 8'h33, "KEY_102ND (0x61)");
      tap(1'b0, 8'h67, 8'h51, "muhenkan (0x67) -> NFER");
      tap(1'b0, 8'h64, 8'h35, "henkan (0x64) -> XFER");
      tap(1'b0, 8'h78, 8'h52, "F11 (0x78) -> VF1");
      tap(1'b0, 8'h07, 8'h53, "F12 (0x07) -> VF2");
      tap(1'b0, 8'h77, 8'h4d, "NumLock (0x77) -> keypad =");
      tap(1'b0, 8'h7e, 8'h4f, "ScrollLock (0x7E) -> keypad ,");
      tap(1'b1, 8'h77, 8'h60, "Pause (E0 0x77) -> STOP");
      send_key(1'b1, 1'b0, 8'h13);  read_byte(8'h72, "katakana/hiragana -> KANA on");
      send_key(1'b0, 1'b0, 8'h13);  expect_silent("katakana/hiragana release");
      send_key(1'b1, 1'b0, 8'h13);  read_byte(8'hf2, "katakana/hiragana -> KANA off");
      send_key(1'b0, 1'b0, 8'h13);  expect_silent("katakana/hiragana release");
    end

    layout_jis = 1'b0;
    send_key(1'b1, 1'b0, 8'h5b);  read_byte(8'h28, "US ] held");
    layout_jis = 1'b1;
    repeat (4) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h5b);  expect_silent("the held US ]'s re-sent make after a flip");
    send_key(1'b0, 1'b0, 8'h5b);  read_byte(8'ha8, "the held US ]'s break after a flip");
    tap(1'b0, 8'h5b, 8'h1b, "the same key after the flip (JIS [)");
    send_key(1'b1, 1'b0, 8'h5d);  read_byte(8'h28, "JIS ] held");
    layout_jis = 1'b0;
    repeat (4) @(posedge clk);
    send_key(1'b0, 1'b0, 8'h5d);  read_byte(8'ha8, "the held JIS ]'s break after a flip");
    tap(1'b0, 8'h5d, 8'h0d, "the same key after the flip (US \\)");
    layout_jis = 1'b1;
    send_key(1'b1, 1'b0, 8'h0e);  expect_silent("JIS half/full-width held");
    layout_jis = 1'b0;
    repeat (4) @(posedge clk);
    send_key(1'b0, 1'b0, 8'h0e);  expect_silent("its release after a flip to US");
    tap(1'b0, 8'h0e, 8'h1a, "the same key after the flip (US `)");
    layout_jis = 1'b0;
    send_key(1'b1, 1'b0, 8'h54);  read_byte(8'h1b, "US [ held");
    layout_jis = 1'b1;
    repeat (4) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h5d);  read_byte(8'h28, "JIS ] pressed after the flip");
    send_key(1'b0, 1'b0, 8'h54);  read_byte(8'h9b, "the held US ['s break");
    send_key(1'b0, 1'b0, 8'h5d);  read_byte(8'ha8, "JIS ]'s break");
    @(negedge clk);
    toggle = ~toggle;
    ps2_key = {toggle, 1'b1, 1'b0, 8'h5b};
    layout_jis = 1'b0;
    @(posedge clk);
    @(negedge clk);
    layout_jis = 1'b1;
    read_byte(8'h28, "a press in the flip's clk (US ])");
    send_key(1'b0, 1'b0, 8'h5b);  read_byte(8'ha8, "its break");
    layout_jis = 1'b0;
    @(negedge clk);
    toggle = ~toggle;
    ps2_key = {toggle, 1'b1, 1'b0, 8'h5b};
    @(negedge clk);
    toggle = ~toggle;
    ps2_key = {toggle, 1'b0, 1'b0, 8'h5b};
    layout_jis = 1'b1;
    read_byte(8'h28, "a make one clk before its break");
    read_byte(8'ha8, "the break one clk after its make");
    expect_silent("nothing after the back-to-back pair");

    layout_jis = 1'b0;
    send_key(1'b1, 1'b0, 8'h5b);  read_byte(8'h28, "US ] held into a reset");
    @(negedge clk);
    rst_n = 0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    layout_jis = 1'b1;
    send_key(1'b0, 1'b0, 8'h5b);  expect_silent("a release of a key held across the reset");
    tap(1'b0, 8'h5b, 8'h1b, "the key after the reset (JIS [)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_LAYOUT: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_LAYOUT: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_KBD_LAYOUT: TIMEOUT");
  end

endmodule

`default_nettype wire
