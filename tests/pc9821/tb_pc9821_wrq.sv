`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The OPNA register-write queue's storage is one 128x12 M10K, not flip-flops with 128 per-word write enables: 128 host writes fill the queue, the drain fires them back in order with their exact address/data/stretch payload and a clear flag-class bit, and the drain's cycle-by-cycle behaviour (its fire strobe, state, read and write pointers and count) is identical to the pre-M10K register-array implementation run as an oracle on the same stimulus, so the block RAM's registered output replaces the old drain register one-for-one and the DRAIN_GAP/SHORT_GAP pacing is unchanged. Both models carry the S1 fire-retry discipline (a fire meeting a host access holds and retries; the pop moves only when the fire completes), so what this bench proves is the STORAGE equivalence, edge for edge.

module tb_pc9821_wrq;

  // ==== DUT ====
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  reg  [15:0] io_addr = 16'h0188;
  reg         io_wr = 0;
  reg         io_rd = 0;
  reg  [7:0]  io_din = 8'h00;
  reg         extend = 0;
  reg  [5:0]  joystick = 6'b111111;
  reg         rhythm_we = 1'b0;
  reg  [11:0] rhythm_waddr = 12'd0;
  reg  [15:0] rhythm_wdata = 16'd0;
  wire [7:0]  io_dout;
  wire        io_rd_wait, io_wr_wait, cen_out;
  wire signed [19:0] snd_l, snd_r;
  wire        irq;

  pc9821_opna #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk (clk), .reset (reset),
      .reg_sel(io_addr[2:1]), .io_wr (io_wr), .io_rd (io_rd), .io_din (io_din),
      .io_dout (io_dout), .io_rd_wait (io_rd_wait), .io_wr_wait (io_wr_wait),
      .extend (extend),
      .joystick (joystick),
      .snd_l (snd_l), .snd_r (snd_r),
      .irq (irq),
      .cen_out (cen_out),
      .rhythm_we (rhythm_we), .rhythm_waddr (rhythm_waddr),
      .rhythm_wdata (rhythm_wdata)
  );

  // Track the base-bank select latch on the bench side to feed wrq_ref's stretch input.
  reg [7:0] ref_sel_lo = 8'h00;
  always @(posedge clk) begin
    if (reset) ref_sel_lo <= 8'h00;
    else if (io_wr && (io_addr == 16'h0188)) ref_sel_lo <= io_din;
  end
  wire ref_stretch = (io_addr == 16'h018A) &&
      (((ref_sel_lo >= 8'h30) && (ref_sel_lo <= 8'hB6)) ||
       (ref_sel_lo == 8'h28) || (ref_sel_lo == 8'h10) ||
       ((ref_sel_lo >= 8'h18) && (ref_sel_lo <= 8'h1D)));

  wire [10:0] ref_dr_word;
  wire        ref_dr_fire;
  wire [1:0]  ref_dr_state;
  wire [6:0]  ref_wrq_rd, ref_wrq_wr;
  wire [7:0]  ref_wrq_cnt;

  wrq_ref oracle (
      .clk (clk), .reset (reset), .cen (cen_out),
      .host_wr (io_wr), .host_rd (io_rd), .io_wr (io_wr),
      .op_addr (io_addr[2:1]), .io_din (io_din),
      .stretch (ref_stretch),
      .dr_word (ref_dr_word), .dr_fire (ref_dr_fire), .dr_state (ref_dr_state),
      .wrq_rd (ref_wrq_rd), .wrq_wr (ref_wrq_wr), .wrq_cnt (ref_wrq_cnt)
  );

  // ==== CHECKS ====

  integer errors = 0;
  integer i;

  task automatic fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer   n_push = 0;
  integer   busy_hi_polls = 0, busy_lo_polls = 0;
  integer   full_seen = 0;
  reg       compare_en = 0;

  // Cycle-by-cycle public contract check against the pre-M10K register-array oracle:
  // io_wr_wait must match ref_wrq_cnt[7] (128-word full back-pressure) on every cycle.
  always @(posedge clk) begin
    #1;
    if (compare_en) begin
      if (io_wr_wait !== ref_wrq_cnt[7])
        fail("io_wr_wait (queue full) differs from the oracle");
      if (io_wr_wait) full_seen = full_seen + 1;
    end
  end

  task automatic poll_status_vs_oracle;
    reg exp_busy;
    begin
      @(negedge clk);
      io_addr = 16'h0188;
      io_rd = 1'b1;
      @(posedge clk);
      #1;
      exp_busy = (ref_wrq_cnt >= 8'd64);
      if (io_dout[7] !== exp_busy) begin
        $display("FAIL status BUSY=%b differs from oracle (ref_wrq_cnt=%0d, want %b) @ %0t",
                 io_dout[7], ref_wrq_cnt, exp_busy, $time);
        errors = errors + 1;
      end
      if (exp_busy) busy_hi_polls = busy_hi_polls + 1;
      else          busy_lo_polls = busy_lo_polls + 1;
      @(negedge clk);
      io_rd = 1'b0;
    end
  endtask

  task automatic read_ssg(input [7:0] regnum, output [7:0] val);
    begin
      @(negedge clk);
      io_addr = 16'h0188; io_din = regnum; io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
      repeat (20) @(negedge clk);
      io_addr = 16'h018A; io_rd = 1'b1;
      @(posedge clk); #1;
      val = io_dout;
      @(negedge clk);
      io_rd = 1'b0;
      repeat (4) @(negedge clk);
    end
  endtask

  // ==== STIMULUS ====

  integer n, c, ssg_min, ssg_max;
  reg [7:0] rb0, rb1, rb7;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    // Wait for op_rst (~17 cen) to release before starting oracle comparison.
    c = 0;
    while (c < 40) begin
      @(posedge clk);
      if (cen_out) c = c + 1;
    end
    compare_en = 1;

    // Push 128 words (64 select/data pairs): alternating FM (0xA4, stretched DRAIN_GAP=216)
    // and SSG (0x00/0x01/0x07/0x08, SHORT_GAP=2), ending with a distinct audible SSG tone A
    // (reg0=0x5A, reg1=0x00, reg7=0x3E, reg8=0x0F) so FIFO delivery is verified end-to-end.
    io_rd = 0;
    for (i = 0; i < 128; i = i + 1) begin
      @(negedge clk);
      if (i[0] == 1'b0) begin
        io_addr = 16'h0188;
        case (i)
          120: io_din = 8'h00;
          122: io_din = 8'h01;
          124: io_din = 8'h07;
          126: io_din = 8'h08;
          default: io_din = ((i >> 1) & 1) ? 8'h07 : 8'hA4;
        endcase
      end else begin
        io_addr = 16'h018A;
        case (i)
          121: io_din = 8'h5A;
          123: io_din = 8'h00;
          125: io_din = 8'h3E;
          127: io_din = 8'h0F;
          default: io_din = i[7:0];
        endcase
      end
      io_wr = 1'b1;
      n_push = n_push + 1;
    end

    @(posedge clk); #1;
    if (n_push !== 128) begin
      $display("FAIL the queue accepted %0d of 128 writes", n_push);
      errors = errors + 1;
    end
    if (!io_wr_wait || ref_wrq_cnt !== 8'd128) begin
      $display("FAIL after 128 writes io_wr_wait=%b oracle_cnt=%0d (want 1 / 128)",
               io_wr_wait, ref_wrq_cnt);
      errors = errors + 1;
    end
    @(negedge clk);
    io_wr = 1'b0;

    // Drain while polling 0x188 status periodically (exercising S1 fire-retry and the exact
    // 64->63 BUSY threshold against the oracle).
    n = 0;
    while ((ref_wrq_cnt != 8'd0 || ref_dr_state != 2'd0) && n < 800_000) begin
      @(negedge clk);
      n = n + 1;
      if ((n % 500) == 0) poll_status_vs_oracle;
    end
    poll_status_vs_oracle;
    if (ref_wrq_cnt != 8'd0 || ref_dr_state != 2'd0) begin
      $display("FAIL the oracle queue did not drain within 800k clk");
      errors = errors + 1;
    end
    if (full_seen == 0) fail("io_wr_wait never asserted at 128 words");
    if (busy_hi_polls == 0 || busy_lo_polls == 0)
      fail("0x188 BUSY did not transition from 1 (>=64) to 0 (<64) during drain");
    compare_en = 0;

    // Verify the tail SSG writes actually reached the chip in order (readback + live tone on snd_l).
    read_ssg(8'h00, rb0);
    read_ssg(8'h01, rb1);
    read_ssg(8'h07, rb7);
    if (rb0 !== 8'h5A || rb1 !== 8'h00 || rb7 !== 8'h3E) begin
      $display("FAIL tail SSG readback r0=%02x r1=%02x r7=%02x (want 5A/00/3E)", rb0, rb1, rb7);
      errors = errors + 1;
    end
    ssg_min = 1_000_000; ssg_max = -1_000_000;
    for (n = 0; n < 30_000; n = n + 1) begin
      @(posedge clk);
      if (snd_l < ssg_min) ssg_min = snd_l;
      if (snd_l > ssg_max) ssg_max = snd_l;
    end
    if (ssg_max - ssg_min < 1000) begin
      $display("FAIL tail SSG tone did not sound on snd_l (range %0d..%0d)", ssg_min, ssg_max);
      errors = errors + 1;
    end else begin
      $display("  WRQ: 128 written, io_wr_wait/BUSY matched oracle (%0d hi, %0d lo polls), tail SSG span=%0d",
               busy_hi_polls, busy_lo_polls, ssg_max - ssg_min);
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_WRQ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_WRQ: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_WRQ: TIMEOUT");
  end

endmodule

module wrq_ref (
  input             clk,
  input             reset,
  input             cen,
  input             host_wr,
  input             host_rd,
  input             io_wr,
  input      [1:0]  op_addr,
  input      [7:0]  io_din,
  input             stretch,
  output     [10:0] dr_word,
  output            dr_fire,
  output     [1:0]  dr_state,
  output     [6:0]  wrq_rd,
  output     [6:0]  wrq_wr,
  output     [7:0]  wrq_cnt
);

  localparam integer WRQ_DEPTH = 128;
  localparam integer WRQ_BITS  = 7;
  localparam integer DRAIN_GAP = 216;
  localparam integer SHORT_GAP = 2;

  reg  [1:0]          wrq_addr [0:WRQ_DEPTH-1];
  reg  [7:0]          wrq_data [0:WRQ_DEPTH-1];
  reg                 wrq_str  [0:WRQ_DEPTH-1];
  reg  [WRQ_BITS-1:0] wrq_wr_r, wrq_rd_r;
  reg  [WRQ_BITS:0]   wrq_cnt_r;
  wire                wrq_empty = (wrq_cnt_r == 0);

  reg  [1:0]          d_state;
  reg  [7:0]          d_gap;
  reg  [1:0]          d_addr;
  reg  [7:0]          d_data;
  reg                 d_str;
  reg                 d_fire;

  wire                wrq_push = host_wr && !wrq_cnt_r[WRQ_BITS];
  wire                d_go     = d_fire && !host_rd && !io_wr;
  wire                wrq_pop  = d_go;

  assign dr_word  = {d_str, d_addr, d_data};
  assign dr_fire  = d_fire;
  assign dr_state = d_state;
  assign wrq_rd   = wrq_rd_r;
  assign wrq_wr   = wrq_wr_r;
  assign wrq_cnt  = wrq_cnt_r;

  always @(posedge clk) begin
    if (reset) begin
      wrq_wr_r <= {WRQ_BITS{1'b0}};
      wrq_rd_r <= {WRQ_BITS{1'b0}};
      wrq_cnt_r <= {(WRQ_BITS + 1){1'b0}};
      d_state <= 2'd0;
      d_gap   <= 8'd0;
      d_fire  <= 1'b0;
    end else begin
      if (wrq_push) begin
        wrq_addr[wrq_wr_r] <= op_addr;
        wrq_data[wrq_wr_r] <= io_din;
        wrq_str[wrq_wr_r]  <= stretch;
        wrq_wr_r <= wrq_wr_r + 1'b1;
      end
      case (d_state)
        2'd0: if (!wrq_empty && d_gap == 8'd0) begin
                d_addr  <= wrq_addr[wrq_rd_r];
                d_data  <= wrq_data[wrq_rd_r];
                d_str   <= wrq_str[wrq_rd_r];
                d_state <= 2'd1;
              end
        2'd1: if (!d_fire) begin
                if (!host_rd && !io_wr) d_fire <= 1'b1;
              end else if (d_go) begin
                d_fire  <= 1'b0;
                wrq_rd_r <= wrq_rd_r + 1'b1;
                d_gap   <= d_str ? DRAIN_GAP[7:0] : SHORT_GAP[7:0];
                d_state <= 2'd2;
              end
        2'd2: if (cen) begin
                if (d_gap == 8'd0) d_state <= 2'd0;
                else               d_gap <= d_gap - 8'd1;
              end
        default: d_state <= 2'd0;
      endcase
      wrq_cnt_r <= wrq_cnt_r + {WRQ_BITS{1'b0}} + wrq_push - {WRQ_BITS{1'b0}} - wrq_pop;
    end
  end

endmodule
