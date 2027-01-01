`timescale 1ns/1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// Every guest-visible TIMEBASE and device-pacing TIME this core owns measures the same WALL-CLOCK rate at two clk_sys frequencies (50 MHz and mediumoc's 100 MHz, a 2x pair; the base profile's 90 MHz lies between them): each device is instantiated twice in ONE simulation, on its own clock, and read at the same simulated nanosecond, so an equal count is an equal real time rather than an equal cycle count - a model counting clk_sys instead of a real time reads 2x at 100 MHz. THE VIDEO ENABLE IS THE PRODUCTION ONE, not a copy: the real pc9821_system runs at both clocks (its CPU is tests/pc9821/z486_stub.sv) and its exported video_ce - the production PIXEL_CE_INC = round(PIXEL_HZ * 2^24 / SYS_FREQ) accumulator - drives the standalone CRTC probes and is itself counted, so a divider that counted clk_sys fails here. Covered behaviorally, each with the time it is derived from named in the bench: PIT channel 0 at BOTH programs a guest uses - the BIOS's 100 Hz (divisor 0x6000 at 2.4576 MHz) and the sound drivers' 9990.24 Hz (divisor 0x00F6, the Rusty intro's INT 08h music/PCM tick) - plus channel 1 (the beeper tone, the ITF's own 2000 Hz program: control 0x76, divisor 0x04CD) and channel 2 (the RS-232C baud clock), all three on the 8253's own 2.4576 MHz input clock; the uPD4993A's four guest-writable tick rates (1/64, 1/32, 1/16 s and off), 1889 ns tick low pulse, and 1 Hz CDAT wave; the keyboard's behavioral TxRDY busy delay (1/29600 s), byte delivery pacing (1/1280 s), and typematic delay and interval (NP2kai's 500 ms / 50 ms); the calendar's CDAT serial read, whose bit clock is the GUEST's (both clocks are driven with one wall-clock command schedule and the recovered 48-bit payload is compared); the bus mouse's IRQ13 at its default 120 Hz and at its guest-programmed 60 Hz and 30 Hz forms; the game port's 1.1 us tick and the axis one-shot it times (the right end stop's 1022 ticks); the ARTIC 307200 Hz counter the ITF's delay() spins on (qemu pc98-sys.c:64 TIMESTAMP_HZ); the two I/O-wait floors that are real times and therefore must be paid at both clocks (0x005F = a posted write's 1744 ns bus time, the machine's write period (XE10T-XE10.TXT /IO W8_005F), paid by the access behind it, an 8253 port >= one 2.4576 MHz tick); the GVRAM arbiter's captured per-access holds (478 ns read, 142 ns write, 104 ns GRCG store - the capture's times, converted per profile and asserted back as times); the FDC's 20 us recalibrate delay; the OPNA's 7.9872 MHz chip enable, the SSG's cen/16 sample enable and its guest-programmed Timer A/B IRQ period (144 and 2304 chip enables per count); PCM86's behavioral sample strobe across all 8 rates of NP2kai's pcm86rate8 / Xe10 table via its public snd_phase port; the Xe10 I/O class table (the OSD's CPU IO port timing field at Xe10, pc9821_iobus io_timing_xe10), whose per-class times all come from docs/probes/XE10T-XE10.TXT /IO and whose WHOLE I/O instruction - the bus time plus the core CPU's own 8 clk_sys (docs/probes/core/KIT2-CORE-SPEED.TXT) - must be the same REAL TIME at 50 and 100 MHz and within one clk_sys of the capture: the default class (792 ns read / 823 ns write), the EGC named ports 0x006A/0x00A6 (350 read / 318 write), the text GDC 0x0060/0x0062 (414), the graphics GDC 0x00A0/0x00A2 (639), the GRCG tile write 0x007E (318), the 8253 write 0x0077 (823, the default write), the 0x005F read (792) and posted write (1744, the XE10T capture's write period) and the EGC register file 0x04A1 odd / 0x04A0 even (792 / 5990). The iobus's per-access class floor (IO_MIN_HOLD = 4 clk_sys, a deliberate stall reduction against the measured 840 ns machine class) is PRINTED at both clocks and asserted by nothing, because locking in either number would decide a stall-budget question this bench does not own. The MPU-PC98II's MIDI-out serialiser is measured here too: its start bit is the same 32 us at both clocks, which is MIDI's own 31250 baud. The 31 kHz mode (0x09A8 bit 0 set) is covered at both clocks too: the production dot enable with its 31 kHz select high drives a CRTC programmed with the BIOS 31 kHz master SYNC block, and its frame and line periods must be the Xe10's measured 70.0669 Hz / 31.460 kHz (docs/probes/CRT31K.TXT, calibrated) within 3 ppm at 50 and 100 MHz alike. Also covered at both clocks: pc9821_cpu_throttle (8 MHz and 1 MHz cpu_ce rates), pc9821_disk_led (50 ms activity lamp hold), pc9821_input_remap (120 Hz synthetic mouse stepper), pc9821_sdram_phase_ctl (20 ms watchdog revert), pc9821_fdc_log (10 us log timestamps), pc9821_gdc_log (1 ms log timestamps), pc9821_atapi (1 ms log timestamps), pc9821_video_mon (115200 baud UART TX bit timing), and pc9821_mt32pi_link (2 s LCD auto-hide hold).

module tb_pc9821_sysclk_invariance;

  // ==== DUT ====

  localparam integer CLK50_HZ  = 50_000_000;
  localparam integer CLK62_HZ  = 62_500_000;
  localparam integer CLK100_HZ = 100_000_000;
  localparam integer RESET_NS  = 1000;
  localparam integer WINDOW_NS = 99_500_000;

  reg clk50  = 1'b0;
  reg clk62  = 1'b0;
  reg clk100 = 1'b0;
  always #10 clk50  = ~clk50;
  always #8  clk62  = ~clk62;
  always #5  clk100 = ~clk100;

  reg reset  = 1'b1;
  reg sample = 1'b0;
  initial begin
    #RESET_NS reset = 1'b0;
    #WINDOW_NS sample = 1'b1;
  end

  integer errors = 0;

  // ==== CHECKS ====
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  task automatic note(input string message);
    begin
      $display("  %0s", message);
    end
  endtask

  task automatic pcm_rate_chk(input string name, input integer rate_milli_hz,
                              input [31:0] ns50, input [31:0] ns100);
    longint expected_ns, tol_ns;
    begin
      // Each measurement spans 16 sample periods (ns = 16 * 1e12 / rate_milli_hz).
      expected_ns = (64'd16_000_000_000_000 + longint'(rate_milli_hz) / 2) / longint'(rate_milli_hz);
      tol_ns      = (expected_ns / 500) + 64'd200; // 0.2% + 200 ns
      if ((longint'(ns50) - longint'(ns100) > tol_ns) || (longint'(ns100) - longint'(ns50) > tol_ns))
        fail($sformatf("PCM86 %0s 16-sample window is clock-dependent: %0d ns at 50 MHz, %0d ns at 100 MHz",
             name, ns50, ns100));
      if ((longint'(ns50) - expected_ns > tol_ns) || (expected_ns - longint'(ns50) > tol_ns) ||
          (longint'(ns100) - expected_ns > tol_ns) || (expected_ns - longint'(ns100) > tol_ns))
        fail($sformatf("PCM86 %0s 16-sample window is %0d / %0d ns, want %0d ns",
             name, ns50, ns100, expected_ns));
      note($sformatf("PCM86 %0s (16 periods): %0d / %0d ns (reference %0d ns)",
           name, ns50, ns100, expected_ns));
    end
  endtask

  task automatic fclass(input string name, input integer ns50, input integer ns100,
                       input integer capture, input [15:0] min50, input [15:0] min100);
    begin
      if ((ns50 - ns100 > TOL50) || (ns100 - ns50 > TOL50))
        fail($sformatf("the Xe10 %0s class is not a real time: %0d ns at 50 MHz, %0d ns at 100 MHz", name, ns50, ns100));
      if ((ns50 < capture) || (ns50 > capture + TOL50) ||
          (ns100 < capture) || (ns100 > capture + TOL100))
        fail($sformatf("the Xe10 %0s class is %0d / %0d ns, not the capture's %0d ns (+<=1 clk)", name, ns50, ns100, capture));
      note($sformatf("Xe10 %0s: %0d / %0d ns (capture %0d; Fast %0d / %0d clk, NOT asserted)",
           name, ns50, ns100, capture, min50, min100));
    end
  endtask

  // ==== the probed devices, one pair each ====
  wire [15:0] pit_edges_50, pit_edges_100;
  wire [15:0] pitdrv_edges_50, pitdrv_edges_100;
  wire [15:0] pit1_edges_50, pit1_edges_100;
  wire [15:0] pit2_edges_50, pit2_edges_100;
  wire [15:0] cal_ticks_50, cal_ticks_100;
  wire [15:0] cal64_ticks_50, cal64_ticks_100;
  wire [15:0] cal16_ticks_50, cal16_ticks_100;
  wire [15:0] cal0_ticks_50, cal0_ticks_100;
  wire [31:0] cal_per_ns_50, cal_per_ns_100, cal_low_ns_50, cal_low_ns_100;
  wire [31:0] cal64_per_ns_50, cal64_per_ns_100, cal16_first_ns_50, cal16_first_ns_100;
  wire [31:0] cal_1hz_half_50, cal_1hz_half_100, cal_1hz_full_50, cal_1hz_full_100;
  wire [47:0] cal_ser_50, cal_ser_100;
  wire [15:0] cal_ser_n_50, cal_ser_n_100;
  wire [15:0] mouse_irq_50, mouse_irq_100;
  wire [15:0] mouse60_irq_50, mouse60_irq_100;
  wire [15:0] mouse30_irq_50, mouse30_irq_100;
  wire [31:0] mouse_per_50, mouse_per_100, mouse60_per_50, mouse60_per_100;
  wire [31:0] mouse30_per_50, mouse30_per_100;
  wire [31:0] gp_tick_50, gp_tick_100;
  wire [31:0] gp_width_50, gp_width_100;
  wire [31:0] kbd_tx_ns_50, kbd_tx_ns_100, kbd_xfer_ns_50, kbd_xfer_ns_100;
  wire [31:0] kbd_rep_del_ns_50, kbd_rep_del_ns_100, kbd_rep_int_ns_50, kbd_rep_int_ns_100;
  wire [31:0] pcm_r_ns_50  [0:7];
  wire [31:0] pcm_r_ns_100 [0:7];
  wire        pcm_r_done_50, pcm_r_done_100;
  wire [31:0] thr8_ce_50, thr8_ce_100, thr1_ce_50, thr1_ce_100;
  wire [31:0] dled_ns_50, dled_ns_100;
  wire [15:0] remap_togs_50, remap_togs_100;
  wire [31:0] remap_per_ns_50, remap_per_ns_100;
  wire [31:0] sdph_wdog_ns_50, sdph_wdog_ns_100;
  wire [23:0] fdclog_dt_50, fdclog_dt_100;
  wire        fdclog_done_50, fdclog_done_100;
  wire [15:0] gdclog_dt_50, gdclog_dt_100;
  wire        gdclog_done_50, gdclog_done_100;
  wire [15:0] atapilog_dt_50, atapilog_dt_100;
  wire        atapilog_done_50, atapilog_done_100;
  wire [31:0] vmon_lo_ns_50, vmon_lo_ns_100, vmon_hi_ns_50, vmon_hi_ns_100;
  wire [31:0] mt32_hold_ns_50, mt32_hold_ns_100;
  wire [23:0] artic_first_50, artic_last_50, artic_first_100, artic_last_100;
  wire [15:0] cyc_5f_50, cyc_5f_100, cyc_71_50, cyc_71_100;
  wire [15:0] cyc_def_50, cyc_def_100, cyc_def_r_50, cyc_def_r_100, cyc_grcg_w_50, cyc_grcg_w_100;
  wire        done_50, done_100;
  wire [15:0] fcyc_5f_50, fcyc_5f_100, fcyc_71_50, fcyc_71_100;
  wire [15:0] fcyc_def_50, fcyc_def_100, fcyc_def_r_50, fcyc_def_r_100, fcyc_grcg_w_50, fcyc_grcg_w_100;
  wire [15:0] fcyc_egc_r_50, fcyc_egc_r_100, fcyc_egc_w_50, fcyc_egc_w_100;
  wire [15:0] fcyc_gdc1_50, fcyc_gdc1_100, fcyc_gdc2_50, fcyc_gdc2_100;
  wire [15:0] fcyc_pit_w_50, fcyc_pit_w_100, fcyc_5f_r_50, fcyc_5f_r_100;
  wire [15:0] fcyc_egcf_e_50, fcyc_egcf_e_100, fcyc_egcf_o_50, fcyc_egcf_o_100;
  wire        fdone_50, fdone_100;
  wire [15:0] mcyc_egc_r_50, mcyc_egc_r_100, mcyc_egc_w_50, mcyc_egc_w_100;
  wire [15:0] mcyc_gdc1_50, mcyc_gdc1_100, mcyc_gdc2_50, mcyc_gdc2_100;
  wire [15:0] mcyc_pit_w_50, mcyc_pit_w_100, mcyc_5f_r_50, mcyc_5f_r_100;
  wire [15:0] mcyc_egcf_e_50, mcyc_egcf_e_100, mcyc_egcf_o_50, mcyc_egcf_o_100;
  wire [15:0] fdc_recal_50, fdc_recal_100, ffdc_recal_50, ffdc_recal_100;
  wire [31:0] line_ns_50, line_ns_100, frame_ns_50, frame_ns_100;
  wire [15:0] lin_50, lin_100, frm_50, frm_100, de_line_50, de_line_100, hs_w_50, hs_w_100;
  wire        ce_50, ce_100, hs_sys_50, hs_sys_100, vs_sys_50, vs_sys_100;
  wire [31:0] ce_edges_50, ce_edges_100, sys_hs_50, sys_hs_100, sys_vs_50, sys_vs_100;
  wire [15:0] gv_rd_hold_50, gv_rd_hold_100, gv_wr_hold_50, gv_wr_hold_100;
  wire [15:0] gv_gr_hold_50, gv_gr_hold_100;
  wire [31:0] opna_cen_50, opna_cen_100, opna_ssg_50, opna_ssg_100;
  wire [31:0] opna_ta_clk_50, opna_ta_clk_100, opna_tb_clk_50, opna_tb_clk_100;
  wire [31:0] pcm_tick_50, pcm_tick_100, pcm_tick7_50, pcm_tick7_100;

  pit_probe #(.HZ(CLK50_HZ))  pit50  (.clk(clk50),  .reset(reset), .sample(sample), .edges(pit_edges_50));
  pit_probe #(.HZ(CLK100_HZ)) pit100 (.clk(clk100), .reset(reset), .sample(sample), .edges(pit_edges_100));
  pit_probe #(.HZ(CLK50_HZ),  .CTRL(8'h36), .DIVISOR(16'h00F6))
      pitdrv50  (.clk(clk50),  .reset(reset), .sample(sample), .edges(pitdrv_edges_50));
  pit_probe #(.HZ(CLK100_HZ), .CTRL(8'h36), .DIVISOR(16'h00F6))
      pitdrv100 (.clk(clk100), .reset(reset), .sample(sample), .edges(pitdrv_edges_100));
  // ITF beep (BANK4@0x4B2B): control 0x76, divisor 0x04CD = 1229 -> 1999.7 Hz.
  pit_probe #(.HZ(CLK50_HZ),  .CH(1), .CTRL(8'h76), .DIVISOR(16'h04CD))
      pit1_50  (.clk(clk50),  .reset(reset), .sample(sample), .edges(pit1_edges_50));
  pit_probe #(.HZ(CLK100_HZ), .CH(1), .CTRL(8'h76), .DIVISOR(16'h04CD))
      pit1_100 (.clk(clk100), .reset(reset), .sample(sample), .edges(pit1_edges_100));
  pit_probe #(.HZ(CLK50_HZ),  .CH(2), .CTRL(8'hB6), .DIVISOR(16'h0180))
      pit2_50  (.clk(clk50),  .reset(reset), .sample(sample), .edges(pit2_edges_50));
  pit_probe #(.HZ(CLK100_HZ), .CH(2), .CTRL(8'hB6), .DIVISOR(16'h0180))
      pit2_100 (.clk(clk100), .reset(reset), .sample(sample), .edges(pit2_edges_100));

  cal_probe #(.HZ(CLK50_HZ))  cal50  (.clk(clk50),  .reset(reset), .sample(sample),
                                       .ticks(cal_ticks_50), .tick_ns(cal_per_ns_50),
                                       .first_ns(), .low_ns(cal_low_ns_50));
  cal_probe #(.HZ(CLK100_HZ)) cal100 (.clk(clk100), .reset(reset), .sample(sample),
                                       .ticks(cal_ticks_100), .tick_ns(cal_per_ns_100),
                                       .first_ns(), .low_ns(cal_low_ns_100));
  cal_probe #(.HZ(CLK50_HZ),  .TICK_RATE(2'd0)) cal64_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                       .ticks(cal64_ticks_50), .tick_ns(cal64_per_ns_50),
                                       .first_ns(), .low_ns());
  cal_probe #(.HZ(CLK100_HZ), .TICK_RATE(2'd0)) cal64_100 (.clk(clk100), .reset(reset), .sample(sample),
                                       .ticks(cal64_ticks_100), .tick_ns(cal64_per_ns_100),
                                       .first_ns(), .low_ns());
  cal_probe #(.HZ(CLK50_HZ),  .TICK_RATE(2'd3)) cal16_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                       .ticks(cal16_ticks_50), .tick_ns(),
                                       .first_ns(cal16_first_ns_50), .low_ns());
  cal_probe #(.HZ(CLK100_HZ), .TICK_RATE(2'd3)) cal16_100 (.clk(clk100), .reset(reset), .sample(sample),
                                       .ticks(cal16_ticks_100), .tick_ns(),
                                       .first_ns(cal16_first_ns_100), .low_ns());
  cal_probe #(.HZ(CLK50_HZ),  .TICK_RATE(2'd2)) cal0_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                       .ticks(cal0_ticks_50), .tick_ns(), .first_ns(), .low_ns());
  cal_probe #(.HZ(CLK100_HZ), .TICK_RATE(2'd2)) cal0_100 (.clk(clk100), .reset(reset), .sample(sample),
                                       .ticks(cal0_ticks_100), .tick_ns(), .first_ns(), .low_ns());
  // Scaled 1 Hz CDAT wave probe: 3.2 MHz on 50 MHz clk / 6.4 MHz on 100 MHz clk (both divisible by 64)
  // so 1 Hz wave completes in 64 ms (half-second rise at 32 ms) inside the 99.5 ms window.
  cal_1hz_probe #(.HZ(3_200_000)) cal1hz50  (.clk(clk50),  .reset(reset),
                                              .half_ns(cal_1hz_half_50), .full_ns(cal_1hz_full_50));
  cal_1hz_probe #(.HZ(6_400_000)) cal1hz100 (.clk(clk100), .reset(reset),
                                              .half_ns(cal_1hz_half_100), .full_ns(cal_1hz_full_100));
  cal_serial_probe #(.HZ(CLK50_HZ))  calser50  (.clk(clk50),  .reset(reset), .word(cal_ser_50),
                                                .clocks(cal_ser_n_50));
  cal_serial_probe #(.HZ(CLK100_HZ)) calser100 (.clk(clk100), .reset(reset), .word(cal_ser_100),
                                                .clocks(cal_ser_n_100));

  mouse_probe #(.HZ(CLK50_HZ))  mouse50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .irqs(mouse_irq_50), .period(mouse_per_50));
  mouse_probe #(.HZ(CLK100_HZ)) mouse100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .irqs(mouse_irq_100), .period(mouse_per_100));
  // 0xBFDB timing: period = (SYS_CLOCK_HZ/120) << timing (NP2kai io/mouseif.c:344-348).
  mouse_probe #(.HZ(CLK50_HZ),  .TIMING(2'd1)) mouse60_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .irqs(mouse60_irq_50), .period(mouse60_per_50));
  mouse_probe #(.HZ(CLK100_HZ), .TIMING(2'd1)) mouse60_100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .irqs(mouse60_irq_100), .period(mouse60_per_100));
  mouse_probe #(.HZ(CLK50_HZ),  .TIMING(2'd2)) mouse30_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .irqs(mouse30_irq_50), .period(mouse30_per_50));
  mouse_probe #(.HZ(CLK100_HZ), .TIMING(2'd2)) mouse30_100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .irqs(mouse30_irq_100), .period(mouse30_per_100));

  gameport_probe #(.HZ(CLK50_HZ))  gp50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .ticks(gp_tick_50), .axis_ns(gp_width_50));
  gameport_probe #(.HZ(CLK100_HZ)) gp100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .ticks(gp_tick_100), .axis_ns(gp_width_100));

  kbd_probe #(.HZ(CLK50_HZ))  kbd50  (.clk(clk50),  .reset(reset),
                                      .tx_busy_ns(kbd_tx_ns_50), .xfer_ns(kbd_xfer_ns_50));
  kbd_probe #(.HZ(CLK100_HZ)) kbd100 (.clk(clk100), .reset(reset),
                                      .tx_busy_ns(kbd_tx_ns_100), .xfer_ns(kbd_xfer_ns_100));
  // 10x time-scaled typematic probe using unmodified default REPEAT_DELAY/REPEAT_INTERVAL formulas:
  // 50 ms delay + 5 ms interval in sim time = 500 ms / 50 ms real time.
  kbd_repeat_probe #(.HZ(5_000_000),  .SCALE(10)) kbdrep50  (.clk(clk50),  .reset(reset),
                                      .rep_delay_ns(kbd_rep_del_ns_50), .rep_interval_ns(kbd_rep_int_ns_50));
  kbd_repeat_probe #(.HZ(10_000_000), .SCALE(10)) kbdrep100 (.clk(clk100), .reset(reset),
                                      .rep_delay_ns(kbd_rep_del_ns_100), .rep_interval_ns(kbd_rep_int_ns_100));

  iobus_probe #(.HZ(CLK50_HZ))  iobus50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .artic_first(artic_first_50), .artic_last(artic_last_50),
                                          .cyc_5f(cyc_5f_50), .cyc_71(cyc_71_50),
                                          .cyc_default(cyc_def_50), .cyc_def_r(cyc_def_r_50),
                                          .cyc_grcg_w(cyc_grcg_w_50), .done(done_50),
                                          .fdc_recal(fdc_recal_50),
                                          .egc_r(mcyc_egc_r_50), .egc_w(mcyc_egc_w_50),
                                          .gdc1(mcyc_gdc1_50), .gdc2(mcyc_gdc2_50),
                                          .pit_w(mcyc_pit_w_50), .f_5f_r(mcyc_5f_r_50),
                                          .egcf_e(mcyc_egcf_e_50), .egcf_o(mcyc_egcf_o_50));
  iobus_probe #(.HZ(CLK100_HZ)) iobus100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .artic_first(artic_first_100), .artic_last(artic_last_100),
                                          .cyc_5f(cyc_5f_100), .cyc_71(cyc_71_100),
                                          .cyc_default(cyc_def_100), .cyc_def_r(cyc_def_r_100),
                                          .cyc_grcg_w(cyc_grcg_w_100), .done(done_100),
                                          .fdc_recal(fdc_recal_100),
                                          .egc_r(mcyc_egc_r_100), .egc_w(mcyc_egc_w_100),
                                          .gdc1(mcyc_gdc1_100), .gdc2(mcyc_gdc2_100),
                                          .pit_w(mcyc_pit_w_100), .f_5f_r(mcyc_5f_r_100),
                                          .egcf_e(mcyc_egcf_e_100), .egcf_o(mcyc_egcf_o_100));
  iobus_probe #(.HZ(CLK50_HZ),  .XE10(1'b1)) faith50  (.clk(clk50),  .reset(reset), .sample(sample),
                                          .artic_first(fartic_first_50), .artic_last(fartic_last_50),
                                          .cyc_5f(fcyc_5f_50), .cyc_71(fcyc_71_50),
                                          .cyc_default(fcyc_def_50), .cyc_def_r(fcyc_def_r_50),
                                          .cyc_grcg_w(fcyc_grcg_w_50), .done(fdone_50),
                                          .fdc_recal(ffdc_recal_50),
                                          .egc_r(fcyc_egc_r_50), .egc_w(fcyc_egc_w_50),
                                          .gdc1(fcyc_gdc1_50), .gdc2(fcyc_gdc2_50),
                                          .pit_w(fcyc_pit_w_50), .f_5f_r(fcyc_5f_r_50),
                                          .egcf_e(fcyc_egcf_e_50), .egcf_o(fcyc_egcf_o_50));
  iobus_probe #(.HZ(CLK100_HZ), .XE10(1'b1)) faith100 (.clk(clk100), .reset(reset), .sample(sample),
                                          .artic_first(fartic_first_100), .artic_last(fartic_last_100),
                                          .cyc_5f(fcyc_5f_100), .cyc_71(fcyc_71_100),
                                          .cyc_default(fcyc_def_100), .cyc_def_r(fcyc_def_r_100),
                                          .cyc_grcg_w(fcyc_grcg_w_100), .done(fdone_100),
                                          .fdc_recal(ffdc_recal_100),
                                          .egc_r(fcyc_egc_r_100), .egc_w(fcyc_egc_w_100),
                                          .gdc1(fcyc_gdc1_100), .gdc2(fcyc_gdc2_100),
                                          .pit_w(fcyc_pit_w_100), .f_5f_r(fcyc_5f_r_100),
                                          .egcf_e(fcyc_egcf_e_100), .egcf_o(fcyc_egcf_o_100));

  opna_probe #(.HZ(CLK50_HZ))  opna50  (.clk(clk50),  .reset(reset), .sample(sample),
                                        .cen_edges(opna_cen_50), .ssg_edges(opna_ssg_50),
                                        .ta_clk(opna_ta_clk_50), .tb_clk(opna_tb_clk_50));
  opna_probe #(.HZ(CLK100_HZ)) opna100 (.clk(clk100), .reset(reset), .sample(sample),
                                        .cen_edges(opna_cen_100), .ssg_edges(opna_ssg_100),
                                        .ta_clk(opna_ta_clk_100), .tb_clk(opna_tb_clk_100));
  pcm86_probe #(.HZ(CLK50_HZ),  .RATE(3'd0)) pcm_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                        .ticks(pcm_tick_50));
  pcm86_probe #(.HZ(CLK100_HZ), .RATE(3'd0)) pcm_100 (.clk(clk100), .reset(reset), .sample(sample),
                                        .ticks(pcm_tick_100));
  pcm86_probe #(.HZ(CLK50_HZ),  .RATE(3'd7)) pcm7_50  (.clk(clk50),  .reset(reset), .sample(sample),
                                        .ticks(pcm_tick7_50));
  pcm86_probe #(.HZ(CLK100_HZ), .RATE(3'd7)) pcm7_100 (.clk(clk100), .reset(reset), .sample(sample),
                                        .ticks(pcm_tick7_100));
  pcm86_rates_probe #(.HZ(CLK50_HZ))  pcmr_50  (.clk(clk50),  .reset(reset),
                                        .win_ns(pcm_r_ns_50),  .done(pcm_r_done_50));
  pcm86_rates_probe #(.HZ(CLK100_HZ)) pcmr_100 (.clk(clk100), .reset(reset),
                                        .win_ns(pcm_r_ns_100), .done(pcm_r_done_100));

  // Nine additional SYS_CLOCK_HZ-parameterized modules probed behaviorally at 50 MHz vs 100 MHz:
  cpu_throttle_probe #(.HZ(CLK50_HZ),  .SEL(4'd5))  thr8_50  (.clk(clk50),  .reset(reset), .sample(sample), .ce_cnt(thr8_ce_50));
  cpu_throttle_probe #(.HZ(CLK100_HZ), .SEL(4'd5))  thr8_100 (.clk(clk100), .reset(reset), .sample(sample), .ce_cnt(thr8_ce_100));
  cpu_throttle_probe #(.HZ(CLK50_HZ),  .SEL(4'd11)) thr1_50  (.clk(clk50),  .reset(reset), .sample(sample), .ce_cnt(thr1_ce_50));
  cpu_throttle_probe #(.HZ(CLK100_HZ), .SEL(4'd11)) thr1_100 (.clk(clk100), .reset(reset), .sample(sample), .ce_cnt(thr1_ce_100));

  disk_led_probe #(.HZ(CLK50_HZ))  dled50  (.clk(clk50),  .reset(reset), .hold_ns(dled_ns_50));
  disk_led_probe #(.HZ(CLK100_HZ)) dled100 (.clk(clk100), .reset(reset), .hold_ns(dled_ns_100));

  input_remap_probe #(.HZ(CLK50_HZ))  remap50  (.clk(clk50),  .reset(reset), .sample(sample),
                                                .toggles(remap_togs_50), .per_ns(remap_per_ns_50));
  input_remap_probe #(.HZ(CLK100_HZ)) remap100 (.clk(clk100), .reset(reset), .sample(sample),
                                                .toggles(remap_togs_100), .per_ns(remap_per_ns_100));

  sdram_phase_ctl_probe #(.HZ(CLK50_HZ))  sdph50  (.clk(clk50),  .reset(reset), .wdog_ns(sdph_wdog_ns_50));
  sdram_phase_ctl_probe #(.HZ(CLK100_HZ)) sdph100 (.clk(clk100), .reset(reset), .wdog_ns(sdph_wdog_ns_100));

  fdc_log_probe #(.HZ(CLK50_HZ))  fdclog50  (.clk(clk50),  .reset(reset), .dt(fdclog_dt_50),  .done(fdclog_done_50));
  fdc_log_probe #(.HZ(CLK100_HZ)) fdclog100 (.clk(clk100), .reset(reset), .dt(fdclog_dt_100), .done(fdclog_done_100));

  gdc_log_probe #(.HZ(CLK50_HZ))  gdclog50  (.clk(clk50),  .reset(reset), .dt(gdclog_dt_50),  .done(gdclog_done_50));
  gdc_log_probe #(.HZ(CLK100_HZ)) gdclog100 (.clk(clk100), .reset(reset), .dt(gdclog_dt_100), .done(gdclog_done_100));

  atapi_log_probe #(.HZ(CLK50_HZ))  atapilog50  (.clk(clk50),  .reset(reset), .dt(atapilog_dt_50),  .done(atapilog_done_50));
  atapi_log_probe #(.HZ(CLK100_HZ)) atapilog100 (.clk(clk100), .reset(reset), .dt(atapilog_dt_100), .done(atapilog_done_100));

  video_mon_probe #(.HZ(CLK50_HZ))  vmon50  (.clk(clk50),  .reset(reset), .lo_ns(vmon_lo_ns_50),  .hi_ns(vmon_hi_ns_50));
  video_mon_probe #(.HZ(CLK100_HZ)) vmon100 (.clk(clk100), .reset(reset), .lo_ns(vmon_lo_ns_100), .hi_ns(vmon_hi_ns_100));

  // 50x time-scaled mt32pi_link LCD auto-hide probe: 2 * 1 MHz = 40 ms on clk50, 2 * 2 MHz = 40 ms on clk100.
  mt32pi_link_probe #(.HZ(1_000_000)) mt32_50  (.clk_sys(clk50),  .reset(reset), .hold_ns(mt32_hold_ns_50));
  mt32pi_link_probe #(.HZ(2_000_000)) mt32_100 (.clk_sys(clk100), .reset(reset), .hold_ns(mt32_hold_ns_100));

  sys_probe #(.HZ(CLK50_HZ))  sys50  (.clk(clk50),  .reset(reset),
                                      .video_ce(ce_50), .ce_edges(ce_edges_50),
                                      .hs_pulses(sys_hs_50), .vs_pulses(sys_vs_50),
                                      .video_hsync(hs_sys_50), .video_vsync(vs_sys_50),
                                      .gv_rd_hold(gv_rd_hold_50), .gv_wr_hold(gv_wr_hold_50),
                                      .gv_gr_hold(gv_gr_hold_50));
  sys_probe #(.HZ(CLK100_HZ)) sys100 (.clk(clk100), .reset(reset),
                                      .video_ce(ce_100), .ce_edges(ce_edges_100),
                                      .hs_pulses(sys_hs_100), .vs_pulses(sys_vs_100),
                                      .video_hsync(hs_sys_100), .video_vsync(vs_sys_100),
                                      .gv_rd_hold(gv_rd_hold_100), .gv_wr_hold(gv_wr_hold_100),
                                      .gv_gr_hold(gv_gr_hold_100));

  wire [31:0] mpu_bit_ns_50, mpu_bit_ns_100;
  wire [31:0] mpu_hclk_ns_50, mpu_hclk_ns_100;
  mpu_rate_probe #(.HZ(CLK50_HZ))  mpu50  (.clk(clk50),  .reset(reset), .bit_ns(mpu_bit_ns_50),  .hclk_ns(mpu_hclk_ns_50));
  mpu_rate_probe #(.HZ(CLK100_HZ)) mpu100 (.clk(clk100), .reset(reset), .bit_ns(mpu_bit_ns_100), .hclk_ns(mpu_hclk_ns_100));

  // Verify 95 MHz gameport rational accumulator produces exact 1.1 us average via public one-shot
  // discharge (1022 ticks at 104.5 clk/tick = 106,799 clks, vs integer 104/105 off by +-511 clks).
  wire [7:0] gp95_dout;
  wire [5:0] gp95_sw;
  reg        gp95_wr = 1'b0;
  reg        gp95_dout0_q = 1'b0;
  reg  [1:0] gp95_stage = 2'd0;
  reg [31:0] gp95_clks = 32'd0;
  reg [31:0] gp95_axis_clks = 32'd0;
  pc9821_gameport #(.SYS_CLOCK_HZ(32'd95_000_000)) /* time-scaled instance */ gp95 (
      .clk(clk100), .reset(reset),
      .io_wr(gp95_wr), .io_rd(1'b0), .io_dout(gp95_dout),
      .dis(2'b00), .mode(2'b00), .timed(2'b00),
      .dig_1(14'b0001), .dig_2(14'd0), .ana_1(16'd0), .ana_2(16'd0),
      .switch_lines(gp95_sw));
  always @(posedge clk100) begin
    gp95_wr <= 1'b0;
    if (reset) begin
      gp95_dout0_q <= 1'b0; gp95_stage <= 2'd0; gp95_clks <= 32'd0; gp95_axis_clks <= 32'd0;
    end else begin
      gp95_dout0_q <= gp95_dout[0];
      case (gp95_stage)
        // Stage 0: fire first one-shot to phase-align to the 1.1 us tick boundary.
        2'd0: begin gp95_wr <= 1'b1; gp95_stage <= 2'd1; end
        // Stage 1: wait for first one-shot to fall, then immediately fire the measured one-shot.
        2'd1: if (gp95_dout0_q && !gp95_dout[0]) begin
                gp95_wr <= 1'b1; gp95_clks <= 32'd0; gp95_stage <= 2'd2;
              end
        // Stage 2: count exact clocks from the phase-locked trigger until dout[0] falls.
        2'd2: begin
                gp95_clks <= gp95_clks + 32'd1;
                if (gp95_dout0_q && !gp95_dout[0]) begin
                  gp95_axis_clks <= gp95_clks;
                  gp95_stage <= 2'd3;
                end
              end
        default: ;
      endcase
    end
  end

  crtc_probe crtc50  (.clk(clk50),  .reset(reset), .sample(sample), .pixel_ce(ce_50),
                      .lines(lin_50), .frames(frm_50),
                      .de_line(de_line_50), .line_ns(line_ns_50),
                      .frame_ns(frame_ns_50), .hs_width_ns(hs_w_50));
  crtc_probe crtc100 (.clk(clk100), .reset(reset), .sample(sample), .pixel_ce(ce_100),
                      .lines(lin_100), .frames(frm_100),
                      .de_line(de_line_100), .line_ns(line_ns_100),
                      .frame_ns(frame_ns_100), .hs_width_ns(hs_w_100));

  // BIOS 31 kHz master SYNC block: NP2kai bios/bios18.c gdcmastersync[2], measured in docs/probes/CRT31K.TXT.
  // Low clock is 62.5 MHz (> 2 x 25.168 MHz, pc9821_dot_ce non-consecutive pixel_ce contract).
  wire        ce31_62, ce31_100;
  wire [31:0] f31_ns_62, f31_ns_100, l31_ns_62, l31_ns_100;
  wire [15:0] l31_n_62, l31_n_100;
  pc9821_dot_ce #(.SYS_CLOCK_HZ(CLK62_HZ))  dot31_62  (.clk(clk62),  .reset(reset), .c31(1'b1), .ce(ce31_62));
  pc9821_dot_ce #(.SYS_CLOCK_HZ(CLK100_HZ)) dot31_100 (.clk(clk100), .reset(reset), .c31(1'b1), .ce(ce31_100));
  crtc31_probe crtc31_62  (.clk(clk62),  .reset(reset), .sample(sample), .pixel_ce(ce31_62),
                           .frame_ns(f31_ns_62), .line_ns(l31_ns_62), .lines(l31_n_62));
  crtc31_probe crtc31_100 (.clk(clk100), .reset(reset), .sample(sample), .pixel_ce(ce31_100),
                           .frame_ns(f31_ns_100), .line_ns(l31_ns_100), .lines(l31_n_100));

  // ==== checks ====
  integer ns_5f_50, ns_5f_100, ns_71_50, ns_71_100, ns_def_50, ns_def_100;
  // Capture values: docs/probes/XE10T-XE10.TXT /IO `net_ns`.
  integer fns_def_r_50, fns_def_r_100, fns_def_w_50, fns_def_w_100;
  integer fns_grcg_w_50, fns_grcg_w_100, fns_5f_w_50, fns_5f_w_100;
  localparam integer CAP_DEF_R   = 792;
  localparam integer CAP_DEF_W   = 823;
  localparam integer CAP_GRCG_W  = 318;
  // CPU share of an I/O instruction: docs/probes/core/KIT2-CORE-SPEED.TXT (90 MHz).
  localparam integer XE10_CPU_CYC = 8;
  localparam integer CAP_5F_W    = 1744;
  integer artic_d_50, artic_d_100;
  integer opna_ta_ns_50, opna_ta_ns_100, opna_tb_ns_50, opna_tb_ns_100;
  integer gv_rd_ns_50, gv_rd_ns_100, gv_wr_ns_50, gv_wr_ns_100, gv_gr_ns_50, gv_gr_ns_100;
  integer fdc_recal_ns_50, fdc_recal_ns_100;
  integer fns_egc_r_50, fns_egc_r_100, fns_egc_w_50, fns_egc_w_100;
  integer fns_gdc1_50, fns_gdc1_100, fns_gdc2_50, fns_gdc2_100;
  integer fns_pit_w_50, fns_pit_w_100, fns_5f_r_50, fns_5f_r_100;
  integer fns_egcf_e_50, fns_egcf_e_100, fns_egcf_o_50, fns_egcf_o_100;
  localparam integer TOL50  = 20;
  localparam integer TOL100 = 10;
  // PIT ch0 100 Hz: divisor 0x6000 at 2.4576 MHz (NP2kai PCBASECLOCK25 2457600; docs/probes/XE10T-XE10.TXT CAL).
  localparam integer PIT_EXPECTED    = 9;
  localparam integer PITDRV_EXPECTED = 994;
  // Calendar serial read: uPD4993A protocol, BANK7@0x5DA2, NP2kai io/upd4990.c:24-49,81-90.
  localparam integer CAL_EXPECTED    = 3;
  // Mouse IRQ13 120 Hz: NP2kai io/mouseif.c:346; MAME pc9801.cpp:1663-1668.
  localparam integer MOUSE_EXPECTED  = 11;
  localparam integer GP_EXPECTED     = 90454;
  // ARTIC 307200 Hz: qemu-pc98 hw/misc/pc98-sys.c:64 TIMESTAMP_HZ.
  localparam integer ARTIC_EXPECTED  = 30566;
  localparam integer PIXEL_HZ        = 21_052_600;
  localparam integer LINE_NS         = 40_280;
  localparam integer FRAME_NS        = 17_723_227;
  localparam integer HS_WIDTH_NS     = 3_040;      // MAME upd7220.cpp:1243 `m_hs = (m_pr[3] & 0x1f) + 1`
  localparam integer DE_LINE         = 640;
  localparam integer LINES_EXPECTED  = 2470;
  // docs/probes/CRT31K.TXT `RUN frames=70 ticks=306930`.
  localparam integer F31_NS          = 14_272_074;
  localparam integer L31_NS          = 317_864;
  localparam integer FRAMES_EXPECTED = 5;
  localparam integer CE_EXPECTED     = 2_094_734;
  localparam integer PIT1_EXPECTED   = 199;
  localparam integer PIT2_EXPECTED   = 637;
  localparam integer CAL64_EXPECTED  = 6;
  localparam integer CAL16_EXPECTED  = 1;
  // Typematic defaults: NP2kai.
  localparam integer KBD_REP_DEL_NS  = 500_000_000;
  localparam integer KBD_REP_INT_NS  = 50_000_000;
  localparam integer MOUSE60_EXPECTED = 5;
  localparam integer MOUSE30_EXPECTED = 2;
  localparam integer GP_AXIS_NS      = 1_124_200;
  localparam integer GP_TOL_NS       = 2_200;
  // docs/probes/GFX2.TXT / GFXB.TXT.
  localparam integer CAP_GV_RD       = 478;
  localparam integer CAP_GV_WR       = 142;
  localparam integer CAP_GV_GR       = 104;
  localparam integer OPNA_CEN_EXPECTED = 794_726;
  localparam integer OPNA_SSG_EXPECTED = 49_670;
  localparam integer OPNA_TA_PERIOD_NS = 1_153_846;
  localparam integer OPNA_TB_PERIOD_NS = 4_615_385;
  // NP2kai pcm86rate8 table.
  localparam integer PCM0_EXPECTED   = 4_388;
  localparam integer PCM7_EXPECTED   = 411;
  // docs/probes/XE10T-XE10.TXT /IO net_ns.
  localparam integer CAP_EGC_R       = 350;
  localparam integer CAP_EGC_W       = 318;
  localparam integer CAP_GDC1        = 414;
  localparam integer CAP_GDC2        = 639;
  localparam integer CAP_PIT_W       = 823;
  localparam integer CAP_5F_R        = 792;
  localparam integer CAP_EGCF_E      = 5_990;
  localparam integer CAP_EGCF_O      = 792;
  localparam [47:0] CAL_SER_PAYLOAD = 48'h26_95_12_12_34_56;

  initial begin
    wait (sample);
    wait (done_50 && done_100 && fdone_50 && fdone_100);
    @(posedge clk100);
    #100;

    if (pit_edges_50 !== pit_edges_100)
      fail($sformatf("PIT ch0 tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", pit_edges_50, pit_edges_100));
    if (pit_edges_50 !== 16'(PIT_EXPECTED))
      fail($sformatf("PIT ch0 tick count %0d over 99.5 ms is not the reference 100 Hz (%0d)", pit_edges_50, PIT_EXPECTED));
    note($sformatf("PIT ch0: %0d ticks / 99.5 ms at both clocks (2.4576 MHz / 0x6000 = 100 Hz)", pit_edges_50));

    if (pitdrv_edges_50 !== pitdrv_edges_100)
      fail($sformatf("PIT ch0 (driver program 0x00F6) tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz",
           pitdrv_edges_50, pitdrv_edges_100));
    if ((pitdrv_edges_50 > 16'(PITDRV_EXPECTED + 3)) || (pitdrv_edges_50 < 16'(PITDRV_EXPECTED - 3)))
      fail($sformatf("PIT ch0 (driver program 0x00F6) tick count %0d over 99.5 ms is not the reference 9990.24 Hz (%0d)",
           pitdrv_edges_50, PITDRV_EXPECTED));
    note($sformatf("PIT ch0 (sound-driver program): %0d ticks / 99.5 ms at both clocks (2.4576 MHz / 0x00F6 = 9990.24 Hz)",
         pitdrv_edges_50));

    if (cal_ticks_50 !== cal_ticks_100)
      fail($sformatf("calendar tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", cal_ticks_50, cal_ticks_100));
    if (cal_ticks_50 !== 16'(CAL_EXPECTED))
      fail($sformatf("calendar tick count %0d over 99.5 ms is not the reference 1/32 s (%0d)", cal_ticks_50, CAL_EXPECTED));
    if ((cal_per_ns_50 > 32'd31_250_500) || (cal_per_ns_50 < 32'd31_249_500) ||
        (cal_per_ns_100 > 32'd31_250_500) || (cal_per_ns_100 < 32'd31_249_500))
      fail($sformatf("calendar 1/32 s measured period is %0d / %0d ns, want 31250000 ns", cal_per_ns_50, cal_per_ns_100));
    if ((cal_low_ns_50 > 32'd1940) || (cal_low_ns_50 < 32'd1840) ||
        (cal_low_ns_100 > 32'd1940) || (cal_low_ns_100 < 32'd1840))
      fail($sformatf("calendar IRQ low pulse is %0d / %0d ns, want ~1889 ns", cal_low_ns_50, cal_low_ns_100));
    if ((cal_1hz_half_50 > 32'd32_002_000) || (cal_1hz_half_50 < 32'd31_998_000) ||
        (cal_1hz_half_100 > 32'd32_002_000) || (cal_1hz_half_100 < 32'd31_998_000) ||
        (cal_1hz_full_50 > 32'd64_002_000) || (cal_1hz_full_50 < 32'd63_998_000) ||
        (cal_1hz_full_100 > 32'd64_002_000) || (cal_1hz_full_100 < 32'd63_998_000))
      fail($sformatf("calendar 1 Hz CDAT wave (scaled to 64 ms) is half=%0d/%0d ns full=%0d/%0d ns, want 32/64 ms",
           cal_1hz_half_50, cal_1hz_half_100, cal_1hz_full_50, cal_1hz_full_100));
    note($sformatf("calendar: %0d ticks / 99.5 ms, 1/32 s period %0d / %0d ns, low %0d / %0d ns; scaled 1 Hz wave %0d / %0d ns",
         cal_ticks_50, cal_per_ns_50, cal_per_ns_100, cal_low_ns_50, cal_low_ns_100, cal_1hz_full_50, cal_1hz_full_100));

    if (mouse_irq_50 !== mouse_irq_100)
      fail($sformatf("mouse IRQ13 count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", mouse_irq_50, mouse_irq_100));
    if (mouse_irq_50 !== 16'(MOUSE_EXPECTED))
      fail($sformatf("mouse IRQ13 count %0d over 99.5 ms is not the reference 120 Hz (%0d)", mouse_irq_50, MOUSE_EXPECTED));
    note($sformatf("mouse IRQ13: %0d pulses / 99.5 ms at both clocks (120 Hz)", mouse_irq_50));

    if ((gp_tick_50 > gp_tick_100 + 32'd2) || (gp_tick_100 > gp_tick_50 + 32'd2))
      fail($sformatf("gameport 1.1 us one-shot count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", gp_tick_50, gp_tick_100));
    if ((gp_tick_50 > 32'd90) || (gp_tick_50 < 32'd86))
      fail($sformatf("gameport repeated one-shot count %0d over 99.5 ms is not ~88 (99.5 ms / 1.1242 ms)", gp_tick_50));
    note($sformatf("gameport: %0d / %0d full 1022-tick one-shots over 99.5 ms (1.1 us tick)", gp_tick_50, gp_tick_100));

    artic_d_50  = artic_last_50  - artic_first_50;
    artic_d_100 = artic_last_100 - artic_first_100;
    if ((artic_d_50 > artic_d_100 + 2) || (artic_d_100 > artic_d_50 + 2))
      fail($sformatf("ARTIC count is clock-dependent: %0d ticks at 50 MHz, %0d at 100 MHz over 99.5 ms", artic_d_50, artic_d_100));
    if ((artic_d_50 > ARTIC_EXPECTED + 4) || (artic_d_50 < ARTIC_EXPECTED - 4))
      fail($sformatf("ARTIC count %0d over 99.5 ms is not the reference 307200 Hz (%0d)", artic_d_50, ARTIC_EXPECTED));
    note($sformatf("ARTIC: %0d / %0d ticks over 99.5 ms (307200 Hz reference %0d); raw %06h->%06h and %06h->%06h",
         artic_d_50, artic_d_100, ARTIC_EXPECTED,
         artic_first_50, artic_last_50, artic_first_100, artic_last_100));

    // docs/probes/XE10T-XE10.TXT /IO W8_005F: the posted write holds the next access 1744 ns.
    ns_5f_50   = (cyc_5f_50  - 16'd6) * 1000 / (CLK50_HZ  / 1_000_000);
    ns_5f_100  = (cyc_5f_100 - 16'd6) * 1000 / (CLK100_HZ / 1_000_000);
    ns_71_50   = cyc_71_50   * 1000 / (CLK50_HZ  / 1_000_000);
    ns_71_100  = cyc_71_100  * 1000 / (CLK100_HZ / 1_000_000);
    ns_def_50  = cyc_def_50  * 1000 / (CLK50_HZ  / 1_000_000);
    ns_def_100 = cyc_def_100 * 1000 / (CLK100_HZ / 1_000_000);
    if ((ns_5f_50 < CAP_5F_W) || (ns_5f_50 > CAP_5F_W + 1000 / (CLK50_HZ / 1_000_000)) ||
        (ns_5f_100 < CAP_5F_W) || (ns_5f_100 > CAP_5F_W + 1000 / (CLK100_HZ / 1_000_000)))
      fail($sformatf("the min profile's posted 0x005F WRITE is not the machine's %0d ns at both clocks: %0d ns / %0d ns", CAP_5F_W, ns_5f_50, ns_5f_100));
    if ((ns_71_50 < 407) || (ns_71_100 < 407))
      fail($sformatf("an 8253 port access does not outlast one 2.4576 MHz PIT tick (406.9 ns): %0d ns / %0d ns", ns_71_50, ns_71_100));
    note($sformatf("I/O waits: 0x5F %0d / %0d ns, 8253 %0d / %0d ns", ns_5f_50, ns_5f_100, ns_71_50, ns_71_100));

    // Class times: docs/probes/XE10T-XE10.TXT.
    fns_def_r_50   = (fcyc_def_r_50   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_def_r_100  = (fcyc_def_r_100  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_def_w_50   = (fcyc_def_50     - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_def_w_100  = (fcyc_def_100    - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_grcg_w_50  = (fcyc_grcg_w_50  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_grcg_w_100 = (fcyc_grcg_w_100 - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_5f_w_50    = (fcyc_5f_50      - 16'd6) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_5f_w_100   = (fcyc_5f_100     - 16'd6) * 1000 / (CLK100_HZ / 1_000_000);
    if ((fns_def_r_50 - fns_def_r_100 > TOL50) || (fns_def_r_100 - fns_def_r_50 > TOL50))
      fail($sformatf("the Xe10 default-class READ is not a real time: %0d ns at 50 MHz, %0d ns at 100 MHz", fns_def_r_50, fns_def_r_100));
    if ((fns_def_r_50 < CAP_DEF_R) || (fns_def_r_50 > CAP_DEF_R + TOL50) ||
        (fns_def_r_100 < CAP_DEF_R) || (fns_def_r_100 > CAP_DEF_R + TOL100))
      fail($sformatf("the Xe10 default-class READ is %0d / %0d ns, not the capture's %0d ns (+<=1 clk)", fns_def_r_50, fns_def_r_100, CAP_DEF_R));
    if ((fns_def_w_50 - fns_def_w_100 > TOL50) || (fns_def_w_100 - fns_def_w_50 > TOL50))
      fail($sformatf("the Xe10 default-class WRITE is not a real time: %0d ns at 50 MHz, %0d ns at 100 MHz", fns_def_w_50, fns_def_w_100));
    if ((fns_def_w_50 < CAP_DEF_W) || (fns_def_w_50 > CAP_DEF_W + TOL50) ||
        (fns_def_w_100 < CAP_DEF_W) || (fns_def_w_100 > CAP_DEF_W + TOL100))
      fail($sformatf("the Xe10 default-class WRITE is %0d / %0d ns, not the capture's %0d ns (+<=1 clk)", fns_def_w_50, fns_def_w_100, CAP_DEF_W));
    if ((fns_grcg_w_50 - fns_grcg_w_100 > TOL50) || (fns_grcg_w_100 - fns_grcg_w_50 > TOL50))
      fail($sformatf("the Xe10 0x007E GRCG write is not a real time: %0d ns at 50 MHz, %0d ns at 100 MHz", fns_grcg_w_50, fns_grcg_w_100));
    if ((fns_grcg_w_50 < CAP_GRCG_W) || (fns_grcg_w_50 > CAP_GRCG_W + TOL50) ||
        (fns_grcg_w_100 < CAP_GRCG_W) || (fns_grcg_w_100 > CAP_GRCG_W + TOL100))
      fail($sformatf("the Xe10 0x007E GRCG write is %0d / %0d ns, not the capture's %0d ns (+<=1 clk)", fns_grcg_w_50, fns_grcg_w_100, CAP_GRCG_W));
    if ((fns_5f_w_50 - fns_5f_w_100 > TOL50) || (fns_5f_w_100 - fns_5f_w_50 > TOL50))
      fail($sformatf("the Xe10 0x005F WRITE is not a real time: %0d ns at 50 MHz, %0d ns at 100 MHz", fns_5f_w_50, fns_5f_w_100));
    if ((fns_5f_w_50 < CAP_5F_W) || (fns_5f_w_50 > CAP_5F_W + TOL50) ||
        (fns_5f_w_100 < CAP_5F_W) || (fns_5f_w_100 > CAP_5F_W + TOL100))
      fail($sformatf("the Xe10 posted 0x005F WRITE is %0d / %0d ns, not the capture's %0d ns (+<=1 clk)", fns_5f_w_50, fns_5f_w_100, CAP_5F_W));
    if (fns_def_w_50 <= fns_def_r_50)
      fail($sformatf("the capture prices the default class per direction (read %0d / write %0d ns); the Xe10 table lost the split: %0d / %0d ns", CAP_DEF_R, CAP_DEF_W, fns_def_r_50, fns_def_w_50));
    note($sformatf("Xe10 I/O classes: default R %0d / %0d ns (capture %0d), default W %0d / %0d ns (capture %0d), 0x7E W %0d / %0d ns (capture %0d), 0x5F W %0d / %0d ns (capture %0d)",
         fns_def_r_50, fns_def_r_100, CAP_DEF_R, fns_def_w_50, fns_def_w_100, CAP_DEF_W,
         fns_grcg_w_50, fns_grcg_w_100, CAP_GRCG_W, fns_5f_w_50, fns_5f_w_100, CAP_5F_W));

    if (lin_50 !== lin_100)
      fail($sformatf("CRTC line count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz over 99.5 ms", lin_50, lin_100));
    if ((lin_50 > LINES_EXPECTED + 1) || (lin_50 < LINES_EXPECTED - 1))
      fail($sformatf("CRTC line count %0d over 99.5 ms is not the SYNC block's %0d (848 dots / 21.0526 MHz)", lin_50, LINES_EXPECTED));
    if (frm_50 !== frm_100)
      fail($sformatf("CRTC frame count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz over 99.5 ms", frm_50, frm_100));
    if (frm_50 !== FRAMES_EXPECTED)
      fail($sformatf("CRTC frame count %0d over 99.5 ms is not the SYNC block's %0d (848 x 440 dots)", frm_50, FRAMES_EXPECTED));
    if (de_line_50 !== DE_LINE || de_line_100 !== DE_LINE)
      fail($sformatf("the CRTC's active width is %0d / %0d dots, not the block's %0d (cr = 80 characters)", de_line_50, de_line_100, DE_LINE));
    if ((line_ns_50 > LINE_NS + 100) || (line_ns_50 < LINE_NS - 100))
      fail($sformatf("the CRTC's line period is %0d ns, not the block's %0d (848 dots / 21.0526 MHz)", line_ns_50, LINE_NS));
    if ((line_ns_100 > LINE_NS + 100) || (line_ns_100 < LINE_NS - 100))
      fail($sformatf("the CRTC's line period at 100 MHz is %0d ns, not the block's %0d (848 dots / 21.0526 MHz)", line_ns_100, LINE_NS));
    if ((line_ns_50 > line_ns_100 + 30) || (line_ns_100 > line_ns_50 + 30))
      fail($sformatf("the CRTC's line period is not clock-invariant: %0d ns at 50 MHz, %0d ns at 100 MHz", line_ns_50, line_ns_100));
    if ((frame_ns_50 > FRAME_NS + 50_000) || (frame_ns_50 < FRAME_NS - 50_000))
      fail($sformatf("the CRTC's frame period is %0d ns, not the block's %0d (848 x 440 dots / 21.0526 MHz)", frame_ns_50, FRAME_NS));
    if ((frame_ns_100 > FRAME_NS + 50_000) || (frame_ns_100 < FRAME_NS - 50_000))
      fail($sformatf("the CRTC's frame period at 100 MHz is %0d ns, not the block's %0d (848 x 440 dots / 21.0526 MHz)", frame_ns_100, FRAME_NS));
    if ((frame_ns_50 > frame_ns_100 + 1_000) || (frame_ns_100 > frame_ns_50 + 1_000))
      fail($sformatf("the CRTC's frame period is not clock-invariant: %0d ns at 50 MHz, %0d ns at 100 MHz", frame_ns_50, frame_ns_100));
    if ((hs_w_50 > HS_WIDTH_NS + 100) || (hs_w_50 < HS_WIDTH_NS - 100))
      fail($sformatf("the CRTC's hsync pulse is %0d ns wide, not the block's %0d (hs = 7 => 64 dots)", hs_w_50, HS_WIDTH_NS));
    if ((hs_w_100 > HS_WIDTH_NS + 100) || (hs_w_100 < HS_WIDTH_NS - 100))
      fail($sformatf("the CRTC's hsync pulse at 100 MHz is %0d ns wide, not the block's %0d (hs = 7 => 64 dots)", hs_w_100, HS_WIDTH_NS));
    note($sformatf("crtc raster: %0d lines / %0d frames over 99.5 ms, active %0d dots/line, line %0d / %0d ns, frame %0d / %0d ns, hsync %0d / %0d ns",
         lin_50, frm_50, de_line_50, line_ns_50, line_ns_100, frame_ns_50, frame_ns_100, hs_w_50, hs_w_100));

    // docs/probes/CRT31K.TXT: 70.0669 Hz frame = 14 272 074 ns, 31 460.04 Hz line = 31 786.4 ns.
    if ((f31_ns_62 > F31_NS + 43) || (f31_ns_62 < F31_NS - 43) || (f31_ns_100 > F31_NS + 43) || (f31_ns_100 < F31_NS - 43))
      fail($sformatf("the 31 kHz frame is %0d / %0d ns at 62.5 / 100 MHz, not the capture's %0d ns (70.0669 Hz, within 3 ppm)", f31_ns_62, f31_ns_100, F31_NS));
    if ((l31_ns_62 > L31_NS + 1) || (l31_ns_62 < L31_NS - 1) || (l31_ns_100 > L31_NS + 1) || (l31_ns_100 < L31_NS - 1))
      fail($sformatf("the 31 kHz line is %0d / %0d (x 0.1 ns) at 62.5 / 100 MHz, not the capture's %0d (31.460 kHz)", l31_ns_62, l31_ns_100, L31_NS));
    if ((f31_ns_62 > f31_ns_100 + 20) || (f31_ns_100 > f31_ns_62 + 20) || (l31_n_62 != l31_n_100))
      fail($sformatf("the 31 kHz raster is clock-dependent: frame %0d / %0d ns, %0d / %0d lines", f31_ns_62, f31_ns_100, l31_n_62, l31_n_100));
    note($sformatf("31 kHz raster: frame %0d / %0d ns (capture %0d), line %0d / %0d x 0.1 ns (capture %0d), %0d / %0d lines in three frames",
         f31_ns_62, f31_ns_100, F31_NS, l31_ns_62, l31_ns_100, L31_NS, l31_n_62, l31_n_100));
    note($sformatf("I/O class floor (NOT asserted): one default-class access is %0d ns at 50 MHz and %0d ns at 100 MHz; the machine's measured default class is 840 ns",
         ns_def_50, ns_def_100));

    if (pit1_edges_50 !== pit1_edges_100)
      fail($sformatf("PIT ch1 tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", pit1_edges_50, pit1_edges_100));
    if ((pit1_edges_50 > 16'(PIT1_EXPECTED + 3)) || (pit1_edges_50 < 16'(PIT1_EXPECTED - 3)))
      fail($sformatf("PIT ch1 (the beeper's 0x04CD program) tick count %0d over 99.5 ms is not the reference 1999.7 Hz (%0d)", pit1_edges_50, PIT1_EXPECTED));
    note($sformatf("PIT ch1 (beeper tone): %0d ticks / 99.5 ms at both clocks (2.4576 MHz / 0x04CD = 1999.7 Hz)", pit1_edges_50));
    if (pit2_edges_50 !== pit2_edges_100)
      fail($sformatf("PIT ch2 tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", pit2_edges_50, pit2_edges_100));
    if ((pit2_edges_50 > 16'(PIT2_EXPECTED + 3)) || (pit2_edges_50 < 16'(PIT2_EXPECTED - 3)))
      fail($sformatf("PIT ch2 (RS-232C clock, divisor 0x0180) tick count %0d over 99.5 ms is not 2.4576 MHz / 0x0180 = 6400 Hz (%0d)", pit2_edges_50, PIT2_EXPECTED));
    note($sformatf("PIT ch2 (RS-232C clock): %0d ticks / 99.5 ms at both clocks (2.4576 MHz / 0x0180 = 6400 Hz)", pit2_edges_50));

    if (cal64_ticks_50 !== cal64_ticks_100)
      fail($sformatf("calendar 1/64 s tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", cal64_ticks_50, cal64_ticks_100));
    if ((cal64_ticks_50 > 16'(CAL64_EXPECTED + 1)) || (cal64_ticks_50 < 16'(CAL64_EXPECTED - 1)))
      fail($sformatf("calendar 1/64 s tick count %0d over 99.5 ms is not the register's 1/64 s (%0d)", cal64_ticks_50, CAL64_EXPECTED));
    if ((cal64_per_ns_50 > 32'd15_625_500) || (cal64_per_ns_50 < 32'd15_624_500) ||
        (cal64_per_ns_100 > 32'd15_625_500) || (cal64_per_ns_100 < 32'd15_624_500))
      fail($sformatf("calendar 1/64 s measured period is %0d / %0d ns, want 15625000 ns", cal64_per_ns_50, cal64_per_ns_100));
    if (cal16_ticks_50 !== cal16_ticks_100)
      fail($sformatf("calendar 1/16 s tick count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", cal16_ticks_50, cal16_ticks_100));
    if ((cal16_ticks_50 > 16'(CAL16_EXPECTED + 1)) || (cal16_ticks_50 < 16'(CAL16_EXPECTED - 1)))
      fail($sformatf("calendar 1/16 s tick count %0d over 99.5 ms is not the register's 1/16 s (%0d)", cal16_ticks_50, CAL16_EXPECTED));
    if ((cal16_first_ns_50 > 32'd62_505_000) || (cal16_first_ns_50 < 32'd62_495_000) ||
        (cal16_first_ns_100 > 32'd62_505_000) || (cal16_first_ns_100 < 32'd62_495_000))
      fail($sformatf("calendar 1/16 s first tick arrived at %0d / %0d ns, want 62500000 ns", cal16_first_ns_50, cal16_first_ns_100));
    // 0x128 rate 2 is off: NP2kai upd4990_o128 `case 2: uPD4990HRT.hrtimerdiv = 0; uPD4990HRT.hrtimerclock = 0;`.
    if (cal0_ticks_50 !== 16'd0 || cal0_ticks_100 !== 16'd0)
      fail($sformatf("calendar rate 2 (off) raised %0d / %0d ticks over 99.5 ms, want none", cal0_ticks_50, cal0_ticks_100));
    note($sformatf("calendar rates: 1/64 s %0d / %0d ticks (%0d / %0d ns), 1/16 s %0d / %0d ticks (1st at %0d / %0d ns)",
         cal64_ticks_50, cal64_ticks_100, cal64_per_ns_50, cal64_per_ns_100,
         cal16_ticks_50, cal16_ticks_100, cal16_first_ns_50, cal16_first_ns_100));

    // Behavioral keyboard timing: TxRDY busy (~33.8 us), byte pacing (~781.25 us), and typematic (500 ms / 50 ms).
    if ((kbd_tx_ns_50 > 32'd34_500) || (kbd_tx_ns_50 < 32'd33_000) ||
        (kbd_tx_ns_100 > 32'd34_500) || (kbd_tx_ns_100 < 32'd33_000) ||
        (kbd_tx_ns_50 > kbd_tx_ns_100 + 32'd200) || (kbd_tx_ns_100 > kbd_tx_ns_50 + 32'd200))
      fail($sformatf("kbd TxRDY busy time is %0d / %0d ns, want ~33784 ns (1/29600 s)", kbd_tx_ns_50, kbd_tx_ns_100));
    if ((kbd_xfer_ns_50 > 32'd785_000) || (kbd_xfer_ns_50 < 32'd778_000) ||
        (kbd_xfer_ns_100 > 32'd785_000) || (kbd_xfer_ns_100 < 32'd778_000) ||
        (kbd_xfer_ns_50 > kbd_xfer_ns_100 + 32'd2000) || (kbd_xfer_ns_100 > kbd_xfer_ns_50 + 32'd2000))
      fail($sformatf("kbd byte pacing is %0d / %0d ns, want ~781250 ns (1/1280 s)", kbd_xfer_ns_50, kbd_xfer_ns_100));
    if ((kbd_rep_del_ns_50 > 32'(KBD_REP_DEL_NS + 50_000)) || (kbd_rep_del_ns_50 < 32'(KBD_REP_DEL_NS - 50_000)) ||
        (kbd_rep_del_ns_100 > 32'(KBD_REP_DEL_NS + 50_000)) || (kbd_rep_del_ns_100 < 32'(KBD_REP_DEL_NS - 50_000)))
      fail($sformatf("kbd typematic delay (behavioral) is %0d / %0d ns, not NP2kai's 500 ms (%0d ns)", kbd_rep_del_ns_50, kbd_rep_del_ns_100, KBD_REP_DEL_NS));
    if ((kbd_rep_int_ns_50 > 32'(KBD_REP_INT_NS + 50_000)) || (kbd_rep_int_ns_50 < 32'(KBD_REP_INT_NS - 50_000)) ||
        (kbd_rep_int_ns_100 > 32'(KBD_REP_INT_NS + 50_000)) || (kbd_rep_int_ns_100 < 32'(KBD_REP_INT_NS - 50_000)))
      fail($sformatf("kbd typematic interval (behavioral) is %0d / %0d ns, not NP2kai's 50 ms (%0d ns)", kbd_rep_int_ns_50, kbd_rep_int_ns_100, KBD_REP_INT_NS));
    if ((kbd_rep_del_ns_50 > kbd_rep_del_ns_100 + 32'd50_000) || (kbd_rep_del_ns_100 > kbd_rep_del_ns_50 + 32'd50_000) ||
        (kbd_rep_int_ns_50 > kbd_rep_int_ns_100 + 32'd50_000) || (kbd_rep_int_ns_100 > kbd_rep_int_ns_50 + 32'd50_000))
      fail($sformatf("kbd typematic windows are not clock-invariant: %0d / %0d ns (delay), %0d / %0d ns (interval)",
           kbd_rep_del_ns_50, kbd_rep_del_ns_100, kbd_rep_int_ns_50, kbd_rep_int_ns_100));
    note($sformatf("kbd behavioral: tx_busy %0d / %0d ns, xfer %0d / %0d ns, typematic delay %0d / %0d ns, interval %0d / %0d ns",
         kbd_tx_ns_50, kbd_tx_ns_100, kbd_xfer_ns_50, kbd_xfer_ns_100,
         kbd_rep_del_ns_50, kbd_rep_del_ns_100, kbd_rep_int_ns_50, kbd_rep_int_ns_100));

    if (cal_ser_n_50 !== 16'd48 || cal_ser_n_100 !== 16'd48)
      fail($sformatf("the calendar serial read clocked %0d / %0d bits, not 48", cal_ser_n_50, cal_ser_n_100));
    if (cal_ser_50 !== CAL_SER_PAYLOAD)
      fail($sformatf("calendar CDAT payload is %012h, not the loaded date %012h", cal_ser_50, CAL_SER_PAYLOAD));
    if (cal_ser_100 !== CAL_SER_PAYLOAD)
      fail($sformatf("calendar CDAT payload at 100 MHz is %012h, not the loaded date %012h (the serial path is not the guest's clock)", cal_ser_100, CAL_SER_PAYLOAD));
    note($sformatf("calendar CDAT serial read: %012h at both clocks from one wall-clock schedule (48 bits, guest-clocked)", cal_ser_50));

    if (mouse_irq_50 !== mouse_irq_100)
      fail($sformatf("mouse IRQ13 (timing 0) count is clock-dependent: %0d / %0d", mouse_irq_50, mouse_irq_100));
    if (mouse_per_50 !== 32'(CLK50_HZ / 120) || mouse_per_100 !== 32'(CLK100_HZ / 120))
      fail($sformatf("mouse timing-0 period is %0d / %0d clk, not SYS_CLOCK_HZ/120", mouse_per_50, mouse_per_100));
    if (mouse60_irq_50 !== mouse60_irq_100)
      fail($sformatf("mouse IRQ13 (timing 1, 60 Hz) count is clock-dependent: %0d / %0d", mouse60_irq_50, mouse60_irq_100));
    if ((mouse60_per_50 !== 32'(2 * (CLK50_HZ / 120))) || (mouse60_per_100 !== 32'(2 * (CLK100_HZ / 120))))
      fail($sformatf("mouse timing-1 period is %0d / %0d clk, not (SYS_CLOCK_HZ/120)<<1", mouse60_per_50, mouse60_per_100));
    if ((mouse60_irq_50 > 16'(MOUSE60_EXPECTED + 1)) || (mouse60_irq_50 < 16'(MOUSE60_EXPECTED - 1)))
      fail($sformatf("mouse timing-1 count %0d over 99.5 ms is not the reference 60 Hz (%0d)", mouse60_irq_50, MOUSE60_EXPECTED));
    if (mouse30_irq_50 !== mouse30_irq_100)
      fail($sformatf("mouse IRQ13 (timing 2, 30 Hz) count is clock-dependent: %0d / %0d", mouse30_irq_50, mouse30_irq_100));
    if ((mouse30_per_50 !== 32'(4 * (CLK50_HZ / 120))) || (mouse30_per_100 !== 32'(4 * (CLK100_HZ / 120))))
      fail($sformatf("mouse timing-2 period is %0d / %0d clk, not (SYS_CLOCK_HZ/120)<<2", mouse30_per_50, mouse30_per_100));
    if ((mouse30_irq_50 > 16'(MOUSE30_EXPECTED + 1)) || (mouse30_irq_50 < 16'(MOUSE30_EXPECTED - 1)))
      fail($sformatf("mouse timing-2 count %0d over 99.5 ms is not the reference 30 Hz (%0d)", mouse30_irq_50, MOUSE30_EXPECTED));
    note($sformatf("mouse IRQ13: timing 0 %0d, timing 1 %0d, timing 2 %0d pulses / 99.5 ms at both clocks (120/60/30 Hz)",
         mouse_irq_50, mouse60_irq_50, mouse30_irq_50));

    if ((gp_width_50 > GP_AXIS_NS + GP_TOL_NS) || (gp_width_50 < GP_AXIS_NS - GP_TOL_NS))
      fail($sformatf("gameport axis pulse is %0d ns, not the formula's 1022 x 1.1 us = %0d ns", gp_width_50, GP_AXIS_NS));
    if ((gp_width_50 > gp_width_100 + GP_TOL_NS) || (gp_width_100 > gp_width_50 + GP_TOL_NS))
      fail($sformatf("gameport axis pulse is not clock-invariant: %0d ns at 50 MHz, %0d ns at 100 MHz", gp_width_50, gp_width_100));
    note($sformatf("gameport axis one-shot: %0d / %0d ns for the right end stop (the formula's %0d ns = 1022 ticks x 1.1 us)",
         gp_width_50, gp_width_100, GP_AXIS_NS));

    gv_rd_ns_50  = gv_rd_hold_50  * 1000 / (CLK50_HZ  / 1_000_000);
    gv_rd_ns_100 = gv_rd_hold_100 * 1000 / (CLK100_HZ / 1_000_000);
    gv_wr_ns_50  = gv_wr_hold_50  * 1000 / (CLK50_HZ  / 1_000_000);
    gv_wr_ns_100 = gv_wr_hold_100 * 1000 / (CLK100_HZ / 1_000_000);
    gv_gr_ns_50  = gv_gr_hold_50  * 1000 / (CLK50_HZ  / 1_000_000);
    gv_gr_ns_100 = gv_gr_hold_100 * 1000 / (CLK100_HZ / 1_000_000);
    if ((gv_rd_ns_50 > CAP_GV_RD + TOL50) || (gv_rd_ns_50 < CAP_GV_RD - TOL50) ||
        (gv_rd_ns_100 > CAP_GV_RD + TOL100) || (gv_rd_ns_100 < CAP_GV_RD - TOL100))
      fail($sformatf("the GVRAM read hold is %0d / %0d ns, not the capture's %0d ns", gv_rd_ns_50, gv_rd_ns_100, CAP_GV_RD));
    if ((gv_wr_ns_50 > CAP_GV_WR + TOL50) || (gv_wr_ns_50 < CAP_GV_WR - TOL50) ||
        (gv_wr_ns_100 > CAP_GV_WR + TOL100) || (gv_wr_ns_100 < CAP_GV_WR - TOL100))
      fail($sformatf("the GVRAM write hold is %0d / %0d ns, not the capture's %0d ns", gv_wr_ns_50, gv_wr_ns_100, CAP_GV_WR));
    if ((gv_gr_ns_50 > CAP_GV_GR + TOL50) || (gv_gr_ns_50 < CAP_GV_GR - TOL50) ||
        (gv_gr_ns_100 > CAP_GV_GR + TOL100) || (gv_gr_ns_100 < CAP_GV_GR - TOL100))
      fail($sformatf("the GVRAM GRCG store hold is %0d / %0d ns, not the capture's %0d ns", gv_gr_ns_50, gv_gr_ns_100, CAP_GV_GR));
    if ((gv_rd_hold_50 * 2) !== gv_rd_hold_100)
      fail($sformatf("the GVRAM read hold is a fixed CYCLE count, not the capture's time: %0d clk at 50 MHz vs %0d at 100 MHz", gv_rd_hold_50, gv_rd_hold_100));
    note($sformatf("GVRAM holds: read %0d / %0d ns (%0d / %0d clk), write %0d / %0d ns, GRCG %0d / %0d ns (capture 478 / 142 / 104 ns)",
         gv_rd_ns_50, gv_rd_ns_100, gv_rd_hold_50, gv_rd_hold_100, gv_wr_ns_50, gv_wr_ns_100, gv_gr_ns_50, gv_gr_ns_100));

    fdc_recal_ns_50  = fdc_recal_50  * 1000 / (CLK50_HZ  / 1_000_000);
    fdc_recal_ns_100 = fdc_recal_100 * 1000 / (CLK100_HZ / 1_000_000);
    if ((fdc_recal_ns_50 > 20_200) || (fdc_recal_ns_50 < 19_800) ||
        (fdc_recal_ns_100 > 20_100) || (fdc_recal_ns_100 < 19_900))
      fail($sformatf("the FDC's RECAL_CYCLES is %0d / %0d ns, not the 20 us the constant is named for", fdc_recal_ns_50, fdc_recal_ns_100));
    if ((fdc_recal_50 * 2) !== fdc_recal_100)
      fail($sformatf("the FDC's RECAL_CYCLES is not SYS_CLOCK_HZ-derived: %0d clk at 50 MHz vs %0d at 100 MHz", fdc_recal_50, fdc_recal_100));
    note($sformatf("FDC recalibrate: %0d / %0d ns (%0d / %0d clk) - and pc9821_fdd_media holds no SYS_CLOCK_HZ, so the data rate is the drive's, not a clk_sys count",
         fdc_recal_ns_50, fdc_recal_ns_100, fdc_recal_50, fdc_recal_100));

    // OPNA timers: 144*(1024-NA) and 2304*(256-NB) chip enables (jt12_timers.v; NP2kai sound/opntimer.c:30,53).
    if (opna_cen_50 !== opna_cen_100)
      fail($sformatf("the OPNA's chip enable count is clock-dependent: %0d at 50 MHz, %0d at 100 MHz", opna_cen_50, opna_cen_100));
    if ((opna_cen_50 > 32'(OPNA_CEN_EXPECTED + 2000)) || (opna_cen_50 < 32'(OPNA_CEN_EXPECTED - 2000)))
      fail($sformatf("the OPNA's chip enable is %0d over 99.5 ms, not 7.9872 MHz (%0d)", opna_cen_50, OPNA_CEN_EXPECTED));
    if ((opna_ssg_50 > opna_ssg_100 + 32'd64) || (opna_ssg_100 > opna_ssg_50 + 32'd64))
      fail($sformatf("the OPNA's SSG tone rate is clock-dependent: %0d / %0d", opna_ssg_50, opna_ssg_100));
    if ((opna_ssg_50 > 32'(OPNA_SSG_EXPECTED + 250)) || (opna_ssg_50 < 32'(OPNA_SSG_EXPECTED - 250)))
      fail($sformatf("the OPNA's SSG tone rate implies %0d ssg_cen over 99.5 ms, not cen/16 = 499.2 kHz (%0d)", opna_ssg_50, OPNA_SSG_EXPECTED));
    if (opna_ta_clk_50 === 32'd0 || opna_ta_clk_100 === 32'd0)
      fail($sformatf("OPNA Timer A's interrupt never rose (0 clk counted at 50/100 MHz)"));
    opna_ta_ns_50  = opna_ta_clk_50  * 1000 / (CLK50_HZ  / 1_000_000);
    opna_ta_ns_100 = opna_ta_clk_100 * 1000 / (CLK100_HZ / 1_000_000);
    if ((opna_ta_ns_50 > OPNA_TA_PERIOD_NS * 102 / 100) || (opna_ta_ns_50 < OPNA_TA_PERIOD_NS * 98 / 100) ||
        (opna_ta_ns_100 > OPNA_TA_PERIOD_NS * 102 / 100) || (opna_ta_ns_100 < OPNA_TA_PERIOD_NS * 98 / 100))
      fail($sformatf("OPNA Timer A (value 960) fired one period in %0d / %0d ns, not the chip's 64 x 144 master clocks / 7.9872 MHz = %0d ns (%0d / %0d clk)",
           opna_ta_ns_50, opna_ta_ns_100, OPNA_TA_PERIOD_NS, opna_ta_clk_50, opna_ta_clk_100));
    if (opna_tb_clk_50 === 32'd0 || opna_tb_clk_100 === 32'd0)
      fail($sformatf("OPNA Timer B's interrupt never rose (0 clk counted at 50/100 MHz)"));
    opna_tb_ns_50  = opna_tb_clk_50  * 1000 / (CLK50_HZ  / 1_000_000);
    opna_tb_ns_100 = opna_tb_clk_100 * 1000 / (CLK100_HZ / 1_000_000);
    if ((opna_tb_ns_50 > OPNA_TB_PERIOD_NS * 102 / 100) || (opna_tb_ns_50 < OPNA_TB_PERIOD_NS * 98 / 100) ||
        (opna_tb_ns_100 > OPNA_TB_PERIOD_NS * 102 / 100) || (opna_tb_ns_100 < OPNA_TB_PERIOD_NS * 98 / 100))
      fail($sformatf("OPNA Timer B (value 240) fired one period in %0d / %0d ns, not the chip's 16 x 2304 master clocks / 7.9872 MHz = %0d ns (%0d / %0d clk)",
           opna_tb_ns_50, opna_tb_ns_100, OPNA_TB_PERIOD_NS, opna_tb_clk_50, opna_tb_clk_100));
    note($sformatf("OPNA: cen %0d / %0d enables (7.9872 MHz), ssg %0d / %0d (cen/16 = 499.2 kHz), Timer A one period in %0d / %0d ns (%0d / %0d clk), Timer B in %0d / %0d ns (%0d / %0d clk)",
         opna_cen_50, opna_cen_100, opna_ssg_50, opna_ssg_100,
         opna_ta_ns_50, opna_ta_ns_100, opna_ta_clk_50, opna_ta_clk_100,
         opna_tb_ns_50, opna_tb_ns_100, opna_tb_clk_50, opna_tb_clk_100));

    // NP2kai sound/pcm86c.c:35 pcm86rate8: rate 0 is 44100 Hz, rate 7 is 4134.375 Hz.
    if (pcm_tick_50 !== pcm_tick_100)
      fail($sformatf("PCM86 sample strobe (rate 0) count is clock-dependent: %0d / %0d", pcm_tick_50, pcm_tick_100));
    if ((pcm_tick_50 > 32'(PCM0_EXPECTED + 4)) || (pcm_tick_50 < 32'(PCM0_EXPECTED - 4)))
      fail($sformatf("PCM86 rate 0 produced %0d samples over 99.5 ms, not 44100 Hz (%0d)", pcm_tick_50, PCM0_EXPECTED));
    if (pcm_tick7_50 !== pcm_tick7_100)
      fail($sformatf("PCM86 sample strobe (rate 7) count is clock-dependent: %0d / %0d", pcm_tick7_50, pcm_tick7_100));
    if ((pcm_tick7_50 > 32'(PCM7_EXPECTED + 4)) || (pcm_tick7_50 < 32'(PCM7_EXPECTED - 4)))
      fail($sformatf("PCM86 rate 7 produced %0d samples over 99.5 ms, not 4134.375 Hz (%0d)", pcm_tick7_50, PCM7_EXPECTED));
    note($sformatf("PCM86: rate 0 %0d / %0d samples (44100 Hz), rate 7 %0d / %0d samples (4134.375 Hz)",
         pcm_tick_50, pcm_tick_100, pcm_tick7_50, pcm_tick7_100));
    // z0-z5 and z7: NP2kai sound/pcm86c.c:35; z6 is 44100/8 on the Xe10 (docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6 art=114153).
    if (!pcm_r_done_50 || !pcm_r_done_100)
      fail("PCM86 behavioral 8-rate sweep did not complete");
    else begin
      pcm_rate_chk("z0  44100 Hz   ", 44_100_000, pcm_r_ns_50[0], pcm_r_ns_100[0]);
      pcm_rate_chk("z1  33075 Hz   ", 33_075_000, pcm_r_ns_50[1], pcm_r_ns_100[1]);
      pcm_rate_chk("z2  22050 Hz   ", 22_050_000, pcm_r_ns_50[2], pcm_r_ns_100[2]);
      pcm_rate_chk("z3  16537.5 Hz ", 16_537_500, pcm_r_ns_50[3], pcm_r_ns_100[3]);
      pcm_rate_chk("z4  11025 Hz   ", 11_025_000, pcm_r_ns_50[4], pcm_r_ns_100[4]);
      pcm_rate_chk("z5  8268.75 Hz ",  8_268_750, pcm_r_ns_50[5], pcm_r_ns_100[5]);
      pcm_rate_chk("z6  5512.5 Hz  ",  5_512_500, pcm_r_ns_50[6], pcm_r_ns_100[6]);
      pcm_rate_chk("z7  4134.375 Hz",  4_134_375, pcm_r_ns_50[7], pcm_r_ns_100[7]);
    end

    // ---- Additional 9 SYS_CLOCK_HZ modules (behavioral 50 MHz vs 100 MHz) ----
    if ((thr8_ce_50 > thr8_ce_100 + 32'd2) || (thr8_ce_100 > thr8_ce_50 + 32'd2) ||
        (thr8_ce_50 > 32'd796_050) || (thr8_ce_50 < 32'd795_950))
      fail($sformatf("cpu_throttle 8 MHz emitted %0d / %0d cpu_ce over 99.5 ms, want ~796000", thr8_ce_50, thr8_ce_100));
    if ((thr1_ce_50 > thr1_ce_100 + 32'd2) || (thr1_ce_100 > thr1_ce_50 + 32'd2) ||
        (thr1_ce_50 > 32'd99_550) || (thr1_ce_50 < 32'd99_450))
      fail($sformatf("cpu_throttle 1 MHz emitted %0d / %0d cpu_ce over 99.5 ms, want ~99500", thr1_ce_50, thr1_ce_100));
    note($sformatf("cpu_throttle: 8 MHz %0d / %0d edges, 1 MHz %0d / %0d edges over 99.5 ms",
         thr8_ce_50, thr8_ce_100, thr1_ce_50, thr1_ce_100));

    if ((dled_ns_50 > 32'd50_000_200) || (dled_ns_50 < 32'd49_999_800) ||
        (dled_ns_100 > 32'd50_000_200) || (dled_ns_100 < 32'd49_999_800))
      fail($sformatf("disk_led hold time is %0d / %0d ns, want 50000000 ns (50 ms)", dled_ns_50, dled_ns_100));
    note($sformatf("disk_led: hold %0d / %0d ns (50 ms)", dled_ns_50, dled_ns_100));

    if ((remap_togs_50 > remap_togs_100 + 16'd1) || (remap_togs_100 > remap_togs_50 + 16'd1) ||
        (remap_togs_50 < 16'd10) || (remap_togs_50 > 16'd13))
      fail($sformatf("input_remap 120 Hz mouse stepper toggled %0d / %0d times over 99.5 ms, want ~11",
           remap_togs_50, remap_togs_100));
    if ((remap_per_ns_50 > 32'd8_335_000) || (remap_per_ns_50 < 32'd8_331_000) ||
        (remap_per_ns_100 > 32'd8_335_000) || (remap_per_ns_100 < 32'd8_331_000))
      fail($sformatf("input_remap 120 Hz period is %0d / %0d ns, want ~8333333 ns", remap_per_ns_50, remap_per_ns_100));
    note($sformatf("input_remap: %0d / %0d toggles, period %0d / %0d ns (120 Hz)",
         remap_togs_50, remap_togs_100, remap_per_ns_50, remap_per_ns_100));

    if ((sdph_wdog_ns_50 > 32'd20_020_000) || (sdph_wdog_ns_50 < 32'd19_980_000) ||
        (sdph_wdog_ns_100 > 32'd20_020_000) || (sdph_wdog_ns_100 < 32'd19_980_000))
      fail($sformatf("sdram_phase_ctl 20 ms watchdog fired at %0d / %0d ns, want ~20000000 ns",
           sdph_wdog_ns_50, sdph_wdog_ns_100));
    note($sformatf("sdram_phase_ctl: 20 ms watchdog %0d / %0d ns", sdph_wdog_ns_50, sdph_wdog_ns_100));

    if (!fdclog_done_50 || !fdclog_done_100 ||
        (fdclog_dt_50 < 24'd498) || (fdclog_dt_50 > 24'd502) ||
        (fdclog_dt_100 < 24'd498) || (fdclog_dt_100 > 24'd502))
      fail($sformatf("fdc_log 5 ms interval measured %0d / %0d (10 us ticks), want 500 (done=%b/%b)",
           fdclog_dt_50, fdclog_dt_100, fdclog_done_50, fdclog_done_100));
    note($sformatf("fdc_log: 5 ms interval = %0d / %0d ticks (10 us/tick)", fdclog_dt_50, fdclog_dt_100));

    if (!gdclog_done_50 || !gdclog_done_100 ||
        (gdclog_dt_50 < 16'd14) || (gdclog_dt_50 > 16'd16) ||
        (gdclog_dt_100 < 16'd14) || (gdclog_dt_100 > 16'd16))
      fail($sformatf("gdc_log 15 ms interval measured %0d / %0d (1 ms ticks), want 15 (done=%b/%b)",
           gdclog_dt_50, gdclog_dt_100, gdclog_done_50, gdclog_done_100));
    note($sformatf("gdc_log: 15 ms interval = %0d / %0d ticks (1 ms/tick)", gdclog_dt_50, gdclog_dt_100));

    if (!atapilog_done_50 || !atapilog_done_100 ||
        (atapilog_dt_50 < 16'd14) || (atapilog_dt_50 > 16'd16) ||
        (atapilog_dt_100 < 16'd14) || (atapilog_dt_100 > 16'd16))
      fail($sformatf("atapi log 15 ms interval measured %0d / %0d (1 ms ticks), want 15 (done=%b/%b)",
           atapilog_dt_50, atapilog_dt_100, atapilog_done_50, atapilog_done_100));
    note($sformatf("atapi log: 15 ms interval = %0d / %0d ticks (1 ms/tick)", atapilog_dt_50, atapilog_dt_100));

    // 'V' = 0x56 = 0101_0110 -> start(0)+b0(0) = 2 bits low (17361 ns), b1(1)+b2(1) = 2 bits high (17361 ns) at 115200 baud.
    if ((vmon_lo_ns_50 > 32'd17_500) || (vmon_lo_ns_50 < 32'd17_200) ||
        (vmon_lo_ns_100 > 32'd17_500) || (vmon_lo_ns_100 < 32'd17_200) ||
        (vmon_hi_ns_50 > 32'd17_500) || (vmon_hi_ns_50 < 32'd17_200) ||
        (vmon_hi_ns_100 > 32'd17_500) || (vmon_hi_ns_100 < 32'd17_200))
      fail($sformatf("video_mon 115200 baud 2-bit times: lo=%0d/%0d hi=%0d/%0d ns, want ~17361 ns",
           vmon_lo_ns_50, vmon_lo_ns_100, vmon_hi_ns_50, vmon_hi_ns_100));
    note($sformatf("video_mon UART 115200 baud: 2-bit lo %0d / %0d ns, hi %0d / %0d ns (want 17361 ns)",
         vmon_lo_ns_50, vmon_lo_ns_100, vmon_hi_ns_50, vmon_hi_ns_100));

    if ((mt32_hold_ns_50 > 32'd40_100_000) || (mt32_hold_ns_50 < 32'd39_400_000) ||
        (mt32_hold_ns_100 > 32'd40_100_000) || (mt32_hold_ns_100 < 32'd39_400_000) ||
        (mt32_hold_ns_50 > mt32_hold_ns_100 + 32'd50_000) || (mt32_hold_ns_100 > mt32_hold_ns_50 + 32'd50_000))
      fail($sformatf("mt32pi_link LCD auto-hide hold (50x scaled 2 s) is %0d / %0d ns, want ~40000000 ns (within 1 frame)",
           mt32_hold_ns_50, mt32_hold_ns_100));
    note($sformatf("mt32pi_link LCD auto-hide (50x scaled 2 s): %0d / %0d ns", mt32_hold_ns_50, mt32_hold_ns_100));

    if ((ce_edges_50 > ce_edges_100 + 32'd4) || (ce_edges_100 > ce_edges_50 + 32'd4))
      fail($sformatf("the PRODUCTION video_ce (pc9821_system's pixel_ce) is not clock-invariant: %0d edges at 50 MHz, %0d at 100 MHz over 99.5 ms", ce_edges_50, ce_edges_100));
    if ((ce_edges_50 > 32'(CE_EXPECTED + 200)) || (ce_edges_50 < 32'(CE_EXPECTED - 200)))
      fail($sformatf("the PRODUCTION video_ce produced %0d dot enables over 99.5 ms, not the 21.0526 MHz dot rate (%0d)", ce_edges_50, CE_EXPECTED));
    note($sformatf("PRODUCTION video: video_ce %0d / %0d dot enables over 99.5 ms (21.0526 MHz; the enable is ungated by cpu_run, which is what makes it the production divider's rate), pc9821_system's own raster %0d / %0d lines (held in reset without a loaded pack - the raster checks above are the standalone CRTC driven by this same enable)",
         ce_edges_50, ce_edges_100, sys_hs_50, sys_hs_100));

    // docs/probes/XE10T-XE10.TXT /IO rows.
    fns_egc_r_50   = (fcyc_egc_r_50   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_egc_r_100  = (fcyc_egc_r_100  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_egc_w_50   = (fcyc_egc_w_50   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_egc_w_100  = (fcyc_egc_w_100  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_gdc1_50    = (fcyc_gdc1_50    - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_gdc1_100   = (fcyc_gdc1_100   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_gdc2_50    = (fcyc_gdc2_50    - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_gdc2_100   = (fcyc_gdc2_100   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_pit_w_50   = (fcyc_pit_w_50   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_pit_w_100  = (fcyc_pit_w_100  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_5f_r_50    = (fcyc_5f_r_50    - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_5f_r_100   = (fcyc_5f_r_100   - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_egcf_e_50  = (fcyc_egcf_e_50  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_egcf_e_100 = (fcyc_egcf_e_100 - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fns_egcf_o_50  = (fcyc_egcf_o_50  - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK50_HZ  / 1_000_000);
    fns_egcf_o_100 = (fcyc_egcf_o_100 - 16'd2 + XE10_CPU_CYC) * 1000 / (CLK100_HZ / 1_000_000);
    fclass("EGC 0x6A/0xA6 read",  fns_egc_r_50,  fns_egc_r_100,  CAP_EGC_R,   mcyc_egc_r_50,  mcyc_egc_r_100);
    fclass("EGC 0x6A/0xA6 write", fns_egc_w_50,  fns_egc_w_100,  CAP_EGC_W,   mcyc_egc_w_50,  mcyc_egc_w_100);
    fclass("text GDC 0x60/0x62",  fns_gdc1_50,   fns_gdc1_100,   CAP_GDC1,    mcyc_gdc1_50,   mcyc_gdc1_100);
    fclass("graphics GDC 0xA0/A2",fns_gdc2_50,   fns_gdc2_100,   CAP_GDC2,    mcyc_gdc2_50,   mcyc_gdc2_100);
    fclass("8253 write 0x0077",   fns_pit_w_50,  fns_pit_w_100,  CAP_PIT_W,   mcyc_pit_w_50,  mcyc_pit_w_100);
    fclass("0x005F read",        fns_5f_r_50,   fns_5f_r_100,   CAP_5F_R,    mcyc_5f_r_50,   mcyc_5f_r_100);
    fclass("EGC file 0x4A0 even", fns_egcf_e_50, fns_egcf_e_100, CAP_EGCF_E,  mcyc_egcf_e_50, mcyc_egcf_e_100);
    fclass("EGC file 0x4A1 odd",  fns_egcf_o_50, fns_egcf_o_100, CAP_EGCF_O,  mcyc_egcf_o_50, mcyc_egcf_o_100);

    if (mpu_bit_ns_50 == 32'd0 || mpu_bit_ns_100 == 32'd0)
      fail("the MPU-PC98II rate probes did not complete");
    else begin
      if (mpu_bit_ns_50 !== 32'd32_000)
        fail($sformatf("the MPU-PC98II MIDI bit time at 50 MHz is %0d ns, not 32000", mpu_bit_ns_50));
      if (mpu_bit_ns_100 !== 32'd32_000)
        fail($sformatf("the MPU-PC98II MIDI bit time at 100 MHz is %0d ns, not 32000", mpu_bit_ns_100));
      if (mpu_hclk_ns_50 < 32'd4_999_000 || mpu_hclk_ns_50 > 32'd5_001_000)
        fail($sformatf("the MPU-PC98II clock-to-host period at 50 MHz is %0d ns, not ~5000000", mpu_hclk_ns_50));
      if (mpu_hclk_ns_100 < 32'd4_999_000 || mpu_hclk_ns_100 > 32'd5_001_000)
        fail($sformatf("the MPU-PC98II clock-to-host period at 100 MHz is %0d ns, not ~5000000", mpu_hclk_ns_100));
      note($sformatf("MPU-PC98II MIDI out: start bit %0d / %0d ns (31250 baud); clock-to-host 0xFD %0d / %0d ns (5 ms)",
           mpu_bit_ns_50, mpu_bit_ns_100, mpu_hclk_ns_50, mpu_hclk_ns_100));
    end
    if ((gp95_axis_clks < 32'd106_790) || (gp95_axis_clks > 32'd106_810))
      fail($sformatf("gameport 95 MHz rational accumulator 1022-tick one-shot took %0d clocks, not 106799 (exact 1.1000 us)", gp95_axis_clks));
    else
      note($sformatf("gameport 95 MHz: 1022-tick one-shot took %0d clocks (exact 106799 = 1.1000 us, 0%% drift)", gp95_axis_clks));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SYSCLK_INVARIANCE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SYSCLK_INVARIANCE: FAIL (%0d errors)", errors);
  end

  initial begin
    #(RESET_NS + WINDOW_NS + 20_000_000);
    $fatal(1, "TB_PC9821_SYSCLK_INVARIANCE: timeout");
  end

endmodule

module pit_probe #(parameter integer HZ = 50_000_000,
                   parameter integer CH = 0,
                   parameter [7:0] CTRL = 8'h36,
                   parameter [15:0] DIVISOR = 16'h6000) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [15:0] edges
);
  reg       cs = 1'b0, wr = 1'b0, rd = 1'b0;
  reg [1:0] addr = 2'd0;
  reg [7:0] din = 8'h00;
  wire [7:0] dout;
  wire out0, out1, out2;
  wire [2:0] outs = {out2, out1, out0};
  wire out_sel = outs[CH];
  reg out_sel_d = 1'b0;
  reg armed  = 1'b0;

  pc9821_pit #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .out0(out0), .out1(out1), .out2(out2));

  initial begin
    edges = 16'd0;
    wait (!reset);
    @(negedge clk);
    cs = 1'b1;
    addr = 2'd3; din = CTRL; wr = 1'b1;
    @(negedge clk);
    addr = 2'(CH); din = DIVISOR[7:0];
    @(negedge clk);
    din = DIVISOR[15:8];
    @(negedge clk);
    wr = 1'b0; cs = 1'b0;
    armed = 1'b1;
  end

  always @(posedge clk) begin
    out_sel_d <= out_sel;
    if (armed && out_sel && !out_sel_d) edges <= edges + 16'd1;
    if (sample) armed <= 1'b0;
  end
endmodule

module cal_probe #(parameter integer HZ = 50_000_000,
                   parameter [1:0] TICK_RATE = 2'd1) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [15:0] ticks,
    output reg [31:0] tick_ns,
    output reg [31:0] first_ns,
    output reg [31:0] low_ns
);
  reg  [55:0] rtc_bcd  = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 1'b0;
  reg         cmd_we = 1'b0, mode_we = 1'b0, tick_we = 1'b0, tick_rd = 1'b0;
  reg  [7:0]  cmd_din = 8'h00, mode_din = 8'h00, tick_din = 8'h00;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq;
  reg         irq_d = 1'b0;
  reg  [2:0]  clear_pend = 3'd0;
  time        t_rst = 0, t_rise0 = 0, t_fall = 0;
  reg         have_rise = 1'b0, have_fall = 1'b0;

  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd), .cdat(cdat), .irq(irq));

  initial begin
    ticks = 16'd0; tick_ns = 32'd0; first_ns = 32'd0; low_ns = 32'd0;
    wait (!reset);
    t_rst = $time;
    @(negedge clk);
    // Bit 7 enables the interrupt; the Xe10 delivers nothing with it clear (docs/probes/XE10T-XE10-AUDIT.TXT CAL cfg=00/01).
    tick_din = {1'b1, 5'b00000, TICK_RATE};
    tick_we  = 1'b1;
    @(negedge clk);
    tick_we  = 1'b0;
  end

  always @(posedge clk) begin
    irq_d <= irq;
    if (!reset && !sample) begin
      if (irq_d && !irq) begin
        t_fall    <= $time;
        have_fall <= 1'b1;
      end
      if (irq && !irq_d) begin
        ticks <= ticks + 16'd1;
        clear_pend <= 3'd2;
        if (have_fall && (low_ns == 32'd0))
          low_ns <= 32'($time - t_fall);
        if (!have_rise) begin
          t_rise0   <= $time;
          first_ns  <= 32'($time - t_rst);
          have_rise <= 1'b1;
        end else if (tick_ns == 32'd0) begin
          tick_ns <= 32'($time - t_rise0);
        end
      end else if (clear_pend != 3'd0) begin
        clear_pend <= clear_pend - 3'd1;
      end
      tick_rd <= (clear_pend != 3'd0);
    end
  end
endmodule

// Behavioral 1 Hz CDAT wave probe: REGISTER HOLD puts hz_half on cdat (low first half-second, high second).
module cal_1hz_probe #(parameter integer HZ = 3_200_000) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] half_ns,
    output reg [31:0] full_ns
);
  reg  [55:0] rtc_bcd = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 1'b0, cmd_we = 1'b0;
  reg  [7:0]  cmd_din = 8'h00;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq;
  time        t0;

  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(!reset),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(mode_dout),
      .tick_we(1'b0), .tick_din(8'h00), .tick_dout(tick_dout),
      .tick_rd(1'b0), .cdat(cdat), .irq(irq));

  initial begin
    half_ns = 32'd0; full_ns = 32'd0;
    wait (!reset);
    @(negedge clk);
    rtc_load = 1'b1;
    @(negedge clk);
    rtc_load = 1'b0;
    t0 = $time;
    // CMD_HOLD (opcode 0) with STB rising edge enables 1 Hz wave on cdat.
    cmd_din = 8'h08; cmd_we = 1'b1;
    @(negedge clk);
    cmd_din = 8'h00;
    @(negedge clk);
    cmd_we = 1'b0;
    while (!cdat) @(posedge clk);
    half_ns = 32'($time - t0);
    while (cdat) @(posedge clk);
    full_ns = 32'($time - t0);
  end
endmodule

module cal_serial_probe #(parameter integer HZ = 50_000_000,
                          parameter integer STEP_NS = 2000) (
    input wire clk,
    input wire reset,
    output reg [47:0] word,
    output reg [15:0] clocks
);
  reg  [55:0] rtc_bcd  = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 1'b0;
  reg         cmd_we = 1'b0, mode_we = 1'b0, tick_we = 1'b0, tick_rd = 1'b0;
  reg  [7:0]  cmd_din = 8'h00, mode_din = 8'h00, tick_din = 8'h00;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq;
  integer k;
  reg [1:0]   opbits;

  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd), .cdat(cdat), .irq(irq));

  task automatic cmd(input [7:0] din);
    begin
      #STEP_NS;
      cmd_din = din;
      cmd_we  = 1'b1;
      #200;
      cmd_we  = 1'b0;
      cmd_din = 8'h00;
    end
  endtask

  task automatic serial_cmd(input [3:0] opcode);
    begin
      for (k = 0; k < 4; k = k + 1) begin
        cmd(opcode[k] ? 8'h27 : 8'h07);
        cmd(8'h10);
      end
      cmd(8'h0F);
      cmd(8'h00);
    end
  endtask

  initial begin
    word = 48'd0; clocks = 16'd0;
    wait (!reset);
    @(negedge clk);
    rtc_load = 1'b1;
    @(negedge clk);
    rtc_load = 1'b0;
    #STEP_NS;
    serial_cmd(4'd3);
    serial_cmd(4'd1);
    for (k = 0; k < 48; k = k + 1) begin
      #STEP_NS;
      word[k] = cdat;
      cmd(8'h10);
      cmd(8'h00);
      clocks = clocks + 16'd1;
    end
  end
endmodule

// 0xBFDB timing field scales the period by 2^timing (NP2kai io/mouseif.c:309-312).
module mouse_probe #(parameter integer HZ = 50_000_000,
                     parameter [1:0] TIMING = 2'd0) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [15:0] irqs,
    output reg [31:0] period
);
  reg        cs = 1'b0, wr = 1'b0, rd = 1'b0;
  reg [2:0]  addr = 3'd0;
  reg [7:0]  din = 8'h00;
  wire [7:0] dout;
  wire       irq;
  reg        irq_d = 1'b0;
  reg [31:0] cyc = 32'd0, irq_t0 = 32'd0;
  reg        saw_first = 1'b0;

  pc9821_mouse #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .ps2_mouse(25'd0), .irq(irq));

  initial begin
    irqs = 16'd0; period = 32'd0;
    wait (!reset);
    @(negedge clk);
    cs = 1'b1; addr = 3'd3; din = 8'h08; wr = 1'b1;
    @(negedge clk);
    addr = 3'd4; din = {6'd0, TIMING};
    @(negedge clk);
    wr = 1'b0; cs = 1'b0;
  end

  always @(posedge clk) begin
    if (reset) begin
      cyc <= 32'd0; irq_t0 <= 32'd0; saw_first <= 1'b0; irq_d <= 1'b0;
    end else begin
      cyc <= cyc + 32'd1;
      irq_d <= irq;
      if (irq && !irq_d && !sample) begin
        irqs <= irqs + 16'd1;
        if (!saw_first) begin
          irq_t0 <= cyc;
          saw_first <= 1'b1;
        end else if (period == 32'd0) begin
          period <= cyc - irq_t0;
        end
      end
    end
  end
endmodule

module gameport_probe #(parameter integer HZ = 50_000_000) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [31:0] ticks,
    output reg [31:0] axis_ns
);
  reg         io_wr = 1'b0, io_rd = 1'b0;
  wire [7:0]  dout;
  wire [5:0]  sw;
  reg [31:0]  t0 = 32'd0, t1 = 32'd0;

  pc9821_gameport #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset),
      .io_wr(io_wr), .io_rd(io_rd), .io_dout(dout),
      .dis(2'b00), .mode(2'b00), .timed(2'b00),
      .dig_1(14'b0001), .dig_2(14'd0), .ana_1(16'd0), .ana_2(16'd0),
      .switch_lines(sw));

  // Measure first one-shot width (axis_ns) and then continuously re-trigger full 1022-tick
  // one-shots across the 99.5 ms window via public io_wr / dout[0].
  initial begin
    ticks = 32'd0; axis_ns = 32'd0;
    wait (!reset);
    repeat (8) @(negedge clk);
    while (!sample) begin
      io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
      while (!dout[0] && !sample) @(negedge clk);
      t0 = 32'($time);
      while (dout[0] && !sample) @(negedge clk);
      t1 = 32'($time);
      if (!sample) begin
        if (axis_ns == 32'd0) axis_ns = t1 - t0;
        ticks = ticks + 32'd1;
      end
    end
  end
endmodule

// Behavioral keyboard probe: measures TxRDY busy delay (1/29600 s) and byte pacing (1/1280 s).
module kbd_probe #(parameter integer HZ = 50_000_000) (
    input wire clk,
    input wire reset,
    output reg [31:0] tx_busy_ns,
    output reg [31:0] xfer_ns
);
  reg        cs = 1'b0, a0 = 1'b0, wr = 1'b0, rd = 1'b0;
  reg [7:0]  din = 8'h00;
  reg [10:0] ps2_key = 11'd0;
  wire [7:0] dout;
  wire [2:0] led;
  wire [7:0] d_ev, d_del, d_rd, d_wr, d_last, d_c0, d_c1;
  wire       d_rts, d_rx, irq;
  time       t0;

  pc9821_kbd #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset), .cs(cs), .a0(a0), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .irq(irq), .ps2_key(ps2_key),
      .led_status(led), .dbg_events(d_ev), .dbg_delivered(d_del), .dbg_rd_data(d_rd),
      .dbg_wr_ctrl(d_wr), .dbg_rts(d_rts), .dbg_rx_en(d_rx), .dbg_last_del(d_last),
      .dbg_ctrl0(d_c0), .dbg_ctrl1(d_c1));

  task automatic kbd_wr(input bit reg_a0, input [7:0] val);
    begin
      @(negedge clk); cs = 1'b1; a0 = reg_a0; din = val; wr = 1'b1; rd = 1'b0;
      @(posedge clk);
      @(negedge clk); wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic kbd_rd_data;
    begin
      @(negedge clk); cs = 1'b1; a0 = 1'b0; wr = 1'b0; rd = 1'b1;
      @(posedge clk);
      @(negedge clk); rd = 1'b0; cs = 1'b0;
    end
  endtask

  initial begin
    tx_busy_ns = 32'd0; xfer_ns = 32'd0;
    wait (!reset);
    repeat (4) @(posedge clk);
    // Init 8251: mode 0x5E, cmd 0x15 (TXEN=1, RXEN=1, ER=1).
    kbd_wr(1'b1, 8'h5E);
    kbd_wr(1'b1, 8'h15);
    repeat (4) @(posedge clk);

    // 1. TxRDY busy delay after a data-port write (0x41), then drain its 0xFA ACK response.
    kbd_wr(1'b0, 8'h9C);
    t0 = $time;
    @(negedge clk); cs = 1'b1; a0 = 1'b1; rd = 1'b1;
    #1;
    while (dout[0] === 1'b0) begin @(posedge clk); #1; end
    tx_busy_ns = 32'($time - t0);
    @(negedge clk); rd = 1'b0; cs = 1'b0;
    while (!irq) @(posedge clk);
    kbd_rd_data();
    // Wait > 1 ms so the xfer pacing timer is idle before the two-key pacing test.
    #1_200_000;

    // 2. Byte delivery pacing (XFER_TICK_CYCLES = SYS_CLOCK_HZ / 1280) between two queued PS/2 keys.
    @(negedge clk); ps2_key = {1'b1, 1'b1, 1'b0, 8'h1C}; // 'A' make
    repeat (4) @(posedge clk);
    @(negedge clk); ps2_key = {1'b0, 1'b1, 1'b0, 8'h1B}; // 'S' make
    while (!irq) @(posedge clk);
    t0 = $time;
    kbd_rd_data();
    repeat (2) @(posedge clk);
    while (!irq) @(posedge clk);
    xfer_ns = 32'($time - t0);
    kbd_rd_data();
  end
endmodule

// Behavioral typematic probe (10x time-scaled): unmodified REPEAT_DELAY/REPEAT_INTERVAL defaults.
module kbd_repeat_probe #(parameter integer HZ = 5_000_000,
                          parameter integer SCALE = 10) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] rep_delay_ns,
    output reg [31:0] rep_interval_ns
);
  reg        cs = 1'b0, a0 = 1'b0, wr = 1'b0, rd = 1'b0;
  reg [7:0]  din = 8'h00;
  reg [10:0] ps2_key = 11'd0;
  wire [7:0] dout;
  wire [2:0] led;
  wire [7:0] d_ev, d_del, d_rd, d_wr, d_last, d_c0, d_c1;
  wire       d_rts, d_rx, irq;
  time       t0, t1, t2;

  pc9821_kbd #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(!reset), .cs(cs), .a0(a0), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .irq(irq), .ps2_key(ps2_key),
      .led_status(led), .dbg_events(d_ev), .dbg_delivered(d_del), .dbg_rd_data(d_rd),
      .dbg_wr_ctrl(d_wr), .dbg_rts(d_rts), .dbg_rx_en(d_rx), .dbg_last_del(d_last),
      .dbg_ctrl0(d_c0), .dbg_ctrl1(d_c1));

  task automatic kbd_wr(input bit reg_a0, input [7:0] val);
    begin
      @(negedge clk); cs = 1'b1; a0 = reg_a0; din = val; wr = 1'b1; rd = 1'b0;
      @(posedge clk);
      @(negedge clk); wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic kbd_rd_data;
    begin
      @(negedge clk); cs = 1'b1; a0 = 1'b0; wr = 1'b0; rd = 1'b1;
      @(posedge clk);
      @(negedge clk); rd = 1'b0; cs = 1'b0;
    end
  endtask

  initial begin
    rep_delay_ns = 32'd0; rep_interval_ns = 32'd0;
    wait (!reset);
    repeat (4) @(posedge clk);
    kbd_wr(1'b1, 8'h5E);
    kbd_wr(1'b1, 8'h15);
    repeat (4) @(posedge clk);
    // Press and hold 'A' (0x1C): PC-98 typematic emits make (t0), then after REPEAT_DELAY emits
    // repeat #1 break (t1) + make, then after REPEAT_INTERVAL emits repeat #2 break (t2) + make.
    @(negedge clk); ps2_key = {1'b1, 1'b1, 1'b0, 8'h1C};
    while (!irq) @(posedge clk);
    t0 = $time; // initial make
    kbd_rd_data();
    repeat (2) @(posedge clk);
    while (!irq) @(posedge clk);
    t1 = $time; // 1st repeat break
    kbd_rd_data();
    repeat (2) @(posedge clk);
    while (!irq) @(posedge clk);
    kbd_rd_data(); // 1st repeat make (XFER_TICK after break)
    repeat (2) @(posedge clk);
    while (!irq) @(posedge clk);
    t2 = $time; // 2nd repeat break
    kbd_rd_data();
    rep_delay_ns    = 32'((t1 - t0) * SCALE);
    rep_interval_ns = 32'((t2 - t1) * SCALE);
  end
endmodule

module iobus_probe #(parameter [31:0] HZ = 32'd50_000_000,
                     parameter        XE10 = 1'b0) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [23:0] artic_first,
    output reg [23:0] artic_last,
    output reg [15:0] cyc_5f,
    output reg [15:0] cyc_71,
    output reg [15:0] cyc_default,
    output reg [15:0] cyc_def_r,
    output reg [15:0] cyc_grcg_w,
    // docs/probes/XE10T-XE10.TXT /IO rows.
    output reg [15:0] egc_r,
    output reg [15:0] egc_w,
    output reg [15:0] gdc1,
    output reg [15:0] gdc2,
    output reg [15:0] pit_w,
    output reg [15:0] f_5f_r,
    output reg [15:0] egcf_e,
    output reg [15:0] egcf_o,
    output reg [15:0] fdc_recal,
    output reg        done
);
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  reg         triple_fault_reset = 1'b0;
  reg  [31:0] cpu_addr = 32'd0, cpu_din = 32'd0;
  reg  [3:0]  cpu_be = 4'd0;
  reg         cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg  [7:0]  debug_status = 8'hA5;
  reg         cal_cdat = 1'b0;
  wire [6:0]  cfg_ram_mib = 7'd0;
  wire        cfg_seed_en = 1'b0;
  reg  [7:0]  device_io_dout = 8'h00;
  reg         device_rd_wait = 1'b0;
  reg         device_rd_hold = 1'b0;
  reg         device_wr_wait = 1'b0;
  reg         egc_gate = 1'b0;
  reg  [10:0] gdc_ff2_state = 11'd0;
  reg  [24:0] ps2_mouse = 25'd0;
  wire       sdip_seed_pulse;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  wire  [3:0] top_bank;
  wire        sound_extend;
  wire  [7:0] win0_sel;
  wire       win0_sel_moved;
  wire        sys16m_en;
  wire        ide_rom_enable, bios_ram_gate, a20_enable, cpu_reset_req;
  wire ide_ram_gate;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire  [7:0] post_code;
  wire        post_write;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire  [3:0] dbg_gate;
  wire  [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire  [1:0] ems_state;
  wire        top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
  wire        mouse_irq;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = XE10;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SDIP_WRITES_ENABLED(1), .SYS_CLOCK_HZ(HZ)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // Standalone FDC instance to measure RECALIBRATE CB-alone delay (RECAL_CYCLES) behaviorally
  // on public ports without I/O bus wait-state overhead.
  reg        fdc_r_cs = 1'b0, fdc_r_wr = 1'b0;
  reg  [2:0] fdc_r_addr = 3'd0;
  reg  [7:0] fdc_r_din = 8'd0;
  wire [7:0] fdc_r_dout;
  pc9821_fdc #(.SYS_CLOCK_HZ(HZ)) u_fdc_recal (
      .clk(clk), .reset(reset), .cs(fdc_r_cs),
      .fd_640k(1'b0), .fd_auto(1'b0), .addr(fdc_r_addr),
      .win_2dd(1'b0), .strap_2hd(),
      .wr(fdc_r_wr), .rd(1'b0), .din(fdc_r_din), .dout(fdc_r_dout),
      .irq(),
      .media_present(4'b0001), .writeprotect(4'b0000), .media_chg(4'b0000), .frame_tick(1'b0),
      .media_req(), .media_req_hdr(), .media_unit(),
      .media_c(), .media_h(), .media_tc(), .media_hd(), .media_mf(),
      .media_2hd(), .media_rpm(), .media_r(), .media_n(), .media_idx(),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(1'b0), .media_err(1'b0),
      .media_dout(8'd0), .media_hr(8'd0), .media_hn(8'd0), .media_hs(8'd0),
      .media_sdel(1'b0), .media_scrc(1'b0), .media_sierr(2'd0),
      .media_ord(), .media_del(), .media_hc(8'd0), .media_hh(8'd0), .media_swc(2'd0),
      .media_adv(), .media_wr(), .media_din(), .media_abort(),
      .dma_drq(), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0),
      .dma_dout(), .dma_we(1'b0), .dma_din(8'd0),
      .dbg_state(), .dbg_cmd(), .dbg_result(), .dbg_chrn()
  );

  task automatic measure_fdc_recal(output [15:0] cycles);
    integer n;
    begin
      @(negedge clk);
      fdc_r_cs = 1'b1; fdc_r_addr = 3'd1; fdc_r_din = 8'h07; fdc_r_wr = 1'b1;
      @(negedge clk);
      fdc_r_din = 8'h00; fdc_r_wr = 1'b1;
      @(negedge clk);
      fdc_r_wr = 1'b0; fdc_r_addr = 3'd0;
      #1;
      n = 0;
      while (!fdc_r_dout[7] && n < 20000) begin
        @(negedge clk);
        n = n + 1;
      end
      fdc_r_cs = 1'b0;
      cycles = 16'(n - 1);
    end
  endtask

  task automatic rd_byte(input [15:0] portnum, output [7:0] data);
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, portnum[15:2], 2'b00};
      cpu_be    = 4'b0001 << portnum[1:0];
      cpu_write = 1'b0;
      cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      #1 data = cpu_dout[{portnum[1:0], 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'd0;
      @(negedge clk);
    end
  endtask

  task automatic read_artic(output [23:0] value);
    reg [7:0] lo, mid, hi;
    begin
      rd_byte(16'h005C, lo);
      rd_byte(16'h005D, mid);
      rd_byte(16'h005F, hi);
      value = {hi, mid, lo};
    end
  endtask

  task automatic timed_write(input [15:0] portnum, output [15:0] cycles);
    integer n;
    begin
      n = 0;
      @(negedge clk);
      cpu_addr  = {16'd0, portnum[15:2], 2'b00};
      cpu_be    = 4'b0001 << portnum[1:0];
      cpu_din   = 32'h0000_0000;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      while (!cpu_ready) begin @(negedge clk); n = n + 1; end
      cycles = n[15:0] + 16'd1;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be    = 4'd0;
      @(negedge clk);
    end
  endtask

  task automatic timed_post(output [15:0] cycles);
    integer n;
    begin
      n = 0;
      @(negedge clk);
      cpu_addr  = {16'd0, 14'h0017, 2'b00};
      cpu_be    = 4'b1000;
      cpu_din   = 32'h0000_0000;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      while (!cpu_ready) begin @(negedge clk); n = n + 1; end
      @(negedge clk); n = n + 1;
      cpu_valid = 1'b0;
      cpu_be    = 4'd0;
      @(negedge clk); n = n + 1;
      cpu_addr  = {16'd0, 14'h03B8, 2'b00};
      cpu_be    = 4'b0001;
      cpu_valid = 1'b1;
      while (!cpu_ready) begin @(negedge clk); n = n + 1; end
      cycles = n[15:0] + 16'd1;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be    = 4'd0;
      @(negedge clk);
    end
  endtask

  task automatic timed_read(input [15:0] portnum, output [15:0] cycles);
    integer n;
    begin
      n = 0;
      @(negedge clk);
      cpu_addr  = {16'd0, portnum[15:2], 2'b00};
      cpu_be    = 4'b0001 << portnum[1:0];
      cpu_write = 1'b0;
      cpu_valid = 1'b1;
      while (!cpu_ready) begin @(negedge clk); n = n + 1; end
      cycles = n[15:0] + 16'd1;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'd0;
      @(negedge clk);
    end
  endtask

  initial begin
    artic_first = 24'd0; artic_last = 24'd0;
    cyc_5f = 16'd0; cyc_71 = 16'd0; cyc_default = 16'd0;
    cyc_def_r = 16'd0; cyc_grcg_w = 16'd0; done = 1'b0;
    egc_r = 16'd0; egc_w = 16'd0; gdc1 = 16'd0; gdc2 = 16'd0;
    pit_w = 16'd0; f_5f_r = 16'd0; egcf_e = 16'd0; egcf_o = 16'd0;
    fdc_recal = 16'd0;
    wait (!reset);
    read_artic(artic_first);
    timed_post(cyc_5f);
    timed_write(16'h0071, cyc_71);
    timed_write(16'h0EE0, cyc_default);
    timed_read(16'h0EE0, cyc_def_r);
    timed_write(16'h007E, cyc_grcg_w);
    // docs/probes/XE10T-XE10.TXT /IO rows.
    timed_read(16'h006A, egc_r);
    timed_write(16'h00A6, egc_w);
    timed_read(16'h0060, gdc1);
    timed_read(16'h00A0, gdc2);
    timed_write(16'h0077, pit_w);
    timed_read(16'h005F, f_5f_r);
    timed_read(16'h04A0, egcf_e);
    timed_read(16'h04A1, egcf_o);
    measure_fdc_recal(fdc_recal);
    wait (sample);
    read_artic(artic_last);
    done = 1'b1;
  end
endmodule

module sys_probe #(parameter integer HZ = 50_000_000) (
    input wire clk,
    input wire reset,
    output wire video_ce,
    output reg [31:0] ce_edges,
    output reg [31:0] hs_pulses,
    output reg [31:0] vs_pulses,
    output wire video_hsync,
    output wire video_vsync,
    output reg [15:0] gv_rd_hold,
    output reg [15:0] gv_wr_hold,
    output reg [15:0] gv_gr_hold
);
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  reg  ce_d = 1'b0, hs_d = 1'b1, vs_d = 1'b1;

  pc9821_system #(.SYS_CLOCK_HZ(HZ), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0)) dut (
      .clk_sys(clk), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0),
      .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(1'b0), .ioctl_index(16'd0), .ioctl_wr(1'b0), .ioctl_addr(27'd0), .ioctl_dout(16'd0),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0),
      .img_buff_addr(13'd0), .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .video_ce(video_ce), .video_blank_n(), .video_hsync(video_hsync), .video_vsync(video_vsync),
      .video_r(), .video_g(), .video_b(),
      .sample_86_l(), .sample_86_r(), .speaker_out(), .beep_on(),
      .vol_voice_l(), .vol_voice_r(),
      .vol_cd_l(), .vol_cd_r(),
      .vol_spk(), .beep_vol(), .vol_en_cd(),
      .debug_boot_stage(), .debug_sd_error(), .debug_bios_loaded(),
      .debug_first_instruction(), .debug_post_code(), .debug_post_write(),
      .cpu_pe(), .cpu_vm(), .cpu_cs(), .cpu_eip(), .cpu_cs_base(),
      .mpu_uart_tx(), .dbg_uart_byte(), .dbg_uart_we());

  // Standalone black-box GVRAM arbiter instance to measure actual hold periods via public ports.
  reg         ga_valid = 1'b0, ga_write = 1'b0;
  reg         ga_grcg_exp = 1'b0, ga_grcg_cap = 1'b0;
  wire        ga_cpu_ready, ga_cpu_resp, ga_grcg_cl_ready, ga_busy;
  wire [15:0] ga_gma_addr;
  wire [31:0] ga_gma_din;
  wire [3:0]  ga_gma_be;
  wire        ga_gma_we, ga_gma_en;
  pc9821_gvram_arb #(.SYS_CLOCK_HZ(HZ)) u_gv_hold_arb (
      .clk(clk), .reset(reset),
      .access_page(1'b0),
      .timing_xe10(1'b0), .gfx_scan_on(1'b0), .xe10_mode(2'd0),
      .win_plane(2'd0), .win_offset(15'd0),
      .cpu_din(32'd0), .cpu_din_z(4'hF), .cpu_din_f(4'h0),
      .cpu_be(4'b0001), .cpu_line_read(1'b0),
      .cpu_valid(ga_valid), .cpu_write(ga_write),
      .cpu_dout(), .cpu_line_word(), .cpu_ready(ga_cpu_ready),
      .cpu_resp_valid(ga_cpu_resp), .cpu_line_word_valid(),
      .grcg_expand_gate(ga_grcg_exp), .grcg_tcr_gate(1'b0), .egc_gate(1'b0),
      .grcg_cl_cap(ga_grcg_cap), .grcg_cl_arm(1'b0), .grcg_cl_cap_rmw(1'b0),
      .grcg_cl_cap_burst(1'b0), .grcg_cl_cap_pair_high(1'b0), .grcg_cl_cap_addr(16'd0),
      .grcg_cl_cap_plane_mask(4'hF), .grcg_cl_cap_wdata(32'd0),
      .grcg_cl_cap_be(4'b0001),
      .grcg_cl_hold_valid(1'b0), .grcg_cl_hold_write(1'b0), .grcg_cl_hold_burst(1'b0),
      .grcg_cl_hold_addr(16'd0), .grcg_cl_hold_plane_mask(4'd0), .grcg_cl_hold_tcr_be(4'd0),
      .grcg_cl_hold_wdata(32'd0), .grcg_cl_hold_be(4'd0),
      .grcg_cl_hold_rmw(1'b0), .grcg_cl_hold_datum0(4'd0), .grcg_cl_hold_mergeable(4'd0),
      .grcg_cl_tile(32'd0), .grcg_cl_ready(ga_grcg_cl_ready),
      .grcg_cpu_dout(32'd0), .grcg_cpu_ready(1'b0), .grcg_rd_hold(),
      .grcg_cpu_resp_valid(1'b0), .grcg_dbg_busy(1'b0), .grcg_dbg_rmw(1'b0), .grcg_dbg_write(1'b0),
      .egc_cl_valid(1'b0), .egc_cl_write(1'b0), .egc_cl_addr(16'd0), .egc_cl_wdata(32'd0),
      .egc_cl_wbe(4'd0), .egc_cl_burst(1'b0), .egc_cl_wdata2(64'd0), .egc_cl_ready(),
      .egc_cpu_dout(32'd0), .egc_cpu_ready(1'b0), .egc_cpu_resp_valid(1'b0), .egc_dbg_busy(1'b0),
      .own_grcg(), .own_egc(), .cl_rdata(), .grcg_cl_done(), .egc_cl_done(),
      .gma_addr(ga_gma_addr), .gma_din(ga_gma_din), .gma_be(ga_gma_be),
      .gma_we(ga_gma_we), .gma_en(ga_gma_en), .gma_dout(32'd0),
      .dbg_gfx_stats(), .dbg_walk_start(), .dbg_walk_cycle(),
      .dbg_gr_owned(), .dbg_eg_owned(), .dbg_pw_owned(), .dbg_access_page(),
      .any_inflight_o(ga_busy)
  );

  initial begin : measure_gv_holds
    integer c1, c2, cyc;
    ce_edges = 32'd0; hs_pulses = 32'd0; vs_pulses = 32'd0;
    gv_rd_hold = 16'd0; gv_wr_hold = 16'd0; gv_gr_hold = 16'd0;
    wait (!reset);
    repeat (4) @(negedge clk);

    // Plain read hold: measure gap between two consecutive plain read ready pulses.
    ga_grcg_exp = 1'b0; ga_grcg_cap = 1'b0; ga_write = 1'b0; ga_valid = 1'b1;
    cyc = 0; c1 = -1; c2 = -1;
    while (c2 < 0 && cyc < 500) begin
      @(posedge clk);
      if (ga_cpu_ready) begin
        if (c1 < 0) c1 = cyc;
        else        c2 = cyc;
      end
      cyc = cyc + 1;
    end
    @(negedge clk); ga_valid = 1'b0;
    gv_rd_hold = 16'(c2 - c1);
    repeat (120) @(negedge clk);

    // Plain write hold: measure gap between two consecutive plain single-byte write commits on gma_en/gma_we.
    ga_write = 1'b1; ga_valid = 1'b1;
    cyc = 0; c1 = -1; c2 = -1;
    while (c2 < 0 && cyc < 500) begin
      @(posedge clk);
      if (ga_gma_en && ga_gma_we) begin
        if (c1 < 0) c1 = cyc;
        else        c2 = cyc;
      end
      cyc = cyc + 1;
    end
    @(negedge clk); ga_valid = 1'b0; ga_write = 1'b0;
    gv_wr_hold = 16'(c2 - c1);
    repeat (120) @(negedge clk);

    // GRCG store hold: measure gap between two consecutive GRCG capture accepts.
    ga_grcg_exp = 1'b1; ga_write = 1'b1; ga_grcg_cap = 1'b1;
    cyc = 0; c1 = -1; c2 = -1;
    while (c2 < 0 && cyc < 500) begin
      @(posedge clk);
      if (ga_grcg_cl_ready) begin
        if (c1 < 0) c1 = cyc;
        else        c2 = cyc;
      end
      cyc = cyc + 1;
    end
    @(negedge clk); ga_grcg_cap = 1'b0; ga_grcg_exp = 1'b0; ga_write = 1'b0;
    gv_gr_hold = 16'(c2 - c1);
  end

  always @(posedge clk) begin
    ce_d <= video_ce;
    hs_d <= video_hsync;
    vs_d <= video_vsync;
    if (!reset) begin
      if (video_ce && !ce_d) ce_edges <= ce_edges + 32'd1;
      if (hs_d && !video_hsync) hs_pulses <= hs_pulses + 32'd1;
      if (vs_d && !video_vsync) vs_pulses <= vs_pulses + 32'd1;
    end
  end
endmodule

// OPNA timers: 144*(1024-NA) and 2304*(256-NB) master clocks (jt12_timers.v; NP2kai sound/opntimer.c:30,53).
module opna_probe #(parameter integer HZ = 50_000_000) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [31:0] cen_edges,
    output reg [31:0] ssg_edges,
    output reg [31:0] ta_clk,
    output reg [31:0] tb_clk
);
  reg  [15:0] io_addr = 16'h0188;
  reg         io_wr = 1'b0, io_rd = 1'b0;
  reg  [7:0]  io_din = 8'h00;
  wire [7:0]  io_dout;
  wire        io_rd_wait, io_wr_wait, cen_out;
  wire signed [19:0] snd_l, snd_r;
  wire        irq;
  reg  ce_d = 1'b0;
  reg signed [19:0] snd_prev = 20'sd0;
  integer n;

  pc9821_opna #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset),
      .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
      .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
      .extend(1'b1), .joystick(6'b111111),
      .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
      .cen_out(cen_out),
      .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0));

  task automatic wreg(input [7:0] sel, input [7:0] data);
    begin
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_addr = 16'h0188; io_din = sel;  io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
      repeat (2) @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_addr = 16'h018A; io_din = data; io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic stop_and_clear;
    begin
      wreg(8'h27, 8'h30);
      repeat (60) @(posedge clk);
    end
  endtask

  task automatic start_to_irq(input [7:0] ctrl);
    begin
      wreg(8'h27, ctrl);
      n = 0;
      while (!irq && n < 4_000_000) begin @(posedge clk); n = n + 1; end
    end
  endtask

  // Count public cen_out rising edges and SSG tone-A rising steps on public snd_l
  // (TP=16 => period 16*64 = 1024 cen = 64 ssg_cen, so each rising step represents 64 ssg_cen enables).
  always @(posedge clk) begin
    ce_d <= cen_out;
    snd_prev <= snd_l;
    if (!sample) begin
      if (cen_out && !ce_d) cen_edges <= cen_edges + 32'd1;
      if (snd_l - snd_prev > 20'sd500) ssg_edges <= ssg_edges + 32'd64;
    end
  end

  initial begin
    cen_edges = 32'd0; ssg_edges = 32'd0; ta_clk = 32'd0; tb_clk = 32'd0;
    wait (!reset);
    repeat (2000) @(posedge clk);
    // Program SSG tone A at TP=16 (15.6 kHz = 499.2 kHz / 32) on public snd_l.
    wreg(8'h00, 8'h10);
    wreg(8'h01, 8'h00);
    wreg(8'h07, 8'h3E);
    wreg(8'h08, 8'h0F);
    stop_and_clear;
    wreg(8'h24, 8'hF0);
    wreg(8'h25, 8'h00);
    start_to_irq(8'h05);
    ta_clk = 32'(n);
    stop_and_clear;
    wreg(8'h26, 8'hF0);
    start_to_irq(8'h0A);
    tb_clk = 32'(n);
  end
endmodule

// Rate register 0xA468 bits 2:0 selects NP2kai sound/pcm86c.c:35 pcm86rate8[]; observed via public snd_phase[14].
module pcm86_probe #(parameter integer HZ = 50_000_000,
                     parameter [2:0] RATE = 3'd0) (
    input wire clk,
    input wire reset,
    input wire sample,
    output reg [31:0] ticks
);
  reg  [15:0] io_addr = 16'h0A468;
  reg         io_wr = 1'b0;
  reg  [7:0]  io_din = 8'h00;
  wire [7:0]  io_dout;
  wire        io_wr_wait;
  wire signed [15:0] snd_l, snd_r;
  wire [14:0] snd_phase;
  wire        irq;
  wire [15:0] dbg_count;
  reg  msb_d = 1'b0;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .soft_reset(1'b0),
      .reg_sel(io_addr[3:1]), .io_wr(io_wr), .io_din(io_din),
      .io_dout(io_dout), .io_wr_wait(io_wr_wait),
      .snd_l(snd_l), .snd_r(snd_r), .snd_phase(snd_phase), .irq(irq), .dbg_count(dbg_count),
      .mem_valid(), .mem_ready(1'b0), .mem_write(),
      .mem_addr(), .mem_wdata(), .mem_rdata(8'd0), .mem_resp_valid(1'b0));

  initial begin
    ticks = 32'd0;
    wait (!reset);
    @(negedge clk);
    io_addr = 16'h0A468; io_din = {5'b00000, RATE}; io_wr = 1'b1;
    @(negedge clk);
    io_wr = 1'b0;
  end

  always @(posedge clk) begin
    msb_d <= snd_phase[14];
    if (msb_d && !snd_phase[14] && !sample) ticks <= ticks + 32'd1;
  end
endmodule

// Behavioral sweep of all 8 PCM86 sample rates (z0..z7) via public snd_phase[14] wrap timing.
module pcm86_rates_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] win_ns [0:7],
    output reg        done
);
  reg  [15:0] io_addr = 16'h0A468;
  reg         io_wr = 1'b0;
  reg  [7:0]  io_din = 8'h00;
  wire [7:0]  io_dout;
  wire        io_wr_wait;
  wire signed [15:0] snd_l, snd_r;
  wire [14:0] snd_phase;
  wire        irq;
  wire [15:0] dbg_count;
  integer     r, k;
  time        t0;
  reg         prev_msb;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .soft_reset(1'b0),
      .reg_sel(io_addr[3:1]), .io_wr(io_wr), .io_din(io_din),
      .io_dout(io_dout), .io_wr_wait(io_wr_wait),
      .snd_l(snd_l), .snd_r(snd_r), .snd_phase(snd_phase), .irq(irq), .dbg_count(dbg_count),
      .mem_valid(), .mem_ready(1'b0), .mem_write(),
      .mem_addr(), .mem_wdata(), .mem_rdata(8'd0), .mem_resp_valid(1'b0));

  initial begin
    done = 1'b0;
    for (r = 0; r < 8; r = r + 1) win_ns[r] = 32'd0;
    wait (!reset);
    for (r = 0; r < 8; r = r + 1) begin
      @(negedge clk);
      io_addr = 16'h0A468; io_din = {5'b00000, r[2:0]}; io_wr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 1'b0;
      // Sync to first falling edge of snd_phase[14], then time 16 full periods.
      prev_msb = snd_phase[14];
      while (!(prev_msb && !snd_phase[14])) begin prev_msb = snd_phase[14]; @(posedge clk); end
      t0 = $time;
      for (k = 0; k < 16; k = k + 1) begin
        prev_msb = snd_phase[14];
        while (!(prev_msb && !snd_phase[14])) begin prev_msb = snd_phase[14]; @(posedge clk); end
      end
      win_ns[r] = 32'($time - t0);
    end
    done = 1'b1;
  end
endmodule

module crtc_probe (
    input wire clk,
    input wire reset,
    input wire sample,
    input wire pixel_ce,
    output reg [15:0] lines,
    output reg [15:0] frames,
    output reg [15:0] de_line,
    output reg [31:0] line_ns,
    output reg [31:0] frame_ns,
    output reg [15:0] hs_width_ns
);
  reg  [7:0] io_addr = 8'h60;
  wire [7:0] io_dout;
  wire       hs_out, vs_out, de_out;

  pc9821_crtc dut (
      .clk_sys(clk), .rst_n_sys(!reset), .rst_n_vid(!reset), .pixel_ce(pixel_ce),
      .gfx_win_on(1'b0),
      .io_wr(1'b0), .io_rd(1'b0), .io_addr(io_addr), .io_din(8'h00), .io_dout(io_dout),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .wk_tr_read(1'b0), .wk_tr_addr(14'd0),
      .ank_word(16'h0000), .jc_rd_q(32'd0), .cg_ram_vid_q(8'h00),
      .vsync_irq_arm(1'b0),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );

  reg        hs_d = 1'b1, vs_d = 1'b1;
  reg        hs_seen = 1'b0, hs_width_done = 1'b0, vs_seen = 1'b0;
  reg [31:0] t_hs = 32'd0, t_vs = 32'd0;
  reg [15:0] de_acc = 16'd0;

  initial begin
    lines = 16'd0; frames = 16'd0; de_line = 16'd0;
    line_ns = 32'd0; frame_ns = 32'd0; hs_width_ns = 16'd0;
  end

  always @(posedge clk) begin
    hs_d <= hs_out;
    vs_d <= vs_out;
  end

  always @(posedge clk) begin
    if (!reset && hs_d && !hs_out) begin
      if (!hs_seen) begin
        t_hs    <= $time;
        hs_seen <= 1'b1;
      end else if (line_ns == 32'd0) begin
        line_ns <= $time - t_hs;
        t_hs    <= $time;
      end
    end
    if (!reset && !hs_d && hs_out && hs_seen && !hs_width_done) begin
      hs_width_ns   <= 16'($time - t_hs);
      hs_width_done <= 1'b1;
    end
    if (!reset && vs_d && !vs_out) begin
      if (!vs_seen) begin
        t_vs    <= $time;
        vs_seen <= 1'b1;
      end else if (frame_ns == 32'd0) frame_ns <= $time - t_vs;
    end
  end

  always @(posedge clk) begin
    if (!reset && !sample) begin
      if (pixel_ce && de_out) de_acc <= de_acc + 16'd1;
      if (hs_d && !hs_out) begin
        lines <= lines + 16'd1;
        if (lines == 16'd1) de_line <= de_acc;
        de_acc <= 16'd0;
      end
      if (vs_d && !vs_out) frames <= frames + 16'd1;
    end
  end
endmodule

module mpu_rate_probe #(parameter integer HZ = 50_000_000) (
    input  wire        clk,
    input  wire        reset,
    output reg  [31:0] bit_ns,
    output reg  [31:0] hclk_ns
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
  reg  [7:0]  rb;
  localparam integer NS_PER_CYCLE = 1_000 / (HZ / 1_000_000);

  pc9821_mpu #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic poll_byte(output [7:0] b, output integer waited);
    begin
      waited = 0;
      @(negedge clk);
      cs = 1'b1; addr = 16'hE0D2; wr = 1'b0; rd = 1'b0;
      #1;
      while (dout[7] !== 1'b0 && waited < HZ) begin
        @(posedge clk);
        waited = waited + 1;
        #1;
      end
      @(negedge clk);
      addr = 16'hE0D0; rd = 1'b1;
      #1;
      b = dout;
      @(posedge clk);
      waited = waited + 1;
      @(negedge clk);
      rd = 1'b0; cs = 1'b0;
    end
  endtask

  initial begin
    bit_ns  = 32'd0;
    hclk_ns = 32'd0;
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

    // Program clock-to-host quarter=1 (0xE7 0x04 -> 1 tick = 5 ms at default tempo 100, timebase 120) and enable (0x95).
    bus_wr(16'hE0D2, 8'hE7);
    bus_wr(16'hE0D0, 8'h04);
    bus_wr(16'hE0D2, 8'h95);
    // Drain ACKs and the immediate first 0xFD, then measure the period between consecutive 0xFD bytes.
    rb = 8'h00;
    while (rb !== 8'hFD) poll_byte(rb, c);
    rb = 8'h00;
    while (rb !== 8'hFD) poll_byte(rb, c);
    hclk_ns = c * NS_PER_CYCLE;
  end
endmodule

// BIOS 31 kHz SYNC block: NP2kai bios/bios18.c gdcmastersync[2].
module crtc31_probe (
    input wire clk,
    input wire reset,
    input wire sample,
    input wire pixel_ce,
    output reg [31:0] frame_ns,
    output reg [31:0] line_ns,
    output reg [15:0] lines
);
  reg  [7:0] io_addr = 8'h60, io_din = 8'h00;
  reg        io_wr = 1'b0;
  wire [7:0] io_dout;
  wire       hs_out, vs_out, de_out;
  pc9821_crtc dut (
      .clk_sys(clk), .rst_n_sys(!reset), .rst_n_vid(!reset), .pixel_ce(pixel_ce),
      .crt31k(1'b1), .gfx_win_on(1'b0),
      .io_wr(io_wr), .io_rd(1'b0), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .wk_tr_read(1'b0), .wk_tr_addr(14'd0),
      .ank_word(16'h0000), .jc_rd_q(32'd0), .cg_ram_vid_q(8'h00),
      .vsync_irq_arm(1'b0),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );
  task automatic put(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_din = d; io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0;
      repeat (4) @(negedge clk);
    end
  endtask
  reg     vs_d = 1'b1, hs_d = 1'b1;
  integer n_vs = 0, n_hs = 0;
  real    t_v0 = 0.0, t_v1 = 0.0, t_h0 = 0.0, t_h1 = 0.0;
  always @(posedge clk) begin
    vs_d <= vs_out;
    hs_d <= hs_out;
    if (!reset && !sample && vs_d && !vs_out) begin
      n_vs = n_vs + 1;
      if (n_vs == 3) t_v0 = $realtime;
      if (n_vs == 6) t_v1 = $realtime;
    end
    if (!reset && !sample && hs_d && !hs_out && n_vs >= 3 && n_vs < 6) begin
      if (n_hs == 0) t_h0 = $realtime;
      t_h1 = $realtime;
      n_hs = n_hs + 1;
    end
  end
  initial begin
    frame_ns = 32'd0; line_ns = 32'd0; lines = 16'd0;
    wait (!reset);
    repeat (8) @(negedge clk);
    put(8'h62, 8'h0F);
    put(8'h60, 8'h10); put(8'h60, 8'h4E); put(8'h60, 8'h47); put(8'h60, 8'h0C);
    put(8'h60, 8'h07); put(8'h60, 8'h0D); put(8'h60, 8'h90); put(8'h60, 8'h89);
    io_addr = 8'h60;
    wait (sample);
    if (n_vs >= 6) begin
      frame_ns = 32'((t_v1 - t_v0) / 3.0);
      line_ns  = 32'((t_h1 - t_h0) * 10.0 / real'(n_hs - 1));
      lines    = 16'(n_hs);
    end
  end
endmodule

// ---- Nine additional SYS_CLOCK_HZ-parameterized module probes ----

module cpu_throttle_probe #(parameter integer HZ = 50_000_000,
                            parameter [3:0]   SEL = 4'd5) (
    input  wire clk,
    input  wire reset,
    input  wire sample,
    output reg [31:0] ce_cnt
);
  wire cpu_ce;
  pc9821_cpu_throttle #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset_n(!reset), .speed_sel(SEL), .cpu_ce(cpu_ce)
  );
  initial ce_cnt = 32'd0;
  always @(posedge clk) begin
    if (!reset && !sample && cpu_ce) ce_cnt <= ce_cnt + 32'd1;
  end
endmodule

module disk_led_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] hold_ns
);
  reg  ata_xfer = 1'b0;
  wire led_disk, led_fdd;
  time t0;
  pc9821_disk_led #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset), .ata_xfer(ata_xfer), .cd_xfer(1'b0),
      .fdc_x_st(3'd0), .led_disk(led_disk), .led_fdd(led_fdd)
  );
  initial begin
    hold_ns = 32'd0;
    wait (!reset);
    repeat (4) @(negedge clk);
    ata_xfer = 1'b1;
    @(posedge clk);
    @(negedge clk);
    ata_xfer = 1'b0;
    t0 = $time;
    while (led_disk) @(posedge clk);
    hold_ns = 32'($time - t0);
  end
endmodule

module input_remap_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    input  wire sample,
    output reg [15:0] toggles,
    output reg [31:0] per_ns
);
  wire [24:0] ps2_mouse_out;
  reg         tog_d = 1'b0;
  reg         have_t0 = 1'b0;
  time        t0 = 0;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_input_remap #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset),
      .ctrl_mode(3'd3), .osd_mouse_speed(2'd0), .kmp_reset_req(1'b0),
      .ioctl_download(1'b0), .ioctl_index(16'd0), .ioctl_wr(1'b0),
      .ioctl_addr(27'd0), .ioctl_dout(16'd0), .ioctl_wait(),
      .joy1_dig_in(14'h0001), .joy2_dig_in(14'd0), .joy3_dig_in(14'd0), .joy4_dig_in(14'd0),
      .joy1_ana_in(16'd0), .joy2_ana_in(16'd0), .joy3_ana_in(16'd0), .joy4_ana_in(16'd0),
      .ps2_mouse_in(25'd0), .ps2_mouse_ext_in(16'd0),
      .kbd_virt_valid(1'b0), .kbd_virt_pressed(1'b0), .kbd_virt_code(7'd0), .kbd_layer_active(1'b0),
      .kbd_lut_clear(), .kbd_lut_we(), .kbd_lut_waddr(), .kbd_lut_wdata(), .kbd_lut_restore(),
      .kbd_chord_cfg_we(), .kbd_chord_mod(), .kbd_chord_key(),
      .kbd_layer_set_we(), .kbd_layer_set_val(), .kbd_aux_layer_tog(), .kbd_aux_layer_hold(),
      .kbd_aux_valid(), .kbd_aux_pressed(), .kbd_aux_code(), .kbd_aux_ready(1'b1),
      .joy1_dig_out(), .joy2_dig_out(), .joy1_ana_out(), .joy2_ana_out(),
      .ps2_mouse_out(ps2_mouse_out),
      .shift_toast_mode(), .kmp_toast_stb(), .kmp_toast_reset()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  initial begin toggles = 16'd0; per_ns = 32'd0; end
  always @(posedge clk) begin
    if (reset) begin
      tog_d <= ps2_mouse_out[24];
    end else begin
      tog_d <= ps2_mouse_out[24];
      if (!sample && (ps2_mouse_out[24] != tog_d)) begin
        toggles <= toggles + 16'd1;
        if (!have_t0) begin
          t0      <= $time;
          have_t0 <= 1'b1;
        end else if (per_ns == 32'd0) begin
          per_ns <= 32'($time - t0);
        end
      end
    end
  end
endmodule

module sdram_phase_ctl_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] wdog_ns
);
  reg        cs = 1'b0, wr = 1'b0;
  reg [15:0] addr = 16'h5FF0;
  reg  [7:0] din = 8'h00;
  wire [7:0] dout;
  wire       step_req, step_up;
  reg        step_ack = 1'b0;
  time       t0;

  pc9821_sdram_phase_ctl #(.SYS_CLOCK_HZ(HZ), .WDOG_MS(20)) dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .din(din),
      .dout(dout), .step_req(step_req), .step_up(step_up),
      .step_ack_async(step_ack), .fault_async(1'b0)
  );
  always @(posedge clk) step_ack <= step_req;

  initial begin
    wdog_ns = 32'd0;
    wait (!reset);
    repeat (8) @(posedge clk);
    @(negedge clk); cs = 1'b1; addr = 16'h5FF0; din = 8'h01; wr = 1'b1;
    @(posedge clk);
    t0 = $time;
    @(negedge clk); wr = 1'b0; cs = 1'b0;
    while (!dout[2]) @(posedge clk);
    wdog_ns = 32'($time - t0);
  end
endmodule

module fdc_log_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [23:0] dt,
    output reg        done
);
  reg        io_stb = 1'b0, io_wr = 1'b0;
  reg [15:0] io_addr = 16'h0092;
  reg  [7:0] io_data = 8'h00;
  wire [7:0] log_byte;
  wire       log_we;

  pc9821_fdc_log #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset), .io_stb(io_stb), .io_wr(io_wr),
      .io_addr(io_addr), .io_data(io_data), .fdc_irq(1'b0), .fdc_state(8'h00),
      .log_byte(log_byte), .log_we(log_we), .log_accept(1'b1)
  );

  // Decode 7-byte records {0xA5, type, t[23:16], t[15:8], t[7:0], a, b}; capture type 0x50 timestamps.
  reg  [2:0] bidx = 3'd0;
  reg  [7:0] rec [0:6];
  reg        have_t1 = 1'b0;
  reg [23:0] t1 = 24'd0;
  always @(posedge clk) begin
    if (log_we) begin
      if (bidx == 3'd0) begin
        if (log_byte == 8'hA5) begin rec[0] <= log_byte; bidx <= 3'd1; end
      end else begin
        rec[bidx] <= log_byte;
        if (bidx == 3'd6) begin
          bidx <= 3'd0;
          if (rec[1] == 8'h50) begin
            if (!have_t1) begin
              t1      <= {rec[2], rec[3], rec[4]};
              have_t1 <= 1'b1;
            end else if (!done) begin
              dt   <= {rec[2], rec[3], rec[4]} - t1;
              done <= 1'b1;
            end
          end
        end else begin
          bidx <= bidx + 3'd1;
        end
      end
    end
  end

  initial begin
    dt = 24'd0; done = 1'b0;
    wait (!reset);
    #100_000; // let alive record flush
    @(negedge clk); io_stb = 1'b1; io_wr = 1'b1; io_addr = 16'h0092; io_data = 8'h11;
    @(posedge clk);
    @(negedge clk); io_stb = 1'b0;
    #5_000_000; // 5 ms = 500 ticks of 10 us
    @(negedge clk); io_stb = 1'b1; io_wr = 1'b1; io_addr = 16'h0092; io_data = 8'h22;
    @(posedge clk);
    @(negedge clk); io_stb = 1'b0;
  end
endmodule

module gdc_log_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [15:0] dt,
    output reg        done
);
  reg        io_wr = 1'b0;
  reg [15:0] io_addr = 16'h0062;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] log_byte;
  wire       log_we;

  pc9821_gdc_log #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset), .io_wr(io_wr), .io_addr(io_addr), .io_din(io_din),
      .vline(10'd0), .tram_we(1'b0), .tram_addr(14'd0), .tram_din(8'h00),
      .log_byte(log_byte), .log_we(log_we), .log_accept(1'b1)
  );

  // Decode 7-byte records {0xA5, type, t[15:8], t[7:0], v[15:8], v[7:0], val}; capture type 0x11 timestamps.
  reg  [2:0] bidx = 3'd0;
  reg  [7:0] rec [0:6];
  reg        have_t1 = 1'b0;
  reg [15:0] t1 = 16'd0;
  always @(posedge clk) begin
    if (log_we) begin
      if (bidx == 3'd0) begin
        if (log_byte == 8'hA5) begin rec[0] <= log_byte; bidx <= 3'd1; end
      end else begin
        rec[bidx] <= log_byte;
        if (bidx == 3'd6) begin
          bidx <= 3'd0;
          if (rec[1] == 8'h11) begin
            if (!have_t1) begin
              t1      <= {rec[2], rec[3]};
              have_t1 <= 1'b1;
            end else if (!done) begin
              dt   <= {rec[2], rec[3]} - t1;
              done <= 1'b1;
            end
          end
        end else begin
          bidx <= bidx + 3'd1;
        end
      end
    end
  end

  initial begin
    dt = 16'd0; done = 1'b0;
    wait (!reset);
    #100_000;
    @(negedge clk); io_wr = 1'b1; io_addr = 16'h0062; io_din = 8'h0C;
    @(posedge clk);
    @(negedge clk); io_wr = 1'b0;
    #15_000_000; // 15 ms = 15 ticks of 1 ms
    @(negedge clk); io_wr = 1'b1; io_addr = 16'h0062; io_din = 8'h0D;
    @(posedge clk);
    @(negedge clk); io_wr = 1'b0;
  end
endmodule

module atapi_log_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [15:0] dt,
    output reg        done
);
  reg        io_wr = 1'b0;
  reg [15:0] io_addr = 16'h0432;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout, log_byte;
  wire       io_own, irq, xfer, log_we;

  `PC9821_ATAPI_ADDR_DECODE(cd_dec, io_addr)
  `PC9821_ATAPI_BANK_LATCH(cd_dec, clk, !reset, io_wr, io_addr, io_din)
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_atapi #(.AUDIO_EN(1'b0), .LOG_EN(1'b1), .SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .rst_n(!reset),
      .io_rd(1'b0), .io_wr(io_wr),
      .tf_sel(cd_dec_tf_sel), .tf_reg(cd_dec_tf_reg),
      .ctl_sel(cd_dec_ctl_sel), .ctl_addr(cd_dec_ctl_addr),
      .bank1_in(cd_dec_bank1), .bank_b2_in(cd_dec_bank_b2),
      .io_din(io_din),
      .io_dout(io_dout), .io_own(io_own), .irq(irq), .xfer(xfer),
      .img_mounted(1'b0), .img_size(64'd0),
      .sd_lba(), .sd_blk_cnt(), .sd_rd(), .sd_ack(1'b0),
      .sd_buff_wr(1'b0), .sd_buff_addr(13'd0), .sd_buff_dout(16'd0),
      .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0),
      .cdda_flush(), .cdda_wr(), .cdda_data(),
      .log_byte(log_byte), .log_we(log_we), .log_accept(1'b1)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // Alive (type 0x0F) and ctl (type 0x07) are both 5-byte records: {0xA5, type, t[15:8], t[7:0], payload}.
  reg  [2:0] bidx = 3'd0;
  reg  [7:0] rec [0:4];
  reg        have_t1 = 1'b0;
  reg [15:0] t1 = 16'd0;
  always @(posedge clk) begin
    if (log_we) begin
      if (bidx == 3'd0) begin
        if (log_byte == 8'hA5) begin rec[0] <= log_byte; bidx <= 3'd1; end
      end else begin
        rec[bidx] <= log_byte;
        if (bidx == 3'd4) begin
          bidx <= 3'd0;
          if (rec[1] == 8'h07) begin
            if (!have_t1) begin
              t1      <= {rec[2], rec[3]};
              have_t1 <= 1'b1;
            end else if (!done) begin
              dt   <= {rec[2], rec[3]} - t1;
              done <= 1'b1;
            end
          end
        end else begin
          bidx <= bidx + 3'd1;
        end
      end
    end
  end

  initial begin
    dt = 16'd0; done = 1'b0;
    wait (!reset);
    #100_000;
    @(negedge clk); io_wr = 1'b1; io_addr = 16'h0432; io_din = 8'h01; // select bank 1
    @(posedge clk);
    @(negedge clk); io_wr = 1'b0;
    repeat (4) @(posedge clk);
    @(negedge clk); io_wr = 1'b1; io_addr = 16'h074C; io_din = 8'h00; // ctl event 1
    @(posedge clk);
    @(negedge clk); io_wr = 1'b0;
    #15_000_000; // 15 ms = 15 ticks of 1 ms
    @(negedge clk); io_wr = 1'b1; io_addr = 16'h074C; io_din = 8'h02; // ctl event 2
    @(posedge clk);
    @(negedge clk); io_wr = 1'b0;
  end
endmodule

module video_mon_probe #(parameter integer HZ = 50_000_000) (
    input  wire clk,
    input  wire reset,
    output reg [31:0] lo_ns,
    output reg [31:0] hi_ns
);
  wire tx;
  time t0, t1;
  pc9821_video_mon #(.VCLK_HZ(1000), .SYS_CLOCK_HZ(HZ)) dut (
      .clk_vid(clk), .ce(1'b1), .hs(1'b1), .vs(1'b1), .de(1'b0),
      .fifo_ev(1'b0), .clk_sys(clk), .tx(tx)
  );
  initial begin
    lo_ns = 32'd0; hi_ns = 32'd0;
    wait (!reset);
    while (tx !== 1'b1) @(posedge clk);
    while (tx !== 1'b0) @(posedge clk);
    t0 = $time;
    while (tx === 1'b0) @(posedge clk);
    t1 = $time;
    lo_ns = 32'(t1 - t0);
    while (tx === 1'b1) @(posedge clk);
    hi_ns = 32'($time - t1);
  end
endmodule

// Behavioral 50x time-scaled MT32-Pi LCD auto-hide hold probe: LCD_HOLD = 2 * SYS_CLOCK_HZ.
module mt32pi_link_probe #(parameter integer HZ = 1_000_000) (
    input  wire clk_sys,
    input  wire reset,
    output reg [31:0] hold_ns
);
  reg clk_audio = 1'b0;
  always #20 clk_audio = ~clk_audio;

  reg        sda_m = 1'b1, scl_m = 1'b1;
  wire [6:0] user_out;
  wire       sda = sda_m & user_out[0];
  wire [6:0] user_in = {1'b0, 1'b0, 1'b1, scl_m, 1'b0, 1'b1, sda};

  // Continuous short video raster (16 lines/frame -> ~115 us frame) so lcd_en pulses frequently.
  reg [7:0] hc = 8'd0, vc = 8'd0;
  reg       vs = 1'b0, de = 1'b0;
  always @(posedge clk_audio) begin
    hc <= (hc == 8'd179) ? 8'd0 : hc + 8'd1;
    if (hc == 8'd179) vc <= (vc == 8'd15) ? 8'd0 : vc + 8'd1;
    vs <= (vc < 8'd2);
    de <= (hc >= 8'd20) && (vc >= 8'd4) && (vc < 8'd14);
  end

  wire [23:0] rgb_out;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk_sys(clk_sys), .clk_audio(clk_audio),
      .clk_vid(clk_audio), .vid_ce(1'b1), .vid_vs(vs), .vid_de(de),
      .rgb_in(24'h000000), .rgb_out(rgb_out),
      .osd_info(2'd3), .info_req(), .info(),
      .reset(reset),
      .osd_off(1'b0), .osd_fluidsynth(1'b0), .osd_rom(2'd0), .osd_soundfont(3'd0),
      .mpu_tx(1'b1), .uart_midi(1'b0), .level_code(5'd31),
      .user_in(user_in), .user_out(user_out),
      .use_pi(), .mpu_present(), .uart_tx(),
      .present(), .vol_code(), .pi_l(), .pi_r(), .pi_stb()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  task automatic half; repeat (24) @(posedge clk_audio); endtask
  task automatic i2c_start; sda_m = 1'b1; scl_m = 1'b1; half; sda_m = 1'b0; half; scl_m = 1'b0; half; endtask
  task automatic i2c_stop;  sda_m = 1'b0; half; scl_m = 1'b1; half; sda_m = 1'b1; half; endtask
  task automatic i2c_byte(input [7:0] v);
    integer b;
    begin
      for (b = 7; b >= 0; b = b - 1) begin
        sda_m = v[b]; half; scl_m = 1'b1; half; scl_m = 1'b0; half;
      end
      sda_m = 1'b1; half; scl_m = 1'b1; half; scl_m = 1'b0; half;
    end
  endtask

  reg  lit_seen = 1'b0;
  time t_first = 0, t_last = 0;
  always @(posedge clk_audio) begin
    if (rgb_out != 24'h000000) begin
      if (!lit_seen) begin
        t_first  <= $time;
        lit_seen <= 1'b1;
      end
      t_last <= $time;
    end
  end

  initial begin
    hold_ns = 32'd0;
    wait (!reset);
    #100_000;
    // Send a short SSD1306 frame write (address 0x3C, control 0x40, 16 lit bytes) so lcd_update toggles.
    i2c_start;
    i2c_byte(8'h78);
    i2c_byte(8'h40);
    repeat (16) i2c_byte(8'hFF);
    i2c_stop;
    // Wait until well past the 40 ms scaled hold, then report observed lit window duration.
    #50_000_000;
    if (lit_seen) hold_ns = 32'(t_last - t_first);
  end
endmodule
