`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 86-PCM block's irq WIRE is the latched 0xA468 bit-4 flag gated by the IRQ enable (0xA468 bit 5), and the flag is set only by the count passing threshold-1 while playing, never by the threshold register: with the count (200) below a raised threshold (0x02, 384 bytes) the flag stays clear whether the threshold moves with playback stopped or running (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX T tp=A0 t0=A0 t1ms=A0 irq=-, THR raw=20 at every n; the pre-fix NP2kai level, pcm86gen_intrq's `virbuf <= fifosize`, raised it at once, IRQMASK_NO_SET_FROM_THRESHOLD_*), and playback started with the threshold at 0x00 sets it once as the drain passes 127 (IRQX S). With the flag latched, a 0xA468 write of 0x10 (bit 5 clear, bit 4 SET so the latch survives) drops the wire low for the whole masked window while bit 4 reads 0 (NP2kai pcm86gen_intrq's enable gate, sound/pcm86c.c:472-475), and the re-enable (0x30) brings the wire back with ONE FRESH RISING EDGE - which is what the core's edge-latched PIC needs (ir_set = ir_in & ~ir_prev, pc9821_pic.sv:86 `wire    [7:0] ir_set = ltim ? ir_in : (ir_in & ~ir_prev);`). A bit-4-clear write drops the wire and bit 4 (IRQX L c0=A0), and with the flag clear a mask/unmask pair gives NO edge (IRQMASK_NO_EDGE_WHEN_FLAG_CLEAR).

module tb_pc9821_pcm86_irqmask;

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
  reg     mask_window = 1'b0;
  integer irq_rises = 0, irq_falls = 0, masked_high = 0;
  always @(posedge clk) begin
    if (irq && !irq_q) irq_rises = irq_rises + 1;
    if (!irq && irq_q) irq_falls = irq_falls + 1;
    if (!mask_window) masked_high = 0;
    else if (irq)     masked_high = masked_high + 1;
    irq_q <= irq;
  end

  integer n;
  integer r0, f0;
  reg [7:0] rb;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    // XAUTO2-XE10-PCMOVF.TXT IRQX T and THR: the threshold register never sets the flag.
    wr(P_FIFO, 8'h00);
    wr(P_DAC, 8'h60);
    for (n = 0; n < 200; n = n + 1) wr(P_DATA, n[7:0]);
    wr(P_FIFO, 8'h20);
    r0 = irq_rises;
    wr(P_DAC, 8'h02);
    repeat (10) @(posedge clk);
    @(negedge clk);
    rd(P_FIFO, rb);
    if (rb !== 8'h20 || irq !== 1'b0 || irq_rises != r0)
      fail("IRQMASK_NO_SET_FROM_THRESHOLD_STOPPED: a threshold above the count set the flag with playback stopped");
    wr(P_FIFO, 8'hA0);
    repeat (2000) @(posedge clk);
    wr(P_DAC, 8'h03);
    repeat (2000) @(posedge clk);
    @(negedge clk);
    rd(P_FIFO, rb);
    if (rb !== 8'hA0 || irq !== 1'b0 || irq_rises != r0)
      fail("IRQMASK_NO_SET_FROM_THRESHOLD_PLAYING: a threshold raised above the count set the flag while playing");

    // XAUTO2-XE10-PCMOVF.TXT IRQX S: the drain passing threshold-1 sets it.
    wr(P_FIFO, 8'h20);
    wr(P_DAC, 8'h00);
    wr(P_FIFO, 8'hA0);
    n = 0;
    while (irq !== 1'b1 && n < 400000) begin @(posedge clk); n = n + 1; end
    wr(P_FIFO, 8'h30);
    @(negedge clk);
    if (irq !== 1'b1 || irq_rises - r0 != 1)
      fail("IRQMASK_DRAIN_SETS_FLAG: the drain past threshold-1 did not raise the wire once");
    if (dbg_count > 16'd127)
      fail("IRQMASK_DRAIN_SETS_FLAG: the flag rose before the count passed 127");
    rd(P_FIFO, rb);
    if (rb !== 8'h30)
      fail("IRQMASK_DRAIN_SETS_FLAG: 0xA468 bit 4 did not read the flag");

    // NP2kai pcm86gen_intrq is FALSE while the enable is clear (pcm86c.c:472-475).
    r0 = irq_rises;
    f0 = irq_falls;
    wr(P_FIFO, 8'h10);
    if (irq !== 1'b0)
      fail("IRQMASK_WIRE_LOW_WHILE_MASKED: the irq wire did not drop with the enable clear");
    rd(P_FIFO, rb);
    if (rb !== 8'h00)
      fail("IRQMASK_READ_STILL_MASKED: 0xA468 bit 4 read 1 with the IRQ enable clear");
    mask_window = 1'b1;
    repeat (100) @(posedge clk);
    @(negedge clk);
    if (masked_high != 0)
      fail("IRQMASK_WIRE_LOW_FOR_WHOLE_MASK_WINDOW: the irq wire was high inside the masked window");
    mask_window = 1'b0;
    wr(P_FIFO, 8'h30);
    if (irq !== 1'b1)
      fail("IRQMASK_REENABLE_RESUMES_FLAG: the irq wire did not return high on re-enable");
    rd(P_FIFO, rb);
    if (rb !== 8'h30)
      fail("IRQMASK_REENABLE_RESUMES_FLAG: 0xA468 bit 4 did not read the latched flag again");
    repeat (20) @(posedge clk);
    @(negedge clk);
    if (irq_rises - r0 != 1 || irq_falls - f0 != 1)
      fail("IRQMASK_REENABLE_FRESH_EDGE: mask+re-enable must give exactly ONE fall and ONE new rise");

    // XAUTO2-XE10-PCMOVF.TXT IRQX L: c0=A0, the clear holds below the threshold.
    r0 = irq_rises;
    f0 = irq_falls;
    wr(P_FIFO, 8'h20);
    repeat (10) @(posedge clk);
    @(negedge clk);
    rd(P_FIFO, rb);
    if (irq !== 1'b0 || rb !== 8'h20 || irq_falls - f0 != 1)
      fail("IRQMASK_CLEAR_DROPS_WIRE: the bit-4-clear write did not drop the wire and the flag");
    f0 = irq_falls;
    mask_window = 1'b1;
    wr(P_FIFO, 8'h00);
    wr(P_FIFO, 8'h30);
    repeat (20) @(posedge clk);
    @(negedge clk);
    if (irq_rises - r0 != 0 || irq_falls - f0 != 0 || masked_high != 0)
      fail("IRQMASK_NO_EDGE_WHEN_FLAG_CLEAR: mask/unmask moved the wire with the flag clear");
    mask_window = 1'b0;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_IRQMASK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_IRQMASK: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_PCM86_IRQMASK: TIMEOUT");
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
