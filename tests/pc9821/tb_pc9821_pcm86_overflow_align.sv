`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_OVERFLOW_ALIGN: bytes written to the 86-PCM FIFO past full overwrite the OLDEST unplayed bytes of its 32 KiB ring and play FIRST, and again LAST once the ring wraps, as on the real PC-9821Xe10's line out (docs/probes/XAUTO2-XE10-PCMAUD-ring.txt: RING32K fits d = 2, 4, 8, 64 and 1024 at the d = 0 floor, both reps, every other model's head residual 20x or more above it): in 16-bit stereo (0xA46A = B0, 4134 Hz in the capture) 32768 bytes S then d bytes M play as M[0:d] + S[d:] + M[0:d], whole frames only: for d = 64 the 8208 frames are the 16 marker frames, frames 16..8191 of S and the 16 marker frames again, every left word from a frame's first two bytes and every right word from its last two; for d = 2 the first frame is the new left word with S's own right word, the next 8191 are S's frames 1..8191, and the 2 bytes left over play as one more frame completed by the ring's stale bytes (the capture's RING32K+X fit). In 16-bit stereo 0xA466 counts words: a lone byte past full keeps bit 7 and leaves bit 5 clear, the next sets bit 5 (LNX-XE10-SND-PCMODD FULLD), and 5, 7, 9 and 11 bytes all drain to empty (ODD_B0). FAIL-FIRST: NP2kai's 4-byte slip at full (cbus/pcm86io.c pcm86_oa46c) plays S[4 ceil(d/4):] + M (CORE-SLIP4) and fails both rows. Odd d is a known gap: the capture's RING32K-PAIR fit (d = 1, 3, 5) shows a trailing odd byte counted but not stored, which the core does not model.

module tb_pc9821_pcm86_overflow_align;

  localparam integer CLK_HZ = 4_000_000;

  reg clk = 0;
  always #125 clk = ~clk;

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
      // a settled read: 0xA466 bits 7:5 lag a 0xA46C write on the Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT LAT `st=00 80`)
      if (portnum == 16'h0A466) repeat (8) @(negedge clk);   // 2 us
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

  integer n, f, nfr, k;
  reg [7:0] st8;

  task automatic wr_data(input [7:0] data);
    begin
      @(negedge clk);
      io_addr = P_DATA;
      while (io_wr_wait) @(negedge clk);
      io_din = data; io_wr = 1'b1;
      @(posedge clk);
      #1 io_wr = 1'b0;
      @(negedge clk);
    end
  endtask

  // S frame f: L = 0x2000 | f, R = 0x4000 | f; M frame m: L = 0xC000 | m, R = 0xE000 | m.
  task automatic fill_s;
    begin
      for (f = 0; f < 8192; f = f + 1) begin
        wr_data({3'b001, f[12:8]}); wr_data(f[7:0]);
        wr_data({3'b010, f[12:8]}); wr_data(f[7:0]);
      end
    end
  endtask

  function automatic [7:0] m_byte(input integer j);
    reg [15:0] w;
    begin
      w = (j % 4 < 2) ? (16'hC000 | 16'(j / 4)) : (16'hE000 | 16'(j / 4));
      m_byte = (j % 2 == 0) ? w[15:8] : w[7:0];
    end
  endfunction

  // the frames played, in order, until 0xA466 reads empty
  reg [15:0] got_l [0:8299];
  reg [15:0] got_r [0:8299];
  reg        mon = 1'b0;
  integer    got_n = 0;
  always @(posedge clk) begin
    if (mon && dut.dstate == 2'd3 && got_n < 8300) begin
      #1;
      got_l[got_n] = snd_l;
      got_r[got_n] = snd_r;
      got_n = got_n + 1;
    end
  end

  task automatic play_all;
    reg [7:0] st;
    begin
      got_n = 0;
      mon = 1'b1;
      wr(P_FIFO, 8'h80);
      st = 8'h00;
      n = 0;
      while (!st[6] && n < 1_200_000) begin rd(16'h0A466, st); n = n + 2; end
      repeat (200) @(posedge clk);
      mon = 1'b0;
      wr(P_FIFO, 8'h00);
    end
  endtask

  task automatic expect_frame(input integer k, input [15:0] l, input [15:0] r);
    begin
      if (got_l[k] !== l || got_r[k] !== r) begin
        if (errors < 8)
          $display("frame %0d: L=%04x R=%04x, the Xe10 plays L=%04x R=%04x", k, got_l[k], got_r[k], l, r);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    // d = 64
    wr(P_FIFO, 8'h00); wr(P_FIFO, 8'h08); wr(P_FIFO, 8'h00);
    wr(P_DAC, 8'hB0);
    fill_s();
    for (n = 0; n < 64; n = n + 1) wr_data(m_byte(n));
    play_all();
    // ==== CHECKS ====
    if (got_n != 8208) begin
      $display("d=64: %0d frames played, the Xe10 plays 8208", got_n);
      fail("OVERFLOW_ALIGN d=64: the frame count is not 8192 + 64/4");
    end
    for (n = 0; n < 16; n = n + 1) expect_frame(n, 16'hC000 | 16'(n), 16'hE000 | 16'(n));
    for (n = 16; n < 8192; n = n + 1) expect_frame(n, 16'h2000 | 16'(n), 16'h4000 | 16'(n));
    for (n = 0; n < 16; n = n + 1) expect_frame(8192 + n, 16'hC000 | 16'(n), 16'hE000 | 16'(n));

    // d = 2
    wr(P_FIFO, 8'h00); wr(P_FIFO, 8'h08); wr(P_FIFO, 8'h00);
    wr(P_DAC, 8'hB0);
    fill_s();
    wr_data(8'hC0); wr_data(8'h00);
    play_all();
    if (got_n != 8193) begin
      $display("d=2: %0d frames played, the Xe10 plays 8193", got_n);
      fail("OVERFLOW_ALIGN d=2: the frame count is not 8192 + the leftover word's frame");
    end
    expect_frame(0, 16'hC000, 16'h4000);
    for (n = 1; n < 8192; n = n + 1) expect_frame(n, 16'h2000 | 16'(n), 16'h4000 | 16'(n));
    // RING32K+X: ring positions 0..3, the new word and S's frame-0 right word.
    expect_frame(8192, 16'hC000, 16'h4000);

    // 0xA466 in 16-bit stereo counts words (docs/probes/LNX-XE10-SND-PCMODD-decode.txt FULLD_Dd `status`: the
    // fill's, a read, the past-full write's, a read): d = 1 reads 81 or 80 (full, no bit 5), d = 2 reads 21 or 20.
    wr(P_FIFO, 8'h00); wr(P_FIFO, 8'h08); wr(P_FIFO, 8'h00);
    wr(P_DAC, 8'hB0);
    fill_s();
    wr_data(8'h40);
    rd(16'h0A466, st8);
    if (st8[7:5] !== 3'b100) begin
      $display("FULLD d=1: 0xA466 = %02x, the Xe10 reads 80 or 81", st8);
      fail("FULLD d=1: a lone byte past full changed bits 7:5");
    end
    wr_data(8'h40);
    rd(16'h0A466, st8);
    if (st8[7:5] !== 3'b001) begin
      $display("FULLD d=2: 0xA466 = %02x, the Xe10 reads 20 or 21", st8);
      fail("FULLD d=2: the second byte past full did not set bit 5 and clear bit 7");
    end

    // A partial frame drains (docs/probes/LNX-XE10-SND-PCMODD.TXT ODD_B0_K7, K11: 7 and 11 bytes in B0 reach
    // empty, `wait A466 ok v=40`; K5, K9 likewise).
    for (k = 5; k <= 11; k = k + 2) begin
      wr(P_FIFO, 8'h00); wr(P_FIFO, 8'h08); wr(P_FIFO, 8'h00);
      wr(P_DAC, 8'hB0);
      for (n = 0; n < k; n = n + 1) wr_data(8'hC0);
      wr(P_FIFO, 8'h80);
      st8 = 8'h00;
      n = 0;
      while (!st8[6] && n < 2000) begin rd(16'h0A466, st8); n = n + 1; end
      wr(P_FIFO, 8'h00);
      if (st8[7:5] !== 3'b010) begin
        $display("ODD_B0_K%0d: 0xA466 = %02x after %0d reads, the Xe10 reaches empty (40)", k, st8, n);
        fail("ODD_B0: a partial 16-bit stereo frame never drained");
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_OVERFLOW_ALIGN: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_OVERFLOW_ALIGN: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_PCM86_OVERFLOW_ALIGN: TIMEOUT");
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
