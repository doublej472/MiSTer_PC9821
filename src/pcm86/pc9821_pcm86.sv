// 86-PCM block. Port behaviour: NP2kai cbus/pcm86io.c, sound/pcm86c.c, sound/pcm86g.c; qemu-pc98 hw/audio/pc98-opna.c.
// Samples are signed, 16-bit stored high byte first, 8-bit left-justified; 0xA468 bits 2:0 index 8x the
// sample rate. Index 6 is 44100/8 Hz on the Xe10 (docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6 art=114153,
// idx=0 art=14271), not NP2kai's 44010/8.
// Past full and the 0xA466/0xA468 flags: docs/probes/XAUTO2-XE10-PCMOVF.TXT (PCMOVF v2).

`default_nettype none

module pc9821_pcm86 #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,

  /* verilator lint_off UNUSEDSIGNAL */
    input  wire [15:0] io_addr,
    input  wire        io_wr,
  input  wire        io_rd,
  /* verilator lint_on UNUSEDSIGNAL */
    input  wire  [7:0] io_din,
    output reg   [7:0] io_dout,
    output wire        io_rd_wait,
    output wire        io_wr_wait,

    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,
    output wire        [3:0]  snd_att,
    output wire        [3:0]  snd_att_opna,
    // The sample clock's phase (fraction of a sample period, top bits) for pc9821_pcm86_dac.
    output wire        [14:0] snd_phase,

    output wire        irq,

    output wire [15:0] dbg_count,

    input  wire [31:0] buf_base,
    output wire        sdram_valid,
    input  wire        sdram_ready,
    output wire        sdram_write,
    output wire [31:0] sdram_addr,
    output wire [31:0] sdram_din,
    input  wire [31:0] sdram_dout,
    input  wire        sdram_resp_valid,
    output wire  [3:0] sdram_be,
    output wire  [7:0] sdram_burstcount
);

  localparam [15:0] P_SPARE0 = 16'h0A462;
  localparam [15:0] P_SPARE1 = 16'h0A464;
  localparam [15:0] P_VOLUME = 16'h0A466;
  localparam [15:0] P_FIFO   = 16'h0A468;
  localparam [15:0] P_DAC    = 16'h0A46A;
  localparam [15:0] P_DATA   = 16'h0A46C;
  localparam [15:0] P_SPARE2 = 16'h0A46E;

  wire wr_vol  = io_wr && (io_addr[3:1] == P_VOLUME[3:1]);
  wire wr_fifo = io_wr && (io_addr[3:1] == P_FIFO[3:1]);
  wire wr_dac  = io_wr && (io_addr[3:1] == P_DAC[3:1]);
  wire wr_data = io_wr && (io_addr[3:1] == P_DATA[3:1]);

  // 0xA468 bit 3 0->1 edge: NP2kai cbus/pcm86io.c:65-69 (`xchgbit = g_pcm86.fifo ^ val;` ... `if (val & 8)`).
  wire buf_rst = wr_fifo && io_din[3] && !fifo[3];

  assign io_rd_wait = 1'b0;

  wire buf_wr_wait;
  assign io_wr_wait = (io_addr[15:2] == P_DATA[15:2]) && buf_wr_wait;

  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  localparam [31:0] STEP0 = (64'd536_870_912 * 64'd352800) / SYS_CLOCK_HZ;
  localparam [31:0] STEP1 = (64'd536_870_912 * 64'd264600) / SYS_CLOCK_HZ;
  localparam [31:0] STEP2 = (64'd536_870_912 * 64'd176400) / SYS_CLOCK_HZ;
  localparam [31:0] STEP3 = (64'd536_870_912 * 64'd132300) / SYS_CLOCK_HZ;
  localparam [31:0] STEP4 = (64'd536_870_912 * 64'd88200)  / SYS_CLOCK_HZ;
  localparam [31:0] STEP5 = (64'd536_870_912 * 64'd66150)  / SYS_CLOCK_HZ;
  localparam [31:0] STEP6 = (64'd536_870_912 * 64'd44100)  / SYS_CLOCK_HZ;
  localparam [31:0] STEP7 = (64'd536_870_912 * 64'd33075)  / SYS_CLOCK_HZ;
  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_on WIDTHTRUNC */

  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0]  fifo;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [6:0]  dactrl;
  reg [7:0]  fs_n;
  reg        fs_ceil;
  wire [14:0] fifosize = {fs_n, fs_ceil ? 7'h7C : 7'h00};
  reg [3:0]  att;
  reg [3:0]  att_opna;

  reg        irq_pending;
  reg        ovf_seen;

  // 0xA466 bits 7:5 lag a 0xA46C write by a time that depends on the flag and the format
  // (docs/probes/XUNI-XE10-PCMST.TXT LATG, 8 trials per delay g, a read after the write's OUT plus g):
  // full, E0 n=32768, and bit 5, E0 n=32769, stale at g=0, settled from 180 ns; not-empty, E0 n=1,
  // stale through 180 ns, settled from 420 ns; full, B0 n=32768, stale through 420 ns, settled from
  // 600 ns. Each lag is its window's midpoint; the 2-byte formats are unmeasured and take 300 ns.
  localparam integer LAG_F1  = ((SYS_CLOCK_HZ / 1000) *  90 + 500_000) / 1_000_000;
  localparam integer LAG_F2  = ((SYS_CLOCK_HZ / 1000) * 300 + 500_000) / 1_000_000;
  localparam integer LAG_F4  = ((SYS_CLOCK_HZ / 1000) * 510 + 500_000) / 1_000_000;
  localparam integer LAG_E   = ((SYS_CLOCK_HZ / 1000) * 300 + 500_000) / 1_000_000;
  reg  [7:0] stat_age;
  reg  [2:0] stat_q;

  reg [31:0] phase;
  reg [14:0] wrptr;
  reg [15:0] count;
  wire [14:0] rdptr = wrptr - count[14:0];
  reg signed [15:0] hold_l, hold_r;

  wire [2:0]  rate_sel = fifo[2:0];
  reg  [31:0] step;

  always @* begin
    case (rate_sel)
      3'd0:    step = STEP0;
      3'd1:    step = STEP1;
      3'd2:    step = STEP2;
      3'd3:    step = STEP3;
      3'd4:    step = STEP4;
      3'd5:    step = STEP5;
      3'd6:    step = STEP6;
      default: step = STEP7;
    endcase
  end

  wire [32:0] phase_sum   = {1'b0, phase} + {1'b0, step};
  wire        sample_tick = phase_sum[32];
  wire        phase_bit   = phase[31];

  function automatic [2:0] frame_bytes(input [2:0] fmt);
    begin
      case (fmt)
        3'd0, 3'd1, 3'd2: frame_bytes = 3'd2;
        3'd3:            frame_bytes = 3'd4;
        3'd4, 3'd5, 3'd6: frame_bytes = 3'd1;
        default:         frame_bytes = 3'd2;
      endcase
    end
  endfunction

  wire [2:0] fmt_sel = dactrl[6:4];
  wire [2:0] nbytes  = frame_bytes(fmt_sel);
  wire [7:0] lag_full = (nbytes == 3'd1) ? 8'(LAG_F1) : (nbytes == 3'd4) ? 8'(LAG_F4) : 8'(LAG_F2);

  // The count wraps modulo 65536 over the 32 KiB RAM, a byte past full overwriting the oldest unplayed
  // byte; bit 7 reads 1 at exactly 32768 and bit 5 from the first byte past it until a FIFO reset
  // (XAUTO2-XE10-PCMOVF.TXT DEEP d=32768 empty=3 st0=60, d=40960 tl=32769:60 32770:20; THR n=32768 a466=81,
  // n=32769 a466=20).
  wire buf_full  = (count == 16'h8000);
  wire buf_empty = (count < {13'd0, nbytes});

  localparam [1:0] D_IDLE = 2'd0, D_REQ = 2'd1, D_WAIT = 2'd2, D_DONE = 2'd3;

  reg  [1:0]  dstate;
  reg  [14:0] rd_addr;
  wire [7:0]  rd_q;

  wire rd_req = (dstate == D_REQ);
  wire rd_valid;

  assign dbg_count = count;

  pc9821_pcm86_buf u_buf (
    .clk(clk), .reset(reset), .buf_base(buf_base),
    .wr_en(wr_data), .wr_addr(wrptr), .wr_data(io_din), .wr_wait(buf_wr_wait),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_data(rd_q), .rd_valid(rd_valid),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  reg [1:0]  bidx;
  reg [2:0]  nbyte_rg;
  reg [31:0] acc;

  reg signed [15:0] frame_l, frame_r;

  always @* begin
    case (fmt_sel)
      3'd0: begin frame_l = 16'sd0;                  frame_r = 16'sd0;                  end
      3'd1: begin frame_l = 16'sd0;                  frame_r = acc[15:0];               end
      3'd2: begin frame_l = acc[15:0];               frame_r = 16'sd0;                  end
      3'd3: begin frame_l = acc[31:16];              frame_r = acc[15:0];               end
      3'd4: begin frame_l = 16'sd0;                  frame_r = 16'sd0;                  end
      3'd5: begin frame_l = 16'sd0;                  frame_r = {acc[7:0], 8'h00};       end
      3'd6: begin frame_l = {acc[7:0], 8'h00};       frame_r = 16'sd0;                  end
      default: begin frame_l = {acc[15:8], 8'h00};   frame_r = {acc[7:0], 8'h00};       end
    endcase
  end

  // 0xA46A bit 0 mutes both channels while the buffer drains as usual (docs/probes/XAUTO2-XE10-AUDFMT.TXT
  // F10 rb=90 against F11 rb=91, the same wr=; XAUTO2-XE10-AUDFMT-decode.txt, 48/48 bit-0-set rows silent).
  wire   dac_on  = fifo[7] && !dactrl[0];
  assign snd_l   = dac_on ? hold_l : 16'sd0;
  assign snd_r   = dac_on ? hold_r : 16'sd0;
  assign snd_phase    = phase[31:17];
  assign snd_att      = att;
  assign snd_att_opna = att_opna;

  wire        drain_done = (dstate == D_DONE) && !buf_rst;
  wire        wr_take    = wr_data && !buf_rst;
  wire [15:0] cnt_base   = drain_done ? count - {13'd0, nbyte_rg} : count;

  // 0xA468 bit 4 is a latch set while playing when a drained frame or a 0xA46C write brings count[14:0] onto
  // threshold-1 or a frame carries it past, or when playback starts on it; cleared only by a bit-4-0 write
  // (XAUTO2-XE10-PCMOVF.TXT IRQX S n=4096 irq=-, n=8191/8192 irq=3-9, n=8193 irq=11-15; IRQX L c0=A0 w10ms=A0
  // r0=B0; IRQX T irq=-; THR raw=20; DEEP d=16384 irq=57085; XAUTO2-XE10-PCMK.TXT THR t=00 art=894-901, ACK v=201020102010).
  // At 44.1 kHz the n=8191/8192 rows (XAUTO2-XE10-PCMOVF.TXT:146-151) do not separate a set at the start write from one at the first drain step out of threshold-1: the n=0 empty bit lags the start by the same 3-4 ticks (:140-141).
  wire [14:0] thr_m1     = fifosize - 15'd1;
  wire [14:0] drain_dist = count[14:0] - thr_m1;
  wire [14:0] wr_dist    = thr_m1 - cnt_base[14:0];
  wire        drain_hit  = drain_done && (drain_dist != 15'd0) && (drain_dist <= {12'd0, nbyte_rg});
  wire        wr_hit     = wr_take && (wr_dist == 15'd1);
  wire        start_hit  = wr_fifo && io_din[7] && io_din[5] && !fifo[7] && (count[14:0] == thr_m1);
  wire        irq_set    = (fifo[7] && fifo[5] && (drain_hit || wr_hit)) || start_hit;

  wire irq_query = irq_pending && fifo[5];

  reg irq_line_q;
  reg irq_bubble;
  assign irq = irq_query && !irq_bubble;

  always @* begin
    case (io_addr[3:1])
      // 0xA466 read: NP2kai pcm86_ia466's layout, with bit 5 as the Xe10 reads it (above).
      P_VOLUME[3:1]: io_dout = {stat_q, 4'b0000, phase_bit};
      // 0xA468 read: bit 4 the flag, gated by the enable as NP2kai's pcm86_ia468 reads it.
      P_FIFO[3:1]:   io_dout = {fifo[7:5], irq_query, fifo[3:0]};
      // 0xA46A read: bit 7 reads 1 and bit 3 reads 0 (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB, v..v+3F
      // read (v | 80) & F7); dactrl[3] holds 0.
      P_DAC[3:1]:    io_dout = {1'b1, dactrl};
      // Xe10 reads: docs/probes/XE10T-XE10-AUDIT.TXT (BA462/BA464/BA46E FF, BA46C EE); NP2kai returns 00 for 0xA46C.
      P_SPARE0[3:1], P_SPARE1[3:1], P_SPARE2[3:1]: io_dout = 8'hFF;
      P_DATA[3:1]:   io_dout = 8'hEE;
      default:       io_dout = 8'hFF;
    endcase
  end

  always @(posedge clk) begin
    if (reset) begin
      // The Xe10 reads 0xA468 = 08 and 0xA46A = B0 cold and after the 0xF0 software reset, before the
      // BIOS touches the board (docs/probes/XUNI-XE10-BOOTC.TXT, XUNI-XE10-BOOTW.TXT); NP2kai resets
      // 00 and 0x32. Threshold 0x80 as NP2kai.
      fifo        <= 8'h08;
      dactrl      <= 7'h30;
      fs_n        <= 8'd1;
      fs_ceil     <= 1'b0;
      att         <= 4'hF;  // the Xe10 at power-on: docs/probes/XAUD-XE10-decode.txt FRESH1 PAF db=-89.855
      // Select 000 as found on the Xe10 equals attenuation 0 (docs/probes/PCMVOL-steps-XE10.txt FM
      // reference before any select-000 write, -18.21/-18.50 dBFS; PCMVOL2-steps-XE10-B1.txt after
      // 0xA466 <- 00, -18.22/-18.51).
      att_opna    <= 4'h0;
      irq_pending <= 1'b0;
      ovf_seen    <= 1'b0;
      stat_age    <= 8'hFF;
      stat_q      <= 3'b010;
      phase       <= 32'd0;
      wrptr       <= 15'd0;
      count       <= 16'd0;
      hold_l      <= 16'sd0;
      hold_r      <= 16'sd0;
      dstate      <= D_IDLE;
      bidx        <= 2'd0;
      nbyte_rg    <= 3'd0;
      acc         <= 32'd0;
      rd_addr     <= 15'd0;
      irq_line_q  <= 1'b0;
      irq_bubble  <= 1'b0;
    end else begin
      irq_line_q <= irq;
      irq_bubble <= irq_set && irq_line_q;
      phase <= phase_sum[31:0];

      // Select 101 (NP2kai pcm86_oa466; MAME pc9801_86.cpp m_vol[data >> 5]); bit 4 has no
      // effect on the Xe10 (docs/probes/PCMVOL-steps-XE10.txt, B0/B8).
      if (wr_vol && (io_din[7:5] == 3'b101))
        att <= io_din[3:0];
      // Select 000 attenuates the YM2608 output, FM and SSG alike, on select 101's law; selects
      // 001-100, 110, 111 change no source (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt).
      if (wr_vol && (io_din[7:5] == 3'b000))
        att_opna <= io_din[3:0];

      if (wr_fifo) begin
        if (buf_rst) begin
          wrptr   <= 15'd0;
          count   <= 16'd0;
          phase   <= 32'd0;
          hold_l  <= 16'sd0;
          hold_r  <= 16'sd0;
          dstate  <= D_IDLE;
        end
        fifo <= io_din;
      end

      if (wr_dac) begin
        if (fifo[5]) begin
          fs_n    <= (io_din == 8'hFF) ? 8'hFF : io_din + 8'd1;
          fs_ceil <= (io_din == 8'hFF);
        // The Xe10 takes a write whose low nibble is F (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB: 0F
        // reads 87, 4F reads C7), which NP2kai pcm86_oa46a drops (cbus/pcm86io.c:138-142).
        // While playing, bit 0 (the mute) is not taken: 0xA46A <- 31 with 0xA468 bit 7 set reads back B0
        // and does not mute (docs/probes/XUNI-XE10-PSTOP.TXT PDCMU rb=B0, XUNI-XE10-decode.txt PSTOP);
        // written while stopped it is (XAUTO2-XE10-AUDFMT.TXT F11 rb=91). No capture changes the other
        // bits while playing.
        end else begin
          dactrl <= {io_din[6:4], 1'b0, io_din[2:1], fifo[7] ? dactrl[0] : io_din[0]};
        end
      end

      if (wr_take)
        wrptr <= wrptr + 15'd1;

      if (drain_done || wr_take)
        count <= cnt_base + (wr_take ? 16'd1 : 16'd0);

      ovf_seen <= !buf_rst && (ovf_seen || (wr_take && cnt_base[15]));

      if (wr_take) begin
        stat_age <= 8'd0;
        stat_q   <= {buf_full, buf_empty, ovf_seen};
      end else if (buf_rst)
        stat_age <= 8'hFF;
      else if (stat_age != 8'hFF)
        stat_age <= stat_age + 8'd1;
      if (stat_age >= lag_full) begin
        stat_q[2] <= buf_full;
        stat_q[0] <= ovf_seen;
      end
      if (stat_age >= 8'(LAG_E))
        stat_q[1] <= buf_empty;
      if (buf_rst)
        stat_q <= 3'b010;

      if (!buf_rst) case (dstate)
        D_IDLE: if (sample_tick && fifo[7]) begin
          if (count >= {13'd0, nbytes}) begin
            bidx     <= 2'd0;
            nbyte_rg <= nbytes;
            acc      <= 32'd0;
            rd_addr  <= rdptr;
            dstate   <= D_REQ;
          end
          // An under-run holds the last frame: the Xe10's line out shows no step when the FIFO
          // empties (docs/probes/XUNI-XE10-decode.txt PSTOP PDCUN); NP2kai and qemu output 0.
        end
        D_REQ: dstate <= D_WAIT;
        D_WAIT: if (rd_valid) begin
          acc <= {acc[23:0], rd_q};
          if (bidx == nbyte_rg[1:0] - 2'd1) begin
            dstate <= D_DONE;
          end else begin
            bidx    <= bidx + 2'd1;
            rd_addr <= rdptr + {13'd0, bidx} + 15'd1;
            dstate  <= D_REQ;
          end
        end
        default: begin
          hold_l <= frame_l;
          hold_r <= frame_r;
          dstate <= D_IDLE;
        end
      endcase

      irq_pending <= irq_set || (irq_pending && !(wr_fifo && !io_din[4]));
    end
  end

endmodule

`default_nettype wire
