`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_RASTER_RESEED_CONTRACT: pure black-box contract bench for pc9821_raster_reseed over public ports only: valid 1-cycle delayed `rst_q` verifies reset enter/exit, `cpu_run_ld` assert/fall, `frame_end` rising edge detection, exact single-cycle pulses on `reseed_cnt`/`reseed_dot`, and clean `cpu_run_crtc` hold; `+NEG` drives mismatched `rst_q` and confirms the `$fatal` contract assertion catches the miswiring.

`default_nettype none

module tb_pc9821_raster_reseed_contract;

  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg reset      = 1'b1;
  reg rst_q_reg  = 1'b1;
  reg force_bad  = 1'b0;
  reg cpu_run_ld = 1'b0;
  reg frame_end  = 1'b0;

  always @(posedge clk) rst_q_reg <= reset;
  wire rst_q = force_bad ? ~rst_q_reg : rst_q_reg;

  wire cpu_run, cpu_run_crtc, reseed_cnt, reseed_dot;

  // ==== DUT ====
  pc9821_raster_reseed dut (
      .clk(clk),
      .reset(reset),
      .rst_q(rst_q),
      .cpu_run_ld(cpu_run_ld),
      .frame_end(frame_end),
      .cpu_run(cpu_run),
      .cpu_run_crtc(cpu_run_crtc),
      .reseed_cnt(reseed_cnt),
      .reseed_dot(reseed_dot)
  );

  integer errors = 0;

  task automatic check_out(
      input string label,
      input bit exp_run,
      input bit exp_crtc,
      input bit exp_cnt,
      input bit exp_dot
  );
    begin
      #1;
      if (cpu_run !== exp_run || cpu_run_crtc !== exp_crtc ||
          reseed_cnt !== exp_cnt || reseed_dot !== exp_dot) begin
        $display("FAIL: %s: got run=%b crtc=%b cnt=%b dot=%b, want %b %b %b %b @ %0t",
                 label, cpu_run, cpu_run_crtc, reseed_cnt, reseed_dot,
                 exp_run, exp_crtc, exp_cnt, exp_dot, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic tick;
    begin
      @(posedge clk);
    end
  endtask

  // ==== STIMULUS & CHECKS ====
  // ==== CHECKS ====
  initial begin
    if ($test$plusargs("NEG")) begin
      // Valid initial cycles, then break the 1-cycle rst_q invariant.
      repeat (3) @(negedge clk);
      force_bad = 1'b1;
      repeat (4) @(negedge clk);
      $display("FAIL: mismatched rst_q did not trigger contract $fatal");
      $fatal(1, "TB_PC9821_RASTER_RESEED_CONTRACT: NEG_UNCAUGHT");
    end

    // 1. Power-up / held reset: rst_q == reset == 1 -> no reseeds, cpu_run == 0.
    repeat (3) begin
      @(negedge clk);
      check_out("held reset", 1'b0, 1'b0, 1'b0, 1'b0);
    end

    // 2. Reset exit while cpu_run_ld == 0: rel pulses reseed_dot (1 cycle) and reseed_cnt (2 cycles via rel_d).
    @(negedge clk);
    reset = 1'b0;
    check_out("reset exit rel", 1'b0, 1'b0, 1'b1, 1'b1);
    @(negedge clk);
    check_out("reset exit rel_d", 1'b0, 1'b0, 1'b1, 1'b0);
    @(negedge clk);
    check_out("reset exit settled", 1'b0, 1'b0, 1'b0, 1'b0);

    // 3. Assert cpu_run_ld mid-frame: waits for rising frame_end (fe_first).
    @(negedge clk);
    cpu_run_ld = 1'b1;
    check_out("cpu_run_ld before frame_end", 1'b0, 1'b0, 1'b0, 1'b0);
    @(negedge clk);
    check_out("cpu_run_ld still waiting", 1'b0, 1'b0, 1'b0, 1'b0);

    // Rising edge of frame_end: before posedge run_r is still 0; after posedge run_r rises -> reseed_cnt=1, dot=0.
    @(negedge clk);
    frame_end = 1'b1;
    check_out("frame_end asserted before edge", 1'b0, 1'b0, 1'b0, 1'b0);
    @(negedge clk);
    check_out("cpu_run rise cycle", 1'b1, 1'b1, 1'b1, 1'b0);
    // Keep frame_end high a second cycle: reseed_cnt must drop back to 0 (single-cycle pulse).
    @(negedge clk);
    check_out("cpu_run settled (frame_end held)", 1'b1, 1'b1, 1'b0, 1'b0);
    @(negedge clk);
    frame_end = 1'b0;
    check_out("running idle", 1'b1, 1'b1, 1'b0, 1'b0);

    // 4. Mid-frame cpu_run_ld fall: cpu_run drops immediately, cpu_run_crtc stays held until next frame_end.
    @(negedge clk);
    cpu_run_ld = 1'b0;
    check_out("cpu_run_ld dropped before edge", 1'b1, 1'b1, 1'b0, 1'b0);
    @(negedge clk);
    check_out("cpu_run fallen, crtc held", 1'b0, 1'b1, 1'b0, 1'b0);
    repeat (3) begin
      @(negedge clk);
      check_out("crtc still held mid-frame", 1'b0, 1'b1, 1'b0, 1'b0);
    end
    // Frame end clears crtc_hold -> crtc_fall pulses both reseed_cnt and reseed_dot for 1 cycle.
    @(negedge clk);
    frame_end = 1'b1;
    check_out("frame_end on crtc_hold before edge", 1'b0, 1'b1, 1'b0, 1'b0);
    @(negedge clk);
    check_out("crtc_fall pulse", 1'b0, 1'b0, 1'b1, 1'b1);
    // Holding frame_end high must not re-pulse.
    @(negedge clk);
    check_out("after crtc_fall (frame_end held)", 1'b0, 1'b0, 1'b0, 1'b0);
    @(negedge clk);
    frame_end = 1'b0;
    check_out("idle after crtc_fall", 1'b0, 1'b0, 1'b0, 1'b0);

    // 5. Re-arm cpu_run_ld and frame_end.
    @(negedge clk);
    cpu_run_ld = 1'b1;
    frame_end  = 1'b1;
    @(negedge clk);
    frame_end  = 1'b0;
    check_out("re-arm cpu_run rise", 1'b1, 1'b1, 1'b1, 1'b0);
    @(negedge clk);
    check_out("re-arm settled", 1'b1, 1'b1, 1'b0, 1'b0);

    // 6. Reset enter and exit while cpu_run_ld == 1: cpu_run stays 1, ent and rel pulse cleanly.
    @(negedge clk);
    reset = 1'b1;
    check_out("reset enter ent", 1'b1, 1'b1, 1'b1, 1'b1);
    repeat (4) begin
      @(negedge clk);
      check_out("held reset with cpu_run=1", 1'b1, 1'b1, 1'b0, 1'b0);
    end
    @(negedge clk);
    reset = 1'b0;
    check_out("reset exit rel (running)", 1'b1, 1'b1, 1'b1, 1'b1);
    @(negedge clk);
    check_out("reset exit rel_d (running)", 1'b1, 1'b1, 1'b1, 1'b0);
    @(negedge clk);
    check_out("reset exit settled (running)", 1'b1, 1'b1, 1'b0, 1'b0);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_RASTER_RESEED_CONTRACT: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_RASTER_RESEED_CONTRACT: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_RASTER_RESEED_CONTRACT: TIMEOUT");
  end

endmodule

`default_nettype wire
