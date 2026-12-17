`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_STATUS_LAG: the 86-PCM status port 0xA466 (bits 7:5, full, empty, past-full) lags a 0xA46C write by the time the real PC-9821Xe10 shows for each flag and format (docs/probes/XUNI-XE10-PCMST.TXT LATG, a read g after the write, 8 trials per g): in 8-bit mono (E0) the full bit at n=32768 and bit 5 at n=32769 read the old state right after the write and the new one from 180 ns, at rate index 0 and 6 alike; the not-empty change at n=1 reads the old state at 180 ns and the new one from 420 ns; in 16-bit stereo (B0) the full bit at n=32768 reads the old state at 420 ns and the new one from 600 ns; at n=32767 no flag changes; with no write the read is the live state at once, and a FIFO reset (0xA468 bit 3 0->1) settles the flags to empty with no lag, also inside a write's window. FAIL-FIRST: the 1.2 us lag before this change reads the old state at 180, 420 and 600 ns. In a burst of writes one clock apart, each shorter than every lag, a flag change is shown once its write's window has passed: right after the 40th byte from empty (E0) the read is not-empty, and right after byte 32784 it is bit 5 alone. FAIL-FIRST (burst rows): a lag that restarts on every write holds the flags at empty through the whole burst.

module tb_pc9821_pcm86_status_lag;

  localparam integer CLK_HZ = 50_000_000;
  localparam integer NS = 20;       // one clk period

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
    .snd_att(), .snd_att_opna(), .snd_phase(),
    .irq(irq),
    .dbg_count(dbg_count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  localparam [15:0] P_STAT = 16'h0A466;
  localparam [15:0] P_FIFO = 16'h0A468;
  localparam [15:0] P_DAC  = 16'h0A46A;
  localparam [15:0] P_DATA = 16'h0A46C;

  integer errors = 0;

  // ==== CHECKS ====

  task automatic fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic wr(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum;
      #1;
      while (io_wr_wait) begin @(negedge clk); #1; end
      io_din = data; io_wr = 1'b1;
      @(posedge clk);
      #1 io_wr = 1'b0;
    end
  endtask

  // a 0xA466 read g ns after the write's clock edge, the value as the bus samples it
  task automatic rd_at(input integer g_ns, output [7:0] data);
    begin
      repeat (g_ns / NS) @(posedge clk);
      #1 io_addr = P_STAT; io_rd = 1'b1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd = 1'b0;
    end
  endtask

  task automatic pcm_reset(input [7:0] rate, input [7:0] dac);
    begin
      wr(P_FIFO, rate);
      wr(P_FIFO, rate | 8'h08);
      wr(P_FIFO, rate);
      wr(P_DAC, dac);
    end
  endtask

  integer n;
  reg [7:0] s1, s2;

  // one LATG row: fill to n-1, then the n-th write and a read at g_old (the old flags) and, after
  // another write-free settle, a fresh n-th write read at g_new (the new flags)
  task automatic latg(input [7:0] rate, input [7:0] dac, input integer nth, input integer g_old,
                      input [7:0] st_old, input integer g_new, input [7:0] st_new,
                      input [8*64-1:0] tag);
    begin
      pcm_reset(rate, dac);
      for (n = 1; n < nth; n = n + 1) wr(P_DATA, 8'h00);
      repeat (100) @(negedge clk);
      wr(P_DATA, 8'h00);
      rd_at(g_old, s1);
      if ((s1 & 8'hE0) !== st_old) begin
        $display("  %0s: read at %0d ns = %02x, want %02x", tag, g_old, s1 & 8'hE0, st_old);
        fail("LATG: the read inside the window is not the old state");
      end
      pcm_reset(rate, dac);
      for (n = 1; n < nth; n = n + 1) wr(P_DATA, 8'h00);
      repeat (100) @(negedge clk);
      wr(P_DATA, 8'h00);
      rd_at(g_new, s2);
      if ((s2 & 8'hE0) !== st_new) begin
        $display("  %0s: read at %0d ns = %02x, want %02x", tag, g_new, s2 & 8'hE0, st_new);
        fail("LATG: the read past the window is not the new state");
      end
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (20) @(posedge clk);

    // ---- LATG rows (XUNI-XE10-PCMST.TXT): old state inside the window, new state after it ----
    latg(8'h00, 8'hE0,     1, 180, 8'h40, 420, 8'h00, "E0 r=0 n=1 not-empty");
    latg(8'h00, 8'hE0, 32767,   0, 8'h00, 180, 8'h00, "E0 r=0 n=32767 no change");
    latg(8'h00, 8'hE0, 32768,   0, 8'h00, 180, 8'h80, "E0 r=0 n=32768 full");
    latg(8'h00, 8'hE0, 32769,   0, 8'h80, 180, 8'h20, "E0 r=0 n=32769 bit 5");
    latg(8'h06, 8'hE0, 32768,   0, 8'h00, 180, 8'h80, "E0 r=6 n=32768 full");
    latg(8'h00, 8'hB0, 32768, 420, 8'h00, 600, 8'h80, "B0 r=0 n=32768 full");

    // ---- no write: the live state at once; a FIFO reset settles to empty ----
    repeat (100) @(negedge clk);
    rd_at(0, s1);
    if ((s1 & 8'hE0) !== 8'h80) fail("idle: 0xA466 bits 7:5 are not 100 (full, no write)");
    wr(P_FIFO, 8'h00);
    wr(P_FIFO, 8'h08);
    rd_at(0, s1);
    if ((s1 & 8'hE0) !== 8'h40) fail("reset: 0xA466 bits 7:5 are not 010 after a FIFO reset");
    // a FIFO reset inside a write's window: the read right after shows empty, not the held flags
    wr(P_FIFO, 8'h00);
    for (n = 0; n < 4; n = n + 1) wr(P_DATA, 8'h00);
    repeat (200) @(negedge clk);
    wr(P_DATA, 8'h00);
    wr(P_FIFO, 8'h08);
    rd_at(0, s1);
    if ((s1 & 8'hE0) !== 8'h40) fail("reset in the window: 0xA466 bits 7:5 are not 010");

    // ---- a burst one write per clock: each change shows once its own window has passed ----
    pcm_reset(8'h00, 8'hE0);
    for (n = 0; n < 40; n = n + 1) wr(P_DATA, 8'h00);
    rd_at(0, s1);
    if ((s1 & 8'hE0) !== 8'h00) begin
      $display("  burst n=40: read = %02x, want 00", s1 & 8'hE0);
      fail("burst: not-empty from the first byte is not shown after 40 bytes");
    end
    pcm_reset(8'h00, 8'hE0);
    for (n = 0; n < 32784; n = n + 1) wr(P_DATA, 8'h00);
    rd_at(0, s1);
    if ((s1 & 8'hE0) !== 8'h20) begin
      $display("  burst n=32784: read = %02x, want 20", s1 & 8'hE0);
      fail("burst: bit 5 from byte 32769 is not shown after byte 32784");
    end


    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_STATUS_LAG: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_STATUS_LAG: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000_000;
    $fatal(1, "TB_PC9821_PCM86_STATUS_LAG: TIMEOUT");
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
