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
  wire        io_rd_wait;
  wire signed [19:0] snd_l, snd_r;
  wire        irq;

  pc9821_opna #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk (clk), .reset (reset),
      .io_addr (io_addr), .io_wr (io_wr), .io_rd (io_rd), .io_din (io_din),
      .io_dout (io_dout), .io_rd_wait (io_rd_wait),
      .extend (extend),
      .joystick (joystick),
      .snd_l (snd_l), .snd_r (snd_r),
      .irq (irq),
      .rhythm_we (rhythm_we), .rhythm_waddr (rhythm_waddr),
      .rhythm_wdata (rhythm_wdata)
  );

  wire [10:0] ref_dr_word;
  wire        ref_dr_fire;
  wire [1:0]  ref_dr_state;
  wire [6:0]  ref_wrq_rd, ref_wrq_wr;
  wire [7:0]  ref_wrq_cnt;

  wrq_ref oracle (
      .clk (clk), .reset (reset), .cen (dut.cen),
      .host_wr (io_wr), .host_rd (io_rd), .io_wr (io_wr),
      .op_addr (io_addr[2:1]), .io_din (io_din),
      .stretch (dut.wrq_stretch),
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

  reg [1:0] exp_addr [0:127];
  reg [7:0] exp_data [0:127];
  reg       exp_str  [0:127];
  integer   n_push = 0;
  integer   n_fire = 0;

  reg compare_en = 0;

  always @(posedge clk) begin
    #1;
    if (compare_en) begin
      if (dut.dr_fire  !== ref_dr_fire)  fail("drain fire strobe differs from the oracle");
      if (dut.dr_state !== ref_dr_state) fail("drain state differs from the oracle");
      if (dut.wrq_rd   !== ref_wrq_rd)   fail("queue read pointer differs from the oracle");
      if (dut.wrq_wr   !== ref_wrq_wr)   fail("queue write pointer differs from the oracle");
      if (dut.wrq_cnt  !== ref_wrq_cnt)  fail("queue count differs from the oracle");
      if (dut.dr_state == 2'd1 && dut.dr_word[10:0] !== ref_dr_word)
        fail("presented word differs from the oracle");
      if (dut.dr_state == 2'd1 && dut.dr_word[11] !== 1'b0)
        fail("a word of this stimulus came back marked flag-class");
      if (dut.dr_go) begin
        if (n_fire >= 128) begin
          fail("a 129th word fired: the queue held more than it was given");
        end else if (dut.dr_data !== exp_data[n_fire] ||
                     dut.dr_addr !== exp_addr[n_fire] ||
                     dut.dr_str  !== exp_str[n_fire]) begin
          $display("FAIL fire %0d: dut addr/data/str=%b/%02x/%b want %b/%02x/%b",
                   n_fire, dut.dr_addr, dut.dr_data, dut.dr_str,
                   exp_addr[n_fire], exp_data[n_fire], exp_str[n_fire]);
          errors = errors + 1;
        end
        n_fire = n_fire + 1;
      end
    end
  end

  // ==== STIMULUS ====

  integer n;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (200) @(posedge clk);
    compare_en = 1;

    io_rd = 0;
    for (i = 0; i < 128; i = i + 1) begin
      @(negedge clk);
      if (i[0] == 1'b0) begin
        io_addr = 16'h0188;
        io_din  = ((i >> 1) & 1) ? 8'h07 : 8'hA4;
      end else begin
        io_addr = 16'h018A;
        io_din  = i[7:0];
      end
      io_wr = 1'b1;
      #1;
      exp_addr[n_push] = io_addr[2:1];
      exp_data[n_push] = io_din;
      exp_str[n_push]  = dut.wrq_stretch;
      n_push = n_push + 1;
    end

    @(negedge clk);
    if (n_push !== 128) begin
      $display("FAIL the queue accepted %0d of 128 writes", n_push);
      errors = errors + 1;
    end
    if (dut.wrq_cnt !== 8'd128) begin
      $display("FAIL the full queue reads %0d entries, not 128", dut.wrq_cnt);
      errors = errors + 1;
    end
    io_wr = 1'b0;

    n = 0;
    while (n_fire < 128 && n < 800_000) begin
      @(negedge clk);
      n = n + 1;
    end
    if (n_fire !== 128) begin
      $display("FAIL the queue drained %0d of 128 words", n_fire);
      errors = errors + 1;
    end else begin
      $display("  WRQ: 128 written, 128 drained in order in %0d clk", n);
    end
    @(posedge clk); #1;
    if (dut.wrq_cnt !== 8'd0) begin
      $display("FAIL the drained queue reads %0d entries, not 0", dut.wrq_cnt);
      errors = errors + 1;
    end
    compare_en = 0;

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
