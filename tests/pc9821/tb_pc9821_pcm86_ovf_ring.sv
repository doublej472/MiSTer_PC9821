`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_OVF_RING: the 86-PCM FIFO and its flags follow the real PC-9821Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT, PCMOVF v2; docs/probes/XAUTO2-XE10-PCMK.TXT), in 8-bit left mono at 44100 Hz unless stated: the byte count wraps modulo 65536 over the 32 KiB RAM with no write ever refused, so 32768 + d bytes written with playback stopped drain as exactly 33024, 40960, 49152, 65535, 0, 1 and 8192 bytes for d = 256, 8192, 16384, 32767, 32768, 32769 and 40960 (DEEP), and 40960 bytes written while 32768 play lose exactly 65536 (RUNL d=40960: 8192 bytes played in all); 0xA466 reads 00, 80, 20, 20 (bits 7:5) at 32767..32770 bytes (LAT, THR), 60 at a count of 0 after the wrap and 20 again above it (DEEP d=32768 st0=60, d=32769 st0=20); the FIFO interrupt flag (0xA468 bit 4, threshold 3F = 8192 bytes) never sets for a start at 0 or 4096 bytes, sets by the first drained byte for 8191, at the first for 8192, the second for 8193 and the 4097th for 12288 (IRQX S), at the 8193rd for d=16384 and the first for d=8192 (DEEP: the compare takes count[14:0]), never from writes with playback stopped (THR raw=20) nor from a threshold raised above the count while playing (IRQX T); in 16-bit stereo it sets on the 129th frame of a threshold-plus-512-byte fill (XAUTO2-XE10-PCMK.TXT THR t=00 art=894-901, 129 frames of 6.97 ticks), and rate index 6 drains 2048 frames in 2048/5512.5 s, not NP2kai's 2048/5501.25 s (PCMK DRAIN idx=6 art=114153 against idx=0 art=14271). FAIL-FIRST: the pre-fix block (NP2kai's 4-byte slip at full, the level interrupt, index 6 at 44010) fails the LAT rows past 32768 bytes, every DEEP, RUNL, THR, IRQX T, PCMK THR and DRAIN row, and every IRQX S row but n=8191.

module tb_pc9821_pcm86_ovf_ring;

  localparam integer CLK_HZ = 2_000_000;

  reg clk = 0;
  always #250 clk = ~clk;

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

  localparam [15:0] P_STAT = 16'h0A466;
  localparam [15:0] P_FIFO = 16'h0A468;
  localparam [15:0] P_DAC  = 16'h0A46A;
  localparam [15:0] P_DATA = 16'h0A46C;
  localparam [7:0]  DAC8   = 8'hE0;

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

  task automatic rd(input [15:0] portnum, output [7:0] data);
    begin
      // a settled read: 0xA466 bits 7:5 lag a 0xA46C write on the Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT LAT `st=00 80`)
      if (portnum == 16'h0A466) repeat (4) @(negedge clk);   // 2 us
      @(negedge clk);
      io_addr = portnum; io_rd = 1'b1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd = 1'b0;
    end
  endtask

  task automatic fill(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) wr(P_DATA, 8'h00);
    end
  endtask

  // the probe's pcm_reset: stopped, IRQ off, flag cleared, FIFO reset (00, 08, 00), the format
  task automatic pcm_reset(input [7:0] dac);
    begin
      wr(P_FIFO, 8'h00);
      wr(P_FIFO, 8'h08);
      wr(P_FIFO, 8'h00);
      wr(P_DAC, dac);
    end
  endtask

  // the probe's arm_thr: IRQ enabled with the flag clear, the threshold
  task automatic arm(input [7:0] thr);
    begin
      wr(P_FIFO, 8'h20);
      wr(P_DAC, thr);
    end
  endtask

  // The bytes played (each frame the drain engine completes) from the playback start, and the bytes
  // played when the interrupt line (0xA468 bit 4 with bit 5 set) first rises (-1: never).
  reg     playing_mon = 1'b0;
  integer drained = 0;
  integer at_flag = -1;
  integer cyc = 0;
  always @(posedge clk) begin
    cyc = cyc + 1;
    if (playing_mon) begin
      if (at_flag < 0 && irq)
        at_flag = drained;
      if (dut.dstate == 2'd3)
        drained = drained + dut.nbyte_rg;
    end
  end

  task automatic wait_empty(input integer limit_clk);
    integer t_end;
    reg [7:0] s;
    begin
      t_end = cyc + limit_clk;
      s = 8'h00;
      while (!s[6] && cyc < t_end) rd(P_STAT, s);
      if (!s[6]) fail("the FIFO never read empty");
      repeat (4) @(posedge clk);
      playing_mon = 1'b0;
      wr(P_FIFO, 8'h00);
    end
  endtask

  task automatic start_play(input [7:0] ctl);
    begin
      drained = 0;
      at_flag = -1;
      @(negedge clk);
      playing_mon = 1'b1;
      wr(P_FIFO, ctl);
    end
  endtask

  task automatic play_to_empty(input [7:0] ctl, input integer limit_clk);
    begin
      start_play(ctl);
      wait_empty(limit_clk);
    end
  endtask

  integer d, k, exp_held, nrow, t0, t1;
  integer deep_d [0:6];
  integer deep_h [0:6];
  integer deep_f [0:6];
  reg [7:0] st, rb;

  // ==== STIMULUS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (20) @(posedge clk);

    // ---- LAT / THR: 0xA466 bits 7:5 at 32767..32770 bytes (stopped) ----
    pcm_reset(DAC8);
    fill(32767);
    rd(P_STAT, st);
    if ((st & 8'hE0) !== 8'h00) fail("LAT n=32767: 0xA466 bits 7:5 are not 000 (XAUTO2-XE10-PCMOVF.TXT THR n=32767 a466=00)");
    fill(1);
    rd(P_STAT, st);
    if ((st & 8'hE0) !== 8'h80) fail("LAT n=32768: 0xA466 bits 7:5 are not 100 (THR n=32768 a466=81)");
    fill(1);
    rd(P_STAT, st);
    if ((st & 8'hE0) !== 8'h20) fail("LAT n=32769: 0xA466 bits 7:5 are not 001 (THR n=32769 a466=20)");
    fill(1);
    rd(P_STAT, st);
    if ((st & 8'hE0) !== 8'h20) fail("LAT n=32770: 0xA466 bits 7:5 are not 001 (LAT n=32770 st=20)");
    if (dbg_count !== 16'd32770) fail("LAT: 32770 writes did not hold 32770 bytes");

    // ---- DEEP: 32768 + d written stopped, drained (threshold 3F) ----
    deep_d[0] = 256;   deep_h[0] = 33024; deep_f[0] = 33024 - 8191;
    deep_d[1] = 8192;  deep_h[1] = 40960; deep_f[1] = 1;
    deep_d[2] = 16384; deep_h[2] = 49152; deep_f[2] = 8193;
    deep_d[3] = 32767; deep_h[3] = 65535; deep_f[3] = 65535 - 8191 - 32768;
    deep_d[4] = 32768; deep_h[4] = 0;     deep_f[4] = -1;
    deep_d[5] = 32769; deep_h[5] = 1;     deep_f[5] = -1;
    deep_d[6] = 40960; deep_h[6] = 8192;  deep_f[6] = 1;
    for (nrow = 0; nrow < 7; nrow = nrow + 1) begin
      d = deep_d[nrow];
      pcm_reset(DAC8);
      fill(32768 + d);
      rd(P_STAT, st);
      if (deep_h[nrow] == 0 && (st & 8'hE0) !== 8'h60)
        fail("DEEP: 0xA466 bits 7:5 at a wrapped count of 0 are not 011 (DEEP d=32768 st0=60)");
      if (deep_h[nrow] != 0 && (st & 8'hE0) !== 8'h20)
        fail("DEEP: 0xA466 bits 7:5 past full are not 001 (DEEP st0=20)");
      arm(8'h3F);
      play_to_empty(8'hB0, 4_000_000);
      if (drained != deep_h[nrow]) begin
        $display("DEEP d=%0d: drained %0d bytes, the Xe10 holds %0d", d, drained, deep_h[nrow]);
        fail("DEEP: the bytes held past full are not (32768 + d) mod 65536 (XAUTO2-XE10-PCMOVF.TXT DEEP)");
      end
      if (at_flag != deep_f[nrow]) begin
        $display("DEEP d=%0d: flag at %0d drained bytes, expected %0d", d, at_flag, deep_f[nrow]);
        fail("DEEP: the FIFO flag did not set where count[14:0] passes threshold-1 (DEEP d=8192 irq=3, d=16384 irq=57085)");
      end
    end

    // ---- RUNL d=40960: 32768 queued, playback started, 40960 more written at once ----
    pcm_reset(DAC8);
    fill(32768);
    arm(8'h3F);
    start_play(8'hB0);
    fill(40960);
    wait_empty(4_000_000);
    if (drained != 32768 + 40960 - 65536) begin
      $display("RUNL d=40960: %0d bytes played in all, the Xe10 loses exactly 65536 (8192 played)", drained);
      fail("RUNL: 40960 bytes written while playing did not lose exactly 65536 (XAUTO2-XE10-PCMOVF.TXT RUNL d=40960)");
    end

    // ---- IRQX S: n bytes, threshold 3F, played ----
    for (nrow = 0; nrow < 6; nrow = nrow + 1) begin
      case (nrow)
        0: begin d = 0;     exp_held = -1;   end
        1: begin d = 4096;  exp_held = -1;   end
        2: begin d = 8191;  exp_held = 1;    end
        3: begin d = 8192;  exp_held = 1;    end
        4: begin d = 8193;  exp_held = 2;    end
        default: begin d = 12288; exp_held = 4097; end
      endcase
      pcm_reset(DAC8);
      if (d > 0) fill(d);
      arm(8'h3F);
      rd(P_FIFO, rb);
      if (rb[4] !== 1'b0) fail("IRQX S: the flag read 1 with playback stopped (IRQX S a0=20)");
      play_to_empty(8'hB0, 2_000_000);
      if (d == 8191 ? (at_flag < 0 || at_flag > 1) : (at_flag != exp_held)) begin
        $display("IRQX S n=%0d: flag at %0d drained bytes, expected %0d", d, at_flag, exp_held);
        fail("IRQX S: the FIFO flag did not follow the Xe10 (n=0/4096 never, 8191/8192 first byte, 8193 second, 12288 4097th)");
      end
    end

    // ---- THR: writes with the IRQ enabled and playback stopped never set the flag ----
    pcm_reset(DAC8);
    arm(8'h00);
    for (k = 0; k < 260; k = k + 1) begin
      wr(P_DATA, 8'h00);
      rd(P_FIFO, rb);
      if (rb[4] !== 1'b0) begin
        $display("THR: flag at %0d bytes written, stopped", k + 1);
        fail("THR: a stopped write set the FIFO flag (XAUTO2-XE10-PCMOVF.TXT THR raw=20)");
        k = 260;
      end
    end

    // ---- IRQX T: 12288 bytes at threshold 1F, raised to 7F while playing above the count ----
    pcm_reset(DAC8);
    fill(12288);
    arm(8'h1F);
    start_play(8'hB0);
    repeat (40000) @(posedge clk);
    wr(P_DAC, 8'h7F);
    wait_empty(2_000_000);
    if (at_flag >= 0) fail("IRQX T: raising the threshold above the count set the FIFO flag (XAUTO2-XE10-PCMOVF.TXT IRQX T irq=-)");

    // ---- PCMK THR t=00: (0 + 1) * 128 + 512 bytes in 16-bit stereo, the flag at frame 129 ----
    pcm_reset(8'hB0);
    fill(640);
    arm(8'h00);
    play_to_empty(8'hB0, 2_000_000);
    if (at_flag != 129 * 4) begin
      $display("PCMK THR t=00: flag at %0d bytes (%0d frames), the Xe10 at frame 129", at_flag, at_flag / 4);
      fail("PCMK THR: the 16-bit stereo flag did not set on the 129th frame (XAUTO2-XE10-PCMK.TXT THR t=00)");
    end

    // ---- PCMK DRAIN idx=6: 2048 16-bit stereo frames at 44100/8 Hz ----
    pcm_reset(8'hB0);
    fill(8192);
    start_play(8'h86);
    t0 = cyc;
    wait_empty(1_000_000);
    t1 = cyc - t0;
    // 2048 frames at 5512.5 Hz: 743039 clk at 2 MHz (NP2kai's 5501.25 Hz: 744558)
    if (t1 < 743039 - 400 || t1 > 743039 + 400) begin
      $display("PCMK DRAIN idx=6: 2048 frames in %0d clk, expected 743039 +- 400 (5512.5 Hz)", t1);
      fail("PCMK DRAIN: rate index 6 is not 44100/8 Hz (XAUTO2-XE10-PCMK.TXT DRAIN idx=6 art=114153)");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_OVF_RING: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_OVF_RING: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000_000;
    $fatal(1, "TB_PC9821_PCM86_OVF_RING: TIMEOUT");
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
