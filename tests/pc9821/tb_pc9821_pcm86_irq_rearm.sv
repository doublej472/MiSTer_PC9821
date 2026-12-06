`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_IRQ_REARM: the 86-PCM buffer-low flag (0xA468 bit 4) follows the real Xe10's IRQX L sequence (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX L ia=98 c0=A0 c100=A0 c1ms=A0 w0..w10ms=A0 r0=B0 r1=A0 t2=23769): set as the draining count passes threshold-1 (one edge), a bit-4-clear write with the buffer still below the threshold clears it and it STAYS clear while the drain goes on and while a few bytes are written that keep the count below the threshold (NP2kai's re-latch, cbus/pcm86io.c:122-127, has no machine basis), bytes written while playing that carry the count up across threshold-1 set it again (a second edge), and after a clear the drain passing threshold-1 again sets it once more (a third edge); a set while the flag is still latched is a fresh request on the line (NP2kai sound/pcm86c.c pcm86_cb: `pcm86->irqflag = 1; ... pic_setirq(pcm86->irq);` per event), a one-cycle drop and a fourth edge, so the edge-triggered PIC sees every event.

module tb_pc9821_pcm86_irq_rearm;

  localparam integer CLK_HZ = 50_000_000;

  reg clk = 0;
  always #10 clk = ~clk;

  reg         reset = 1;
  reg  [15:0] io_addr = 0;
  reg         io_wr = 0, io_rd = 0;
  reg  [7:0]  io_din = 0;
  wire [7:0]  io_dout;
  wire        io_rd_wait;
  wire        io_wr_wait;
  wire signed [15:0] snd_l, snd_r;
  wire        irq;
  wire [15:0] dbg_count;

  wire        sdram_valid, sdram_ready, sdram_write, sdram_resp_valid;
  wire [31:0] sdram_addr, sdram_din, sdram_dout;
  wire  [3:0] sdram_be;
  wire  [7:0] sdram_burstcount;
  pcm86_sdram_model u_sdram (
    .clk(clk), .reset(reset),
    .valid(sdram_valid), .ready(sdram_ready), .write(sdram_write),
    .addr(sdram_addr), .din(sdram_din), .dout(sdram_dout),
    .resp_valid(sdram_resp_valid), .be(sdram_be)
  );

  // ==== DUT ====
  pc9821_pcm86 #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .dbg_count(dbg_count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  integer errors = 0;

  // ==== CHECKS ====
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic wr(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum; io_din = data; io_wr = 1'b1;
      @(posedge clk);
      #1 io_wr = 1'b0;
      @(negedge clk);
    end
  endtask

  task automatic rd(input [15:0] portnum, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum; io_rd = 1'b1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd = 1'b0;
    end
  endtask

  localparam [15:0] P_FIFO = 16'h0A468;
  localparam [15:0] P_DAC  = 16'h0A46A;
  localparam [15:0] P_DATA = 16'h0A46C;

  reg     irq_q = 1'b0;
  integer irq_rises = 0;
  always @(posedge clk) begin
    if (irq && !irq_q) irq_rises = irq_rises + 1;
    irq_q <= irq;
  end

  integer n;
  integer r0;
  reg [7:0] rb;

  task automatic fill(input integer bytes);
    integer k;
    begin
      for (k = 0; k < bytes; k = k + 1) wr(P_DATA, k[7:0]);
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    wr(P_FIFO, 8'h20);
    wr(P_DAC, 8'h00);
    wr(P_FIFO, 8'h00);
    wr(P_DAC, 8'h32);
    fill(200);
    r0 = irq_rises;
    wr(P_FIFO, 8'hA0);
    // ==== CHECKS ====
    wait (irq === 1'b1);
    repeat (5) @(posedge clk);
    if (irq_rises - r0 != 1) fail("REARM_FIRST_EVENT: the first threshold crossing must give exactly one edge");
    if (dbg_count > 16'd127) fail("REARM_FIRST_EVENT: the flag rose before the count passed 127");

    wr(P_FIFO, 8'hA0);
    rd(P_FIFO, rb);
    if (rb[4] !== 1'b0 || irq !== 1'b0) fail("REARM_CLEAR_HOLDS: the clear below the threshold did not hold (IRQX L c0=A0)");
    repeat (3 * 1134) @(posedge clk);
    rd(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("REARM_CLEAR_HOLDS: the flag returned while draining below the threshold (IRQX L c1ms=A0)");
    fill(8);
    if (dbg_count >= 16'd127) fail("REARM_SETUP: the short write lifted the buffer to the threshold");
    rd(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("REARM_WRITES_BELOW: bytes kept below the threshold set the flag (IRQX L w0=A0)");
    if (irq_rises - r0 != 1) fail("REARM_WRITES_BELOW: an edge without a crossing");

    fill(200);
    if (dbg_count <= 16'd128) fail("REARM_SETUP: the refill did not lift the buffer over the threshold");
    rd(P_FIFO, rb);
    if (rb[4] !== 1'b1 || irq_rises - r0 != 2)
      fail("REARM_WRITES_ACROSS: writes carrying the count over threshold-1 while playing did not set the flag (IRQX L r0=B0)");
    wr(P_FIFO, 8'hA0);
    rd(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("REARM_WRITES_ACROSS: the clear above the threshold did not hold (IRQX L r1=A0)");

    wait (dbg_count <= 16'd127);
    repeat (20) @(posedge clk);
    if (irq_rises - r0 != 3) begin
      $display("edges seen: %0d", irq_rises - r0);
      fail("REARM_DRAIN_AGAIN: the drain passing threshold-1 after the clear gave no new interrupt edge (IRQX L t2)");
    end

    fill(200);
    repeat (5) @(posedge clk);
    if (irq !== 1'b1 || irq_rises - r0 != 4) begin
      $display("edges seen: %0d", irq_rises - r0);
      fail("REARM_SET_WHILE_LATCHED: a crossing with the flag still latched was not a fresh edge");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_IRQ_REARM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_IRQ_REARM: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PCM86_IRQ_REARM: TIMEOUT");
  end

endmodule

module pcm86_sdram_model (
  input  wire        clk, reset,
  input  wire        valid,
  output reg         ready,
  input  wire        write,
  input  wire [31:0] addr,
  input  wire [31:0] din,
  output reg  [31:0] dout,
  output reg         resp_valid,
  input  wire  [3:0] be
);
  reg [7:0]  mem [0:32767];
  reg [1:0]  st;
  reg [31:0] lat_addr;
  reg        lat_wr;
  integer    i;
  wire [14:0] wbase = {lat_addr[14:2], 2'b00};
  always @(posedge clk) begin
    ready      <= 1'b0;
    resp_valid <= 1'b0;
    if (reset) begin
      st <= 2'd0;
      for (i = 0; i < 32768; i = i + 1) mem[i] <= 8'h00;
    end else case (st)
      2'd0: if (valid) begin
              ready    <= 1'b1;
              lat_addr <= addr;
              lat_wr   <= write;
              st       <= 2'd1;
            end
      2'd1: begin
              if (lat_wr) begin
                if (be[0]) mem[wbase]     <= din[7:0];
                if (be[1]) mem[wbase + 1] <= din[15:8];
                if (be[2]) mem[wbase + 2] <= din[23:16];
                if (be[3]) mem[wbase + 3] <= din[31:24];
                st <= 2'd0;
              end else begin
                dout <= {mem[wbase + 3], mem[wbase + 2], mem[wbase + 1], mem[wbase]};
                st   <= 2'd2;
              end
            end
      default: begin
              resp_valid <= 1'b1;
              st         <= 2'd0;
            end
    endcase
  end
endmodule
