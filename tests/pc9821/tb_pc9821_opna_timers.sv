`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_TIMERS:
// The PC-9801-86's two hardware timers actually fire, at the rate the machine's master clock implies, and reach the guest both ways a driver can use them: the overflow flag appears in the 0x188 status read, and the board's IRQ line asserts; the periods are measured in clk cycles against the YM2608's own formula at this board's 7.9872 MHz master clock, and two ratio checks assume no clock at all: the measured Timer B 16-count period is 4x the measured Timer A 64-count period (2304/144 = 16), and doubling Timer A's count doubles its measured period. It also proves where that IRQ LANDS once wired as the board's factory-default INT5 = IRQ12 (the slave 8259's IR4; this bench's own wiring, pc9821_system's is pinned by tools/check/check_wiring.py): the real pc9821_interrupts pair raises the master's cascade and not IRQ5, and an INTA cycle answers vector 0x14. A register 0x29 write made with 0xA460 bit 0 closed (this bench's board) does not reach the chip: after 0x29 <- 00 or 02 written closed Timer A still interrupts at its own period, as the Xe10 does (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT row CA, verdict closed29 DROPPED). PMD - the driver Touhou's sound runs through - drives playback from Timer B and effects from Timer A, both as interrupts, so "the timer registers exist" is not the property that matters; "an interrupt arrives at the right rate and the flag says so" is.
//
// ==== DUT ====
// The board glue pc9821_opna driven at its own host port, so every access goes through the addressing a driver uses: 0x188 selects a register and reads the chip status, 0x18A writes the selected register.
//
// ==== CHECKS ====
// The timers are measured, not pattern-matched: the bench counts clk cycles from a clean start to the IRQ rise and compares that against the period the YM2608's own formula gives at this board's 7.9872 MHz master clock.
//
// ==== VERDICT ====
// PASS when every check holds, with the failing check named.
//
// WHERE THE EXPECTATIONS COME FROM, because this project's rule is that they
// come from the machine and not from the implementation:
//
//   * The period formula is the YM2608's own, quoted in the vendored core's
//     header: jt12/hdl/jt12_timers.v:21-22 - "Timer A = 144*(1024-NA)/Phi M,
//     Timer B = 2304*(256-NB)/Phi M", where Phi M is the chip's master clock.
//     That header is vendored RTL, so the primary reference is cited beside it:
//     NP2kai sound/opntimer.c:30 `l = 18 * (1024 - ...)` and :59
//     `l = 288 * (256 - opna->s.reg[0x26])`, in 2.4576 MHz-base CPU clocks scaled
//     by 1536/625 (:36), i.e. 18 us per Timer A count and 288 us per Timer B
//     count - within 0.2% of 144/7.9872 MHz and 2304/7.9872 MHz.
//   * Phi M for this board is 7.9872 MHz: NP2kai sound/opngen.h:13 has
//     OPNA_CLOCK = 3993600 and sound/opna.c:123 doubles it for the FM engine,
//     and the glue's clock enable runs at that doubled rate
//     (pc9821_opna.sv:125 `CEN_STEP = 2**32 * 7.9872e6 / SYS_CLOCK_HZ`).
//   * Which bit does what is NP2kai sound/opntimer.c:172-231 (opna_settimer),
//     cross-checked against sound/opntimer.c:104-145 (fmport_a/fmport_b):
//     0x27 bit0 starts Timer A, bit1 starts Timer B, bit2 enables A's IRQ,
//     bit3 enables B's IRQ, bit4 clears A's flag, bit5 clears B's flag; the
//     flags are status bits 0 and 1. jt12's register decode takes the same six
//     bits in the same order (jt12/hdl/jt12_mmr.v:371-376).
//   * That the flags are visible in a status read is jt12/hdl/jt12_dout.v:42 -
//     the low-bank read is {busy, 5'd0, flag_B, flag_A} - and NP2kai returns
//     the chip's status byte for 0x188 (cbus/board86.c:29-33).
//   * Timer A's value split, high eight bits into 0x24 and low two into 0x25,
//     is jt12_mmr.v:375-376 (`REG_CLKA1`/`REG_CLKA2`) and NP2kai opntimer.c:34
//     reads it the same way.
//   * That Timer B is the one that must work is PMD's own documentation,
//     rec98/libs/kaja/pmddata.doc: AH=13h is the Timer B user interrupt and
//     :96-101 says playback begins at the next Timer B interrupt; AH=14h is
//     the Timer A interrupt, whose rate :435 compares to the normal-display
//     VSync rate. Both are interrupts the driver expects to receive.
//

module tb_pc9821_opna_timers;
  // 50 MHz, the rate the pc9821_system benches pass, so the glue's
  // clock-enable divider runs at the ratio it runs at on hardware.
  localparam integer SYS_CLOCK_HZ  = 50_000_000;
  localparam real    CLK_NS        = 1_000_000_000.0 / SYS_CLOCK_HZ;

  localparam real    OPNA_CLOCK_HZ = 7_987_200.0;

  localparam real    TICK_A_CLK = 144.0  * SYS_CLOCK_HZ / OPNA_CLOCK_HZ;
  localparam real    TICK_B_CLK = 2304.0 * SYS_CLOCK_HZ / OPNA_CLOCK_HZ;

  localparam real    TOL_FRAC = 0.02;
  localparam integer TOL_CLK  = 300;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait;
  wire       irq;
  wire signed [19:0] snd_l, snd_r;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(1'b0),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  reg  [15:0] pic_addr = 16'h0000;
  reg         pic_wr = 0, pic_rd = 0;
  reg  [7:0]  pic_din = 8'h00;
  reg         pic_master_cs = 0, pic_slave_cs = 0, pic_pit_cs = 0;
  reg         pic_rst_n = 0;
  wire [7:0]  pic_slave_irq = {1'b0, 2'd0, irq, 2'd0, 1'b0, 1'b0};
  wire        pic_cpu_intr;
  reg         pic_cpu_inta = 0;
  wire [31:0] pic_inta_din;
  wire        pic_inta_ready;
  wire [7:0]  pic_dout, pic_dbg_imr, pic_dbg_irr, pic_dbg_isr, pic_dbg_s_isr;
  wire        pic_pit_out0, pic_pit_out1, pic_pit_out2;

  pc9821_interrupts #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) pic (
    .clk(clk), .reset_n(pic_rst_n), .cpu_reset_n(1'b1),
    .io_wr(pic_wr), .io_rd(pic_rd), .io_addr(pic_addr), .io_din(pic_din),
    .master_cs(pic_master_cs), .slave_cs(pic_slave_cs), .pit_cs(pic_pit_cs),
    .io_dout(pic_dout),
    .keyboard_irq(1'b0), .vsync_irq(1'b0),
    .master_aux_irq(4'b0000),
    .slave_irq(pic_slave_irq),
    .cpu_intr(pic_cpu_intr), .cpu_inta(pic_cpu_inta),
    .cpu_inta_din(pic_inta_din), .cpu_inta_ready(pic_inta_ready),
    .pit_out0(pic_pit_out0), .pit_out1(pic_pit_out1), .pit_out2(pic_pit_out2),
    .dbg_imr(pic_dbg_imr), .dbg_irr(pic_dbg_irr), .dbg_isr(pic_dbg_isr),
    .dbg_s_imr(), .dbg_s_isr(pic_dbg_s_isr)
  );

  integer errors = 0;

  task automatic fail(input [8*100-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====

  // A driver's register write: index to 0x188, data to 0x18A
  // (rec98 libs/master.lib/soundio.asm:52-56).
  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      @(negedge clk); io_addr = 16'h0188; io_din = reg_index; io_wr = 1;
      @(negedge clk);
      @(negedge clk); io_addr = 16'h018A; io_din = data;
      @(negedge clk);
      @(negedge clk); io_wr = 0; io_din = 8'h00;
    end
  endtask

  task automatic read_status(output [7:0] data);
    begin
      @(negedge clk); io_addr = 16'h0188; io_rd = 1;
      @(negedge clk);
      @(negedge clk);
      #1 data = io_dout;
      @(negedge clk); io_rd = 0;
      @(negedge clk);
    end
  endtask

  task automatic stop_and_clear;
    begin
      sound_o(8'h27, 8'h30);
      repeat (60) @(posedge clk);
    end
  endtask

  task automatic measure_start_to_irq(input [7:0] ctrl, input integer limit,
                                      output integer cycles);
    integer n;
    begin
      sound_o(8'h27, ctrl);
      n = 0;
      while (!irq && n < limit) begin
        @(posedge clk); n = n + 1;
      end
      cycles = irq ? n : 0;
    end
  endtask

  task automatic pic_write(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      pic_addr = portnum;
      pic_master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      pic_slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      pic_pit_cs    = 0;
      pic_din = data;
      pic_wr = 1;
      @(negedge clk);
      pic_wr = 0;
    end
  endtask

  task automatic pic_read(input [15:0] portnum, output [7:0] data);
    begin
      @(negedge clk);
      pic_addr = portnum;
      pic_master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      pic_slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      pic_pit_cs    = 0;
      pic_rd = 1;
      #1 data = pic_dout;
      @(negedge clk);
      pic_rd = 0;
      pic_master_cs = 0;
      pic_slave_cs  = 0;
    end
  endtask

  task automatic inta_cycle;
    begin
      @(negedge clk);
      pic_cpu_inta = 1;
      while (!pic_inta_ready) @(negedge clk);
      @(negedge clk);
      pic_cpu_inta = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====

  reg     [7:0] st;
  integer n_cycles;
  integer exp_a, exp_b;
  integer n_b16, n_a64;   // the measured periods step 7 relates
  real    got_ms, exp_ms;

  task automatic check_period(input integer got, input real expected_clk,
                              input [8*70-1:0] what);
    real tol;
    begin
      got_ms = got * 1000.0 / SYS_CLOCK_HZ;
      exp_ms = expected_clk * 1000.0 / SYS_CLOCK_HZ;
      tol    = expected_clk * TOL_FRAC + TOL_CLK;
      if (got == 0) begin
        $display("FAIL %0s: the IRQ never rose", what);
        errors = errors + 1;
      end else if (((got - expected_clk) > tol) || ((expected_clk - got) > tol)) begin
        $display("FAIL %0s: measured %0d clk (%0.4f ms), expected %0.1f clk (%0.4f ms), tol %0.0f",
                 what, got, got_ms, expected_clk, exp_ms, tol);
        errors = errors + 1;
      end else begin
        $display("  %0s: %0d clk = %0.4f ms (expected %0.4f ms, %0.2f%% off)",
                 what, got, got_ms, exp_ms,
                 100.0 * (got - expected_clk) / expected_clk);
      end
    end
  endtask

  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    // The glue stretches the chip's reset over 16 clk&cen cycles
    // (pc9821_opna.sv:168-182, `rst_cnt <= 5'd16;`); let it finish before any register access.
    repeat (2000) @(posedge clk);

    read_status(st);
    if (st[1:0] !== 2'b00)
      fail("a timer overflow flag was set before any timer was started");
    if (irq !== 1'b0)
      fail("the IRQ was up before any timer was started");

    stop_and_clear;
    sound_o(8'h26, 8'hF0);
    exp_b = 16.0 * TICK_B_CLK;
    measure_start_to_irq(8'h0A, 3000000, n_cycles);
    check_period(n_cycles, exp_b, "Timer B 16 counts");
    n_b16 = n_cycles;

    read_status(st);
    if (st[1] !== 1'b1)
      fail("Timer B's overflow flag is not visible in the 0x188 status read");
    if (st[0] !== 1'b0)
      fail("Timer A's flag is set while Timer A is stopped");

    sound_o(8'h27, 8'h2A);
    repeat (60) @(posedge clk);
    read_status(st);
    if (st[1] !== 1'b0)
      fail("Timer B's flag did not clear on a 0x27 write with bit 5 set");
    if (irq !== 1'b0)
      fail("the IRQ stayed up after Timer B's flag was cleared");
    n_cycles = 0;
    while (!irq && n_cycles < 3000000) begin @(posedge clk); n_cycles = n_cycles + 1; end
    if (!irq) begin
      $display("FAIL: Timer B stopped firing after its flag was cleared");
      errors = errors + 1;
    end

    // gate the status-flag set too, not just the IRQ line: NP2kai's fmport_b
    // guards `status |= 0x02` with (reg[0x27] & 0x08) (opntimer.c:131-134),
    // ymfm's engine_timer_expired gates set_reset_status on enable_timer_b()
    // (ymfm_fm.ipp:1520-1525), and qemu's TimerBOver gates on (mode & 0x08)
    // (fmopn.c:853). So neither the flag nor the line may assert.
    stop_and_clear;
    sound_o(8'h26, 8'hFC);
    sound_o(8'h27, 8'h02);
    repeat (140000) @(posedge clk);
    read_status(st);
    if (st[1] !== 1'b0)
      fail("Timer B's overflow flag set although its IRQ enable (0x27 bit3) was clear");
    if (irq !== 1'b0)
      fail("the board raised IRQ although Timer B's IRQ enable was clear");

    stop_and_clear;
    sound_o(8'h24, 8'hF0);
    sound_o(8'h25, 8'h00);
    exp_a = 64.0 * TICK_A_CLK;
    measure_start_to_irq(8'h05, 3000000, n_cycles);
    check_period(n_cycles, exp_a, "Timer A 64 counts");
    n_a64 = n_cycles;

    read_status(st);
    if (st[0] !== 1'b1)
      fail("Timer A's overflow flag is not visible in the 0x188 status read");

    // ---- 7. the two MEASURED rates relate by 16, with no clock assumption ---------
    begin
      real ratio;
      ratio = (n_a64 > 0) ? $itor(n_b16) / $itor(n_a64) : 0.0;
      if (!(ratio > 4.0 * 0.99 && ratio < 4.0 * 1.01)) begin
        $display("FAIL: measured Timer B 16 counts / Timer A 64 counts = %0.4f (%0d / %0d clk), want 4 (2304*16 / (144*64))",
                 ratio, n_b16, n_a64);
        errors = errors + 1;
      end else
        $display("  measured Timer B 16 counts / Timer A 64 counts = %0.4f (want 4: 2304/144 = 16)", ratio);
    end

    stop_and_clear;
    sound_o(8'h24, 8'hE0);
    sound_o(8'h25, 8'h00);
    measure_start_to_irq(8'h05, 3000000, n_cycles);
    check_period(n_cycles, 2.0 * exp_a, "Timer A 128 counts");

    // A stop leaves the flag set; only the timer's reset bit (0x27 bit 4 for A, bit 5 for B)
    // clears it: ymfm fm_engine_base::engine_mode_write builds its status reset mask from
    // the reset bits alone (`if (m_regs.reset_timer_b()) reset_mask |= STATUS_TIMERB;`).
    stop_and_clear;
    sound_o(8'h26, 8'hF0);
    sound_o(8'h27, 8'h0A);
    n_cycles = 0;
    while (!irq && n_cycles < 3000000) begin @(posedge clk); n_cycles = n_cycles + 1; end
    if (!irq) fail("Timer B never fired in the stop-versus-clear check");
    sound_o(8'h27, 8'h08);
    repeat (60) @(posedge clk);
    read_status(st);
    if (st[1] !== 1'b1)
      fail("Timer B's flag was cleared by stopping the timer; only the 0x27 reset bit 5 may clear it");
    sound_o(8'h27, 8'h28);
    repeat (60) @(posedge clk);
    read_status(st);
    if (st[1] !== 1'b0)
      fail("Timer B's flag did not clear on a 0x27 write with bit 5 set");
    if (irq !== 1'b0)
      fail("the IRQ stayed up after Timer B's flag was cleared");

    // A 0x29 write with the extension closed is dropped on the Xe10: in its CA row 0x29 <- 1F
    // written open and 00 written closed, timer A's flag interrupts
    // (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT row CA `0.00.15.1C:01.FF.10.00`,
    // xe10t_decode.py `closed29 DROPPED`). This bench's board is closed, so after 0x29 <- 00
    // and 02 the reset value 1F still opens timer A's line at its own period.
    stop_and_clear;
    sound_o(8'h29, 8'h00);
    repeat (200) @(posedge clk);
    sound_o(8'h24, 8'hF0);
    sound_o(8'h25, 8'h00);
    measure_start_to_irq(8'h05, 3000000, n_cycles);
    check_period(n_cycles, exp_a, "Timer A 64 counts after 0x29 <- 00 written closed (OPNIRQ CA)");
    read_status(st);
    if (st[0] !== 1'b1)
      fail("Timer A's overflow flag is not set after 0x29 <- 00 written closed");
    stop_and_clear;
    sound_o(8'h29, 8'h02);
    repeat (200) @(posedge clk);
    measure_start_to_irq(8'h05, 3000000, n_cycles);
    check_period(n_cycles, exp_a, "Timer A 64 counts after 0x29 <- 02 written closed (OPNIRQ CA)");
    stop_and_clear;
    sound_o(8'h29, 8'h1F);
    repeat (200) @(posedge clk);

    // The line every check above measured must answer vector 0x14 on the slave (IR4, IRQ12).
    pic_rst_n = 1;
    repeat (4) @(posedge clk);
    pic_write(16'h0000, 8'h11); pic_write(16'h0002, 8'h08);
    pic_write(16'h0002, 8'h80); pic_write(16'h0002, 8'h1D);
    pic_write(16'h0002, 8'h7F);
    pic_write(16'h0008, 8'h11); pic_write(16'h000A, 8'h10);
    pic_write(16'h000A, 8'h07); pic_write(16'h000A, 8'h01);
    pic_write(16'h000A, 8'hEF);
    repeat (8) @(posedge clk);
    if (pic_cpu_intr)
      fail("the PIC asserted INT before the OPNA raised its timer IRQ");

    sound_o(8'h26, 8'hF0);
    sound_o(8'h27, 8'h0A);
    n_cycles = 0;
    while (!pic_cpu_intr && n_cycles < 3000000) begin @(posedge clk); n_cycles = n_cycles + 1; end
    if (!pic_cpu_intr)
      fail("the OPNA timer IRQ never reached the 8259");
    if (pic_dbg_irr[7] !== 1'b1)
      fail("the sound line did not raise the master's cascade input (IRQ7)");
    if (pic_dbg_irr[5] !== 1'b0)
      fail("the sound line raised master IRQ5; the factory-default line is the slave's IRQ12");
    pic_write(16'h0008, 8'h0A); // OCW3: read slave IRR
    pic_read(16'h0008, st);
    if (st[4] !== 1'b1)
      fail("the sound line did not latch the slave's IR4 (system IRQ12)");

    inta_cycle();
    inta_cycle();
    if (pic_inta_din[7:0] !== 8'h14) begin
      $display("FAIL: the OPNA timer IRQ answered vector %02x, want 14 (slave IR4)",
               pic_inta_din[7:0]);
      errors = errors + 1;
    end
    if (pic_dbg_s_isr !== 8'h10)
      fail("the acknowledge did not put the slave's IR4 in service");
    sound_o(8'h27, 8'h28);
    repeat (60) @(posedge clk);
    if (irq !== 1'b0)
      fail("the OPNA IRQ stayed up after Timer B's flag was cleared in the routing check");

    if (errors == 0) begin
      $display("TB_PC9821_OPNA_TIMERS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_TIMERS: FAIL (%0d errors)", errors);
  end

  // In-bench watchdog: measured periods total well under 200 ms of simulated
  // time, so this is a generous bound that still catches a hang.
  initial begin
    #600_000_000;
    $fatal(1, "TB_PC9821_OPNA_TIMERS: TIMEOUT");
  end

endmodule
