`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 86-PCM's 0xA468 bit-3 buffer reset is AUTHORITATIVE while the buffer is RUNNING: for every one of the sample period's phases, a reset issued while the drain engine is mid-frame still leaves the byte count at zero rather than at 0xFFFE, because the engine's own rdptr/count update sits later in the same always block and otherwise subtracts a frame from a count the reset has just zeroed. And the full+write+D_DONE collision: a guest byte written on the EXACT cycle a draining frame completes while the ring is FULL survives as the newest byte and keeps count == wrptr - rdptr (mod 0x8000) - a byte written past full is counted on the Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT DEEP: 256 bytes past 32768 lengthen the drain by 256 sample periods), so the outcome does not depend on which of the two comes first: count = 0x8000 - nbyte + 1 - swept over nbyte 1, 2 and 4 and compared byte-for-byte against that golden stream.
// ==== DUT ====
// NP2kai cbus/pcm86io.c:64-78 (pcm86_oa468) resets wrtpos, readpos, realbuf and virbuf unconditionally on the bit-3 0->1 edge (`xchgbit & 8`, then `val & 8`); its generator cannot undo it.
// ==== CHECKS ====
// ==== VERDICT ====

module tb_pc9821_pcm86_bufrst;

  localparam integer CLK_HZ = 50_000_000;
  localparam longint STEP0_L = (64'd536_870_912 * 64'd352_800) / 64'd50_000_000;
  localparam integer PERIOD  = integer'((64'd4_294_967_296 + STEP0_L - 64'd1) / STEP0_L);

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

pc9821_pcm86 #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .dbg_count(dbg_count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  reg [7:0]  drain_stream [0:40];
  integer    drain_n;
  initial drain_n = 0;
  always @(posedge clk) if (!reset && dut.rd_valid && (drain_n < 41)) begin
    drain_stream[drain_n] = dut.rd_q;
    drain_n = drain_n + 1;
  end

  integer errors = 0;

  task automatic fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s", message);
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

  task automatic configure_playing;
    begin
      wr(16'h0A468, 8'h00);
      wr(16'h0A46A, 8'h20);
      wr(16'h0A468, 8'h80);
    end
  endtask

  task automatic fill(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1)
        wr(16'h0A46C, k[7:0]);
    end
  endtask

  task automatic fill_bp(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) begin
        while (io_wr_wait) @(negedge clk);
        wr(16'h0A46C, k[7:0]);
      end
    end
  endtask

  localparam NBYTES = 2;

  integer phase;
  integer before_reset, after_reset;
  integer before_write, after_write;
  integer bad_reset, bad_write;
  integer first_bad_reset, first_bad_write;
  integer checked_reset, checked_write;

  initial begin
    @(negedge clk); reset = 1'b0;
    repeat (4) @(negedge clk);

    bad_reset = 0; bad_write = 0;
    first_bad_reset = -1; first_bad_write = -1;
    checked_reset = 0; checked_write = 0;

    $display("  STEP0_L = %0d, PERIOD = %0d clk", STEP0_L, PERIOD);
    if (PERIOD < 1000 || PERIOD > 1300)
      fail("the sample period did not compute, so the sweep would test nothing");

    for (phase = 0; phase < PERIOD; phase = phase + 1) begin
      configure_playing;
      fill(16);
      repeat (phase) @(negedge clk);

      before_reset = dbg_count;
      wr(16'h0A468, 8'h88);
      repeat (16) @(negedge clk);
      after_reset = dbg_count;

      if (before_reset < 2) begin
      end else begin
        checked_reset = checked_reset + 1;
        if (after_reset !== 0) begin
          bad_reset = bad_reset + 1;
          if (first_bad_reset < 0) first_bad_reset = phase;
          if (bad_reset == 1)
            $display("  NOTE reset at phase %0d: count was %0d before, %0d after (expected 0)",
                     phase, before_reset, after_reset);
        end
      end
    end

    for (phase = 0; phase < PERIOD; phase = phase + 1) begin
      configure_playing;
      fill(8);
      repeat (phase) @(negedge clk);
      before_write = dbg_count;
      wr(16'h0A46C, 8'hA5);
      after_write = dbg_count;
      checked_write = checked_write + 1;
      if (after_write < before_write + 1 - NBYTES) begin
        bad_write = bad_write + 1;
        if (first_bad_write < 0) first_bad_write = phase;
        if (bad_write == 1)
          $display("  NOTE write at phase %0d: count was %0d before, %0d after (a completion leaves >= %0d)",
                   phase, before_write, after_write, before_write + 1 - NBYTES);
      end
    end

    // A byte written past full is counted: the drain with 256 bytes past 32768 empties 1784 ticks
    // (256 periods at 6.97 ticks) later than the full one (docs/probes/XAUTO2-XE10-PCMOVF.TXT:216
    // `DRAIN DEEP dac=E0 n=32768 d=0 tr=1`, `empty=228319`; :225 `empty=230103`), so either order
    // of the write and the frame gives count = 0x8000 - nbyte + 1.
    begin : collision
      integer nb, ci, fmt, nbf, x_slot, moff;
      integer cbase;
      reg [7:0] want;
      for (nb = 0; nb < 3; nb = nb + 1) begin
        fmt = (nb == 0) ? 6 : (nb == 1) ? 2 : 3;
        nbf = (fmt == 3) ? 4 : (fmt == 6) ? 1 : 2;
        wr(16'h0A468, 8'h00);
        wr(16'h0A468, 8'h08);
        wr(16'h0A468, 8'h00);
        wr(16'h0A46A, 8'(fmt << 4));
        fill_bp(32768);
        if (dbg_count !== 16'h8000)
          fail("the collision fill did not reach exactly 0x8000 (the full case is the defect's condition)");
        drain_n = 0;
        wr(16'h0A468, 8'h80);
        @(negedge clk);
        while (dut.dstate !== 2'd3) @(negedge clk);
        x_slot = dut.wrptr;
        cbase  = drain_n;
        io_addr = 16'h0A46C; io_din = 8'h5A; io_wr = 1'b1;
        @(posedge clk);
        #1 io_wr = 1'b0;
        @(negedge clk);
        moff = ((dut.wrptr - dut.rdptr) & 15'h7FFF);
        if (moff != (dbg_count & 16'h7FFF)) begin
          fail("the full+write+D_DONE collision broke the ring invariant (count != wrptr - rdptr)");
          $display("     count=%0d wrptr=%0d rdptr=%0d (nbyte=%0d)", dbg_count, dut.wrptr, dut.rdptr, nbf);
        end
        if (dbg_count !== 16'(16'h8000 - nbf + 1))
          fail("the collision's count is not 0x8000 - nbyte + 1 (drain the frame, then the byte joins)");
        if (((x_slot - dut.rdptr) & 15'h7FFF) >= dbg_count)
          fail("the collision's new byte fell outside the managed range: it is dropped (newest must survive)");
        @(negedge clk);
        while (dut.dstate !== 2'd3) @(negedge clk);
        for (ci = 0; ci < nbf; ci = ci + 1) begin
          want = 8'((x_slot + nbf + ci) & 15'h7FFF);
          if (drain_stream[cbase + ci] !== want) begin
            fail("the post-collision frame is not the golden stream (serialized drain-then-write)");
            $display("     byte %0d: got %02x expected %02x (slot %0d)", ci,
                     drain_stream[cbase + ci], want,
                     (x_slot + nbf + ci) & 15'h7FFF);
          end
        end
        if (errors == 0) begin
          $display("  collision nbyte=%0d: count=%0d invariant ok, new byte in range, golden stream ok",
                   nbf, dbg_count);
        end
      end
    end

    // #63: 0xA468 write combining buf_rst (bit 3) + play (bit 7) + irq_en (bit 5) + irq_ack (bit 4=0)
    // when pre-reset count == thr_m1 must clear count to 0 and MUST NOT latch a spurious IRQ12.
    begin : start_hit_cases
      wr(16'h0A468, 8'h00);
      wr(16'h0A468, 8'h08);
      wr(16'h0A468, 8'h00);
      wr(16'h0A46A, 8'h20);   // 2-byte format; default threshold = 0x80 (thr_m1 = 127)
      fill_bp(127);
      if (dbg_count !== 16'd127)
        fail("start_hit C1 setup: expected count 127");
      wr(16'h0A468, 8'hA8);   // buf_rst + play + irq_en + ack
      repeat (2) @(negedge clk);
      if (dbg_count !== 16'd0 || irq !== 1'b0) begin
        $display("  NOTE C1 buf_rst+start at thr_m1: count=%0d irq=%0b (want 0, 0)", dbg_count, irq);
        fail("buf_rst + start at pre-reset count==thr_m1 fired a spurious IRQ12");
      end

      // #63 part 2: start write (!buf_rst) on exact D_DONE cycle retiring count 129->127 (==thr_m1)
      // must compare post-drain cnt_base (127) and raise IRQ12.
      wr(16'h0A468, 8'h00);
      wr(16'h0A468, 8'h08);
      wr(16'h0A468, 8'h00);
      wr(16'h0A46A, 8'h20);
      fill_bp(129);
      wr(16'h0A468, 8'h80);   // start playing (irq disabled)
      @(negedge clk);
      while (dut.dstate !== 2'd1) @(negedge clk);  // D_REQ started
      // Stop playback while frame is in flight to SDRAM, then restart on exact D_DONE cycle.
      io_addr = 16'h0A468; io_din = 8'h00; io_wr = 1'b1;
      @(posedge clk);
      #1 io_wr = 1'b0;
      @(negedge clk);
      while (dut.dstate !== 2'd3) @(negedge clk);  // D_DONE with !fifo[7]
      io_addr = 16'h0A468; io_din = 8'hA0; io_wr = 1'b1; // play + irq_en, !buf_rst
      @(posedge clk);
      #1 io_wr = 1'b0;
      @(negedge clk);
      if (dbg_count !== 16'd127 || irq !== 1'b1) begin
        $display("  NOTE C2 D_DONE+start 129->127: count=%0d irq=%0b (want 127, 1)", dbg_count, irq);
        fail("start coinciding with D_DONE retiring to thr_m1 missed IRQ12");
      end
    end

    if (checked_reset < 100)
      fail("the reset sweep evaluated too few phases to be a check");
    if (checked_write < PERIOD)
      fail("the write sweep did not evaluate every phase");
    if (bad_reset != 0)
      fail("the 0xA468 bit-3 buffer reset did not empty the count at some phases of a RUNNING buffer");
    if (bad_write != 0)
      fail("a guest byte written during a running drain was not counted at some phases");

    $display("");
    $display("  sample period swept: %0d clk (50 MHz, 44100 Hz)", PERIOD);
    $display("  reset sweep  : %0d of %0d evaluated phases left a non-zero count (first at %0d)",
             bad_reset, checked_reset, first_bad_reset);
    $display("  write sweep  : %0d of %0d phases lost a byte (first at %0d)",
             bad_write, checked_write, first_bad_write);

    if (errors == 0) begin
      $display("TB_PC9821_PCM86_BUFRST: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_BUFRST: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM86_BUFRST: FAIL (the bench timed out)");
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
