// The PC-9801-86's PCM: FIFO, sample clock and interrupt. Follows NP2kai cbus/pcm86io.c and sound/pcm86c.c. 16-bit
// samples are stored high byte first. Rate index 6 is 44100/8 Hz (docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN idx=6
// art=114153, idx=0 art=14271), not NP2kai's 44010/8.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; synchronous active-high `reset` and
//      `soft_reset`. `reset` hard-resets both core registers and the internal buffer controller
//      (including its external memory port); `soft_reset` resets core registers and discards
//      queued buffer writes/reads while allowing any in-flight external memory handshake to drain
//      cleanly. `SYS_CLOCK_HZ` must be `> 352_800` and low enough that the 510 ns status-lag
//      counter `LAG_F4 < 255` (both elaboration-guarded; default `0` requires explicit override).
//   2. Handshake:
//      - Host I/O (`reg_sel[2:0]`, `io_wr`, `io_din`, `io_dout`, `io_wr_wait`): `io_wr`
//        is a single-cycle write strobe gated externally by chip select; `reg_sel` selects one of
//        the seven decoded even ports `3'd1..3'd7` (`3'd1` = `0xA462`, `3'd2` = `0xA464`,
//        `3'd3` = `0xA466`, `3'd4` = `0xA468`, `3'd5` = `0xA46A`, `3'd6` = `0xA46C`, `3'd7` = `0xA46E`).
//        `reg_sel == 3'd0` is reserved (`0xA460` belongs to the I/O bus) and forbidden when `io_wr`
//        is asserted (checked by sim-only `$fatal`). `io_dout` is purely combinational on `reg_sel`
//        (returning `8'hFF` for `3'd0`).
//        `io_wr_wait` is pure data-port write-FIFO backpressure (`buf_wr_wait`, with no bus address
//        decode inside this module); caller must gate it onto the shared bus wait only when
//        selecting the data port (`reg_sel == 3'd6`, `0xA46C`). On `reg_sel == 3'd6`, `io_wr` is
//        suppressed internally when `io_wr_wait` is high; caller must hold and retry on `!io_wr_wait`.
//      - External byte memory (`mem_valid`, `mem_ready`, `mem_write`, `mem_addr[14:0]`, `mem_wdata`,
//        `mem_rdata`, `mem_resp_valid`): delegated to the internal 32 KiB buffer controller.
//        `mem_valid` holds with stable address/control/data until `mem_ready`; at most one read
//        in flight; `mem_resp_valid` may assert on the `mem_ready` cycle or later only while a
//        read is outstanding.
//   3. Latency / mode asymmetry:
//      - Reset state (both `reset` and `soft_reset`): `0xA468 = 0x08`, `0xA46A = 0xB0` (`dactrl = 7'h30`),
//        `att = 4'hF` (muted until `0xA466` written), `att_opna = 4'h0` (`docs/probes/XUNI-XE10-BOOTC.TXT`,
//        `docs/probes/XUNI-XE10-BOOTW.TXT`, `docs/probes/XAUD-XE10-decode.txt`,
//        `docs/probes/PCMVOL-steps-XE10.txt`, `docs/probes/PCMVOL2-steps-XE10-B1.txt`).
//      - `0xA466` status bits `[7:5]` (`{full, empty, overflow}`): a `0xA46C` write resets `stat_age`
//        to `0` and holds the pre-write flags across the format-dependent lag window (`90/300/510`
//        ns for `full`/`overflow` on 1/2/4-byte formats; `300` ns for `empty`;
//        `docs/probes/XUNI-XE10-PCMST.TXT`); once `stat_age` reaches the threshold, it saturates at
//        `8'hFF` and `stat_q` tracks live `{buf_full, buf_empty, ovf_seen}` every `clk` cycle thereafter
//        until the next `0xA46C` write. On `buf_rst` (`0xA468` bit 3 rising), `stat_age` loads `8'hFF`
//        and `stat_q` settles immediately to `3'b010` (`empty = 1`, `full = 0`, `overflow = 0`) with
//        zero lag, while also resetting FIFO pointers, `phase`, `ovf_seen`, and `hold_l`/`hold_r`.
//      - Word-granularity status, partial-frame drain, and under-run hold:
//        - In 16-bit formats (`!dactrl[6]`), `full` and `overflow` count 16-bit sample words: byte 32768
//          sets bit 7 (`full`), byte 32769 keeps bit 7 set with bit 5 clear, and byte 32770 sets bit 5
//          (`overflow`), cleared only by FIFO reset (`0xA468[3]` rising); bit 6 (`empty`) clears at byte 2
//          in 16-bit formats and byte 1 in 8-bit formats (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`,
//          `docs/probes/LNX-XE10-SND-PCMODD-decode.txt`, `docs/probes/LNX-XE10-SND-PCMST-decode.txt`).
//        - Partial 16-bit stereo frames (`count` of 2 or 3 bytes) play a whole frame from the ring and
//          drain `count` to `0` (`docs/probes/LNX-XE10-SND-PCMODD.TXT`,
//          `docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`).
//        - Under-run holds the last output stereo frame (`hold_l`/`hold_r`) rather than zeroing
//          (`docs/probes/XUNI-XE10-decode.txt`).
//      - Register write/mute/IRQ asymmetries:
//        - `0xA466` bit 4 is ignored (`docs/probes/PCMVOL-steps-XE10.txt`); select `101` updates `att`,
//          select `000` updates `att_opna` (`docs/probes/PCMVOL2-steps-XE10-B1.txt`), other selects ignored.
//        - `0xA46A` writes set the IRQ threshold (`fs_h`) when `0xA468[5] == 1`, or `dactrl` when
//          `0xA468[5] == 0 && 0xA468[7] == 0` (writes while playing are ignored;
//          `docs/probes/XUNI-XE10-PSTOP.TXT`, `docs/probes/LNX-XE10-SND-PCMUND-decode.txt`). Low nibble
//          `0xF` is accepted (bit 3 masks to `0`, reading back `0x87`; `docs/probes/XAUTO2-XE10-PCMK.TXT`).
//          `0xA46A` bit 0 mutes `snd_l`/`snd_r` while the FIFO continues draining
//          (`docs/probes/XAUTO2-XE10-AUDFMT.TXT`).
//        - `0xA468` bit 4 (`irq_pending`) latches while playing when `count` reaches/crosses `thr_m1` or
//          playback starts on it, and clears only on writing `0xA468` with bit 4 clear
//          (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`, `docs/probes/XAUTO2-XE10-PCMK.TXT`). `irq` is level-high
//          (`irq_pending && fifo[5]`) with a 1-cycle low bubble (`irq_bubble`) inserted whenever a new
//          `irq_set` fires while `irq` was already asserted, ensuring edge-triggered interrupt controllers
//          observe a fresh rising edge.
//   4. Packing / valid ranges:
//      - `reg_sel[2:0]`: `3'd1..3'd7` valid on writes (`3'd0` reserved); full 3-bit range accepted on
//        combinational `io_dout` reads: `3'd3` (`0xA466`) = `{stat_q[2:0], 4'b0000, phase[31]}`,
//        `3'd4` (`0xA468`) = `{fifo[7:5], irq_pending && fifo[5], fifo[3:0]}`,
//        `3'd5` (`0xA46A`) = `{1'b1, dactrl[6:0]}` (bit 3 always `0`; `docs/probes/XAUTO2-XE10-PCMK.TXT`),
//        `3'd6` (`0xA46C`) = `8'hEE` (`docs/probes/XE10T-XE10-AUDIT.TXT`),
//        and `3'd0`/`3'd1`/`3'd2`/`3'd7` = `8'hFF`.
//      - `snd_l`, `snd_r`: signed 16-bit held PCM samples (`0` when stopped or muted via `dactrl[0]`).
//      - `snd_att[3:0]`, `snd_att_opna[3:0]`: 4-bit attenuation codes (`0xA466` selects `101`/`000`;
//        reset to `4'hF` / `4'h0`).
//      - `snd_phase[14:0]`: `phase[31:17]` — `[14:12]` is the 8x oversampling branch index `0..7`,
//        `[11:0]` is the Q12 fractional position within that 1/8 sample interval (`phase[31]` also
//        appears on `0xA466[0]`).
//      - `dbg_count[15:0]`: 16-bit wrapped FIFO byte count `0..65535` (physical occupancy `0..32768`,
//        continuing past full on overflow before wrapping at `65536`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pcm86 #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        soft_reset,

    input  wire  [2:0] reg_sel,
    input  wire        io_wr,
    input  wire  [7:0] io_din,
    output reg   [7:0] io_dout,
    output wire        io_wr_wait,

    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,
    output wire        [3:0]  snd_att,
    output wire        [3:0]  snd_att_opna,
    // Fraction of a sample period.
    output wire        [14:0] snd_phase,

    output wire        irq,

    output wire [15:0] dbg_count,

    output wire        mem_valid,
    input  wire        mem_ready,
    output wire        mem_write,
    output wire [14:0] mem_addr,
    output wire  [7:0] mem_wdata,
    input  wire  [7:0] mem_rdata,
    input  wire        mem_resp_valid
);

  localparam [2:0] REG_SPARE0 = 3'd1; // 0xA462
  localparam [2:0] REG_SPARE1 = 3'd2; // 0xA464
  localparam [2:0] REG_VOLUME = 3'd3; // 0xA466
  localparam [2:0] REG_FIFO   = 3'd4; // 0xA468
  localparam [2:0] REG_DAC    = 3'd5; // 0xA46A
  localparam [2:0] REG_DATA   = 3'd6; // 0xA46C
  localparam [2:0] REG_SPARE2 = 3'd7; // 0xA46E

  wire wr_vol  = io_wr && (reg_sel == REG_VOLUME);
  wire wr_fifo = io_wr && (reg_sel == REG_FIFO);
  wire wr_dac  = io_wr && (reg_sel == REG_DAC);
  wire wr_data = io_wr && !buf_wr_wait && (reg_sel == REG_DATA);

  // A rising bit 3 resets the buffer (NP2kai cbus/pcm86io.c:65 `xchgbit = g_pcm86.fifo ^ val`, :69 `if (val & 8)`).
  wire buf_rst = wr_fifo && io_din[3] && !fifo[3];

  wire buf_wr_wait;
  // Data-port write-FIFO backpressure; caller gates onto the shared bus wait when selecting REG_DATA.
  assign io_wr_wait = buf_wr_wait;

  // Safe fallbacks prevent divide-by-zero / 8-bit truncation before elaboration guards fire.
  localparam integer SAFE_SYS_CLOCK_HZ = (SYS_CLOCK_HZ > 352_800) ? SYS_CLOCK_HZ : 50_000_000;
  localparam integer LAG_F1_RAW = ((SAFE_SYS_CLOCK_HZ / 1000) *  90 + 500_000) / 1_000_000;
  localparam integer LAG_F2_RAW = ((SAFE_SYS_CLOCK_HZ / 1000) * 300 + 500_000) / 1_000_000;
  localparam integer LAG_F4_RAW = ((SAFE_SYS_CLOCK_HZ / 1000) * 510 + 500_000) / 1_000_000;
  localparam integer LAG_E_RAW  = ((SAFE_SYS_CLOCK_HZ / 1000) * 300 + 500_000) / 1_000_000;

  generate
    if (SYS_CLOCK_HZ <= 352_800) begin : g_bad_sysclk
      pc9821_pcm86_requires_sys_clock_hz_gt_352800 u_err ();
    end
    if (LAG_F4_RAW >= 255) begin : g_bad_lag
      pc9821_pcm86_requires_lag_f4_lt_255 u_err ();
    end
  endgenerate

  // Phase increment = 2^32 * rate_hz / SYS_CLOCK_HZ = 2^29 * (8 * rate_hz) / SYS_CLOCK_HZ,
  // where 536_870_912 = 2^29 and the constants match NP2kai's 8x rate table (pcm86rate8, idx 6 = 44100).
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  localparam [31:0] STEP0 = (64'd536_870_912 * 64'd352800) / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP1 = (64'd536_870_912 * 64'd264600) / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP2 = (64'd536_870_912 * 64'd176400) / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP3 = (64'd536_870_912 * 64'd132300) / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP4 = (64'd536_870_912 * 64'd88200)  / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP5 = (64'd536_870_912 * 64'd66150)  / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP6 = (64'd536_870_912 * 64'd44100)  / SAFE_SYS_CLOCK_HZ;
  localparam [31:0] STEP7 = (64'd536_870_912 * 64'd33075)  / SAFE_SYS_CLOCK_HZ;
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
  localparam integer LAG_F1  = (LAG_F1_RAW < 255) ? LAG_F1_RAW : 254;
  localparam integer LAG_F2  = (LAG_F2_RAW < 255) ? LAG_F2_RAW : 254;
  localparam integer LAG_F4  = (LAG_F4_RAW < 255) ? LAG_F4_RAW : 254;
  localparam integer LAG_E   = (LAG_E_RAW  < 255) ? LAG_E_RAW  : 254;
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

  wire buf_rd_busy;
  wire rd_req = (dstate == D_REQ) && !buf_rd_busy;
  wire rd_valid;

  assign dbg_count = count;

  pc9821_pcm86_buf u_buf (
      .clk(clk), .reset(reset), .soft_reset(soft_reset),
      .wr_en(wr_data && !soft_reset), .wr_addr(wrptr), .wr_data(io_din), .wr_wait(buf_wr_wait),
      .rd_req(rd_req && !soft_reset), .rd_flush(wr_fifo && buf_rst), .rd_addr(rd_addr), .rd_data(rd_q), .rd_valid(rd_valid),
      .rd_busy(buf_rd_busy),
      .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
      .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
      .mem_resp_valid(mem_resp_valid)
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
    case (reg_sel)
      REG_VOLUME: io_dout = {stat_q, 4'b0000, phase_bit};
      // Gated by the enable (NP2kai pcm86_ia468).
      REG_FIFO:   io_dout = {fifo[7:5], irq_query, fifo[3:0]};
      // Bit 7 reads 1, bit 3 reads 0 (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB).
      REG_DAC:    io_dout = {1'b1, dactrl};
      // docs/probes/XE10T-XE10-AUDIT.TXT; 0xA46C reads EE there, 00 in NP2kai.
      REG_SPARE0, REG_SPARE1, REG_SPARE2: io_dout = 8'hFF;
      REG_DATA:   io_dout = 8'hEE;
      default:    io_dout = 8'hFF;
    endcase
  end

  always @(posedge clk) begin
    if (reset || soft_reset) begin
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
      phase      <= buf_rst ? 32'd0 : phase_sum[31:0];

      // Bit 4 has no effect (docs/probes/PCMVOL-steps-XE10.txt, B0/B8).
      if (wr_vol && (io_din[7:5] == 3'b101))
        att <= io_din[3:0];
      // Select 000 attenuates the YM2608, FM and SSG alike; 001-100, 110 and 111 nothing
      // (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt).
      if (wr_vol && (io_din[7:5] == 3'b000))
        att_opna <= io_din[3:0];

      if (wr_fifo) begin
        if (buf_rst) begin
          hold_l  <= 16'sd0;
          hold_r  <= 16'sd0;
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

      wrptr <= buf_rst ? 15'd0 : wr_take ? (wrptr + 15'd1) : wrptr;
      count <= buf_rst ? 16'd0 : (drain_done || wr_take) ? (cnt_base + (wr_take ? 16'd1 : 16'd0)) : count;

      ovf_seen <= !buf_rst && (ovf_seen || (wr_take && cnt_base[15] && !(word16 && cnt_base[14:0] == 15'd0)));

      stat_age <= wr_take ? 8'd0 :
                  buf_rst ? 8'hFF :
                  (stat_age != 8'hFF) ? (stat_age + 8'd1) : stat_age;
      stat_q   <= buf_rst ? 3'b010 : {
                    (stat_age >= lag_full) ? buf_full  : (wr_take ? buf_full  : stat_q[2]),
                    (stat_age >= 8'(LAG_E)) ? buf_empty : (wr_take ? buf_empty : stat_q[1]),
                    (stat_age >= lag_full) ? ovf_seen  : (wr_take ? ovf_seen  : stat_q[0])
                  };

      if (buf_rst) begin
        dstate <= D_IDLE;
      end else case (dstate)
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
        D_REQ: if (!buf_rd_busy) dstate <= D_WAIT;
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

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && io_wr && (reg_sel == 3'd0))
      $fatal(1, "pc9821_pcm86: io_wr at reserved reg_sel 3'd0");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
