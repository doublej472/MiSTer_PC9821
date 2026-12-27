// The PC-9801-86's PCM: FIFO, sample clock and interrupt. Follows NP2kai cbus/pcm86io.c and sound/pcm86c.c. 16-bit
// samples are stored high byte first. Rate index 6 is 44100/8 Hz (docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6
// art=114153, idx=0 art=14271), not NP2kai's 44010/8.

`default_nettype none

module pc9821_pcm86 #(
    parameter integer SYS_CLOCK_HZ = 0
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
    // Fraction of a sample period.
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

  // A rising bit 3 resets the buffer (NP2kai cbus/pcm86io.c:65 `xchgbit = g_pcm86.fifo ^ val`, :69 `if (val & 8)`).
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
  reg [7:0]  fs_h;
  reg        fs_ceil;
  reg [3:0]  att;
  reg [3:0]  att_opna;

  reg        irq_pending;
  reg        ovf_seen;

  // 0xA466 bits 7:5 lag a 0xA46C write (docs/probes/XUNI-XE10-PCMST.TXT LATG): full, 16-bit stereo, up to 180 ns;
  // not-empty, 180-420 ns; full, B0, 420-600 ns. Each lag is its window's midpoint. The 2-byte formats are unmeasured
  // and take 300 ns.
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

  // The count wraps at 65536 over 32 KiB, so a byte past full overwrites the oldest. Bit 7 reads 1 at exactly 32768,
  // bit 5 from the next byte until a FIFO reset (docs/probes/XAUTO2-XE10-PCMOVF.TXT DEEP, THR n=32768 a466=81,
  // n=32769 a466=20).
  // Bits 7:5 count sample words, not bytes: in 16-bit stereo the 32769th byte leaves bit 7 set and bit 5 clear, the
  // 32770th sets bit 5 (docs/probes/LNX-XE10-SND-PCMODD-decode.txt FULLD_D1 `status 80 80 81 80`, FULLD_D2 `80 81
  // 21 20`). Bit 6 clears at the 2nd byte in a 16-bit format and at the 1st in an 8-bit one, stereo or not
  // (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF first_not_empty_n).
  wire        word16    = !fmt_sel[2];
  wire [15:0] wcount    = {count[15:1], count[0] && !word16};
  wire        buf_full  = (wcount == 16'h8000);
  wire        buf_empty = (count < (fmt_sel[2] ? 16'd1 : 16'd2));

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

  // Bit 0 mutes; the buffer still drains (docs/probes/XAUTO2-XE10-AUDFMT.TXT F10 rb=90, F11 rb=91).
  wire   dac_on  = fifo[7] && !dactrl[0];
  assign snd_l   = dac_on ? hold_l : 16'sd0;
  assign snd_r   = dac_on ? hold_r : 16'sd0;
  assign snd_phase    = phase[31:17];
  assign snd_att      = att;
  assign snd_att_opna = att_opna;

  wire        drain_done = (dstate == D_DONE) && !buf_rst;
  wire        wr_take    = wr_data && !buf_rst;
  // A partial 16-bit stereo frame (2 or 3 bytes) plays as a whole frame from the ring and empties the FIFO
  // (docs/probes/LNX-XE10-SND-PCMODD.TXT ODD_B0_K7, K11, FULLD_D2, D3 reach empty). Of the ring models the core's,
  // every byte stored (RING32K+X), ties for the best fit at d = 2 only; at d = 1, 3 and 5 a trailing odd byte left
  // unstored (RING32K-PAIR+X) fits best (XAUTO2-XE10-PCMAUD-ring.txt `case 3 d=3 RING32K-PAIR+X=3.31 ...
  // RING32K+X=4.91`; todo/audio/pcm86-status.md (b)).
  wire        part_rg    = (count < {13'd0, nbyte_rg});
  wire [15:0] cnt_base   = drain_done ? (part_rg ? 16'd0 : count - {13'd0, nbyte_rg}) : count;

  // 0xA468 bit 4 latches while playing, when the count reaches or passes threshold-1 or playback starts on it; only a
  // bit-4-0 write clears it (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX and THR rows, XAUTO2-XE10-PCMK.TXT THR and ACK).
  // The n=8191/8192 rows (XAUTO2-XE10-PCMOVF.TXT:146 `IRQX S n=8191 tr=1`) do not separate a set at the start write
  // from one at the first drain step.
  wire [14:0] thr_m1     = {fs_h, 4'b1111, !fs_ceil, 2'b11};
  wire [14:0] drain_dist = count[14:0] - thr_m1;
  wire [14:0] wr_dist    = thr_m1 - cnt_base[14:0];
  wire        drain_hit  = drain_done && (drain_dist != 15'd0) && (drain_dist <= {12'd0, nbyte_rg});
  wire        wr_hit     = wr_take && (wr_dist == 15'd1);
  wire        start_hit  = wr_fifo && !buf_rst && io_din[7] && io_din[5] && !fifo[7] && (cnt_base[14:0] == thr_m1);
  wire        irq_set    = (fifo[7] && fifo[5] && (drain_hit || wr_hit)) || start_hit;

  wire irq_query = irq_pending && fifo[5];

  reg irq_line_q;
  reg irq_bubble;
  assign irq = irq_query && !irq_bubble;

  always @* begin
    case (io_addr[3:1])
      P_VOLUME[3:1]: io_dout = {stat_q, 4'b0000, phase_bit};
      // Gated by the enable (NP2kai pcm86_ia468).
      P_FIFO[3:1]:   io_dout = {fifo[7:5], irq_query, fifo[3:0]};
      // Bit 7 reads 1, bit 3 reads 0 (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB).
      P_DAC[3:1]:    io_dout = {1'b1, dactrl};
      // docs/probes/XE10T-XE10-AUDIT.TXT; 0xA46C reads EE there, 00 in NP2kai.
      P_SPARE0[3:1], P_SPARE1[3:1], P_SPARE2[3:1]: io_dout = 8'hFF;
      P_DATA[3:1]:   io_dout = 8'hEE;
      default:       io_dout = 8'hFF;
    endcase
  end

  always @(posedge clk) begin
    if (reset) begin
      // 0xA468 = 08, 0xA46A = B0 cold and after a 0xF0 reset (docs/probes/XUNI-XE10-BOOTC.TXT, XUNI-XE10-BOOTW.TXT);
      // NP2kai has 00 and 0x32.
      fifo        <= 8'h08;
      dactrl      <= 7'h30;
      fs_h        <= 8'd0;
      fs_ceil     <= 1'b0;
      att         <= 4'hF;  // docs/probes/XAUD-XE10-decode.txt FRESH1 PAF db=-89.855
      // docs/probes/PCMVOL-steps-XE10.txt FM reference, PCMVOL2-steps-XE10-B1.txt after 0xA466 <- 00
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

      // Bit 4 has no effect (docs/probes/PCMVOL-steps-XE10.txt, B0/B8).
      if (wr_vol && (io_din[7:5] == 3'b101))
        att <= io_din[3:0];
      // Select 000 attenuates the YM2608, FM and SSG alike; 001-100, 110 and 111 nothing
      // (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt).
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
          fs_h    <= io_din;
          fs_ceil <= (io_din == 8'hFF);
        // A low nibble of F is taken (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB: 0F reads 87); NP2kai drops it
        // (cbus/pcm86io.c:139 `if ((val & 0xf) == 0xf)`). A write while playing is not taken at all
        // (docs/probes/XUNI-XE10-PSTOP.TXT PDCMU rb=B0; docs/probes/LNX-XE10-SND-PCMUND-decode.txt, formats
        // and bits 2:1 read back and heard unchanged).
        end else if (!fifo[7]) begin
          dactrl <= {io_din[6:4], 1'b0, io_din[2:1], io_din[0]};
        end
      end

      if (wr_take)
        wrptr <= wrptr + 15'd1;

      if (drain_done || wr_take)
        count <= cnt_base + (wr_take ? 16'd1 : 16'd0);

      ovf_seen <= !buf_rst && (ovf_seen || (wr_take && cnt_base[15] && !(word16 && cnt_base[14:0] == 15'd0)));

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
          if (count >= {13'd0, nbytes} || (nbytes == 3'd4 && count >= 16'd2)) begin
            bidx     <= 2'd0;
            nbyte_rg <= nbytes;
            acc      <= 32'd0;
            rd_addr  <= rdptr;
            dstate   <= D_REQ;
          end
          // An under-run holds the last frame (docs/probes/XUNI-XE10-decode.txt PSTOP PDCUN); NP2kai outputs 0.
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
