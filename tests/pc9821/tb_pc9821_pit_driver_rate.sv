`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_DRIVER_RATE:
// The PIT's channel-0 tick rate is the DEVICE's, not a clk_sys count: programmed exactly as the Rusty intro's sound drivers program it (control word 0x36 to 0x77 = channel 0, LSB-then-MSB, mode 3, binary; divisor 0x00F6 = 246 to 0x71 twice, the port-0x42 bit-5 strap reading 0), the OUT0 interval is 246 / 2.4576 MHz = 100.0977 us -- 9990.24 Hz -- in simulated REAL TIME at 50 MHz, so the intro's INT 08h-driven music/PCM tick is 9990.24 Hz and not a cycle count that would move with the build profile. Mode 2 (rate generator) at the same divisor produces the same interrupt period with a one-tick-wide low pulse, mode 3 a 50 % square at that period (so a mode 2/3 mix-up is visible as the duty, not hidden as a rate), LSB-only and MSB-only access program the same period as LSB+MSB, a mid-flight reprogram to divisor 200 (0x00C8, the drivers' other strap arm) takes effect without stopping the channel, and the source-tick generator itself runs at 2457600/50000000 of clk_sys (49152 ticks per 1000000 cycles) - the constant that scales every tick.
// Expected values: the 2.4576 MHz input is NP2kai's PCBASECLOCK25 (pccore.h:11, pccore.c:458-459) and qemu-pc98's
// PC98_PIT_FREQ (hw/timer/i8254-pc98.c:61); the strap is the machine's `0042=94` (docs/probes/MEMSW.TXT:72,
// docs/probes/PIT-fixed.TXT:72), the arm that loads divisor 0x00F6.

`default_nettype none

module tb_pc9821_pit_driver_rate;

  // ==== DUT ====

  localparam integer SYS_HZ = 50_000_000;
  localparam integer PIT_HZ = 2_457_600;
  localparam integer CLK_NS = 1_000_000_000 / SYS_HZ;

  localparam integer DIV_STRAP5 = 246;
  localparam integer DIV_STRAP8 = 200;
  localparam integer DIV_MSB    = 256;

  reg clk = 1'b0;
  always #(CLK_NS / 2) clk = ~clk;

  reg rst_n = 1'b0;
  reg       cs = 1'b0;
  reg       wr = 1'b0;
  reg       rd = 1'b0;
  reg [1:0] addr = 2'd0;
  reg [7:0] din = 8'h00;
  wire [7:0] dout;
  wire out0, out1, out2;

  pc9821_pit #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .out0(out0), .out1(out1), .out2(out2));

  integer errors = 0;
  integer checks = 0;

  // ==== STIMULUS ====

  task automatic pit_write(input [1:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port; din = value; cs = 1'b1; wr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cs = 1'b0; wr = 1'b0;
    end
  endtask

  task automatic program_ch0(input [7:0] ctrl, input integer divisor);
    begin
      pit_write(2'd3, ctrl);
      pit_write(2'd0, divisor[7:0]);
      pit_write(2'd0, divisor[15:8]);
    end
  endtask

  task automatic wait_rise;
    reg prev;
    begin
      prev = out0;
      forever begin
        @(posedge clk);
        if (out0 && !prev) break;
        prev = out0;
      end
    end
  endtask

  task automatic wait_fall;
    reg prev;
    begin
      prev = out0;
      forever begin
        @(posedge clk);
        if (!out0 && prev) break;
        prev = out0;
      end
    end
  endtask

  task automatic measure_periods(input integer periods, output integer cycles);
    time t0, t1;
    integer n;
    begin
      wait_rise;
      t0 = $time;
      for (n = 0; n < periods; n = n + 1) begin
        wait_rise;
        t1 = $time;
      end
      cycles = (t1 - t0) / CLK_NS;
    end
  endtask

  task automatic measure_duty(output integer high_cycles, output integer low_cycles);
    time t0, t1, t2;
    begin
      wait_rise;
      t0 = $time;
      wait_fall;
      t1 = $time;
      wait_rise;
      t2 = $time;
      high_cycles = (t1 - t0) / CLK_NS;
      low_cycles  = (t2 - t1) / CLK_NS;
    end
  endtask

  // ==== CHECKS ====

  task automatic check_period(input string label, input integer cycles,
                              input integer periods, input integer divisor);
    longint want;
    begin
      checks = checks + 1;
      want = longint'(periods) * longint'(divisor) * longint'(SYS_HZ);
      if ((longint'(cycles) * longint'(PIT_HZ) > want + longint'(PIT_HZ)) ||
          (longint'(cycles) * longint'(PIT_HZ) + longint'(PIT_HZ) < want)) begin
        $display("FAIL: %0s measured %0d cycles over %0d periods = %0.4f us/period; the device clock's %0d/%0d = %0.4f us/period (%0.4f Hz)",
                 label, cycles, periods, (cycles * 1.0e6 / SYS_HZ) / periods,
                 divisor, PIT_HZ, (divisor * 1.0e6) / PIT_HZ, PIT_HZ * 1.0 / divisor);
        errors = errors + 1;
      end else begin
        $display("  OK   %0s %0d cycles / %0d periods = %0.4f us/period (reference %0d/%0d = %0.4f us, %0.4f Hz)",
                 label, cycles, periods, (cycles * 1.0e6 / SYS_HZ) / periods,
                 divisor, PIT_HZ, (divisor * 1.0e6) / PIT_HZ, PIT_HZ * 1.0 / divisor);
      end
    end
  endtask

  integer cycles;
  integer high_3, low_3, high_2, low_2;
  integer tick_count;
  integer i;

  // ==== VERDICT ====
  initial begin
    repeat (8) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;
    repeat (8) @(posedge clk);

    $display("TB_PC9821_PIT_DRIVER_RATE: PIT input clock %0d Hz, SYS_CLOCK_HZ %0d, driver divisor %0d",
             PIT_HZ, SYS_HZ, DIV_STRAP5);

    // Program channel 2 to mode 3, divisor 2: out2 toggles on every source tick.
    pit_write(2'd3, 8'hB6);
    pit_write(2'd2, 8'h02);
    pit_write(2'd2, 8'h00);
    tick_count = 0;
    begin : count_src_ticks
      reg prev_out2;
      prev_out2 = out2;
      for (i = 0; i < 1_000_000; i = i + 1) begin
        @(posedge clk);
        #1;
        if (out2 !== prev_out2) tick_count = tick_count + 1;
        prev_out2 = out2;
      end
    end
    checks = checks + 1;
    if (tick_count < 49151 || tick_count > 49152) begin
      $display("FAIL: %0d source ticks per 1000000 cycles; 2457600/50000000 of clk_sys is 49152 (INPUT_CLOCK_HZ is not 2.4576 MHz)",
               tick_count);
      errors = errors + 1;
    end else begin
      $display("  OK   source tick generator: %0d ticks / 1000000 cycles (49152 = 2457600/50000000 x 1000000)",
               tick_count);
    end

    program_ch0(8'h36, DIV_STRAP5);
    measure_duty(high_3, low_3);
    $display("  mode 3 duty: high %0d cycles, low %0d cycles (123 source ticks each = 50 %%)", high_3, low_3);
    checks = checks + 1;
    if ((high_3 < 2500) || (high_3 > 2505) || (low_3 < 2500) || (low_3 > 2505)) begin
      $display("FAIL: mode 3 at divisor 246 is not a 50 %% square (high %0d / low %0d cycles; mode 2's shape is ~4984/20)",
               high_3, low_3);
      errors = errors + 1;
    end
    measure_periods(100, cycles);
    check_period("mode 3  LB+MB 0x00F6:", cycles, 100, DIV_STRAP5);

    program_ch0(8'h34, DIV_STRAP5);
    measure_duty(high_2, low_2);
    $display("  mode 2 duty: high %0d cycles, low %0d cycles (one source tick low = 20.35 cycles)", high_2, low_2);
    checks = checks + 1;
    if ((low_2 < 20) || (low_2 > 22) || (high_2 < 4980) || (high_2 > 4990)) begin
      $display("FAIL: mode 2 at divisor 246 is not one source tick low (high %0d / low %0d cycles)", high_2, low_2);
      errors = errors + 1;
    end
    measure_periods(100, cycles);
    check_period("mode 2  LB+MB 0x00F6:", cycles, 100, DIV_STRAP5);

    // Case 6: the unwritten byte is zeroed: XE10Y /K3M on the Xe10 (tb_pc9821_pit_onebyte_zero).
    program_ch0(8'h34, 16'h0000);
    pit_write(2'd3, 8'h14);
    pit_write(2'd0, DIV_STRAP5[7:0]);
    measure_periods(100, cycles);
    check_period("mode 2  LSB  0x00F6:", cycles, 100, DIV_STRAP5);

    program_ch0(8'h34, 16'h0000);
    pit_write(2'd3, 8'h24);
    pit_write(2'd0, DIV_MSB[15:8]);
    measure_periods(100, cycles);
    check_period("mode 2  MSB  0x0100:", cycles, 100, DIV_MSB);

    // 0x0000 loads as 65536: the Xe10, QEMU and NP2kai.
    program_ch0(8'h34, 16'h0000);
    pit_write(2'd3, 8'h14);
    pit_write(2'd0, 8'hF6);
    pit_write(2'd3, 8'h24);
    pit_write(2'd0, 8'h00);
    measure_periods(4, cycles);
    check_period("mode 2  MSB 0x00 after LSB 0xF6:", cycles, 4, 65536);

    program_ch0(8'h36, DIV_STRAP8);
    measure_periods(100, cycles);
    check_period("reprogram ->0x00C8:", cycles, 100, DIV_STRAP8);
    program_ch0(8'h34, DIV_STRAP5);
    measure_periods(100, cycles);
    check_period("reprogram ->0x00F6:", cycles, 100, DIV_STRAP5);

    if (errors == 0) begin
      $display("  %0d checks", checks);
      $display("TB_PC9821_PIT_DRIVER_RATE: PASS");
    end else $fatal(1, "TB_PC9821_PIT_DRIVER_RATE: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_PIT_DRIVER_RATE: timeout");
  end

endmodule

`default_nettype wire
