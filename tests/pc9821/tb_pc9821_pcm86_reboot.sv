`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_REBOOT: the -86 PCM's attenuation (0xA466 select 101) inside the real pc9821_system, driven through the guest's I/O ports: out of the power-on reset, with no 0xA466 write, the PCM plays at the step nearest the Xe10's cold level (docs/probes/XAUD-XE10-decode.txt FRESH1 PAF -89.855 dB re A0: attenuation F); A8 then plays at the Xe10's A8 level (PA8 -15.566 dB, within 0.5 dB); and with 0xA466 left at A8 (XE10B /LEAVE), the reboot's 0x534 bit-0 write (RBOOT /Y's path through the BIOS reset entry) puts the PCM back at the step nearest the Xe10's level after that reboot (FRESH2 PAF -90.258 dB: attenuation F again, not A8), and 0xA468/0xA46A read 08/B0 cold and again after that reboot though the guest wrote 00/32 (docs/probes/XUNI-XE10-BOOTC.TXT, XUNI-XE10-BOOTW.TXT) - FAIL-FIRST, the core's reboot left the -86 PCM out of reset, so A8 survived it (docs/probes/core/XAUD-CORE-batch1-decode.txt FRESH2 PAF -15.235).

`default_nettype none

module tb_pc9821_pcm86_reboot;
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
  wire        ioctl_wait;

  wire [26:0] m2_addr;
  wire [31:0] m2_din;
  wire  [3:0] m2_be;
  wire        m2_valid, m2_write;
  reg  [31:0] m2_dout = 32'd0;
  reg         m2_resp = 1'b0;
  wire signed [19:0] sample_86_l, sample_86_r;

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b0)) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_addr(m2_addr), .ext_mem2_din(m2_din), .ext_mem2_be(m2_be),
      .ext_mem2_valid(m2_valid), .ext_mem2_write(m2_write),
      .ext_mem2_dout(m2_dout), .ext_mem2_resp_valid(m2_resp), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .sound_board_spb(1'b0),
      .mpu_present(1'b0),
      .sample_86_l(sample_86_l), .sample_86_r(sample_86_r));

  // ==== 32 KiB PCM buffer backing memory on ext_mem2 ====
  reg [31:0] pcm_ram [0:8191];
  integer k;
  initial for (k = 0; k < 8192; k = k + 1) pcm_ram[k] = 32'd0;
  always @(posedge clk_sys) begin
    m2_resp <= 1'b0;
    if (m2_valid) begin
      if (m2_write) begin
        if (m2_be[0]) pcm_ram[m2_addr[14:2]][7:0]   <= m2_din[7:0];
        if (m2_be[1]) pcm_ram[m2_addr[14:2]][15:8]  <= m2_din[15:8];
        if (m2_be[2]) pcm_ram[m2_addr[14:2]][23:16] <= m2_din[23:16];
        if (m2_be[3]) pcm_ram[m2_addr[14:2]][31:24] <= m2_din[31:24];
      end else begin
        m2_dout <= pcm_ram[m2_addr[14:2]];
        m2_resp <= 1'b1;
      end
    end
  end

  task automatic fail(input string message);
    begin
      $display("FAIL: %s", message);
      errors = errors + 1;
    end
  endtask

  task automatic load_pack_and_wait_cpu();
    integer waited;
    begin
      @(negedge clk_sys);
      ioctl_download = 1'b1;
      repeat (4) @(negedge clk_sys);
      while (ioctl_wait) @(negedge clk_sys);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr   = 1'b1;
      @(negedge clk_sys);
      ioctl_wr   = 1'b0;
      while (ioctl_wait) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      ioctl_download = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_PCM86_REBOOT: FAIL - CPU never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic io_byte(input [15:0] port, input bit wr, input [7:0] wdata, output [7:0] rdata);
    logic prev_rsp;
    integer waited;
    reg [31:0] got, din_w;
    begin
      din_w = 32'd0;
      din_w[{port[1:0], 3'b000} +: 8] = wdata;
      @(negedge clk_sys);
      prev_rsp = z486_bfm_pkg::rsp_tog[0];
      z486_bfm_pkg::req_io[0]    = 1'b1;
      z486_bfm_pkg::req_write[0] = wr;
      z486_bfm_pkg::req_line[0]  = 1'b0;
      z486_bfm_pkg::req_addr[0]  = {16'd0, port[15:2]};
      z486_bfm_pkg::req_be[0]    = 4'b0001 << port[1:0];
      z486_bfm_pkg::req_burst[0] = 8'd1;
      z486_bfm_pkg::req_wdata[0] = din_w;
      z486_bfm_pkg::req_tog[0]   = ~z486_bfm_pkg::req_tog[0];
      waited = 0;
      while (z486_bfm_pkg::rsp_tog[0] === prev_rsp) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_PCM86_REBOOT: FAIL - an I/O access to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[0];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic wr(input [15:0] port, input [7:0] data);
    reg [7:0] ignored;
    io_byte(port, 1'b1, data, ignored);
  endtask

  task automatic rd(input [15:0] port, output [7:0] data);
    io_byte(port, 1'b0, 8'h00, data);
  endtask

  // Feed full-scale +32767 DC samples (16-bit stereo, high byte first) and start playback.
  // The FIFO holds the last played sample on underrun, producing a steady DC output on sample_86_l.
  task automatic start_dc_playback();
    integer f;
    begin
      wr(16'hA468, 8'h08); // reset FIFO pointers
      wr(16'hA468, 8'h00); // release FIFO reset, stopped
      for (f = 0; f < 4; f = f + 1) begin
        wr(16'hA46C, 8'h7F); wr(16'hA46C, 8'hFF); // Left  = +32767
        wr(16'hA46C, 8'h7F); wr(16'hA46C, 8'hFF); // Right = +32767
      end
      wr(16'hA468, 8'h80); // start playback at 44.1 kHz
    end
  endtask

  // Wait ~12 ms (>11 analog gain-easing time constants) and return settled sample_86_l.
  task automatic measure_settled_l(output integer val);
    begin
      repeat (600_000) @(negedge clk_sys);
      val = int'(sample_86_l);
    end
  endtask

  function automatic real db_re(input integer v, input integer ref_v);
    real mag;
    begin
      mag = (v <= 0) ? 0.5 : real'(v);
      db_re = 20.0 * $log10(mag / real'(ref_v));
    end
  endfunction

  // ==== CHECKS ====
  reg [7:0] r_fifo, r_dac;
  integer   out_cold, out_a0, out_a8, out_ae, out_af, out_warm;
  real      db_cold, db_a8, db_ae, db_af, db_warm;

  initial begin
    repeat (8) @(negedge clk_sys);
    reset = 0;
    load_pack_and_wait_cpu();

    // Cold read-back of 0xA468/0xA46A: 08 and B0 (docs/probes/XUNI-XE10-BOOTC.TXT a468=08 a46a=B0).
    rd(16'hA468, r_fifo);
    rd(16'hA46A, r_dac);
    if (r_fifo !== 8'h08 || r_dac !== 8'hB0)
      fail($sformatf("cold: 0xA468/0xA46A read %02x/%02x, the Xe10's 08/B0", r_fifo, r_dac));

    // (a) Cold level: play DC without touching 0xA466 (FRESH1 PAF -89.855 dB re A0 -> step F).
    start_dc_playback();
    measure_settled_l(out_cold);

    // Reference levels at A0 (0 dB), A8 (-15.2 dB), AE (-64 dB), AF (-87.5 dB).
    wr(16'hA466, 8'hA0);
    measure_settled_l(out_a0);
    if (out_a0 < 16000)
      fail($sformatf("A0 DC reference output too small (%0d); PCM playback path did not settle", out_a0));

    wr(16'hA466, 8'hAE);
    measure_settled_l(out_ae);

    wr(16'hA466, 8'hAF);
    measure_settled_l(out_af);

    // (b) A8 (FRESH1 PA8: Xe10 -15.566 dB), left there as /LEAVE does, and overwrite 0xA468/0xA46A with 00/32.
    wr(16'hA466, 8'hA8);
    measure_settled_l(out_a8);

    db_cold = db_re(out_cold, out_a0);
    db_a8   = db_re(out_a8,   out_a0);
    db_ae   = db_re(out_ae,   out_a0);
    db_af   = db_re(out_af,   out_a0);
    $display("  (a) cold: sample=%0d (%.3f dB re A0=%0d); AF=%0d (%.3f dB), AE=%0d (%.3f dB)",
             out_cold, db_cold, out_a0, out_af, db_af, out_ae, db_ae);
    if ((out_cold - out_af) > 1 || (out_af - out_cold) > 1 || out_cold >= out_ae)
      fail($sformatf("(a) cold: PCM output %0d (%.3f dB) does not match step F (%0d, %.3f dB)",
                     out_cold, db_cold, out_af, db_af));

    $display("  (b) A8: sample=%0d (%.3f dB re A0, Xe10 -15.566 dB)", out_a8, db_a8);
    if ((db_a8 + 15.566) ** 2 > 0.25)
      fail($sformatf("(b) A8: PCM plays at %.3f dB re A0, want Xe10's PA8 -15.566 +/- 0.5 dB", db_a8));

    wr(16'hA468, 8'h00);
    wr(16'hA46A, 8'h32);
    rd(16'hA468, r_fifo);
    rd(16'hA46A, r_dac);
    if (r_fifo !== 8'h00 || r_dac !== 8'hB2)
      fail($sformatf("pre-reboot setup: 0xA468/0xA46A read %02x/%02x, want 00/B2", r_fifo, r_dac));

    // (c) Software reboot: 0x534 bit-0 write restores 0xA468=08, 0xA46A=B0 and attenuation step F (FRESH2 PAF).
    wr(16'h0534, 8'h01);
    repeat (40) @(negedge clk_sys);
    rd(16'hA468, r_fifo);
    rd(16'hA46A, r_dac);
    if (r_fifo !== 8'h08 || r_dac !== 8'hB0)
      fail($sformatf("(c) after the reboot: 0xA468/0xA46A read %02x/%02x, the Xe10's 08/B0", r_fifo, r_dac));

    // Restart DC playback WITHOUT touching 0xA466: must play at step F, not the pre-reboot A8.
    start_dc_playback();
    measure_settled_l(out_warm);
    db_warm = db_re(out_warm, out_a0);
    $display("  (c) after 0x534 reboot: sample=%0d (%.3f dB re A0; AF=%0d, A8=%0d)",
             out_warm, db_warm, out_af, out_a8);
    if ((out_warm - out_af) > 1 || (out_af - out_warm) > 1 || out_warm >= out_ae)
      fail($sformatf("(c) after reboot: PCM output %0d (%.3f dB) does not match step F (%0d, %.3f dB; A8 was %0d)",
                     out_warm, db_warm, out_af, db_af, out_a8));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_PCM86_REBOOT: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_PCM86_REBOOT: PASS");
    $finish;
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM86_REBOOT: TIMEOUT");
  end
endmodule
