`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_CEN:
// The YM2608's 7.9872 MHz clock enable in the PC-9801-86 glue is the exact phase-accumulator pulse train its definition gives, cycle for cycle from every reset release: at the core's 90 MHz clk the enable is high on cycle t after reset exactly when (t * CEN_STEP mod 2^32) + CEN_STEP carries out of 32 bits, with CEN_STEP = floor(2^32 * 7987200 / 90000000), never two cycles in a row, and 7987200 / 90000000 of the cycles over a long run; a reset at any phase restarts the train from t = 0. The enable is a register (one step ahead) instead of the adder's combinational carry, a timing-only change, and this is its equivalence check. jt12_div's six clock enables (clk_en, clk_en_2, clk_en_ssg, clk_en_666, clk_en_111, clk_en_55), which its LOCAL PATCH registers on the rising edge from the next cycle's cen (cen_nx) instead of on the falling edge from cen, equal upstream's falling-edge form (a verbatim copy of the pinned upstream jt12_div, driven by the same cen and prescaler setting) at every rising edge of the same runs. jt12_rst's ADPCM reset (rst_n), which its LOCAL PATCH registers on the rising edge from the next cycle's rst (rst_nx) instead of on the falling edge from rst, equals upstream's falling-edge form (a verbatim copy of the pinned upstream jt12_rst, driven by the same rst) at every rising edge of the same runs, through the first reset's release and six assert/release pairs.
//
// ==== DUT ====
// pc9821_opna at SYS_CLOCK_HZ = 90_000_000 (the base build's clk_sys), host port idle.
//
// ==== CHECKS ====
// Every cycle of a 9e6-cycle run and of six runs after resets of assorted lengths: the enable equals the model's; it never stays high two cycles; it is low through reset; the long run holds floor(9e6 * STEP / 2^32) enables.
//
// ==== WHERE THE EXPECTATIONS COME FROM ====
// The master clock is 7.9872 MHz: NP2kai sound/opngen.h:13 `#define OPNA_CLOCK (3993600 * 1)`,
// doubled for the FM engine by sound/opna.c:123 (the glue's clock-enable comment cites the
// same). The enable is a fractional divider of clk by 7987200 / 90000000; the expected train is
// computed here from that ratio's 32-bit phase accumulator definition (an independent model in
// 64-bit arithmetic: the carry of t*STEP + STEP over 2^32), not from the glue's RTL text.
//
// ==== VERDICT ====
// PASS when every cycle matches and the long-run count is exact; $fatal on the first mismatch.

module tb_pc9821_opna_cen;
  localparam integer SYS_CLOCK_HZ = 90_000_000;
  localparam longint STEP = (64'd4_294_967_296 * 64'd7_987_200) / SYS_CLOCK_HZ;

  reg clk = 1'b0;
  always #5.555 clk = ~clk;
  reg reset = 1'b1;

  wire cen_out;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(2'b00), .io_wr(1'b0), .io_rd(1'b0), .io_din(8'h00),
    .io_dout(), .io_rd_wait(), .io_rd_hold(), .io_wr_wait(),
    .extend(1'b1), .joystick(6'h3F),
    .snd_l(), .snd_r(), .irq(), .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // Mirror the one-cycle-ahead DDS carry (`cen_nx`) and 16-cen reset stretch (`op_rst`/`op_rst_nx`)
  // to drive standalone jt12_div and jt12_rst instances alongside the upstream falling-edge references.
  reg  [31:0] cen_acc_ahead = STEP[31:0];
  wire [32:0] cen_sum = {1'b0, cen_acc_ahead} + {1'b0, STEP[31:0]};
  wire        cen_nx = !reset && cen_sum[32];
  reg  [4:0]  rst_cnt = 5'd16;
  reg         op_rst  = 1'b1;
  wire        op_rst_nx = reset ? 1'b1 : (cen_out ? (rst_cnt != 5'd0) : op_rst);
  reg  [1:0]  div_setting = 2'b10;

  always @(posedge clk) begin
    if (reset) begin
      cen_acc_ahead <= STEP[31:0];
      rst_cnt       <= 5'd16;
      op_rst        <= 1'b1;
    end else begin
      cen_acc_ahead <= cen_sum[31:0];
      if (cen_out) begin
        if (rst_cnt != 5'd0) begin
          rst_cnt <= rst_cnt - 5'd1;
          op_rst  <= 1'b1;
        end else begin
          op_rst  <= 1'b0;
        end
      end
    end
  end

  wire dut_en, dut_en2, dut_ssg, dut_666, dut_111, dut_55;
  jt12_div #(.use_ssg(1)) u_div (
    .rst(op_rst), .clk(clk), .cen(cen_out), .cen_nx(cen_nx),
    .div_setting(div_setting),
    .clk_en(dut_en), .clk_en_2(dut_en2), .clk_en_ssg(dut_ssg),
    .clk_en_666(dut_666), .clk_en_111(dut_111), .clk_en_55(dut_55)
  );

  wire ref_en, ref_en2, ref_ssg, ref_666, ref_111, ref_55;
  tb_ref_jt12_div_upstream #(.use_ssg(1)) ref_div (
    .rst(op_rst), .clk(clk),
    .cen(cen_out),
    .div_setting(div_setting),
    .clk_en(ref_en), .clk_en_2(ref_en2), .clk_en_ssg(ref_ssg),
    .clk_en_666(ref_666), .clk_en_111(ref_111), .clk_en_55(ref_55)
  );
  wire [5:0] div_dut = {dut_en, dut_en2, dut_ssg, dut_666, dut_111, dut_55};
  wire [5:0] div_ref = {ref_en, ref_en2, ref_ssg, ref_666, ref_111, ref_55};
  longint edges = 0, en_seen = 0;
  bit     div_check = 1'b0;
  always @(posedge clk) begin
    if (div_check) begin
      if (div_dut !== div_ref)
        $fatal(1, "TB_PC9821_OPNA_CEN: FAIL jt12_div enables %06b, upstream's falling-edge form %06b (edge %0d)",
               div_dut, div_ref, edges);
      edges++;
      if (div_dut[5]) en_seen++;
    end
  end

  wire rst_n_dut;
  jt12_rst u_rst (
    .rst(op_rst), .clk(clk), .rst_nx(op_rst_nx), .rst_n(rst_n_dut)
  );
  wire ref_rst_n;
  tb_ref_jt12_rst_upstream ref_rst (
    .rst(op_rst), .clk(clk), .rst_n(ref_rst_n)
  );
  longint rst_rises = 0, rst_falls = 0;
  bit     rst_n_prev = 1'b0;
  always @(posedge clk) begin
    if (div_check) begin
      if (rst_n_dut !== ref_rst_n)
        $fatal(1, "TB_PC9821_OPNA_CEN: FAIL jt12_rst rst_n %0b, upstream's falling-edge form %0b (edge %0d)",
               rst_n_dut, ref_rst_n, edges);
      if (rst_n_dut && !rst_n_prev) rst_rises++;
      if (!rst_n_dut && rst_n_prev) rst_falls++;
    end
    rst_n_prev = rst_n_dut;
  end

  longint t = 0;
  longint pulses = 0;
  longint run = 0;
  integer errors = 0;
  bit     prev_cen = 1'b0;
  function automatic bit model_cen(input longint tt);
    longint ph;
    ph = (tt * STEP) % 64'd4_294_967_296;
    return (ph + STEP) >= 64'd4_294_967_296;
  endfunction

  task automatic check_cycles(input longint n, input bit count_run);
    for (longint i = 0; i < n; i++) begin
      @(negedge clk);
      if (cen_out !== model_cen(t)) begin
        $fatal(1, "TB_PC9821_OPNA_CEN: FAIL cen_out=%0b at t=%0d after reset, model %0b",
               cen_out, t, model_cen(t));
      end
      if (cen_out && prev_cen)
        $fatal(1, "TB_PC9821_OPNA_CEN: FAIL two enables in a row at t=%0d", t);
      prev_cen = cen_out;
      if (count_run && cen_out) pulses++;
      t++;
    end
  endtask

  task automatic do_reset(input integer len);
    @(posedge clk); reset <= 1'b1;
    @(posedge clk);
    repeat (len) begin
      @(negedge clk);
      if (cen_out !== 1'b0) $fatal(1, "TB_PC9821_OPNA_CEN: FAIL cen_out high during reset");
    end
    @(posedge clk); reset <= 1'b0;
    t = 0; prev_cen = 1'b0;
  endtask

  initial begin
    do_reset(4);
    div_check = 1'b1;
    check_cycles(64'd9_000_000, 1'b1);
    if (pulses != ((64'd9_000_000 * STEP) >> 32) || (pulses != 64'd798_720 && pulses != 64'd798_719))
      $fatal(1, "TB_PC9821_OPNA_CEN: FAIL %0d enables in 9e6 cycles, expected 798720 (-1)", pulses);
    for (integer k = 0; k < 6; k++) begin
      div_setting = (k % 3 == 0) ? 2'b10 : (k % 3 == 1) ? 2'b11 : 2'b00;
      do_reset(1 + k * 3);
      check_cycles(64'd1000 + k * 997, 1'b0);
    end
    if (en_seen == 0) $fatal(1, "TB_PC9821_OPNA_CEN: FAIL jt12_div's clk_en never fired");
    if (rst_rises != 7 || rst_falls != 6)
      $fatal(1, "TB_PC9821_OPNA_CEN: FAIL jt12_rst rst_n rose %0d / fell %0d times, expected 7 / 6",
             rst_rises, rst_falls);
    $display("  jt12_rst rst_n equals upstream's falling-edge form at every edge (%0d releases, %0d assertions)",
             rst_rises, rst_falls);
    $display("  jt12_div enables equal upstream's falling-edge form at %0d edges (%0d clk_en)", edges, en_seen);
    $display("TB_PC9821_OPNA_CEN: PASS");
    $finish;
  end

  initial begin
    #300_000_000;
    $fatal(1, "TB_PC9821_OPNA_CEN: TIMEOUT");
  end
endmodule
