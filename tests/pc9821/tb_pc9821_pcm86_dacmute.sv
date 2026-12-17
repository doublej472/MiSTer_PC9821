`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 86-PCM's 0xA46A bit 0 mutes the DAC as the Xe10 does: for every playing format (0xA46A bits 6:4 = 1, 2, 3, 5, 6, 7) and every low nibble 0-7, a value with bit 0 set leaves BOTH outputs at exactly 0 for the whole playback while the buffer drains exactly as with bit 0 clear (the same count after the same number of sample periods, emptied in the same period), and a value with bit 0 clear plays the frames (a non-zero output on the channels the format routes), bits 2:1 changing nothing; 0xA46A reads back (v | 80) with bit 0 as written (docs/probes/XAUTO2-XE10-AUDFMT.TXT: F10 rb=90 plays R, F11 rb=91 silent on both channels with wr= the same 75k bytes; 48/48 bit-0-set rows silent in XAUTO2-XE10-AUDFMT-decode.txt). FAIL-FIRST: a DAC that ignores bit 0 plays the muted frames and fails CHK-MUTE by name.
// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// docs/probes/XAUTO2-XE10-AUDFMT.TXT:65 "F10 t=3863262 on=6388 off=153604 rb=90 wr=75022" and :66 "rb=91 wr=75025": the read-back
// keeps bit 0 and the FIFO takes and drains the same byte count; XAUTO2-XE10-AUDFMT-decode.txt F11/F13/F15/F17 ... (verdict=DIFF, both channels at the
// recording floor, about -90 dB, where F10/F12/F14/F16 play R at -18 dB): bit 0 set mutes both channels, bits 2:1 do nothing.
// ==== DUT ====
// pc9821_pcm86 on a byte-addressed SDRAM model.
// ==== CHECKS ====
// CHK-RB read-back, CHK-MUTE silent with bit 0 set, CHK-PLAY audible with it clear, CHK-DRAIN the same drain either way.
// ==== VERDICT ====

module tb_pc9821_pcm86_dacmute;

  localparam integer CLK_HZ = 100_000_000;
  localparam integer FRAMES = 6;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  integer errors = 0;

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
    .snd_l(snd_l), .snd_r(snd_r), .snd_att(), .snd_att_opna(), .irq(irq), .dbg_count(count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  pcm86_mute_sdram_model u_sdram (
    .clk(clk), .reset(reset),
    .valid(sdram_valid), .ready(sdram_ready), .write(sdram_write),
    .addr(sdram_addr), .din(sdram_din), .dout(sdram_dout),
    .resp_valid(sdram_resp_valid), .be(sdram_be)
  );

  integer ticks = 0;
  always @(posedge clk) if (!reset && dut.sample_tick) ticks = ticks + 1;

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

  task automatic port_read(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr;
      io_rd   = 1'b1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd   = 1'b0;
    end
  endtask

  // One playback of FRAMES frames of 0x5A5A-class data at rate index 0 with 0xA46A = v; reports the
  // peak on each channel, the count after 2 sample periods and the period the buffer emptied in.
  task automatic play(input [7:0] v, output [7:0] rb, output integer peak_l, output integer peak_r,
                      output integer cnt2, output integer empty_at);
    integer i, t0, nbytes, lim;
    begin
      port_write(16'h0A468, 8'h00);
      port_write(16'h0A468, 8'h08);
      port_write(16'h0A468, 8'h00);
      port_write(16'h0A46A, v);
      port_read(16'h0A46A, rb);
      port_write(16'h0A466, 8'hA0);
      nbytes = 4 * FRAMES;
      for (i = 0; i < nbytes; i = i + 1)
        port_write(16'h0A46C, (i[0]) ? 8'h5A : 8'h3C);
      peak_l = 0; peak_r = 0; cnt2 = -1; empty_at = -1;
      @(posedge clk);
      while (dut.sample_tick) @(posedge clk);
      t0 = ticks;
      port_write(16'h0A468, 8'h80);
      lim = t0 + nbytes + 4;
      while (ticks < lim) begin
        @(negedge clk);
        if (snd_l > peak_l) peak_l = snd_l;
        if (-snd_l > peak_l) peak_l = -snd_l;
        if (snd_r > peak_r) peak_r = snd_r;
        if (-snd_r > peak_r) peak_r = -snd_r;
        if ((cnt2 < 0) && (ticks == t0 + 2)) cnt2 = count;
        if ((empty_at < 0) && (count == 16'd0)) empty_at = ticks - t0;
      end
      port_write(16'h0A468, 8'h00);
    end
  endtask

  integer fi, lo;
  reg [2:0] fmt;
  reg [7:0] v, rb0, rb1;
  integer pl0, pr0, c20, e0, pl1, pr1, c21, e1;
  integer muted_runs = 0, played_runs = 0;
  reg want_l, want_r;

  initial begin
    repeat (5) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    for (fi = 0; fi < 6; fi = fi + 1) begin
      case (fi)
        0: fmt = 3'd1; 1: fmt = 3'd2; 2: fmt = 3'd3;
        3: fmt = 3'd5; 4: fmt = 3'd6; default: fmt = 3'd7;
      endcase
      // Formats 1 and 5 play R only, 2 and 6 L only, 3 and 7 both (AUDFMT-decode F1x/F2x/F3x, F5x).
      want_l = (fmt == 3'd2) || (fmt == 3'd3) || (fmt == 3'd6) || (fmt == 3'd7);
      want_r = (fmt == 3'd1) || (fmt == 3'd3) || (fmt == 3'd5) || (fmt == 3'd7);
      for (lo = 0; lo < 8; lo = lo + 2) begin
        v = {1'b0, fmt, 1'b0, lo[2:0]};
        play(v, rb0, pl0, pr0, c20, e0);
        play(v | 8'h01, rb1, pl1, pr1, c21, e1);
        if (rb0 !== (v | 8'h80)) begin
          $display("FAIL: CHK-RB 0xA46A <- %02h reads %02h, expected %02h", v, rb0, v | 8'h80);
          errors = errors + 1;
        end
        if (rb1 !== (v | 8'h81)) begin
          $display("FAIL: CHK-RB 0xA46A <- %02h reads %02h, expected %02h (bit 0 reads back)",
                   v | 8'h01, rb1, v | 8'h81);
          errors = errors + 1;
        end
        if ((want_l && pl0 == 0) || (want_r && pr0 == 0) || (!want_l && pl0 != 0) || (!want_r && pr0 != 0)) begin
          $display("FAIL: CHK-PLAY 0xA46A=%02h peak L=%0d R=%0d, expected L %0s R %0s",
                   v, pl0, pr0, want_l ? "live" : "0", want_r ? "live" : "0");
          errors = errors + 1;
        end else played_runs = played_runs + 1;
        if (pl1 != 0 || pr1 != 0) begin
          $display("FAIL: CHK-MUTE 0xA46A=%02h (bit 0 set) still plays: peak L=%0d R=%0d, expected 0/0",
                   v | 8'h01, pl1, pr1);
          errors = errors + 1;
        end else muted_runs = muted_runs + 1;
        if (c20 != c21 || e0 != e1 || e0 < 0) begin
          $display("FAIL: CHK-DRAIN 0xA46A=%02h/%02h count after 2 periods %0d/%0d, emptied at period %0d/%0d",
                   v, v | 8'h01, c20, c21, e0, e1);
          errors = errors + 1;
        end
      end
    end
    $display("  %0d bit-0-clear runs played, %0d bit-0-set runs silent (of 24 each)", played_runs, muted_runs);

    if (errors == 0) begin
      $display("TB_PC9821_PCM86_DACMUTE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_DACMUTE: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM86_DACMUTE: TIMEOUT");
  end

endmodule

module pcm86_mute_sdram_model (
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
