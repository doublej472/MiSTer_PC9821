`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 86-PCM's 0xA466 phase bit free-runs at the selected sample rate (its period one sample period at every one of the eight rate indices: NP2kai's pcm86rate8 table, except index 6 at 44100/8 Hz as the Xe10 plays it, docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6 art=114153 against idx=0 art=14271, 7.999x, where NP2kai's 44010 gives 8.016x) and keeps toggling while playback is DISABLED, as the Xe10's /PCMK LR rows measure (docs/probes/XAUTO2-XE10-PCMK.TXT: 0xA468 set to each index with playback stopped, n = 4414/3322/2214/1661/1107/829/554/415 toggles in a 50 ms window; each index's period, as a ratio to index 0's, lies within what those counts allow with two edges and two ticks of slack at each window end), because a driver calibrates the card by watching that bit before it ever starts playback and would hang on a frozen one.
//
// WHERE THE EXPECTED VALUES COME FROM. The machine: the Xe10's /PCMK LR rows set 0xA468 to each
// rate index with playback stopped and count 0xA466 bit-0 toggles over a 50 ms ARTIC window
// (docs/probes/XAUTO2-XE10-PCMK.TXT:28 `X PCMK LR idx=0 n=4414 span=15386` through :42
// `X PCMK LR idx=7 n=415 span=15403`): the bit free-runs at every index, n toggles in span
// ticks of 307.2 kHz, so its period lies within 2*span/(n+1) .. 2*span/(n-1) ticks. NP2kai's
// pcm86rate8 table (sound/pcm86c.c:34-35) gives the exact rates, which fall inside those bounds
// (index 6 as the Xe10 plays it, 44100/8 Hz). qemu-pc98 (hw/audio/pc98-opna.c:474-491
// opna_pcm_read, `muldiv64(now, rate*2, 1e9) & 1`) also free-runs the bit, at the table's 8x
// clock; the machine settles the rate.
//

module tb_pc9821_pcm_phase;
  reg clk = 0;
  always #10 clk = ~clk;

  reg         reset = 1;
  reg  [15:0] io_addr = 16'hFFFF;
  reg         io_wr = 0, io_rd = 0;
  reg  [7:0]  io_din = 8'h00;
  wire [7:0]  io_dout;
  wire        io_rd_wait, irq;
  wire signed [15:0] snd_l, snd_r;
  wire [15:0] dbg_count;

  localparam [15:0] P_VOLUME = 16'h0A466;
  localparam [15:0] P_FIFO   = 16'h0A468;

  // ==== DUT ====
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

pc9821_pcm86 #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset),
      .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
      .io_dout(io_dout), .io_rd_wait(io_rd_wait),
      .snd_l(snd_l), .snd_r(snd_r), .irq(irq), .dbg_count(dbg_count),
      .buf_base(32'd0),
      .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
      .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
      .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
      .sdram_burstcount(sdram_burstcount)
  );

  // ==== CHECKS ====

  integer errors = 0;

  task automatic write_port(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1'b1;
      @(posedge clk); #1;
      io_wr = 1'b0;
      @(negedge clk);
      io_addr = P_VOLUME; io_rd = 1'b1;
      #1;
    end
  endtask

  task automatic phase_read_start;
    begin
      @(negedge clk);
      io_addr = P_VOLUME; io_rd = 1'b1;
      #1;
    end
  endtask

  task automatic period_between_rises(output integer period, output integer ok,
                                      input integer budget, input [255:0] what);
    integer waited, prev, seen_high, started;
    begin
      period = 0; ok = 0; waited = 0; started = 0; seen_high = 0;
      prev = io_dout[0];
      while (waited < budget && !ok) begin
        @(posedge clk); waited = waited + 1;
        if (prev === 1'b0 && io_dout[0] === 1'b1) begin
          if (!started) begin
            started = 1; period = 0;
          end else begin
            ok = 1;
          end
        end
        if (started) period = period + 1;
        prev = io_dout[0];
      end
      if (!ok) begin
        $display("FAIL %0s: 0xA466 bit 0 did not produce two rising edges within %0d clk with playback disabled -- the phase accumulator is not free-running (a frozen bit is the hang a driver calibrating against it would suffer)", what, budget);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_period(input integer want, input integer tol, input [255:0] what);
    integer period, ok;
    begin
      period_between_rises(period, ok, want * 12 + 2000, what);
      if (ok) begin
        if (period < want - tol || period > want + tol) begin
          $display("FAIL %0s: 0xA466 bit 0 period is %0d clk, expected %0d +/- %0d", what, period, want, tol);
          errors = errors + 1;
        end
      end
    end
  endtask

  integer period, ok;

  initial begin
    repeat (8) @(posedge clk);
    reset = 0;
    repeat (8) @(posedge clk);

    if (dut.fifo[7] !== 1'b0) begin
      $display("FAIL: playback is enabled out of reset (0xA468 = %02x), so this bench would not be measuring the disabled case", dut.fifo);
      errors = errors + 1;
    end

    phase_read_start();

    check_period(1134, 3, "free-running phase period at the reset rate (44100 Hz, playback disabled)");

    write_port(P_FIFO, 8'h04);
    repeat (4) @(posedge clk);
    if (dut.fifo[7] !== 1'b0) begin
      $display("FAIL: the 0xA468 write enabled playback (0xA468 = %02x, bit 7 must stay clear here)", dut.fifo);
      errors = errors + 1;
    end
    check_period(4535, 4, "free-running phase period at rate index 4 (11025 Hz, playback disabled)");

    // NP2kai sound/pcm86c.c:34-35 pcm86rate8[], with index 6 the Xe10's 44100
    // (docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6 art=114153, idx=0 art=14271).
    begin : all_rates
      integer r;
      integer rate8 [0:7];
      rate8[0] = 352800; rate8[1] = 264600; rate8[2] = 176400; rate8[3] = 132300;
      rate8[4] = 88200;  rate8[5] = 66150;  rate8[6] = 44100;  rate8[7] = 33075;
      for (r = 1; r < 8; r = r + 1) begin
        if (r == 4) continue;
        write_port(P_FIFO, 8'(r));
        repeat (4) @(posedge clk);
        check_period((400_000_000 + rate8[r] / 2) / rate8[r], 4,
                     "free-running phase period at a rate index from the pcm86rate8 table");
      end
      write_port(P_FIFO, 8'h04);
      repeat (4) @(posedge clk);
    end

    // The machine's /PCMK LR rows, playback stopped: n toggles of bit 0 in span ARTIC ticks. Each
    // index's mean period over 32 periods, as a ratio to index 0's (the ratio holds whatever the
    // two crystals are), lies within what n and span allow with two edges and two ticks of slack
    // at each window end.
    begin : lr_rows
      integer r, k, lr_n [0:7], lr_span [0:7];
      real mean [0:7], lo, hi;
      lr_n[0] = 4414; lr_n[1] = 3322; lr_n[2] = 2214; lr_n[3] = 1661;
      lr_n[4] = 1107; lr_n[5] = 829;  lr_n[6] = 554;  lr_n[7] = 415;
      lr_span[0] = 15386; lr_span[1] = 15433; lr_span[2] = 15426; lr_span[3] = 15424;
      lr_span[4] = 15416; lr_span[5] = 15404; lr_span[6] = 15413; lr_span[7] = 15403;
      for (r = 0; r < 8; r = r + 1) begin
        write_port(P_FIFO, 8'(r));
        repeat (4) @(posedge clk);
        mean[r] = 0.0;
        for (k = 0; k < 32; k = k + 1) begin
          period_between_rises(period, ok, 40000, "the /PCMK LR row's rate index");
          mean[r] = mean[r] + period / 32.0;
        end
        lo = ((lr_span[r] - 2.0) / (lr_n[r] + 2)) / ((lr_span[0] + 2.0) / (lr_n[0] - 2));
        hi = ((lr_span[r] + 2.0) / (lr_n[r] - 2)) / ((lr_span[0] - 2.0) / (lr_n[0] + 2));
        $display("  index %0d stopped: mean period %0.2f clk, %0.4fx index 0 (Xe10 /PCMK LR %0.4f..%0.4f)",
                 r, mean[r], mean[r] / mean[0], lo, hi);
        if (mean[r] / mean[0] < lo || mean[r] / mean[0] > hi) begin
          $display("FAIL: rate index %0d stopped: 0xA466 bit 0 period is %0.4fx index 0's, the Xe10's /PCMK LR rows allow %0.4f..%0.4f",
                   r, mean[r] / mean[0], lo, hi);
          errors = errors + 1;
        end
      end
      write_port(P_FIFO, 8'h04);
      repeat (4) @(posedge clk);
    end

    write_port(P_FIFO, 8'h84);
    repeat (4) @(posedge clk);
    if (dut.fifo[7] !== 1'b1) begin
      $display("FAIL: 0xA468 bit 7 did not set playback (0xA468 = %02x)", dut.fifo);
      errors = errors + 1;
    end
    check_period(4535, 4, "free-running phase period at rate index 4 with playback ENABLED (the enable must not move the rate)");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM_PHASE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM_PHASE: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM_PHASE: TIMEOUT");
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
