`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_INPUT_TOAST: pc9821_input_toast maps all six input-remap toast combinations to literal CONF_STR_INFO 1-based indices 13..18 (z486_mister.sv:206: 13=Numpad On, 14=Numpad Off, 15=Shift layer On, 16=Shift layer Off, 17=Keymap loaded, 18=Keymap reset) with 0-cycle combinational alignment across all 32 input vectors, gives strict priority to kmp_toast_stb over kbd_layer_toast_stb on coincident strobes, carries zero internal state, and chains cleanly into pc9821_info_arb across reset, single pulses, coincident MT32 collisions, and back-to-back deferred toasts.

`default_nettype none

module tb_pc9821_input_toast;
  import pc9821_osd_pkg::*;

  reg clk   = 1'b0;
  always #5 clk = ~clk;

  reg reset = 1'b1;

  reg kmp_toast_stb       = 1'b0;
  reg kmp_toast_reset     = 1'b0;
  reg kbd_layer_toast_stb = 1'b0;
  reg kbd_layer_toast_val = 1'b0;
  reg shift_toast_mode    = 1'b0;

  wire       input_info_req;
  wire [4:0] input_info_code;

  reg        mt32_info_req = 1'b0;
  reg  [3:0] mt32_info     = 4'd0;
  wire       info_req;
  wire [7:0] info;

  // ==== DUT ====
  pc9821_input_toast u_toast (
      .kmp_toast_stb      (kmp_toast_stb),
      .kmp_toast_reset    (kmp_toast_reset),
      .kbd_layer_toast_stb(kbd_layer_toast_stb),
      .kbd_layer_toast_val(kbd_layer_toast_val),
      .shift_toast_mode   (shift_toast_mode),
      .input_info_req     (input_info_req),
      .input_info_code    (input_info_code)
  );

  pc9821_info_arb u_info_arb (
      .clk            (clk),
      .reset          (reset),
      .input_info_req (input_info_req),
      .input_info_code(input_info_code),
      .mt32_info_req  (mt32_info_req),
      .mt32_info      (mt32_info),
      .info_req       (info_req),
      .info           (info)
  );

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_INPUT_TOAST: watchdog timeout");
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL input_toast: %0s", msg);
      errors = errors + 1;
    end
  endtask

  // Literal CONF_STR_INFO 1-based indices from z486_mister.sv:206:
  //   13: "Numpad: On"
  //   14: "Numpad: Off"
  //   15: "Shift layer: On"
  //   16: "Shift layer: Off"
  //   17: "Keymap loaded"
  //   18: "Keymap reset"
  function automatic [4:0] expected_code(
      input logic kmp_stb,
      input logic kmp_rst,
      input logic sh_mode,
      input logic lyr_val
  );
    if (kmp_stb)       expected_code = kmp_rst ? 5'd18 : 5'd17;
    else if (sh_mode)  expected_code = lyr_val ? 5'd15 : 5'd16;
    else               expected_code = lyr_val ? 5'd13 : 5'd14;
  endfunction

  task automatic pulse_toast_and_check_arb(
      input logic k_stb,
      input logic k_rst,
      input logic l_stb,
      input logic l_val,
      input logic sh_m,
      input logic [7:0] exp_info,
      input string label
  );
    begin
      @(negedge clk);
      kmp_toast_stb       = k_stb;
      kmp_toast_reset     = k_rst;
      kbd_layer_toast_stb = l_stb;
      kbd_layer_toast_val = l_val;
      shift_toast_mode    = sh_m;
      #1;
      check(input_info_req === 1'b1 && input_info_code === exp_info[4:0],
            $sformatf("%0s: 0-cycle toast req=%b code=%0d exp=%0d",
                      label, input_info_req, input_info_code, exp_info));
      @(posedge clk);
      #1;
      check(info_req === 1'b1 && info === exp_info,
            $sformatf("%0s: info_arb latched req=%b info=%0d exp=%0d",
                      label, info_req, info, exp_info));
      @(negedge clk);
      kmp_toast_stb       = 1'b0;
      kbd_layer_toast_stb = 1'b0;
      @(posedge clk);
      #1;
      check(info_req === 1'b0 && info === exp_info,
            $sformatf("%0s: info_arb cleared info_req after 1 cycle", label));
    end
  endtask

  integer v;
  reg [4:0] exp_c;
  reg       exp_r;

  initial begin
    // 0. Cross-check package constants against literal CONF_STR_INFO 13..18.
    check(TOAST_INPUT_NUMPAD_ON  === 5'd13, "pkg TOAST_INPUT_NUMPAD_ON == 13");
    check(TOAST_INPUT_NUMPAD_OFF === 5'd14, "pkg TOAST_INPUT_NUMPAD_OFF == 14");
    check(TOAST_INPUT_SHIFT_ON   === 5'd15, "pkg TOAST_INPUT_SHIFT_ON == 15");
    check(TOAST_INPUT_SHIFT_OFF  === 5'd16, "pkg TOAST_INPUT_SHIFT_OFF == 16");
    check(TOAST_INPUT_KMP_LOADED === 5'd17, "pkg TOAST_INPUT_KMP_LOADED == 17");
    check(TOAST_INPUT_KMP_RESET  === 5'd18, "pkg TOAST_INPUT_KMP_RESET == 18");

    // 1. Exhaustive combinational sweep of all 32 input combinations with 0-cycle alignment.
    //    Includes all 6 toast codes, req=0 idle cases, and all 8 coincident kmp+layer cases.
    for (v = 0; v < 32; v = v + 1) begin
      kmp_toast_stb       = v[4];
      kmp_toast_reset     = v[3];
      kbd_layer_toast_stb = v[2];
      kbd_layer_toast_val = v[1];
      shift_toast_mode    = v[0];
      #1;
      exp_r = v[4] || v[2];
      exp_c = expected_code(v[4], v[3], v[0], v[1]);
      check(input_info_req === exp_r && input_info_code === exp_c,
            $sformatf("vec %02x: req=%b code=%0d exp=%b/%0d",
                      v, input_info_req, input_info_code, exp_r, exp_c));
    end

    // 2. Stateless check: rapid alternating transitions return cleanly with zero latched state.
    kmp_toast_stb = 1'b1; kmp_toast_reset = 1'b1; kbd_layer_toast_stb = 1'b1;
    kbd_layer_toast_val = 1'b1; shift_toast_mode = 1'b0;
    #1;
    check(input_info_req === 1'b1 && input_info_code === 5'd18, "coincident kmp_reset wins over numpad_on");
    kmp_toast_stb = 1'b0; kbd_layer_toast_stb = 1'b0;
    #1;
    check(input_info_req === 1'b0 && input_info_code === 5'd13, "dropping strobes immediately drops req");

    // 3. Chain into pc9821_info_arb: reset holds info_req=0 and info=0 even with active strobes.
    reset               = 1'b1;
    kmp_toast_stb       = 1'b1;
    kmp_toast_reset     = 1'b1;
    kbd_layer_toast_stb = 1'b1;
    mt32_info_req       = 1'b1;
    mt32_info           = 4'd1;
    repeat (2) @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0, "chain reset clears info_req and info");

    @(negedge clk);
    reset               = 1'b0;
    kmp_toast_stb       = 1'b0;
    kmp_toast_reset     = 1'b0;
    kbd_layer_toast_stb = 1'b0;
    kbd_layer_toast_val = 1'b0;
    shift_toast_mode    = 1'b0;
    mt32_info_req       = 1'b0;
    mt32_info           = 4'd0;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0, "chain idle after reset stays 0");

    // 4. Sweep all 6 toast codes through pc9821_input_toast -> pc9821_info_arb.
    pulse_toast_and_check_arb(1'b0, 1'b0, 1'b1, 1'b1, 1'b0, 8'd13, "Numpad: On");
    pulse_toast_and_check_arb(1'b0, 1'b0, 1'b1, 1'b0, 1'b0, 8'd14, "Numpad: Off");
    pulse_toast_and_check_arb(1'b0, 1'b0, 1'b1, 1'b1, 1'b1, 8'd15, "Shift layer: On");
    pulse_toast_and_check_arb(1'b0, 1'b0, 1'b1, 1'b0, 1'b1, 8'd16, "Shift layer: Off");
    pulse_toast_and_check_arb(1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 8'd17, "Keymap loaded");
    pulse_toast_and_check_arb(1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 8'd18, "Keymap reset");

    // 5. Coincident kmp + layer + mt32 through chain: kmp beats layer, input beats mt32.
    @(negedge clk);
    kmp_toast_stb       = 1'b1;
    kmp_toast_reset     = 1'b0;
    kbd_layer_toast_stb = 1'b1;
    kbd_layer_toast_val = 1'b1;
    shift_toast_mode    = 1'b1;
    mt32_info_req       = 1'b1;
    mt32_info           = 4'd11;
    @(posedge clk);
    #1;
    check(info_req === 1'b1 && info === 8'd17,
          $sformatf("triple coincidence: expected Keymap loaded (17), got req=%b info=%0d", info_req, info));

    // 6. Back-to-back toast arriving on info_arb's clearing cycle: 1-cycle low gap, then deferred delivery.
    @(negedge clk);
    kmp_toast_stb       = 1'b0;
    kbd_layer_toast_stb = 1'b1;
    kbd_layer_toast_val = 1'b0;
    shift_toast_mode    = 1'b1;
    mt32_info_req       = 1'b0;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd17,
          "back-to-back clearing cycle preserves 1-cycle low gap");

    @(negedge clk);
    kbd_layer_toast_stb = 1'b0;
    @(posedge clk);
    #1;
    check(info_req === 1'b1 && info === 8'd16,
          $sformatf("deferred Shift layer: Off (16) emitted after gap, got req=%b info=%0d", info_req, info));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_INPUT_TOAST: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_INPUT_TOAST: FAIL (%0d errors)", errors);
    end
  end
endmodule

`default_nettype wire
