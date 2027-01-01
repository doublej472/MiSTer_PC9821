`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_CDAT_HOLD: In REGISTER HOLD the uPD4990A's DATA OUT (port 0x33 bit 0) carries the 1 Hz wave the Xe10 shows in XE16P /CALH (docs/probes/D3-XE10-CALH.TXT:32-36), on an instance clocked at the ARTIC rate (307200 Hz, so one cycle is one ARTIC tick): low when HOLD starts, then an edge every half second; after a TIME SET followed by HOLD (the machine's writer, BANK7@0x5D62) the first rise comes half a second less the chip's 64 Hz stage's phase at the set, which a set leaves running: with the set placed at the phase each Xe10 trial implies, the first rise comes within 48 ticks of the Xe10's (CDS e=149528 after d=23, CDW e=58956 after d=92187; FAIL-FIRST: the core restarted the whole second and rose at 153600 after the set); after a seconds change seen with no set the first rise comes 153504 +- 200 ticks later (CDN); TIME READ puts the same wave on DATA OUT (CDR, MAME upd1990a.cpp MODE_TIME_READ; FAIL-FIRST: the core read 0). The edges are 153600 +- 64 ticks apart (the Xe10: 153632-153636 of its own ARTIC).

`default_nettype none

module tb_pc9821_calendar_cdat_hold;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg  [55:0] rtc_bcd = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 0;
  reg         cmd_we = 0, mode_we = 0, tick_we = 0, tick_rd = 0;
  reg  [7:0]  cmd_din = 0, mode_din = 0, tick_din = 0;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq, timeset_stb;
  integer     errors = 0;

  // ==== DUT ====
  pc9821_calendar #(.SYS_CLOCK_HZ(307200)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd),
      .cdat(cdat), .irq(irq), .timeset_stb(timeset_stb));

  // ==== STIMULUS ====
  task fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  task cal_write(input [7:0] d);
    begin
      @(negedge clk);
      cmd_din = d; cmd_we = 1;
      @(negedge clk);
      cmd_we = 0;
    end
  endtask

  // The firmware's send routine (BANK7@0x5DA2).
  task send_serial(input [3:0] opcode);
    integer i;
    reg [3:0] ah;
    reg [7:0] al;
    begin
      ah = opcode;
      for (i = 0; i < 4; i = i + 1) begin
        al = ah[0] ? 8'h27 : 8'h07;
        cal_write(al);
        cal_write(al | 8'h10);
        ah = ah >> 1;
      end
      al = al & 8'hEF;
      cal_write(al);
      cal_write(al | 8'h08);
      cal_write(al & 8'hF7);
    end
  endtask

  task send_data_bit(input b);
    begin
      cal_write(b ? 8'h27 : 8'h07);
      cal_write(b ? 8'h37 : 8'h17);
      cal_write(b ? 8'h27 : 8'h07);
    end
  endtask

  // The machine's TIME SET writer (BANK7@0x5D62): SHIFT, 48 bits, TIME SET, then REGISTER HOLD, with the TIME SET's
  // STB landing phi cycles into the chip's 64 Hz stage (4800 cycles here, reset to 0 by public rtc_load).
  integer tb_hz_pre = 0;
  integer set_phase;
  always @(posedge clk) begin
    if (timeset_stb) set_phase = tb_hz_pre;
    if (rtc_load || tb_hz_pre == 4799) tb_hz_pre <= 0;
    else tb_hz_pre <= tb_hz_pre + 1;
  end
  task timeset_hold(input integer phi);
    integer i;
    reg [47:0] t;
    begin
      t = 48'h20_63_15_12_30_00;
      send_serial(4'd1);
      for (i = 0; i < 48; i = i + 1) send_data_bit(t[i]);
      while (tb_hz_pre != (phi + 4800 - 19) % 4800) @(negedge clk);
      send_serial(4'd2);
      send_serial(4'd0);
      if (set_phase < phi - 2 || set_phase > phi + 2) begin
        $display("  the set landed at %0d, not %0d", set_phase, phi);
        fail("the bench did not place the TIME SET at its phase");
      end
    end
  endtask

  // k8_rec: DATA OUT for n cycles from now: the level at the start and the cycle of each change.
  integer ev [0:15];
  integer nev;
  reg     l0;
  task record(input integer n);
    integer c;
    reg last;
    begin
      nev = 0;
      l0 = cdat;
      last = cdat;
      for (c = 1; c <= n; c = c + 1) begin
        @(negedge clk);
        if (cdat !== last) begin
          if (nev < 16) ev[nev] = c;
          nev = nev + 1;
          last = cdat;
        end
      end
    end
  endtask

  task check_wave(input [8*8-1:0] tag, input integer first_lo, input integer first_hi);
    integer k;
    begin
      if (l0 !== 1'b0) fail({tag, ": DATA OUT is not low when the hold starts (l0=00)"});
      if (nev < 5) begin
        $display("  %0s: n=%0d", tag, nev);
        fail({tag, ": fewer than five edges in 3 s of REGISTER HOLD (the Xe10 n=5-6)"});
      end else begin
        $display("  %0s: n=%0d first=%0d", tag, nev, ev[0]);
        if (ev[0] < first_lo || ev[0] > first_hi) fail({tag, ": the first rise is outside the Xe10's window"});
        for (k = 1; k < 5; k = k + 1)
          if (ev[k] - ev[k-1] < 153600 - 64 || ev[k] - ev[k-1] > 153600 + 64)
            fail({tag, ": the edges are not half a second apart"});
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(negedge clk); rtc_load = 1;
    @(negedge clk); rtc_load = 0;
    repeat (100) @(negedge clk);

    // The first rise after a set is half a second less the 64 Hz stage's phase at the set, so the set goes in at
    // the phase the Xe10's rise implies: 153600 less the Xe10's e + d, less the 25 cycles from this bench's STB to
    // the end of its HOLD. The rise must then come within 48 ticks of the Xe10's: its half second is 153634 of its
    // ARTIC ticks (the CDS edges), 34 more than this instance's, and its own STB-to-HOLD time is not logged.
    // CDS: the set, then the record at once (docs/probes/D3-XE10-CALH.TXT:32 `d=23 l0=00 n=6 e=149528,303162`).
    timeset_hold(153600 - 149551 - 25);
    repeat (23) @(negedge clk);
    record(921600);
    check_wave("CDS", 149528 - 48, 149528 + 48);

    // CDW: the set, 0.3 s in HOLD, then the record (:34 `d=92187 l0=00 n=6 e=58956,212590`).
    timeset_hold(153600 - 151143 - 25);
    repeat (92187) @(negedge clk);
    record(921600);
    check_wave("CDW", 58956 - 48, 58956 + 48);

    // CDN: a seconds change seen, then HOLD and the record (:36 `d=25 l0=00 n=5 e=153479,307109`).
    // In TIME READ mode cdat carries the 1 Hz wave; its falling edge marks the seconds rollover.
    send_serial(4'd3);
    if (!cdat) @(posedge cdat);
    @(negedge cdat);
    send_serial(4'd0);
    repeat (25) @(negedge clk);
    record(921600);
    check_wave("CDN", 153504 - 200 - 25 - 30, 153504 + 200 - 25);

    // CDR: TIME READ puts the same wave on DATA OUT (MAME upd1990a.cpp MODE_TIME_READ `data out pulse: uPD4990A:
    // 1Hz`); no capture samples it. Sent at a seconds change (falling edge of cdat in HOLD), so DATA OUT starts low.
    if (!cdat) @(posedge cdat);
    @(negedge cdat);
    send_serial(4'd3);
    repeat (25) @(negedge clk);
    record(921600);
    check_wave("CDR", 153600 - 200 - 25 - 30, 153600 + 200 - 25);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_CDAT_HOLD: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CALENDAR_CDAT_HOLD: FAIL (%0d errors)", errors);
  end

  initial begin
    repeat (10_000_000) @(posedge clk);
    $fatal(1, "TB_PC9821_CALENDAR_CDAT_HOLD: watchdog expired");
  end
endmodule

`default_nettype wire
