// ==== WHAT THIS PROVES ====
// pc9821_system's unreset telemetry: the INTA pulse counter inta_count/z_inta_d counts exactly the CPU's INTA pulses PER RESET EPOCH (it X-locked and never armed in 4-state sim and ran across warm resets). The CPU is tests/pc9821/z486_stub.sv - the real z486 tree cannot elaborate in the 4-state simulator these checks are FOR - issuing exactly two INTA pulses per epoch, so count == 2 is the whole F6 contract.
// ==== THE 4-STATE RUN: NONE, AND WHAT THAT LEAVES PROVEN ====

`timescale 1ns / 1ps

module tb_pc9821_system_reset_seed;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;

  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;

  integer errors = 0;

  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== DUT ====
  pc9821_system #(
      .SYS_FREQ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4),
      .ENABLE_X87(1'b0)
  ) dut (
      .clk_sys(clk_sys),
      .reset(reset), .hps_apply_reset(1'b0),
      .rtc(rtc), .rtc_upd(1'b0),
      .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0),
      .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(1'b0), .ioctl_index(16'd0), .ioctl_wr(1'b0),
      .ioctl_addr(27'd0), .ioctl_dout(16'd0),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0),
      .img_ack(1'b0), .img_buff_addr(13'd0), .img_buff_din(16'd0),
      .img_buff_wr(1'b0),
      .ps2_kbclk_in(1'b1), .ps2_kbdat_in(1'b1), .ps2_key(11'd0),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .bios_set(4'd0)
  );

  integer i;

  // ==== CHECKS ====
  task run_epoch(input [8*110-1:0] name);
    begin
      for (i = 0; i < 4; i = i + 1) begin
        @(negedge clk_sys);
        if ($isunknown(dut.inta_count) || $isunknown(dut.z_inta_d)) begin
          $display("FAIL: %0s: X in the line-response / INTA telemetry state (unseeded flops)", name);
          errors = errors + 1;
          i = 4;
        end
      end
      repeat (40) @(negedge clk_sys);
      if ($isunknown(dut.inta_count)) begin
        $display("FAIL: %0s: inta_count is X and never arms (the X-no-arm defect)", name);
        errors = errors + 1;
      end else if (dut.inta_count !== 8'd2) begin
        $display("FAIL: %0s: inta_count = %0d, want exactly 2 (this epoch's two INTA pulses)",
                 name, dut.inta_count);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    repeat (6) @(negedge clk_sys);
    reset = 0;
    run_epoch("epoch 1");

    reset = 1;
    repeat (3) @(negedge clk_sys);
    reset = 0;
    run_epoch("epoch 2");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SYSTEM_RESET_SEED: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000;
    $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: TIMEOUT");
  end

endmodule
