`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_PHASE: the run-time SDRAM_CLK phase instrument (pc9821_sdram_phase_ctl on clk_sys + pc9821_sdram_dps on the PLL's 50 MHz scan clock), driven through its two device-bus ports against a model of the Cyclone V PLL's dynamic-phase-shift ports, moves the SDRAM pin clock by exactly the number of PLL steps the guest asks for and in the direction it asks: a requested offset written to 0x5FF2 (+5, -7) is walked one step at a time and 0x5FF2 then reads back the applied offset the PLL model has counted; command 01/02/03 at 0x5FF0 step later, step earlier and return to nominal; every step obeys the handbook sequence the model enforces (CNTSEL = 1, the SDRAM pin clock's logical output; PHASEEN held at least two scan clocks and until PHASEDONE falls; never re-raised before PHASEDONE is back high; exactly one shift per PHASEEN pulse); 0x5FF0 reads 0xA in its high nibble with busy set while a walk is in flight; when the guest stops writing for WDOG_MS the request returns to 0, the PLL is walked back to its generated phase and the sticky `reverted` bit is set until command 04 clears it, while keepalive writes every 1 ms hold a shifted phase indefinitely; a write in the very cycle the watchdog would expire wins (no revert) and a core reset requests nominal; and a PLL that never answers sets `fault`, stops further stepping and does not wedge the controller. POWER-UP AS QUARTUS BUILDS IT: both fault registers start at 1 (a set-only flag under ALLOW_POWER_UP_DONT_CARE was tied to VCC in every fitted build), and the instrument still reads 0xA0 after the power-up core reset and steps; `fault` reaches clk_sys settled at least two scan clocks before the acknowledge that reports it, is held until a core reset, and a reset in the very cycle of a failing acknowledge still reports it (set wins); after a reset a recovered PLL steps again, one PLL step per request. The expected step counts are the guest's requests, never read out of the controller.

module tb_pc9821_sdram_phase;
  localparam integer CLOCK_RATE_HZ = 90_000;
  localparam integer WDOG_MS = 20;
  localparam integer WDOG_CYC = 90 * WDOG_MS;

  reg clk = 0;
  always #5.5 clk = ~clk;
  reg sclk = 0;
  always #10 sclk = ~sclk;

  reg        reset = 1'b1;
  reg        wr = 1'b0;
  reg [15:0] addr = 16'h0000;
  reg  [7:0] din = 8'h00;
  wire [7:0] dout;
  wire       cs = (addr == 16'h5FF0) || (addr == 16'h5FF2);
  wire       step_req, step_up, step_ack, fault;
  wire       phase_en, updn;
  wire [4:0] cntsel;
  reg        phase_done = 1'b1;

  // ==== DUT ====
  pc9821_sdram_phase_ctl #(.SYS_CLOCK_HZ(CLOCK_RATE_HZ), .WDOG_MS(WDOG_MS)) /* time-scaled instance */ ctl (
    .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .din(din), .dout(dout),
    .step_req(step_req), .step_up(step_up), .step_ack_async(step_ack), .fault_async(fault));
  pc9821_sdram_dps #(.TIMEOUT(255)) dps (
    .clk(sclk), .step_req_async(step_req), .step_up_async(step_up),
    .phase_done_async(phase_done), .phase_en(phase_en), .updn(updn), .cntsel(cntsel),
    .step_ack(step_ack), .fault(fault));

  // Non-kHz-multiple clock instance (FAIL-FIRST on ceil TICK_DIV):
  // At SYS_CLOCK_HZ=1500 and WDOG_MS=20, 20 ms is exactly 30 clocks (pre-fix ceil(1500/1000)=2 -> 40 clocks).
  reg        f_reset = 1'b1;
  reg        f_cs = 1'b0, f_sel = 1'b0, f_wr = 1'b0;
  reg  [7:0] f_din = 8'h00;
  wire [7:0] f_dout;
  wire       f_req, f_up;
  pc9821_sdram_phase_ctl #(.SYS_CLOCK_HZ(1500), .WDOG_MS(20)) /* time-scaled instance */ ctl_frac (
    .clk(clk), .reset(f_reset), .cs(f_cs), .reg_sel(f_sel), .wr(f_wr), .din(f_din), .dout(f_dout),
    .step_req(f_req), .step_up(f_up), .step_ack_async(f_req), .fault_async(1'b0));

  integer fails = 0;
  integer pll_steps = 0;
  integer pulses = 0;
  reg     stuck = 1'b0;
  reg     en_prev = 1'b0;
  integer en_run = 0;
  integer busy_m = 0;
  reg     dir_m = 1'b0;
  always @(posedge sclk) begin
    en_prev <= phase_en;
    en_run <= phase_en ? en_run + 1 : 0;
    if (phase_en && !en_prev) begin
      pulses <= pulses + 1;
      if (busy_m != 0) begin
        $display("FAIL: PHASEEN re-raised before PHASEDONE returned high"); fails = fails + 1;
      end
      if (cntsel !== 5'd1) begin
        $display("FAIL: CNTSEL %0d, not 1 (the SDRAM pin clock)", cntsel); fails = fails + 1;
      end
      if (!stuck) begin busy_m <= 12; dir_m <= updn; end
    end else if (busy_m != 0) begin
      busy_m <= busy_m - 1;
      if (busy_m == 10) begin
        phase_done <= 1'b0;
        if (en_run < 2) begin
          $display("FAIL: PHASEEN held %0d scan clocks before PHASEDONE fell (needs >= 2)", en_run);
          fails = fails + 1;
        end
      end
      if (busy_m == 1) begin
        phase_done <= 1'b1;
        pll_steps <= dir_m ? pll_steps + 1 : pll_steps - 1;
        if (phase_en) begin
          $display("FAIL: PHASEEN still high when the shift completed"); fails = fails + 1;
        end
      end
    end
  end

  task automatic bus_wr(input [15:0] a, input [7:0] d);
    begin
      @(negedge clk); addr = a; din = d; wr = 1'b1;
      @(negedge clk); wr = 1'b0; addr = 16'h0000;
    end
  endtask
  task automatic bus_rd(input [15:0] a, output [7:0] d);
    begin
      @(negedge clk); addr = a; #1 d = dout;
      @(negedge clk); addr = 16'h0000;
    end
  endtask
  task automatic wait_idle(input integer lim);
    reg [7:0] s;
    integer n;
    begin
      n = 0;
      bus_rd(16'h5FF0, s);
      while (s[1] && n < lim) begin
        repeat (8) @(posedge clk);
        n = n + 10;
        bus_rd(16'h5FF0, s);
      end
    end
  endtask
  task automatic expect_offset(input integer want, input [8*40-1:0] what);
    reg [7:0] o;
    begin
      bus_rd(16'h5FF2, o);
      repeat (40) @(posedge sclk);
      if ($signed(o) != want || pll_steps != want) begin
        $display("FAIL: %0s: offset reads %0d, PLL moved %0d steps, want %0d", what,
                 $signed(o), pll_steps, want);
        fails = fails + 1;
      end else
        $display("ok: %0s: offset %0d = PLL steps %0d", what, $signed(o), pll_steps);
    end
  endtask
  task automatic expect_status(input [7:0] mask, input [7:0] want, input [8*40-1:0] what);
    reg [7:0] s;
    begin
      bus_rd(16'h5FF0, s);
      if ((s & mask) != want) begin
        $display("FAIL: %0s: status %02h (mask %02h) want %02h", what, s, mask, want);
        fails = fails + 1;
      end else
        $display("ok: %0s: status %02h", what, s);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] s;
  integer k, k2;
  reg [1:0] tb_ack_sync = 2'b00;
  reg       tb_ack_seen = 1'b0;
  always @(posedge clk) begin
    tb_ack_sync <= {tb_ack_sync[0], step_ack};
    if (tb_ack_sync[1] != tb_ack_seen) tb_ack_seen <= tb_ack_sync[1];
  end
  wire tb_ack_edge = (tb_ack_sync[1] != tb_ack_seen);

  reg     ack_prev = 1'b0;
  reg     flt_prev = 1'b0;
  integer flt_lead = 1000;
  always @(posedge sclk) begin
    if (fault !== flt_prev) flt_lead = 0; else flt_lead = flt_lead + 1;
    if (step_ack !== ack_prev && flt_lead < 2) begin
      $display("FAIL: step_ack toggled %0d scan clocks after fault last changed (needs >= 2)",
               flt_lead);
      fails = fails + 1;
    end
    ack_prev <= step_ack;
    flt_prev <= fault;
  end
  initial begin
    repeat (10) @(posedge clk);
    @(negedge clk) reset = 1'b0;
    repeat (10) @(posedge clk);
    expect_status(8'hFF, 8'hA0, "power-up: present, idle, unarmed");
    expect_offset(0, "power-up");

    bus_wr(16'h5FF2, 8'd5);
    expect_status(8'h02, 8'h02, "walking: busy");
    wait_idle(1500);
    expect_offset(5, "target +5");
    if (pulses != 5) begin $display("FAIL: %0d PHASEEN pulses for 5 steps", pulses); fails = fails + 1; end

    for (k = 0; k < 3; k = k + 1) begin bus_wr(16'h5FF0, 8'h02); wait_idle(1500); end
    expect_offset(2, "three steps earlier");
    bus_wr(16'h5FF0, 8'h01); wait_idle(1500);
    expect_offset(3, "one step later");
    bus_wr(16'h5FF0, 8'h03); wait_idle(1500);
    expect_offset(0, "back to nominal (command 03)");
    expect_status(8'h0F, 8'h00, "nominal: not busy, not armed");

    bus_wr(16'h5FF2, 8'hF9);
    wait_idle(1500);
    expect_offset(-7, "target -7");
    expect_status(8'h05, 8'h01, "armed, not reverted");
    repeat (WDOG_CYC + 2000) @(posedge clk);
    expect_offset(0, "watchdog returned to nominal");
    expect_status(8'h04, 8'h04, "reverted is set");
    bus_wr(16'h5FF0, 8'h04);
    expect_status(8'h04, 8'h00, "command 04 clears reverted");

    bus_wr(16'h5FF2, 8'd3); wait_idle(1500);
    for (k = 0; k < 5 * WDOG_MS; k = k + 1) begin
      repeat (90) @(posedge clk);
      bus_wr(16'h5FF0, 8'h00);
    end
    expect_offset(3, "held by keepalives");
    expect_status(8'h04, 8'h00, "no revert under keepalives");

    // After the last keepalive bus_wr (which zeroed tick/ms on its posedge), WDOG_CYC - 1 clocks later
    // is the exact watchdog expiry cycle (tick == TICK_DIV-1 && ms == WDOG_MS-1). A write on that cycle wins.
    bus_wr(16'h5FF0, 8'h00);
    repeat (WDOG_CYC - 2) @(posedge clk);
    @(negedge clk);
    addr = 16'h5FF0; din = 8'h00; wr = 1'b1;
    @(negedge clk); wr = 1'b0; addr = 16'h0000;
    expect_offset(3, "write in the expiry cycle: no revert");
    expect_status(8'h04, 8'h00, "write at expiry: reverted clear");

    @(negedge clk); reset = 1'b1; @(negedge clk); reset = 1'b0;
    wait_idle(1500);
    expect_offset(0, "core reset returns to nominal");

    // Saturation at +127 and -128: stepping +1 past +127 must keep stepping UP (not wrap to -128)
    // and saturate at +127; stepping -1 past -128 must keep stepping DOWN (not wrap to +127).
    bus_wr(16'h5FF2, 8'h7F); bus_wr(16'h5FF0, 8'h01);
    for (k = 0; k < 20; k = k + 1) begin
      repeat (300) @(posedge clk);
      bus_wr(16'h5FF0, 8'h00);
    end
    wait_idle(2000);
    expect_offset(127, "+1 past +127 saturates at +127");
    bus_wr(16'h5FF0, 8'h01);
    expect_status(8'h02, 8'h00, "+1 at +127 stays idle");
    bus_wr(16'h5FF0, 8'h03);
    for (k = 0; k < 20; k = k + 1) begin
      repeat (300) @(posedge clk);
      bus_wr(16'h5FF0, 8'h00);
    end
    wait_idle(2000);
    expect_offset(0, "back to 0 before -128 saturation check");

    bus_wr(16'h5FF2, 8'h80); bus_wr(16'h5FF0, 8'h02);
    for (k = 0; k < 20; k = k + 1) begin
      repeat (300) @(posedge clk);
      bus_wr(16'h5FF0, 8'h00);
    end
    wait_idle(2000);
    expect_offset(-128, "-1 past -128 saturates at -128");
    bus_wr(16'h5FF0, 8'h02);
    expect_status(8'h02, 8'h00, "-1 at -128 stays idle");
    bus_wr(16'h5FF0, 8'h03);
    for (k = 0; k < 20; k = k + 1) begin
      repeat (300) @(posedge clk);
      bus_wr(16'h5FF0, 8'h00);
    end
    wait_idle(2000);
    expect_offset(0, "after the saturation checks");

    stuck = 1'b1;
    bus_wr(16'h5FF2, 8'd2);
    repeat (2000) @(posedge clk);
    expect_status(8'h08, 8'h08, "a dead PLL sets fault");
    k = pulses;
    repeat (2000) @(posedge clk);
    if (pulses != k) begin $display("FAIL: stepping continued after fault"); fails = fails + 1; end
    if (step_req !== step_ack) begin $display("FAIL: the controller is wedged with a step in flight"); fails = fails + 1; end

    @(negedge clk); reset = 1'b1; @(negedge clk); reset = 1'b0;
    expect_status(8'h08, 8'h00, "core reset clears fault");
    bus_wr(16'h5FF2, 8'd1);
    @(negedge clk);
    while (!(tb_ack_edge && fault)) @(negedge clk);
    reset = 1'b1;
    @(negedge clk); reset = 1'b0;
    expect_status(8'h08, 8'h08, "reset at a failing ack: fault still set");

    stuck = 1'b0;
    repeat (300) @(posedge sclk);
    @(negedge clk); reset = 1'b1; @(negedge clk); reset = 1'b0;
    wait_idle(5000);
    repeat (40) @(posedge sclk);
    expect_status(8'h0A, 8'h00, "after the reset: idle, no fault");
    k = pulses;
    k2 = pll_steps;
    bus_wr(16'h5FF0, 8'h01);
    wait_idle(5000);
    repeat (40) @(posedge sclk);
    bus_rd(16'h5FF2, s);
    if (pulses != k + 1 || pll_steps != k2 + 1 || $signed(s) != 1) begin
      $display("FAIL: after recovery one request gave %0d pulses, %0d PLL steps, offset %0d (want 1, 1, 1)",
               pulses - k, pll_steps - k2, $signed(s)); fails = fails + 1;
    end else
      $display("ok: after recovery: one request, one PLL step, offset 1");
    expect_status(8'h0A, 8'h00, "recovered: idle, no fault");

    // Non-kHz-multiple fractional ms watchdog check (FAIL-FIRST):
    // SYS_CLOCK_HZ=1500, WDOG_MS=20 -> exact 20 ms = 30 clocks after the arming write.
    @(negedge clk); f_reset = 1'b0;
    @(posedge clk);
    @(negedge clk); f_cs = 1'b1; f_sel = 1'b1; f_wr = 1'b1; f_din = 8'd1;
    @(posedge clk);
    @(negedge clk); f_cs = 1'b0; f_wr = 1'b0; f_sel = 1'b0;
    // After 29 clocks, watchdog must NOT have fired yet; after 30 clocks, reverted (bit 2) must be set!
    repeat (29) @(posedge clk);
    #1;
    if (f_dout[2] !== 1'b0) begin
      $display("FAIL: frac 1500 Hz watchdog fired early at 29 clocks (status=%02h)", f_dout);
      fails = fails + 1;
    end
    @(posedge clk);
    #1;
    if (f_dout[2] !== 1'b1) begin
      $display("FAIL: frac 1500 Hz watchdog missed exact 20 ms = 30 clocks (status=%02h)", f_dout);
      fails = fails + 1;
    end else
      $display("ok: frac 1500 Hz watchdog fired at exact 20 ms (30 clocks)");

    // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_SDRAM_PHASE: %0d check(s) failed", fails);
    $display("TB_PC9821_SDRAM_PHASE: PASS");
    $finish;
  end
  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_SDRAM_PHASE: timeout");
  end
endmodule
