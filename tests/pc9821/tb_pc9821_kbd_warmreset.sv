// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_WARMRESET:
// The keyboard's warm-reset state: key_down is cleared by the MODULE reset, so the first make after a card reset is delivered instead of swallowed as a re-send of a held key, while the 8251 bit-3 keyboard reset KEEPS it (NP2kai keyboard_resetsignal keeps keystat.ref), so a held key's break still reaches the guest and a duplicate make stays silent; the PS/2 event edge detector tracks through reset, so a completed event held on ps2_key with its toggle bit set cannot replay as a fresh key at reset release (the L2 replay); and ctrl_writes and the dbg telemetry are reset state - the first two control writes after a reset land in dbg_ctrl0/dbg_ctrl1 and none of the telemetry is X in 4-state sim (run under iverilog for the fail-first X-lock).
// NP2kai keyboard_resetsignal() (io/serial.c:111-119) resets cmd, status, both queues, the pending parameter and the repeat buffer but keeps keystat.ref.

`timescale 1ns / 1ps

module tb_pc9821_kbd_warmreset;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  wire [7:0] dbg_events, dbg_delivered, dbg_rd_data, dbg_wr_ctrl, dbg_last_del;
  wire [7:0] dbg_ctrl0, dbg_ctrl1;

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
      .lut_we(1'b0), .lut_waddr(10'd0), .lut_wdata(8'd0), .lut_restore(1'b0),
      .aux_valid(1'b0), .aux_pressed(1'b0), .aux_code(7'd0),
      .dbg_events(dbg_events), .dbg_delivered(dbg_delivered),
      .dbg_rd_data(dbg_rd_data), .dbg_wr_ctrl(dbg_wr_ctrl),
      .dbg_rts(), .dbg_rx_en(),
      .dbg_last_del(dbg_last_del),
      .dbg_ctrl0(dbg_ctrl0), .dbg_ctrl1(dbg_ctrl1)
  );

  integer errors = 0;
  integer timeout_count;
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

  task read_byte(input [7:0] expected);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: no receive IRQ: byte %02x never arrived @ %0t", expected, $time);
        errors = errors + 1;
      end else begin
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
      end
    end
  endtask

  initial begin
    @(negedge clk);
    ps2_key = {1'b1, 1'b1, 1'b0, 8'h5A};
    toggle = 1'b1;
    repeat (3) @(negedge clk);
    rst_n = 1;
    repeat (10) @(negedge clk);
    a0 = 1; cs = 1; rd = 1;
    #1 st = dout;
    @(posedge clk);
    @(negedge clk);
    cs = 0; rd = 0;
    if (irq || st[1] || dbg_events !== 8'd0 || dbg_delivered !== 8'd0) begin
      fail("a stale pre-reset ps2_key event replayed after reset: the last key came back");
    end

    send_key(1'b1, 1'b0, 8'h5A);
    read_byte(8'h1C);

    repeat (4) @(negedge clk);
    rst_n = 0;
    repeat (3) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
    send_key(1'b1, 1'b0, 8'h5A);
    read_byte(8'h1C);

    // ITF 0x3A -> 0x32 pair (BANK4@0x04BEA/0x04BF6); NP2kai keyboard_resetsignal (io/serial.c:111-119) keeps keystat.ref.
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    repeat (2) @(negedge clk);
    send_key(1'b1, 1'b0, 8'h5A);
    repeat (4) @(posedge clk); #1;
    if (irq) fail("the 8251 bit-3 reset cleared key_down: a duplicate make was delivered");
    send_key(1'b0, 1'b0, 8'h5A);
    read_byte(8'h9C);

    repeat (2) @(negedge clk);
    if ($isunknown(dbg_ctrl0) || $isunknown(dbg_ctrl1) ||
        $isunknown(dbg_events) || $isunknown(dbg_delivered) || $isunknown(dbg_rd_data) ||
        $isunknown(dbg_wr_ctrl) || $isunknown(dbg_last_del)) begin
      fail("X in the 8251 control-write telemetry (ctrl_writes X-locks the dbg latches)");
    end
    if (dbg_ctrl0 !== 8'h3A || dbg_ctrl1 !== 8'h32 || dbg_wr_ctrl !== 8'd2) begin
      $display("FAIL: pre-reset dbg_ctrl0/1/cnt = %02x/%02x/%0d want 3A/32/2",
               dbg_ctrl0, dbg_ctrl1, dbg_wr_ctrl);
      errors = errors + 1;
    end
    rst_n = 0;
    repeat (3) @(negedge clk);
    rst_n = 1;
    repeat (2) @(negedge clk);
    write_port(1'b1, 8'h40);
    write_port(1'b1, 8'h41);
    if (dbg_ctrl0 !== 8'h40 || dbg_ctrl1 !== 8'h41) begin
      $display("FAIL: dbg_ctrl0/1 = %02x/%02x want 40/41: the first two control writes after reset must latch (got %02x/%02x before this reset)",
               dbg_ctrl0, dbg_ctrl1, 8'h5E, 8'h05);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_WARMRESET: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_WARMRESET: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_KBD_WARMRESET: TIMEOUT");
  end

endmodule
