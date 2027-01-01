// TEST REFERENCE: a copy of src/pcm86/pc9821_pcm86.sv from before its area rewrite, kept as the equivalence reference of tb_pc9821_pcm86_equiv. It is held in LOCKSTEP, not frozen: a deliberate behaviour change to pc9821_pcm86.sv is mirrored here in the same commit (or tb_pc9821_pcm86_equiv fails), and the rewrite's own structure is never copied in.

// 16-bit samples signed, high byte first (NP2kai cbus/pcm86io.c, qemu hw/audio/pc98-opna.c); 0xA468 bits 2:0 index a table 8x the sample rate, index 6 = 44100 (the Xe10, docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6; NP2kai's table has 44010);
// 0xA466 bit 0 free-runs while playback is disabled.

// Every port rule is NP2kai's (cbus/pcm86io.c, sound/pcm86c.c), reproduced independently by
// qemu-pc98; where the two disagree NP2kai is the model and each divergence is called out at
// the port it affects.

`default_nettype none

module pc9821_pcm86_ref #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,

    input  wire [15:0] io_addr,
    input  wire        io_wr,
    input  wire  [7:0] io_din,
    output reg   [7:0] io_dout,
    output wire        io_wr_wait,

    // Zeroed while disabled; held on under-run as the Xe10 does (docs/probes/XUNI-XE10-decode.txt PSTOP PDCUN), where NP2kai (sound/pcm86g.c:105-109) and qemu (hw/audio/pc98-opna.c:289-325) zero it.
    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,

    // Buffer-low interrupt: enable bit 5 AND the latched flag (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX).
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

  wire wr_vol  = io_wr && (io_addr == P_VOLUME);
  wire wr_fifo = io_wr && (io_addr == P_FIFO);
  wire wr_dac  = io_wr && (io_addr == P_DAC);
  wire wr_data = io_wr && (io_addr == P_DATA);

  // Buffer reset: 0xA468 bit 3 0->1 edge (NP2kai cbus/pcm86io.c:91 `xchgbit = fifo ^ val`, then `val & 8`); NP2kai's reset always stands over its generator.
  wire buf_rst = wr_fifo && io_din[3] && !fifo[3];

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
  reg [7:0]  fifo;       // 0xA468: b2:0 rate, b3 buffer reset, b4 IRQ clear
  /* verilator lint_on UNUSEDSIGNAL */
                                        // NP2kai masks ~0x10 on read (pcm86io.c:303) and tests val & 0x10 on write (:114).
  reg [7:0]  dactrl;     // 0xA46A when 0xA468 bit 5 is clear
  reg [15:0] fifosize;   // 0xA46A when 0xA468 bit 5 is set: the IRQ threshold
  reg [3:0]  vol5;       // 0xA466: DAC volume, (~val) & 0xF when (val & 0xE0)==0xA0

  reg        irq_pending;  // reported at 0xA468 bit 4
  reg        ovf_seen;     // 0xA466 bit 5

  reg [31:0] phase;
  reg [14:0] wrptr, rdptr;
  reg [15:0] count;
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
  // One HIGH/LOW pair per sample period (NP2kai pcm86_ia466).
  wire        phase_bit   = phase[31];

  // frame_bytes table: qemu opna_pcm_frame_bytes.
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

  // Count modulo 65536 over the 32 KiB ring; full at exactly 32768 (docs/probes/XAUTO2-XE10-PCMOVF.TXT DEEP, THR).
  wire        word16 = !dactrl[6];
  wire buf_full  = ({count[15:1], count[0] && !word16} == 16'h8000);
  // NP2kai's "effectively empty" widening (virbuf <= stepmask, fewer bytes than one frame) is per sample word on
  // the Xe10: 2 bytes in a 16-bit format, 1 in an 8-bit one (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF).
  wire buf_empty = (count < (dactrl[6] ? 16'd1 : 16'd2));

  localparam [1:0] D_IDLE = 2'd0, D_REQ = 2'd1, D_WAIT = 2'd2, D_DONE = 2'd3;

  reg  [1:0]  dstate;
  reg  [14:0] rd_addr;
  wire [7:0]  rd_q;

  wire rd_req = (dstate == D_REQ);
  wire rd_valid;

  assign dbg_count = count;

  pc9821_pcm86_buf_ref u_buf (
    .clk(clk), .reset(reset), .buf_base(buf_base),
    .wr_en(wr_data), .wr_addr(wrptr), .wr_data(io_din), .wr_wait(buf_wr_wait),
    .rd_req(rd_req), .rd_flush(wr_fifo && buf_rst), .rd_addr(rd_addr), .rd_data(rd_q), .rd_valid(rd_valid),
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

  // DAC volume: NP2kai vol5 = (~val) & 0xF when (val & 0xE0) == 0xA0, reset memsets vol5; qemu sample * volume / 15.
  wire [15:0] vol_scale = {12'd0, vol5} * 16'd4369;
  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [31:0] l_scaled = hold_l * $signed({1'b0, vol_scale});
  wire signed [31:0] r_scaled = hold_r * $signed({1'b0, vol_scale});
  /* verilator lint_on UNUSEDSIGNAL */

  assign snd_l = fifo[7] ? l_scaled[31:16] : 16'sd0;
  assign snd_r = fifo[7] ? r_scaled[31:16] : 16'sd0;

  // Threshold flag: set while playing when a drained frame or a write passes count[14:0] over threshold-1
  // (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX S/L/T, THR, DEEP).
  wire        drain_now = (dstate == D_DONE) && !buf_rst;
  wire        write_now = wr_data && !buf_rst;
  wire        part_rg     = (count < {13'd0, nbyte_rg});
  wire [15:0] after_drain = drain_now ? (part_rg ? 16'd0 : count - {13'd0, nbyte_rg}) : count;
  wire [14:0] thr_last = fifosize[14:0] - 15'd1;
  wire [14:0] above      = count[14:0] - thr_last;
  wire        pass_drain = drain_now && (above != 15'd0) && (above <= {12'd0, nbyte_rg});
  wire        land_write = write_now && (after_drain[14:0] + 15'd1 == thr_last);
  wire        start_on   = wr_fifo && !buf_rst && io_din[7] && io_din[5] && !fifo[7] && (after_drain[14:0] == thr_last);
  wire irq_set = (fifo[7] && fifo[5] && (pass_drain || land_write)) || start_on;

  wire irq_query = irq_pending && fifo[5];

  // Each armed threshold event is a fresh request: NP2kai pcm86_cb calls pic_setirq per event (sound/pcm86c.c).
  reg irq_line_q;
  reg irq_bubble;
  assign irq = irq_query && !irq_bubble;

  always @* begin
    case (io_addr)
      // 0xA466: bit 7 full, bit 6 empty, bit 5 written past full, bit 0 the sample phase.
      P_VOLUME: io_dout = {buf_full, buf_empty, ovf_seen, 4'b0000, phase_bit};
      P_FIFO:   io_dout = {fifo[7:5], irq_query, fifo[3:0]};
      P_DAC:    io_dout = dactrl;
      // Even ports 0xA462/0xA464/0xA46C/0xA46E: NP2kai attaches pcm86_inpdummy, reads 0 (cbus/pcm86io.c:342-346, :433-434, :483-490).
      // Xe10 read bytes: docs/probes/XE10T-XE10-AUDIT.TXT BA462/BA464/BA46C/BA46E.
      P_SPARE0, P_SPARE1, P_SPARE2: io_dout = 8'hFF;
      P_DATA:   io_dout = 8'hEE;
      default:  io_dout = 8'hFF;
    endcase
  end

  always @(posedge clk) begin
    if (reset) begin
      // The Xe10's reset 0xA468 = 08, 0xA46A = B0 (docs/probes/XUNI-XE10-BOOTC.TXT, -BOOTW.TXT; NP2kai 00, 0x32); threshold 0x80.
      fifo        <= 8'h08;
      dactrl      <= 8'h30;
      fifosize    <= 16'h0080;
      vol5        <= 4'h0;
      irq_pending <= 1'b0;
      ovf_seen    <= 1'b0;
      phase       <= 32'd0;
      wrptr       <= 15'd0;
      rdptr       <= 15'd0;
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

      // ---- 0xA466: volume, when the top three bits say it is the volume ----
      if (wr_vol && (io_din[7:5] == 3'b101))
        vol5 <= ~io_din[3:0];

      // ---- 0xA468: mode/control ----
      if (wr_fifo) begin
        if (buf_rst) begin
          wrptr   <= 15'd0;
          rdptr   <= 15'd0;
          count   <= 16'd0;
          phase   <= 32'd0;
          hold_l  <= 16'sd0;
          hold_r  <= 16'sd0;
          dstate  <= D_IDLE;
        end
        fifo <= io_din;
      end

      // ---- 0xA46A: threshold or DAC control, multiplexed by 0xA468 bit 5 ----
      if (wr_dac) begin
        if (fifo[5]) begin
          fifosize <= (io_din == 8'hFF) ? 16'h7FFC
                                        : ({8'd0, io_din} + 16'd1) << 7;
        end else if (io_din[3:0] != 4'hF) begin
          // NP2kai's `(val & 0xf) == 0xf` early return (cbus/pcm86io.c:155-160) is its own "WORKAROUND: for WinNT 3.5", not hardware evidence.
          // Its write-to-interrupt delay (sound/pcm86c.c:120-122) and irq-clear wait (cbus/pcm86io.c:113-118) are not modelled.
          // While playing, no bit is taken (docs/probes/XUNI-XE10-PSTOP.TXT PDCMU rb=B0;
          // docs/probes/LNX-XE10-SND-PCMUND-decode.txt).
          if (!fifo[7])
            dactrl <= io_din[7:0];
        end
      end

      if (write_now)
        wrptr <= wrptr + 15'd1;
      if (drain_now || write_now)
        count <= after_drain + (write_now ? 16'd1 : 16'd0);
      if (buf_rst)
        ovf_seen <= 1'b0;
      else if (write_now && after_drain[15] && !(word16 && after_drain[14:0] == 15'd0))
        ovf_seen <= 1'b1;

      if (!buf_rst) case (dstate)
        D_IDLE: if (sample_tick && fifo[7]) begin
          if (count >= {13'd0, nbytes} || (nbytes == 3'd4 && count >= 16'd2)) begin
            bidx     <= 2'd0;
            nbyte_rg <= nbytes;
            acc      <= 32'd0;
            rd_addr  <= rdptr;
            dstate   <= D_REQ;
          end
          // An under-run holds the last frame (docs/probes/XUNI-XE10-decode.txt PSTOP PDCUN; NP2kai and qemu zero it).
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
          rdptr  <= rdptr + (part_rg ? count[14:0] : {12'd0, nbyte_rg});
          hold_l <= frame_l;
          hold_r <= frame_r;
          dstate <= D_IDLE;
        end
      endcase

      if (irq_set)
        irq_pending <= 1'b1;
      else if (wr_fifo && !io_din[4])
        irq_pending <= 1'b0;
    end
  end

endmodule

`default_nettype wire

`default_nettype none

module pc9821_pcm86_buf_ref (
    input  wire        clk,
    input  wire        reset,

    input  wire [31:0] buf_base,

    input  wire        wr_en,
    input  wire [14:0] wr_addr,
    input  wire  [7:0] wr_data,
    output wire        wr_wait,

    input  wire        rd_req,
    input  wire        rd_flush,  // SYNC: cancel pending/in-flight read on buf_rst
    input  wire [14:0] rd_addr,
    output reg   [7:0] rd_data,
    output reg         rd_valid,

    output reg         sdram_valid,
    input  wire        sdram_ready,
    output reg         sdram_write,
    output reg  [31:0] sdram_addr,
    output reg  [31:0] sdram_din,
    input  wire [31:0] sdram_dout,
    input  wire        sdram_resp_valid,
    output reg   [3:0] sdram_be,
    output wire  [7:0] sdram_burstcount
);

    assign sdram_burstcount = 8'd1;

    localparam integer FW = 4;

    reg  [22:0] fifo [0:FW-1];
    reg  [1:0]  fhead;
    reg  [2:0]  wcnt;

    wire        fifo_full  = (wcnt == 3'(FW));
    wire [22:0] fifo_head  = fifo[fhead];
    wire        fifo_empty = (wcnt == 3'd0);
    wire [1:0]  fifo_tail  = fhead + wcnt[1:0];

    wire        fifo_push = wr_en && !fifo_full;
    wire        fifo_pop  = (bstate == B_WR) && sdram_ready;
    wire [2:0]  wcnt_next = wcnt + (fifo_push ? 3'd1 : 3'd0) - (fifo_pop ? 3'd1 : 3'd0);
    assign      wr_wait = fifo_full;

    localparam [1:0] B_IDLE  = 2'd0,
                     B_WR    = 2'd1,
                     B_RD    = 2'd2,
                     B_RWAIT = 2'd3;

    reg  [1:0]  bstate;
    reg         rd_pending;
    reg         rd_drop;
    reg  [14:0] rd_lat;
    reg  [2:0]  rd_waits_wr;

    wire [1:0]  rd_lane = rd_lat[1:0];
    wire        rd_accept = rd_req && !rd_pending && !rd_flush;
    wire [2:0]  rd_waits_wr_next =
        rd_flush  ? 3'd0 :
        rd_accept ? wcnt_next :
        (fifo_pop && (rd_waits_wr != 3'd0)) ? (rd_waits_wr - 3'd1) :
        rd_waits_wr;

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            wcnt        <= 3'd0;
            bstate      <= B_IDLE;
            rd_pending  <= 1'b0;
            rd_drop     <= 1'b0;
            rd_lat      <= 15'd0;
            rd_waits_wr <= 3'd0;
            fhead       <= 2'd0;
            rd_data     <= 8'd0;
            rd_valid    <= 1'b0;
            sdram_valid <= 1'b0;
            sdram_write <= 1'b0;
            sdram_addr  <= 32'd0;
            sdram_din   <= 32'd0;
            sdram_be    <= 4'd0;
            for (i = 0; i < FW; i = i + 1) fifo[i] <= 23'd0;
        end else begin
            rd_valid <= 1'b0;

            if (fifo_push) begin
                fifo[fifo_tail] <= {wr_addr, wr_data};
            end
            wcnt        <= wcnt_next;
            rd_waits_wr <= rd_waits_wr_next;

            if (rd_flush) begin
                if (bstate == B_RD || bstate == B_RWAIT) rd_drop <= 1'b1;
                else                                     rd_pending <= 1'b0;
            end else if (rd_req && !rd_pending) begin
                rd_lat     <= rd_addr;
                rd_pending <= 1'b1;
            end

            case (bstate)
                B_IDLE: begin
                    sdram_valid <= 1'b0;
                    if (rd_pending && !rd_flush && (rd_waits_wr == 3'd0)) begin
                        sdram_valid <= 1'b1;
                        sdram_write <= 1'b0;
                        sdram_addr  <= buf_base + {17'd0, rd_lat};
                        sdram_din   <= 32'd0;
                        sdram_be    <= 4'b1111;
                        bstate      <= B_RD;
                    end else if (!fifo_empty) begin
                        sdram_valid <= 1'b1;
                        sdram_write <= 1'b1;
                        sdram_addr  <= buf_base + {17'd0, fifo_head[22:8]};
                        sdram_din   <= {4{fifo_head[7:0]}};
                        sdram_be    <= 4'b0001 << fifo_head[9:8];
                        bstate      <= B_WR;
                    end
                end

                B_WR: begin
                    if (sdram_ready) begin
                        sdram_valid <= 1'b0;
                        fhead  <= fhead + 2'd1;
                        bstate <= B_IDLE;
                    end
                end

                B_RD: begin
                    if (sdram_ready) begin
                        sdram_valid <= 1'b0;
                        bstate      <= B_RWAIT;
                    end
                end

                B_RWAIT: begin
                    if (sdram_resp_valid) begin
                        if (!rd_drop && !rd_flush) begin
                            rd_data  <= sdram_dout[{rd_lane, 3'b000} +: 8];
                            rd_valid <= 1'b1;
                        end
                        rd_drop    <= 1'b0;
                        rd_pending <= 1'b0;
                        bstate     <= B_IDLE;
                    end
                end

                default: bstate <= B_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
