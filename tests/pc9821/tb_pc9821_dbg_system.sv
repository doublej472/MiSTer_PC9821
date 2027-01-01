`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DBG_SYSTEM: The debug-UART framework is wired into pc9821_system the way the build options say: with every DBG_* parameter at its default the debug arm (dbg_uart_we) never rises - the instruments do not exist - and with the display log, the CPU sampler and the snoop built the mux puts whole records on the arm under a randomly stalling accept: the display log's ALIVE record (0x1F) at power-up, CPU samples (0x20/0x21) at the sampler's period, a display-port write the bench forces onto the device bus (OUT 0xA4 = 0x01) as a 0x16 record carrying that value, and with the floppy log built its ALIVE record (0x5F) and an FDC data-port write the bench forces onto the iobus's last-access latch (OUT 0x92 = 0x03, one strobe) as exactly one 0x50 record carrying that byte, and with the I/O trigger built (io:92:03, POST 0) and the trace depth threaded through (DBG_TRACE_AW 6, build_profile.py --dbg-trace-aw) that same latch strobe freezes the instruction trace: its dump of 2^6 = 64 entries followed by exactly one trigger record tagged I/O naming port 0x92, byte 0x03 and match 1, every record intact and in the table's length.

`default_nettype none

module tb_pc9821_dbg_system;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;

  // ==== DUT ====
  reg         ioctl_download = 1'b0;
  reg         ioctl_wr = 1'b0;
  reg  [26:0] ioctl_addr = 27'd0;
  reg  [15:0] ioctl_dout = 16'd0;
  wire        ioctl_wait_off, ioctl_wait_on;
  wire        off_we, on_we;
  wire [7:0]  off_byte, on_byte;
  reg         on_acc_en = 1'b1;
  wire        on_accept = on_we && on_acc_en;

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0)) dut_off (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait_off),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(off_byte), .dbg_uart_we(off_we), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7));

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .DBG_GDC_EN(1'b1), .DBG_FDC_EN(1'b1), .DBG_CPU_EN(1'b1), .DBG_SAMPLE_MS(1), .DBG_SNOOP_EN(1'b1),
      .DBG_SNOOP_LO(32'h0001_0000), .DBG_SNOOP_HI(32'h0002_0000),
      .DBG_TRIG_KIND(4), .DBG_TRIG_ADDR(32'h0000_9203), .DBG_POST(0), .DBG_TRACE_AW(6)) dut_on (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait_on),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(on_byte), .dbg_uart_we(on_we), .dbg_uart_accept(on_accept), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7));

  // ==== CHECKS ====
  reg [31:0] lfsr = 32'h1BADB002;
  function automatic [31:0] rnd();
    begin
      lfsr = lfsr ^ (lfsr << 13); lfsr = lfsr ^ (lfsr >> 17); lfsr = lfsr ^ (lfsr << 5);
      rnd = lfsr;
    end
  endfunction
  function automatic integer tlen(input [7:0] t);
    case (t)
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17, 8'h18: tlen = 7;
      8'h19: tlen = 9;  8'h1E, 8'h1F: tlen = 7;
      8'h20, 8'h21: tlen = 34;
      8'h30, 8'h31: tlen = 15;  8'h32: tlen = 8;
      8'h43: tlen = 15;  8'h44: tlen = 13;
      8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h5E, 8'h5F: tlen = 7;
      default: tlen = 0;
    endcase
  endfunction

  integer off_rises = 0;
  always @(posedge clk_sys) if (off_we) off_rises = off_rises + 1;

  reg [7:0] cap [0:99999];
  integer ncap = 0;
  always @(posedge clk_sys) if (on_accept && ncap < 100000) begin cap[ncap] = on_byte; ncap = ncap + 1; end

  int id_off, id_on;

  task automatic load_packs_and_wait_cpus();
    integer waited;
    begin
      @(negedge clk_sys);
      ioctl_download = 1'b1;
      repeat (4) @(negedge clk_sys);
      while (ioctl_wait_off || ioctl_wait_on) @(negedge clk_sys);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr   = 1'b1;
      @(negedge clk_sys);
      ioctl_wr   = 1'b0;
      while (ioctl_wait_off || ioctl_wait_on) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      ioctl_download = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[id_off] !== 1'b1 ||
             z486_bfm_pkg::obs_reset_n[id_on]  !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_DBG_SYSTEM: FAIL - CPUs never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic kick_out8(input int id, input [15:0] port, input [7:0] data);
    reg [31:0] wdata;
    begin
      wdata = 32'd0;
      wdata[{port[1:0], 3'b000} +: 8] = data;
      z486_bfm_pkg::req_io[id]    = 1'b1;
      z486_bfm_pkg::req_write[id] = 1'b1;
      z486_bfm_pkg::req_line[id]  = 1'b0;
      z486_bfm_pkg::req_addr[id]  = {16'd0, port[15:2]};
      z486_bfm_pkg::req_be[id]    = 4'b0001 << port[1:0];
      z486_bfm_pkg::req_burst[id] = 8'd1;
      z486_bfm_pkg::req_wdata[id] = wdata;
      z486_bfm_pkg::req_tog[id]   = ~z486_bfm_pkg::req_tog[id];
    end
  endtask

  integer i, l, nalive, nsmp, nout16, nfalive, nfwr, ntrc, ntrg, ntrg_ok, bad, dump_fd;
  reg [8*256-1:0] dump_name;
  initial begin
    repeat (6) @(negedge clk_sys);
    id_off = z486_bfm_pkg::find_inst("dut_off");
    id_on  = z486_bfm_pkg::find_inst("dut_on");
    reset = 0;
    load_packs_and_wait_cpus();

    for (i = 0; i < 320000; i = i + 1) begin
      @(negedge clk_sys);
      on_acc_en = (rnd() % 4 != 0);
      if (i == 120000) kick_out8(id_on, 16'h00A4, 8'h01);
      if (i == 160000) kick_out8(id_on, 16'h0092, 8'h03);
    end
    on_acc_en = 1'b1;
    repeat (4000) @(negedge clk_sys);
    nalive = 0; nsmp = 0; nout16 = 0; nfalive = 0; nfwr = 0; ntrc = 0; ntrg = 0; ntrg_ok = 0; bad = 0; i = 0;
    while (i < ncap) begin
      l = (cap[i] == 8'hA5) ? tlen(cap[i+1]) : 0;
      if (l == 0) begin
        $display("FAIL: byte %0d is not a record start (%02x %02x)", i, cap[i], cap[i+1]); errors = errors + 1; i = ncap;
      end else if (i + l <= ncap) begin
        if (cap[i+1] == 8'h1F && cap[i+6] == 8'h5A) nalive = nalive + 1;
        if (cap[i+1] == 8'h20 || cap[i+1] == 8'h21) begin
          nsmp = nsmp + 1;
          if (cap[i+33] != 8'h5A) begin $display("FAIL: sample at %0d lacks its tail", i); errors = errors + 1; end
        end
        if (cap[i+1] == 8'h16 && cap[i+6] == 8'h01) nout16 = nout16 + 1;
        if (cap[i+1] == 8'h5F && cap[i+5] == 8'h5A) nfalive = nfalive + 1;
        if (cap[i+1] == 8'h50 && cap[i+5] == 8'h03) nfwr = nfwr + 1;
        if (cap[i+1] == 8'h43 && cap[i+14] == 8'h5A) ntrc = ntrc + 1;
        if (cap[i+1] == 8'h44) begin
          ntrg = ntrg + 1;
          if (cap[i+2] == 8'h41 && {cap[i+3], cap[i+4], cap[i+5], cap[i+6]} == 32'h0000_0092 &&
              {cap[i+7], cap[i+8], cap[i+9], cap[i+10]} == 32'h0000_0103 && cap[i+11] == 8'h00 &&
              cap[i+12] == 8'h5A) ntrg_ok = ntrg_ok + 1;
        end
        i = i + l;
      end else i = ncap;
    end
    if (off_rises != 0) begin $display("FAIL: the all-off build's debug arm rose %0d times", off_rises); errors = errors + 1; end
    if (nalive < 1) begin $display("FAIL: no display-log ALIVE record"); errors = errors + 1; end
    if (nsmp < 4) begin $display("FAIL: only %0d CPU samples in sampler periods", nsmp); errors = errors + 1; end
    if (nout16 != 1) begin $display("FAIL: %0d records for the one OUT 0xA4 = 0x01 (expected 1)", nout16); errors = errors + 1; end
    if (nfalive < 1) begin $display("FAIL: no floppy-log ALIVE record"); errors = errors + 1; end
    if (nfwr != 1) begin $display("FAIL: %0d records for the one FDC write 0x92 = 0x03 (expected 1)", nfwr); errors = errors + 1; end
    if (ntrc != 64) begin $display("FAIL: %0d trace entries after the I/O trigger (expected 2^DBG_TRACE_AW = 64)", ntrc); errors = errors + 1; end
    if (ntrg != 1 || ntrg_ok != 1) begin $display("FAIL: %0d trigger records, %0d of them OUT 0x92 = 03 match 1 (expected 1, 1)", ntrg, ntrg_ok); errors = errors + 1; end
    $display("dbg_system: %0d bytes, %0d ALIVE, %0d samples, %0d OUT records", ncap, nalive, nsmp, nout16);

    if ($value$plusargs("DBGLOG_OUT=%s", dump_name)) begin
      dump_fd = $fopen(dump_name, "wb");
      for (i = 0; i < ncap; i = i + 1) $fwrite(dump_fd, "%c", cap[i]);
      $fclose(dump_fd);
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_DBG_SYSTEM: %0d check(s) failed", errors);
    $display("TB_PC9821_DBG_SYSTEM: PASS");
    $finish;
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_DBG_SYSTEM: TIMEOUT");
  end
endmodule
