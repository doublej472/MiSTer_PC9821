`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_SYSTEM: the Speak Board selection inside the real pc9821_system, driven through the guest's own I/O ports and the OSD input sound_board_spb: set across a platform reset it fits the Speak Board, so 0xA460 reads 0xFF (no -86 ID: NP2kai cbus/boardspb.c binds no 0xA460 handler) and, with 0xA460 never written, the extended bank answers from reset (NP2kai boardspb_reset `g_opna[opna_idx].s.extend = 1;`): an ADPCM-B memory write of eight bytes through 0x18C/0x18E in 8-bit mode at start 0 reads back through 0x108 in memory-read mode from the third read on (ymfm ymfm_adpcm.cpp read_ram's two dummy bytes, as tb_pc9821_spb_adpcmb_ram), its words reach the SDRAM port at pack_base + 0x100000 (the sound board's region, MAME bus/pc98_cbus/speakboard.cpp `map(0x000000, 0x03ffff).ram();`) and every request of the port stays inside that 256 KiB, the PC-9801-86 PCM is held in reset, and a Timer A overflow reaches INT5 (MAME speakboard.cpp `m_bus->int_w(5, state);`); the OSD input changed while the guest runs changes nothing (0xA460 still 0xFF, the extended bank still open, the PCM still in reset); after the next reset with it clear the -86 is fitted (0xA460 reads its ID 0x40, docs/probes/KIT1-XE10-CFG0.TXT `PORT A460=40 40`, 0x18C reads 0xFF while 0xA460 bit 0 is clear, the PCM out of reset), and after a reset with it set again the Speak Board's RAM read-back works again.

`default_nettype none

module tb_pc9821_spb_system;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  reg osd_spb = 1'b1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;

  // ==== DUT ====
  reg [31:2] cpu_addr = 30'd0;
  reg [3:0]  cpu_be = 4'd0;
  reg        cpu_write = 1'b0;
  reg [31:0] cpu_din = 32'd0;
  reg        cpu_valid = 1'b0;

  wire [31:0] m2_addr, m2_din;
  wire  [3:0] m2_be;
  wire  [7:0] m2_burst;
  wire        m2_valid, m2_write;
  reg  [31:0] m2_dout = 32'd0;
  reg         m2_resp = 1'b0;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_system #(.SYS_FREQ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b0)) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_addr(m2_addr), .ext_mem2_din(m2_din), .ext_mem2_be(m2_be),
      .ext_mem2_burstcount(m2_burst), .ext_mem2_valid(m2_valid), .ext_mem2_write(m2_write),
      .ext_mem2_dout(m2_dout), .ext_mem2_resp_valid(m2_resp), .ext_mem2_ready(1'b1),
      .ioctl_download(1'b0), .ioctl_index(16'd0), .ioctl_wr(1'b0), .ioctl_addr(27'd0), .ioctl_dout(16'd0),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_kbclk_in(1'b1), .ps2_kbdat_in(1'b1), .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7), .bios_set(4'd0),
      .mpu_present(1'b0), .sound_board_spb(osd_spb));
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== THE CPU SIDE ====
  initial begin
    force dut.memory.loader.cpu_run = 1'b1;
    force dut.z_inta = 1'b0;
    force dut.z_io = 1'b1;
    force dut.z_valid = cpu_valid;
    force dut.z_addr = cpu_addr;
    force dut.z_be = cpu_be;
    force dut.z_write = cpu_write;
    force dut.z_dout = cpu_din;
  end

  task automatic fail(input string message);
    begin
      $display("FAIL: %s", message);
      errors = errors + 1;
    end
  endtask

  // ==== THE SDRAM PORT: a word store answering a read four clk after it is taken ====
  reg  [31:0] sdm [0:65535];
  integer     n_req = 0, n_out = 0, n_wr = 0;
  reg  [31:0] req_lo, req_hi;
  reg  [15:0] rd_pipe [0:3];
  reg   [3:0] rd_v = 4'd0;
  wire [15:0] m2_word = m2_addr[17:2];
  integer     k;
  initial for (k = 0; k < 65536; k = k + 1) sdm[k] = 32'hEEEE_EEEE;
  always @(posedge clk_sys) begin
    m2_resp <= rd_v[3];
    if (rd_v[3]) m2_dout <= sdm[rd_pipe[3]];
    rd_v <= {rd_v[2:0], m2_valid && !m2_write};
    rd_pipe[3] <= rd_pipe[2]; rd_pipe[2] <= rd_pipe[1]; rd_pipe[1] <= rd_pipe[0];
    rd_pipe[0] <= m2_word;
    if (m2_valid) begin
      n_req <= n_req + 1;
      if (m2_addr < req_lo || m2_addr >= req_hi) n_out <= n_out + 1;
      if (m2_write) begin
        n_wr <= n_wr + 1;
        if (m2_be[0]) sdm[m2_word][7:0]   <= m2_din[7:0];
        if (m2_be[1]) sdm[m2_word][15:8]  <= m2_din[15:8];
        if (m2_be[2]) sdm[m2_word][23:16] <= m2_din[23:16];
        if (m2_be[3]) sdm[m2_word][31:24] <= m2_din[31:24];
      end
    end
  end

  // ==== STIMULUS: the guest's I/O ====
  task automatic io_byte(input [15:0] port, input bit wr, input [7:0] wdata, output [7:0] rdata);
    integer waited;
    reg [31:0] got;
    begin
      @(negedge clk_sys);
      cpu_addr = {16'd0, port[15:2]};
      cpu_be = 4'b0001 << port[1:0];
      cpu_write = wr;
      cpu_din = 32'd0;
      cpu_din[{port[1:0], 3'b000} +: 8] = wdata;
      cpu_valid = 1'b1;
      waited = 0;
      while (!dut.io_cpu_ready) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 20000) $fatal(1, "TB_PC9821_SPB_SYSTEM: FAIL - an I/O access to %04x never completed", port);
      end
      got = dut.io_cpu_dout;
      rdata = got[{port[1:0], 3'b000} +: 8];
      @(negedge clk_sys);
      cpu_valid = 1'b0; cpu_be = 4'd0; cpu_write = 1'b0;
      repeat (4) @(negedge clk_sys);
    end
  endtask
  task automatic out8(input [15:0] port, input [7:0] data);
    reg [7:0] ignored;
    io_byte(port, 1'b1, data, ignored);
  endtask
  task automatic in8(input [15:0] port, output [7:0] data);
    io_byte(port, 1'b0, 8'h00, data);
  endtask
  task automatic expect8(input [15:0] port, input [7:0] want, input string what);
    reg [7:0] got;
    begin
      in8(port, got);
      $display("  in %04x -> %02x (want %02x) %s", port, got, want, what);
      if (got !== want) fail($sformatf("%s: port %04x read %02x, want %02x", what, port, got, want));
    end
  endtask
  task automatic o2_wait;
    reg [7:0] s;
    begin
      in8(16'h0188, s);
      while (s[7]) in8(16'h0188, s);
    end
  endtask
  task automatic putx(input [7:0] r, input [7:0] d);
    begin
      o2_wait; out8(16'h018C, r);
      o2_wait; out8(16'h018E, d);
    end
  endtask
  task automatic put(input [7:0] r, input [7:0] d);
    begin
      o2_wait; out8(16'h0188, r);
      o2_wait; out8(16'h018A, d);
    end
  endtask
  task automatic brdy_poll;
    reg [7:0] st;
    integer polls;
    begin
      polls = 0;
      do begin in8(16'h018C, st); polls = polls + 1; end
      while (!st[3] && polls < 4096);
      if (!st[3]) fail("BRDY never followed a memory byte");
    end
  endtask
  task automatic mem_setup(input [7:0] ctl);
    begin
      putx(8'h00, 8'h01);
      putx(8'h10, 8'h80);
      putx(8'h00, ctl);
      putx(8'h01, 8'h02);
      putx(8'h02, 8'h00); putx(8'h03, 8'h00);
      putx(8'h04, 8'h00); putx(8'h05, 8'h00);
      putx(8'h0C, 8'hFF); putx(8'h0D, 8'hFF);
      o2_wait; out8(16'h018C, 8'h08);
    end
  endtask

  task automatic platform_reset(input bit spb);
    begin
      @(negedge clk_sys); reset = 1; osd_spb = spb;
      repeat (8) @(negedge clk_sys);
      reset = 0;
      repeat (400) @(negedge clk_sys);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] b, st;
  integer   i, bad;

  // Eight bytes written at start 0 in 8-bit mode, then read back from the third read on.
  task automatic ram_rows(input string tag);
    begin
      putx(8'h10, 8'h00);   // the flag mask open (it resets masking BRDY)
      mem_setup(8'h60);
      for (i = 0; i < 8; i = i + 1) begin o2_wait; out8(16'h018E, 8'hA1 + i[7:0]); brdy_poll; end
      putx(8'h00, 8'h01);
      mem_setup(8'h20);
      bad = 0;
      for (i = 0; i < 10; i = i + 1) begin
        in8(16'h018E, b); brdy_poll;
        if (i >= 2 && b !== 8'hA1 + i[7:0] - 8'd2) begin
          $display("  %s read %0d = %02x, want %02x", tag, i, b, 8'hA1 + i[7:0] - 8'd2);
          bad = bad + 1;
        end
      end
      putx(8'h00, 8'h01);
      $display("  %s: ADPCM-B RAM read-back, %0d wrong", tag, bad);
      if (bad != 0) fail($sformatf("%s: the ADPCM-B RAM bytes did not read back", tag));
    end
  endtask

  initial begin
    req_lo = 32'd0; req_hi = 32'hFFFF_FFFF;
    repeat (8) @(negedge clk_sys);
    reset = 0;
    repeat (400) @(negedge clk_sys);
    req_lo = dut.pack_base + 32'h0010_0000;
    req_hi = req_lo + 32'h0004_0000;
    $display("  pack_base %08x: the board's region %08x-%08x", dut.pack_base, req_lo, req_hi - 1);

    // ==== the Speak Board, chosen across the reset ====
    expect8(16'hA460, 8'hFF, "(a) Speak Board: no -86 ID at 0xA460");
    if (dut.pcm86.reset !== 1'b1) fail("(a) Speak Board: the -86 PCM is not held in reset");
    ram_rows("(a) Speak Board, 0xA460 never written");
    repeat (2000) @(negedge clk_sys);
    $display("  SDRAM words 0, 1: %08x %08x; %0d requests, %0d writes, %0d outside the region",
             sdm[0], sdm[1], n_req, n_wr, n_out);
    if (sdm[0] !== 32'hA4A3_A2A1 || sdm[1] !== 32'hA8A7_A6A5)
      fail("(a) the bytes did not reach the board's SDRAM region at pack_base + 0x100000");
    if (n_out != 0) fail("(a) the sound board's SDRAM port left its 256 KiB region");
    if (n_req == 0) fail("(a) the Speak Board's RAM never reached the SDRAM port");
    // Timer A, NA = 0x3FF, loaded and its flag enabled: INT5.
    put(8'h24, 8'hFF); put(8'h25, 8'h03); put(8'h27, 8'h05);
    repeat (4000) @(negedge clk_sys);
    if (dut.int5_irq !== 1'b1) fail("(a) Speak Board: a Timer A overflow did not reach INT5");
    put(8'h27, 8'h30);

    // ==== the OSD input changed while the guest runs: nothing moves ====
    osd_spb = 1'b0;
    repeat (200) @(negedge clk_sys);
    expect8(16'hA460, 8'hFF, "(b) OSD cleared while running: still no -86 ID");
    if (dut.pcm86.reset !== 1'b1) fail("(b) OSD cleared while running: the -86 PCM left reset");
    ram_rows("(b) OSD cleared while running");

    // ==== the next reset fits the -86 ====
    platform_reset(1'b0);
    expect8(16'hA460, 8'h40, "(c) -86: the board ID");
    expect8(16'h018C, 8'hFF, "(c) -86: the extended status reads FF with 0xA460 bit 0 clear");
    if (dut.pcm86.reset !== 1'b0) fail("(c) -86: the PCM is held in reset");

    // ==== and the one after it the Speak Board again ====
    platform_reset(1'b1);
    expect8(16'hA460, 8'hFF, "(d) Speak Board again: no -86 ID");
    ram_rows("(d) Speak Board again");
    if (n_out != 0) fail("(d) the sound board's SDRAM port left its 256 KiB region");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_SPB_SYSTEM: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_SPB_SYSTEM: PASS");
    $finish;
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_SPB_SYSTEM: TIMEOUT");
  end
endmodule
