`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_REBOOT: the -86 PCM's attenuation (0xA466 select 101) inside the real pc9821_system, driven through the guest's I/O ports: out of the power-on reset, with no 0xA466 write, the PCM plays at the step nearest the Xe10's cold level (docs/probes/XAUD-XE10-decode.txt FRESH1 PAF -89.855 dB re A0: attenuation F); A8 then plays at the Xe10's A8 level (PA8 -15.566 dB, within 0.5 dB); and with 0xA466 left at A8 (XE10B /LEAVE), the reboot's 0x534 bit-0 write (RBOOT /Y's path through the BIOS reset entry) puts the PCM back at the step nearest the Xe10's level after that reboot (FRESH2 PAF -90.258 dB: attenuation F again, not A8), and 0xA468/0xA46A read 08/B0 cold and again after that reboot though the guest wrote 00/32 (docs/probes/XUNI-XE10-BOOTC.TXT, XUNI-XE10-BOOTW.TXT) - FAIL-FIRST, the core's reboot left the -86 PCM out of reset, so A8 survived it (docs/probes/core/XAUD-CORE-batch1-decode.txt FRESH2 PAF -15.235).
// Levels: the join's PCM gain target (pc9821_snd86_analog pcm_g_n, the gain the 0xA466 glide moves toward; the bench checks the target, not the eased gain) at the attenuation in effect, against its target at A0.

`default_nettype none

module tb_pc9821_pcm86_reboot;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;

  // ==== DUT ====
  reg [31:2] cpu_addr = 30'd0;
  reg [3:0]  cpu_be = 4'd0;
  reg        cpu_write = 1'b0;
  reg [31:0] cpu_din = 32'd0;
  reg        cpu_valid = 1'b0;

  pc9821_system #(.SYS_FREQ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b0)) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(1'b0), .ioctl_index(16'd0), .ioctl_wr(1'b0), .ioctl_addr(27'd0), .ioctl_dout(16'd0),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_kbclk_in(1'b1), .ps2_kbdat_in(1'b1), .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7), .bios_set(4'd0),
      .sound_board_spb(1'b0),
      .mpu_present(1'b0));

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

  task automatic wr(input [15:0] port, input [7:0] data);
    integer waited;
    begin
      @(negedge clk_sys);
      cpu_addr = {16'd0, port[15:2]};
      cpu_be = 4'b0001 << port[1:0];
      cpu_write = 1'b1;
      cpu_din = 32'd0;
      cpu_din[{port[1:0], 3'b000} +: 8] = data;
      cpu_valid = 1'b1;
      waited = 0;
      while (!dut.io_cpu_ready) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_PCM86_REBOOT: FAIL - a write to %04x never completed", port);
      end
      @(negedge clk_sys);
      cpu_valid = 1'b0; cpu_be = 4'd0; cpu_write = 1'b0;
      repeat (8) @(negedge clk_sys);
    end
  endtask

  // ==== CHECKS ====
  wire [16:0] pcm_gain_tgt = dut.u_snd86_analog.pcm_g_n;
  real        lvl[16];
  reg  [16:0] gain_at[16];

  function automatic real level(input [16:0] g);
    level = 20.0 * $log10((g == 17'd0 ? 0.5 : real'(g)) / real'(gain_at[0]));
  endfunction

  // the attenuation whose level is nearest a captured level
  function automatic integer nearest(input real want);
    integer s, best;
    begin
      best = 0;
      for (s = 1; s < 16; s = s + 1)
        if ((lvl[s] - want) ** 2 < (lvl[best] - want) ** 2) best = s;
      nearest = best;
    end
  endfunction

  task automatic expect_level(input real want, input string what);
    integer s;
    begin
      s = nearest(want);
      $display("  %s: plays at %.3f dB re A0, the Xe10 %.3f dB (nearest step %0X at %.3f dB)",
               what, level(pcm_gain_tgt), want, s, lvl[s]);
      if (pcm_gain_tgt !== gain_at[s])
        fail($sformatf("%s: the PCM plays at %.3f dB re A0, not at step %0X (%.3f dB), the one nearest the Xe10's %.3f dB",
                       what, level(pcm_gain_tgt), s, lvl[s], want));
    end
  endtask

  reg [16:0] gain_cold;
  integer    s;
  initial begin
    repeat (8) @(negedge clk_sys);
    reset = 0;
    repeat (200) @(negedge clk_sys);
    gain_cold = pcm_gain_tgt;

    for (s = 0; s < 16; s = s + 1) begin
      wr(16'hA466, 8'hA0 | 8'(s));
      gain_at[s] = pcm_gain_tgt;
    end
    for (s = 0; s < 16; s = s + 1) lvl[s] = level(gain_at[s]);

    // (a) the power-on reset, no 0xA466 write (FRESH1 PAF)
    $display("  (a) cold: plays at %.3f dB re A0", level(gain_cold));
    if (gain_cold !== gain_at[nearest(-89.855)])
      fail($sformatf("(a) cold: the PCM plays at %.3f dB re A0, not at the step nearest the Xe10's -89.855 dB",
                     level(gain_cold)));

    // 0xA468/0xA46A as found cold: 08 and B0 (docs/probes/XUNI-XE10-BOOTC.TXT a468=08 a46a=B0)
    if (dut.pcm86.fifo !== 8'h08 || {1'b1, dut.pcm86.dactrl} !== 8'hB0)
      fail($sformatf("cold: 0xA468/0xA46A read %02x/%02x, the Xe10's 08/B0", dut.pcm86.fifo, {1'b1, dut.pcm86.dactrl}));
    wr(16'hA468, 8'h00);
    wr(16'hA46A, 8'h32);

    // (b) A8 (FRESH1 PA8), left there as /LEAVE does
    wr(16'hA466, 8'hA8);
    $display("  (b) A8: plays at %.3f dB re A0, the Xe10 -15.566 dB", level(pcm_gain_tgt));
    if ((level(pcm_gain_tgt) + 15.566) ** 2 > 0.25)
      fail($sformatf("(b) A8: the PCM plays at %.3f dB re A0, the Xe10's PA8 -15.566 dB", level(pcm_gain_tgt)));

    // (c) the reboot: the BIOS reset entry's 0x534 bit-0 write (FRESH2 PAF)
    wr(16'h0534, 8'h01);
    repeat (40) @(negedge clk_sys);
    expect_level(-90.258, "(c) after the 0x534 reboot");
    // the software reset restores 08/B0 after the guest wrote 00/32 (docs/probes/XUNI-XE10-BOOTW.TXT a468=08 a46a=B0)
    if (dut.pcm86.fifo !== 8'h08 || {1'b1, dut.pcm86.dactrl} !== 8'hB0)
      fail($sformatf("(c) after the reboot: 0xA468/0xA46A read %02x/%02x, the Xe10's 08/B0", dut.pcm86.fifo, {1'b1, dut.pcm86.dactrl}));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_PCM86_REBOOT: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_PCM86_REBOOT: PASS");
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_PCM86_REBOOT: TIMEOUT");
  end
endmodule
