`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 86-PCM DAC on a STARVED buffer HOLDS the last frame, as the real PC-9821Xe10 does: with playback enabled (0xA468 bit 7) and the count below the 0xA46A format's frame_bytes, every sample period outputs the last played frame on both channels, unchanged, where NP2kai and qemu output 0 (the Xe10's line out shows no step when its FIFO empties under a DC stream, docs/probes/XUNI-XE10-decode.txt PSTOP PDCUN). FAIL-FIRST: it FIRST requires a frame to be observed at the output, then the starved window must still carry that exact frame - the pre-fix RTL zeroed it and fails by name. The frame-size boundary is covered too (one byte of a 2-byte 16-bit frame plays nothing new: the held frame stays), and the drain recovers when the frame completes and holds the new frame.
// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// docs/probes/XUNI-XE10-decode.txt PSTOP: "PDCUN (feed stops, under-run) no step at the empty point (-52.3 dB re onset): the DAC holds the last sample".
// The generator takes a frame only when the count reaches the frame size, as pcm86_ia466's empty bit (NP2kai cbus/pcm86io.c:288-295); NP2kai (sound/pcm86g.c:105-109) and qemu (hw/audio/pc98-opna.c:289-325) zero the output there instead, which the Xe10 does not.
// ==== DUT ====
// ==== CHECKS ====
// ==== VERDICT ====

module tb_pc9821_pcm86_underrun;

  localparam integer CLK_HZ = 100_000_000;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  integer errors = 0;
  integer cyc = 0;
  always @(posedge clk) cyc = cyc + 1;

  reg  [15:0] io_addr = 0;
  reg         io_wr   = 0;
  reg         io_rd   = 0;
  reg  [7:0]  io_din  = 0;
  wire [7:0]  io_dout;
  wire        io_rd_wait, io_wr_wait;
  wire signed [15:0] snd_l, snd_r;
  wire        irq;
  wire [15:0] count;

  wire        sdram_valid, sdram_ready, sdram_write, sdram_resp_valid;
  wire [31:0] sdram_addr, sdram_din, sdram_dout;
  wire  [3:0] sdram_be;
  wire  [7:0] sdram_burstcount;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq), .dbg_count(count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  pcm86_sdram_model u_sdram (
    .clk(clk), .reset(reset),
    .valid(sdram_valid), .ready(sdram_ready), .write(sdram_write),
    .addr(sdram_addr), .din(sdram_din), .dout(sdram_dout),
    .resp_valid(sdram_resp_valid), .be(sdram_be)
  );

  integer ticks = 0;
  always @(posedge clk) if (!reset && dut.sample_tick) ticks = ticks + 1;

  task automatic fail(input [1023:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic port_write(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_addr = addr;
      io_din  = data;
      io_wr   = 1'b1;
      @(negedge clk);
      io_wr   = 1'b0;
    end
  endtask

  task automatic wait_ticks(input integer n);
    integer target;
    begin
      target = ticks + n;
      while (ticks < target) @(posedge clk);
    end
  endtask

  // The output is the DAC word, the frame itself (the 0xA466 attenuation acts past it, at the join).
  task automatic expect_frame(input signed [15:0] sample, input integer limit,
                              input [1023:0] what, output integer seen);
    integer target;
    begin
      seen   = 0;
      target = ticks + limit;
      while ((ticks <= target) && !seen) begin
        @(negedge clk);
        if ((snd_l <= sample) && (snd_l >= sample - 16'sd1)) seen = 1;
      end
      if (!seen) begin
        $display("FAIL: %0s -- left output is %0d, expected %0d..%0d",
                 what, snd_l, sample - 16'sd1, sample);
        errors = errors + 1;
      end
    end
  endtask

  task automatic window_max_abs(input integer n, output integer peak);
    integer target;
    begin
      peak   = 0;
      target = ticks + n;
      while (ticks < target) begin
        @(negedge clk);
        if (snd_l > peak) peak = snd_l;
        if (-snd_l > peak) peak = -snd_l;
        if (snd_r > peak) peak = snd_r;
        if (-snd_r > peak) peak = -snd_r;
      end
    end
  endtask

  // every sample period of the window carries exactly the held frame on the left, 0 on the right
  task automatic expect_hold(input integer n, input signed [15:0] frame, output integer bad);
    integer target;
    begin
      bad = 0;
      wait_ticks(1);
      target = ticks + n;
      while (ticks < target) begin
        @(negedge clk);
        if (snd_l !== frame || snd_r !== 16'sd0) bad = bad + 1;
      end
    end
  endtask

  integer seen, peak, bad;

  initial begin
    repeat (5) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    // Both
    // references gate the generator on 0xA468 bit 7 (NP2kai pcm86gen_getpcm,
    // sound/pcm86g.c:370-376; qemu opna_pcm_render, pc98-opna.c:333-335).
    port_write(16'h0A466, 8'hA0);
    port_write(16'h0A46A, 8'h60);
    port_write(16'h0A46C, 8'h7F);
    if (count !== 16'd1)
      fail("the buffered byte did not land (0xA466/DAC path or the file is broken)");
    window_max_abs(2, peak);
    if (peak != 0) begin
      $display("FAIL: CHK-1 playback disabled still output %0d", peak);
      errors = errors + 1;
    end
    $display("  CHK-1 playback off, one byte buffered: peak=%0d (expected 0)", peak);

    port_write(16'h0A468, 8'h80);
    expect_frame(16'sh7F00, 3, "CHK-2 the buffered frame never played", seen);
    if (!seen) $display("       (nothing to starve: the first failure is above)");
    if (count !== 16'd0)
      fail("CHK-2 the frame did not drain: the buffer is not starved yet");
    expect_hold(3, 16'sh7F00, bad);
    $display("  CHK-2 frame 0x7F00 played, then 3 starved periods: %0d cycles off the held frame", bad);
    if (bad != 0)
      fail("CHK-2 a STARVED period does not hold the last frame (PSTOP PDCUN)");

    port_write(16'h0A468, 8'h08);
    port_write(16'h0A46A, 8'h20);
    port_write(16'h0A46C, 8'h12);
    port_write(16'h0A46C, 8'h34);
    port_write(16'h0A468, 8'h80);
    expect_frame(16'sh1234, 3, "CHK-3 the 16-bit frame never played", seen);
    if (count !== 16'd0)
      fail("CHK-3 the 16-bit frame did not drain");
    port_write(16'h0A46C, 8'h56);
    if (count !== 16'd1)
      fail("CHK-3 the half-frame byte did not land");
    expect_hold(3, 16'sh1234, bad);
    $display("  CHK-3 one byte of a 16-bit frame, 3 periods: %0d cycles off the held frame", bad);
    if (bad != 0)
      fail("CHK-3 a partial frame changed the output: count=1 of a 2-byte frame is empty, the last frame holds");

    port_write(16'h0A46C, 8'h78);
    expect_frame(16'sh5678, 1, "CHK-4 the drain never recovered after the under-run", seen);
    expect_hold(2, 16'sh5678, bad);
    $display("  CHK-4 recovery frame 0x5678 played, then starved again: %0d cycles off the held frame", bad);
    if (bad != 0)
      fail("CHK-4 the output did not hold the recovery frame when starved again");

    if (errors == 0) begin
      $display("TB_PC9821_PCM86_UNDERRUN: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_UNDERRUN: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_PCM86_UNDERRUN: TIMEOUT");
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
