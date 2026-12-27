`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_IO_LATENCY_PROFILE: The OSD's CPU IO port timing field (pc9821_iobus io_timing_xe10), measured end to end through the real pc9821_iobus at 50 MHz: FAST (0, the default) is today's table EXACTLY - every class but the 8253 WRITE is the FSM floor IO_MIN_HOLD = 4 (0x005F both ways: its write is posted), the 8253 write the ITF self-test's one 2.4576 MHz tick (21 clk), and a word access two floors; XE10 (1) makes each WHOLE I/O instruction - the bus time measured here plus the core CPU's own 8 clk_sys around it (docs/probes/core/KIT2-CORE-SPEED.TXT: `in al,dx` 12 clk in Fast around a 4-clk access) - the Xe10's measured time within one clk and never short of it, every value the net_ns of an XE10T /IO row (docs/probes/XE10T-XE10.TXT): default read 791.5 / write 823.3 ns, 0x5F read 788.4 (its write posted, the floor), EGC 0x6A read 349.7, the fast write class 314.7-317.9 on 0x6A, 0x7E, 0x64 and 0xA4, text GDC 413.3, graphics GDC 639.0, the 8253 read 791.5 and write at the default write, the EGC file's even read 5989.1 and odd read 791.5, 0x09A0/0x09A8 352.9 and 0x0FAA 254.3 - and a 16-bit access costs ONE class (R16_005C 791.5, R16_0188 788.4, W16_04A8 314.7; within ONE clk, the high lane's walk cycle taken out of the hold as kit 13's same-binary run shows the word at the byte class: docs/probes/KIT13-XE10-MISAL2.TXT IOOW_4 317.9, IOIW_0 791.5), and a word read at 0x0FAA, whose class leaves no room for that credit at 50 MHz, stays within two clk of 254.3 ns rather than wrapping the hold (the one Xe10 access below Fast's, two 4-clk floors, at 50 MHz); XE10W /MISAL2's word I/O (docs/probes/XE10W-XE10-MIS2RUN1.TXT and -MIS2RUN2.TXT) holds within one clk too, the odd word read within two: the CG latches 0xA3 and 0xA5 write at the fast class (0xA3 317.8 ns, IOOB_3 699.4 less W8_00A4 314.7 and IOIB_3's inc/dec 66.9), a word WRITE at lanes 1-2 costs one class like a pair (IOOW_5 `out dx,ax` at 0xA5 317.9 = IOOW_4 at 0xA4 317.9), and a word READ there both lanes' classes less 127.1 ns (IOIW_1 `in ax,dx` at 0x31 1455.9 against IOIW_0/IOIW_2 at 0x30/0x32 791.5), with Fast's floors unmoved; a 16-bit read of the IDE data port costs 496 ns (XE10T `T IDE R8NEXT`, 569 ns a `rep insw` word, less the 73 ns of REP INS itself) and a byte read the default class; and `in al,dx` at 0x02 and 0xA0 sits on kit 2's SPEED (docs/probes/KIT2-XE10-SPEED.TXT: 802.30 and 650.77 ns net) within XE10T's own disagreement with it plus one clk; no other Xe10 access is faster than its Fast one, and a third iobus whose input is flipped at run time, with no reset, measures Fast's list before the flip and Xe10's after it, access for access. FAIL-FIRST: before the field the bus had no Xe10 table at run time (IO_LATENCY_PROFILE was a compile-time parameter), and the faithful table it replaces charged IO.TXT's times on the bus alone, 8 clk (160 ns) over the machine's instruction, and two classes for a word; before XE10W the default write class priced 0xA3 (840 ns) and 0xA5, and the odd word paid two full classes (IOOW_5 1160 ns, IOIW_1 1600 ns); before kit 13 every word paid the walk cycle on top of its class (IOOW_4 340 ns, IOIW_0 and R16_005C 820 ns, the IDE data word read 520 ns at 50 MHz, more than one clk over the machine).

`default_nettype none

module tb_pc9821_io_latency_profile;

  localparam integer CLK_HZ = 50_000_000;
  localparam integer CLK_NS = 1_000_000_000 / CLK_HZ;

  localparam integer NS_DEF_R    = 792;
  localparam integer NS_DEF_W    = 823;
  localparam integer NS_5F_R     = 792;
  localparam integer NS_EGC_R    = 350;
  localparam integer NS_FAST_W   = 318;
  localparam integer NS_GDC1_R   = 414;
  localparam integer NS_GDC2_R   = 639;
  localparam integer NS_PIT_R    = 792;
  // The 8253 write is not an XE10T row; IO.TXT priced 0x77's write (PITCTL 861.5) at its own
  // default write class (the OPNA's 864.7/861.5), so it is the default write here.
  localparam integer NS_PIT_W    = 823;
  localparam integer NS_EGCF_HI  = 5990;
  localparam integer NS_EGCF_LO  = 792;
  localparam integer NS_9A0      = 353;
  localparam integer NS_FAA      = 255;
  localparam integer NS_W16_5C   = 792;
  localparam integer NS_W16_188  = 792;
  // Kit 2's SPEED, the same machine by a third method (docs/probes/KIT2-XE10-SPEED.TXT,
  // speed_decode.py: `IN02 852.31 ns/op net 802.30 ns`, `INA0 700.78 ns/op net 650.77 ns`):
  // `in al,dx` at 0x02 (the default class) and 0xA0 (the graphics GDC) less its dec/jnz shell.
  localparam integer NS_SPEED_IN02 = 802;
  localparam integer NS_SPEED_INA0 = 651;
  // XE10W /MISAL2's word I/O rows, the Xe10's net_ns (docs/probes/XE10W-XE10-MIS2RUN1.TXT and
  // -MIS2RUN2.TXT, decoded by xe10t_decode.py; n = 1024 accesses per row, both runs alike):
  localparam integer NS_IOOW_4 = 318;
  localparam integer NS_IOOW_5 = 318;
  localparam integer NS_A3_W   = 318;
  localparam integer NS_IOIW_0 = 792;
  localparam integer NS_IOIW_2 = 792;
  localparam integer NS_IOIW_1 = 1456;
  // The IDE data port, 16 bits wide: XE10T's `rep insw` takes 358 PIT counts a sector (docs/probes/XE10T-XE10.TXT,
  // `T IDE R8NEXT`), 569 ns a word, less the Xe10's own REP INS share, 73 ns (XAUTO2-XE10-IOK.TXT INSW_000A
  // 864.3 ns against R16_000A's net 791). A byte read is the default class (KIT1-XE10-IDEPROBE.TXT IDEDAT0 = ATASTAT).
  localparam integer NS_IDE_W16 = 496;
  // 0xA1: the Xe10 takes as long for a 0xA1, 0xA3 byte-write pair as for a 0xA3, 0xA4 pair (xe10t_decode.py pit_ns:
  // docs/probes/XE10T-XE10.TXT `CGSEL` 705.7, docs/probes/XE10W-XE10-MIS2RUN1.TXT `IOOB_3` 705.8), so 0xA1 costs
  // what 0xA4 does, NS_IOOW_4.
  localparam integer NS_A1_W   = NS_IOOW_4;

  localparam integer CPU_CYC = 8;

  localparam integer MIN_FLOOR = 4;
  localparam integer MIN_PIT   = 21;
  localparam integer MIN_PIT_R = MIN_FLOOR;

  // ==== DUT ====
  reg clk = 1'b0;
  always #10 clk = ~clk;

  reg reset = 1'b1;

  localparam integer NM = 34;
  wire [15:0] f_c [0:NM-1];
  wire [15:0] x_c [0:NM-1];
  wire [15:0] s_c [0:NM-1];
  wire        f_done, x_done, s_done;
  reg         f_go = 1'b0, x_go = 1'b0, s_go = 1'b0;
  reg         s_xe10 = 1'b0;

  localparam integer M_DEF_R = 0,  M_DEF_W = 1,  M_5F_R = 2,  M_5F_W = 3,
                     M_EGC_R = 4,  M_EGC_W = 5,  M_7E_W = 6,  M_64_W = 7,  M_A4_W = 8,
                     M_GDC1_R = 9, M_GDC2_R = 10, M_PIT_R = 11, M_PIT_W = 12,
                     M_EGCF_EVEN_R = 13, M_EGCF_ODD_R = 14, M_9A0_R = 15, M_9A8_R = 16,
                     M_FAA_R = 17, M_W16_5C = 18, M_W16_188 = 19, M_W16_4A8_W = 20,
                     M_02_R = 21, M_A0_R = 22,
                     M_A3_W = 23, M_W16_A4_W = 24, M_W16_A5_W = 25,
                     M_W16_30 = 26, M_W16_32 = 27, M_W16_31 = 28,
                     M_IDE_W16_R = 29, M_IDE_B_R = 30, M_IDE_W16_W = 31,
                     M_A1_W = 32, M_W16_FAA = 33;

  lat_probe #(.HZ(CLK_HZ), .NM(NM)) p_fast (.clk(clk), .reset(reset), .xe10(1'b0), .go(f_go),
                                            .done(f_done), .c(f_c));
  lat_probe #(.HZ(CLK_HZ), .NM(NM)) p_xe10 (.clk(clk), .reset(reset), .xe10(1'b1), .go(x_go),
                                            .done(x_done), .c(x_c));
  lat_probe #(.HZ(CLK_HZ), .NM(NM)) p_sw   (.clk(clk), .reset(reset), .xe10(s_xe10), .go(s_go),
                                            .done(s_done), .c(s_c));

  // ==== CHECKS ====
  integer errors = 0;
  integer k;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  function automatic integer ns_of(input integer cycles);
    begin
      ns_of = (cycles * 1000) / (CLK_HZ / 1_000_000);
    end
  endfunction

  task automatic check_x(input string which, input [15:0] cycles, input integer expected_ns,
                         input integer slack);
    integer got;
    begin
      got = ns_of(cycles + CPU_CYC);
      if (got < expected_ns)
        fail($sformatf("Xe10 %0s costs %0d ns (bus %0d clk + CPU %0d), SHORT of the machine's %0d ns",
                       which, got, cycles, CPU_CYC, expected_ns));
      else if (got > expected_ns + slack * CLK_NS)
        fail($sformatf("Xe10 %0s costs %0d ns (bus %0d clk + CPU %0d), more than %0d clk above the machine's %0d ns",
                       which, got, cycles, CPU_CYC, slack, expected_ns));
    end
  endtask

  task automatic check_cyc(input string which, input [15:0] cycles, input integer expected_cyc);
    begin
      if (cycles !== expected_cyc[15:0])
        fail($sformatf("%0s is %0d clk, expected %0d", which, cycles, expected_cyc));
    end
  endtask

  task automatic check_speed(input string which, input [15:0] cycles, input integer xe10t_ns,
                             input integer speed_ns);
    integer got, d, allowed;
    begin
      got = ns_of(cycles + CPU_CYC);
      d = (got > speed_ns) ? got - speed_ns : speed_ns - got;
      allowed = ((xe10t_ns > speed_ns) ? xe10t_ns - speed_ns : speed_ns - xe10t_ns) + CLK_NS;
      if (d > allowed)
        fail($sformatf("Xe10 %0s costs %0d ns against kit 2 SPEED's %0d ns: %0d ns off, more than XE10T's own %0d-ns disagreement plus one clk",
                       which, got, speed_ns, d, allowed - CLK_NS));
      else
        $display("    SPEED %0s: core %0d ns, machine SPEED %0d ns, XE10T %0d ns", which, got,
                 speed_ns, xe10t_ns);
    end
  endtask

  initial begin
    // ==== STIMULUS ====
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    f_go = 1'b1; x_go = 1'b1; s_go = 1'b1;
    wait (f_done && x_done && s_done);
    begin : run_one
      reg [15:0] s_fast [0:NM-1];
      for (k = 0; k < NM; k = k + 1) s_fast[k] = s_c[k];
      @(negedge clk);
      s_go = 1'b0;
      wait (!s_done);
      s_xe10 = 1'b1;
      @(negedge clk);
      s_go = 1'b1;
      wait (s_done);
      for (k = 0; k < NM; k = k + 1) begin
        if (s_fast[k] !== f_c[k])
          fail($sformatf("run-time switch, before the flip: measurement %0d is %0d clk, Fast's is %0d", k, s_fast[k], f_c[k]));
        if (s_c[k] !== x_c[k])
          fail($sformatf("run-time switch, after the flip: measurement %0d is %0d clk, Xe10's is %0d", k, s_c[k], x_c[k]));
      end
    end
    repeat (4) @(posedge clk);

    $display("  ---- Fast (io_timing_xe10 0), which the shipped default must keep EXACTLY ----");
    check_cyc("Fast default read",  f_c[M_DEF_R],  MIN_FLOOR);
    check_cyc("Fast default write", f_c[M_DEF_W],  MIN_FLOOR);
    check_cyc("Fast 0x005F read",   f_c[M_5F_R],   MIN_FLOOR);
    check_cyc("Fast 0x005F write",  f_c[M_5F_W],   MIN_FLOOR);
    check_cyc("Fast EGC 0x6A read", f_c[M_EGC_R],  MIN_FLOOR);
    check_cyc("Fast EGC 0x6A write", f_c[M_EGC_W], MIN_FLOOR);
    check_cyc("Fast 0x007E write",  f_c[M_7E_W],   MIN_FLOOR);
    check_cyc("Fast 0x0064 write",  f_c[M_64_W],   MIN_FLOOR);
    check_cyc("Fast 0x00A4 write",  f_c[M_A4_W],   MIN_FLOOR);
    check_cyc("Fast text GDC read", f_c[M_GDC1_R], MIN_FLOOR);
    check_cyc("Fast gfx GDC read",  f_c[M_GDC2_R], MIN_FLOOR);
    check_cyc("Fast 8253 read",     f_c[M_PIT_R],  MIN_PIT_R);
    check_cyc("Fast 8253 write",    f_c[M_PIT_W],  MIN_PIT);
    check_cyc("Fast EGC file even read", f_c[M_EGCF_EVEN_R], MIN_FLOOR);
    check_cyc("Fast EGC file odd read",  f_c[M_EGCF_ODD_R],  MIN_FLOOR);
    check_cyc("Fast 0x09A0 read",   f_c[M_9A0_R],  MIN_FLOOR);
    check_cyc("Fast 0x09A8 read",   f_c[M_9A8_R],  MIN_FLOOR);
    check_cyc("Fast 0x0FAA read",   f_c[M_FAA_R],  MIN_FLOOR);
    check_cyc("Fast word read 0x5C", f_c[M_W16_5C],  2 * MIN_FLOOR);
    check_cyc("Fast word read 0x188", f_c[M_W16_188], 2 * MIN_FLOOR);
    check_cyc("Fast word write 0x4A8", f_c[M_W16_4A8_W], 2 * MIN_FLOOR);
    check_cyc("Fast 0x0002 read",   f_c[M_02_R],   MIN_FLOOR);
    check_cyc("Fast 0x00A0 read",   f_c[M_A0_R],   MIN_FLOOR);
    check_cyc("Fast 0x00A1 write",  f_c[M_A1_W],   MIN_FLOOR);
    check_cyc("Fast 0x00A3 write",  f_c[M_A3_W],   MIN_FLOOR);
    check_cyc("Fast word write 0xA4", f_c[M_W16_A4_W], 2 * MIN_FLOOR);
    check_cyc("Fast word write 0xA5", f_c[M_W16_A5_W], 2 * MIN_FLOOR);
    check_cyc("Fast word read 0x30", f_c[M_W16_30], MIN_FLOOR + 1);
    check_cyc("Fast word read 0x32", f_c[M_W16_32], MIN_FLOOR + 1);
    check_cyc("Fast word read 0x31", f_c[M_W16_31], 2 * MIN_FLOOR);
    check_cyc("Fast IDE data word read",  f_c[M_IDE_W16_R], 2 * MIN_FLOOR);
    check_cyc("Fast IDE data byte read",  f_c[M_IDE_B_R],   MIN_FLOOR);
    check_cyc("Fast IDE data word write", f_c[M_IDE_W16_W], 2 * MIN_FLOOR);
    check_cyc("Fast word read 0x0FAA", f_c[M_W16_FAA], 2 * MIN_FLOOR);

    $display("  ---- Xe10 (io_timing_xe10 1): the machine's whole-instruction times ----");
    check_x("default read",   x_c[M_DEF_R],  NS_DEF_R, 1);
    check_x("default write",  x_c[M_DEF_W],  NS_DEF_W, 1);
    check_x("0x005F read",    x_c[M_5F_R],   NS_5F_R, 1);
    check_cyc("Xe10 0x005F write", x_c[M_5F_W], MIN_FLOOR);
    check_x("EGC 0x6A read",  x_c[M_EGC_R],  NS_EGC_R, 1);
    check_x("EGC 0x6A write", x_c[M_EGC_W],  NS_FAST_W, 1);
    check_x("0x007E write",   x_c[M_7E_W],   NS_FAST_W, 1);
    check_x("0x0064 write",   x_c[M_64_W],   NS_FAST_W, 1);
    check_x("0x00A4 write",   x_c[M_A4_W],   NS_FAST_W, 1);
    check_x("text GDC read",  x_c[M_GDC1_R], NS_GDC1_R, 1);
    check_x("gfx GDC read",   x_c[M_GDC2_R], NS_GDC2_R, 1);
    check_x("8253 read",      x_c[M_PIT_R],  NS_PIT_R, 1);
    check_x("8253 write",     x_c[M_PIT_W],  NS_PIT_W, 1);
    check_x("EGC file even read", x_c[M_EGCF_EVEN_R], NS_EGCF_HI, 1);
    check_x("EGC file odd read",  x_c[M_EGCF_ODD_R],  NS_EGCF_LO, 1);
    check_x("0x09A0 read",    x_c[M_9A0_R],  NS_9A0, 1);
    check_x("0x09A8 read",    x_c[M_9A8_R],  NS_9A0, 1);
    check_x("0x0FAA read",    x_c[M_FAA_R],  NS_FAA, 1);
    check_x("word read 0x5C",  x_c[M_W16_5C],  NS_W16_5C, 1);
    check_x("word read 0x188", x_c[M_W16_188], NS_W16_188, 1);
    check_x("word write 0x4A8", x_c[M_W16_4A8_W], NS_FAST_W, 1);
    check_x("0x0002 read",    x_c[M_02_R],   NS_DEF_R, 1);
    check_x("0x00A0 read",    x_c[M_A0_R],   NS_GDC2_R, 1);
    check_x("0x00A1 write",      x_c[M_A1_W],     NS_A1_W, 1);
    check_x("0x00A3 write",      x_c[M_A3_W],     NS_A3_W, 1);
    check_x("word write 0xA4",   x_c[M_W16_A4_W], NS_IOOW_4, 1);
    check_x("word write 0xA5",   x_c[M_W16_A5_W], NS_IOOW_5, 1);
    check_x("word read 0x30",    x_c[M_W16_30],   NS_IOIW_0, 1);
    check_x("word read 0x32",    x_c[M_W16_32],   NS_IOIW_2, 1);
    check_x("word read 0x31",    x_c[M_W16_31],   NS_IOIW_1, 2);
    check_x("IDE data word read",  x_c[M_IDE_W16_R], NS_IDE_W16, 1);
    check_x("IDE data byte read",  x_c[M_IDE_B_R],   NS_DEF_R, 1);
    check_x("IDE data word write", x_c[M_IDE_W16_W], NS_DEF_W, 1);
    check_x("word read 0x0FAA",    x_c[M_W16_FAA],   NS_FAA, 2);
    check_speed("in al,dx 0x02", x_c[M_02_R], NS_DEF_R, NS_SPEED_IN02);
    check_speed("in al,dx 0xA0", x_c[M_A0_R], NS_GDC2_R, NS_SPEED_INA0);
    for (k = 0; k < NM; k = k + 1)
      if (k != M_W16_FAA && x_c[k] < f_c[k])
        fail($sformatf("Xe10 measurement %0d (%0d clk) is faster than Fast's (%0d clk)", k, x_c[k], f_c[k]));
    $display("    Xe10 bus clk: default %0d/%0d EGC %0d/%0d fast W %0d GDC %0d/%0d 8253 %0d/%0d EGCfile %0d/%0d 9A0 %0d FAA %0d word %0d/%0d/%0d (+%0d CPU)",
             x_c[M_DEF_R], x_c[M_DEF_W], x_c[M_EGC_R], x_c[M_EGC_W], x_c[M_7E_W],
             x_c[M_GDC1_R], x_c[M_GDC2_R], x_c[M_PIT_R], x_c[M_PIT_W],
             x_c[M_EGCF_EVEN_R], x_c[M_EGCF_ODD_R], x_c[M_9A0_R], x_c[M_FAA_R],
             x_c[M_W16_5C], x_c[M_W16_188], x_c[M_W16_4A8_W], CPU_CYC);
    $display("    Xe10 bus clk, MISAL2 rows: A3 %0d IOOW_4 %0d IOOW_5 %0d IOIW_0 %0d IOIW_2 %0d IOIW_1 %0d (+%0d CPU)",
             x_c[M_A3_W], x_c[M_W16_A4_W], x_c[M_W16_A5_W], x_c[M_W16_30], x_c[M_W16_32],
             x_c[M_W16_31], CPU_CYC);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_IO_LATENCY_PROFILE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_IO_LATENCY_PROFILE: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_IO_LATENCY_PROFILE: TIMEOUT");
  end

endmodule

`default_nettype none
module lat_probe #(parameter [31:0] HZ = 32'd50_000_000,
                   parameter integer NM = 34) (
    input  wire        clk,
    input  wire        reset,
    input  wire        xe10,
    input  wire        go,
    output reg         done,
    output reg  [15:0] c [0:NM-1]
);
  reg [31:0] cpu_addr = 32'd0, cpu_din = 32'd0;
  reg [3:0]  cpu_be = 4'd0;
  reg        cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg  [7:0]  debug_status = 8'hA5;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0]  device_io_din;
  reg  [7:0]  device_io_dout = 8'hC3;
  reg         device_rd_wait = 1'b0;
  reg         device_rd_hold = 1'b0;
  reg         device_wr_wait = 1'b0;
  wire [3:0]  top_bank;
  wire        sound_extend;
  wire        ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0]  win0_sel;
  wire       win0_sel_moved;
  wire        sys16m_en;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire        a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0]  post_code;
  wire        post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0]  dbg_gate;
  wire [7:0]  dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire [7:0]  dbg_last_io_data;
  wire        dbg_last_io_rd, dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg         cal_cdat = 1'b0;
  wire [6:0]  cfg_ram_mib = 7'd0;
  wire        cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg         triple_fault_reset = 1'b0;
  reg         egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire [1:0]  ems_state;
  wire        top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  reg  [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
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
  wire io_timing_xe10 = xe10;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SDIP_WRITES_ENABLED(1), .SYS_CLOCK_HZ(HZ)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  task automatic measure(input [15:0] portnum, input [3:0] be, input wr, output [15:0] cycles);
    integer n;
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, portnum[15:2], 2'b00};
      cpu_be    = be;
      cpu_din   = 32'h0000_0000;
      cpu_write = wr;
      cpu_valid = 1'b1;
      n = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        n = n + 1;
      end
      cycles = n[15:0] - 16'd1;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be    = 4'd0;
      while (dut.state != 0) @(negedge clk);
      repeat (200) @(negedge clk);
    end
  endtask

  function automatic [3:0] be1(input [15:0] portnum);
    be1 = 4'b0001 << portnum[1:0];
  endfunction

  integer i;
  initial begin
    done = 1'b0;
    for (i = 0; i < NM; i = i + 1) c[i] = 16'd0;
    forever begin
      wait (!reset && go);
      @(negedge clk);
      measure(16'h0EE0, be1(16'h0EE0), 1'b0, c[0]);
      measure(16'h0EE0, be1(16'h0EE0), 1'b1, c[1]);
      measure(16'h005F, be1(16'h005F), 1'b0, c[2]);
      measure(16'h005F, be1(16'h005F), 1'b1, c[3]);
      measure(16'h006A, be1(16'h006A), 1'b0, c[4]);
      measure(16'h006A, be1(16'h006A), 1'b1, c[5]);
      measure(16'h007E, be1(16'h007E), 1'b1, c[6]);
      measure(16'h0064, be1(16'h0064), 1'b1, c[7]);
      measure(16'h00A4, be1(16'h00A4), 1'b1, c[8]);
      measure(16'h0060, be1(16'h0060), 1'b0, c[9]);
      measure(16'h00A2, be1(16'h00A2), 1'b0, c[10]);
      measure(16'h0071, be1(16'h0071), 1'b0, c[11]);
      measure(16'h0071, be1(16'h0071), 1'b1, c[12]);
      measure(16'h04A0, be1(16'h04A0), 1'b0, c[13]);
      measure(16'h04A1, be1(16'h04A1), 1'b0, c[14]);
      measure(16'h09A0, be1(16'h09A0), 1'b0, c[15]);
      measure(16'h09A8, be1(16'h09A8), 1'b0, c[16]);
      measure(16'h0FAA, be1(16'h0FAA), 1'b0, c[17]);
      measure(16'h005C, 4'b0011, 1'b0, c[18]);
      measure(16'h0188, 4'b0011, 1'b0, c[19]);
      measure(16'h04A8, 4'b0011, 1'b1, c[20]);
      measure(16'h0002, be1(16'h0002), 1'b0, c[21]);
      measure(16'h00A0, be1(16'h00A0), 1'b0, c[22]);
      measure(16'h00A3, be1(16'h00A3), 1'b1, c[23]);
      measure(16'h00A4, 4'b0011, 1'b1, c[24]);
      measure(16'h00A5, 4'b0110, 1'b1, c[25]);
      measure(16'h0030, 4'b0011, 1'b0, c[26]);
      measure(16'h0032, 4'b1100, 1'b0, c[27]);
      measure(16'h0031, 4'b0110, 1'b0, c[28]);
      measure(16'h0640, 4'b0011, 1'b0, c[29]);
      measure(16'h0640, be1(16'h0640), 1'b0, c[30]);
      measure(16'h0640, 4'b0011, 1'b1, c[31]);
      measure(16'h00A1, be1(16'h00A1), 1'b1, c[32]);
      measure(16'h0FAA, 4'b1100, 1'b0, c[33]);
      done = 1'b1;
      wait (!go);
      done = 1'b0;
    end
  end
endmodule
`default_nettype wire
