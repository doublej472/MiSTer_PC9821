// The graphics GDC: its command FIFO, the display address walk, and the WRITE and figure draw engine.
// Bare GDCxxx names refer to Xe10 2.5 MHz hardware conformance captures.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk_sys, active-low synchronous rst_n_sys (resets all
//    registers, FIFO, draw FSM, and mem_valid=0). SYS_CLOCK_HZ must be > 0 (guarded at elaboration);
//    WRITE_PACE_NS and FIG_PACE_NS select draw pacing in ns (0 = unpaced; non-zero requires > 1 clk_sys).
//    pixel_ce scopes ONLY unpaced figure stepping (FIG_PACE_NS == 0, every 14 pixel_ce pulses);
//    display-walk advancement follows vline changes directly, independent of pixel_ce.
// 2. Handshake:
//    - IO port (io_wr/io_rd/io_addr/io_din/io_dout): 1-cycle strobes on 0xA0 (status read / param write)
//      and 0xA2 (read-back pop / command write); io_rd and io_wr are mutually exclusive (enforced by
//      sim-only $fatal). io_dout is combinational from io_addr (0xA0 = live status, 0xA2 = registered
//      pop latch gdc2_snd_q, else 0xFF); every clk_sys cycle with io_rd && (io_addr == 8'hA2) pops one
//      byte into gdc2_snd_q for the next cycle (bus callers must pulse io_rd for 1 clk_sys per CPU read
//      rather than holding it across wait states; back-to-back single-cycle reads pop 1 byte/clk).
//    - Memory port (mem_*): split-read / posted-write initiator. Holds mem_valid and all request fields
//      stable until mem_ready=1. Posted writes (mem_write=1) complete on mem_ready with no mem_resp;
//      reads (mem_write=0) deassert mem_valid after mem_ready and wait for a single 1-cycle mem_resp
//      carrying mem_rdata (at most 1 read in flight).
// 3. Latency & mode asymmetry:
//    - Display walk (gfx_line_addr, gfx_walk_page) runs SCANOUT_LINE_LATENCY (2) lines ahead of vline
//      and atomically snapshots SCROLL/PITCH/SYNC/LR/gdc_5m at w_start (vline == vtotal - 2).
//      gfx_win_off and gfx_grph_on compare LIVE vline against the snapshotted vertical window (2-line
//      skew relative to prefetched gfx_line_addr).
//    - Planar (pegc_256=0) walks 4 partitions with CSRFORM line repeat; packed (pegc_256=1) walks
//      partitions 1..2 with no line repeat and PITCH stride doubled when !gdc_5m.
//    - EGC route (egc_mem_gate) is latched per draw/figure start; GRCG route (grcg_cg_gate) is sampled
//      per memory unit (`docs/probes/XAUTO2-XE10-GDCRUN.TXT`). When both mem_route_egc and
//      mem_route_grcg are asserted, EGC takes priority over GRCG downstream.
//    - Xe10 draw pacing, status & readback quirks: nominal 2.5 MHz draw pace is 1.40 us/word and
//      1.40 us/dot (`docs/probes/gdc-conformance/xe10-2.5MHz/GDCTIME.CSV`). `GCHRD` delays its first
//      dot and `DRAWING` bit by 2.24 us (`docs/probes/XAUTO2-XE10-GDCRUN.TXT`), whereas `FIGD` raises
//      `DRAWING` immediately (`docs/probes/gdc-conformance/xe10-2.5MHz/GDCFIFO.CSV`). `0xA0` reads
//      `0x04` idle / `0x0C` drawing (bit 0 = data ready, bit 2 = FIFO empty, bit 3 = DRAWING;
//      `docs/probes/RDBACK.TXT`, `docs/probes/gdc-conformance/xe10-2.5MHz/GDCFIFO.CSV`); `0xA2` reads
//      `0xFF` when empty (`docs/probes/PROBE.TXT`). `LPEN` (`0xC0`) returns 3 bytes `00 00 F0`
//      (`docs/probes/XUNI-XE10-GDCM.TXT`); `CSRR` (`0xE0`) returns `{EAD[7:0], EAD[15:8],
//      4'hF|EAD[19:16], MASK[7:0], MASK[15:8]}`.
//    - Xe10 command & geometry rules:
//      - `RDAT` (`0xA0`/`0xB0`/`0xB8`) reads `DC` words (DC=0 reads nothing), updates active drawing
//        mode (`MOD` in `gdc2_wcmd[1:0]`), and aborts unread data on any new command/write leaving the
//        cursor past the last word read (`docs/probes/KIT14-XE10-RDAT.TXT`,
//        `docs/probes/LNX-XE10-CONF_GDCRDX.TXT`, `docs/probes/gdc-conformance/xe10-2.5MHz/GDCRDAT.CSV`).
//      - `WDAT`/`FIGD` `CLEAR` (ROP 2) through GRCG RMW writes no bits (`docs/probes/KIT14-XE10-GGRCG.TXT`,
//        `docs/probes/KIT15-XE10-GGRCG2.TXT`); byte-width `WDAT` places its byte in the named half under
//        the full `MASK` (and without `WG`, bit 0 paints all masked bits; `docs/probes/LNX-XE10-CONF_GDCWDAT.TXT`,
//        `docs/probes/LNX-XE10-CONF_GDCWG.TXT`).
//      - `CSRW` byte 2 bit 2 loads `EAD[18]` (`docs/probes/XAUTO2-XE10-GDCRUN.TXT`) and bit 3 sets `WG`
//        (forcing `MASK=0x0001` regardless of `dAD`; `docs/probes/KIT14-XE10-CSRWG.TXT`,
//        `docs/probes/KIT15-XE10-CSRWG2.TXT`); during figures with `WG=1`, x-step advances `EAD` by 1
//        word while preserving `MASK`.
//      - `RESET` (`0x00`/`0x01`/`0x09`) executes ahead of the FIFO, ends any active draw leaving the
//        cursor 1 dot past the last written, preserves `EAD`/`MASK`, clears the FIFO, and (`0x00`/`0x01`)
//        blanks display (`docs/probes/KIT14-XE10-GRST.TXT`); parameter byte 1 (`C/R`) of `RESET`/`SYNC`
//        loads draw pitch `gdc2_dpitch` (`docs/probes/LNX-XE10-GDCGC.TXT`).
//      - `PITCH` y-step is halved by `DGD` identically at 2.5 MHz and 5 MHz
//        (`docs/probes/LNX-XE10-GDCPITCH.TXT`). Raw `FIGS`: `FIGD` with `GC` alone runs 1 GC line
//        (`docs/probes/LNX-XE10-GDCGC.TXT`); `RAW_RECT` runs `DC+1` sides (`D`, then `DM` on odd / `D2`
//        on even remaining sides); `RAW_ARC` uses `D1` as sent and `D2=2*D`
//        (`docs/probes/LNX-XE10-GDCRAW.TXT`, `docs/probes/KIT1-XE10-GDCFIG.BIN`).
// 4. Packing & valid ranges:
//    - vline must stay in 0..VLINE_MAX (1021) and advance monotonically by 1 per raster line (wrapping
//      at vtotal -> 0 so vline[0] parity flips each line and odd-vtotal wrap to 0 is caught by w_nz).
//      vtotal must be >= SCANOUT_LINE_LATENCY (2) during active scanout (or both vtotal==0 and vline==0
//      when display walk is unused); both bounds are checked by sim-only $fatal.
//    - mem_plane = EAD[15:14] - 2'd1 (wraps 2'b00->2'd3 [E], 2'b01->2'd0 [B], 2'b10->2'd1 [R], 2'b11->2'd2 [G]);
//      mem_offset = {EAD[13:0], 1'b0} (bit 0 always 0; bit 1 is unmasked EAD[0] matching 16-bit lane
//      select mem_be = EAD[0] ? 4'b1100 : 4'b0011).
//    - Raw GVRAM word ordering on mem_din/mem_rdata is bit-reversed per byte relative to GDC bit 0 =
//      leftmost pixel (rev16); RDAT returns GDC-ordered bytes on 0xA2.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_gdc2 #(
    parameter integer SYS_CLOCK_HZ = 0,
    // Draw pacing; 0 = none. The Xe10's 2.5 MHz GDC takes 1.40 us per word and per dot (GDCTIME.CSV WDAT_N0001/N0257,
    // LINE_N1025/N2049).
    parameter integer WRITE_PACE_NS = 0,
    parameter integer FIG_PACE_NS = 0
) (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire pixel_ce,

    input  wire       io_wr,
    // One byte per CPU read (NP2kai gdc_ia2, io/gdc.c:813-820).
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,

    // Valid range: 0..VLINE_MAX (1021), monotonic +1 per line with wrap at vtotal >= SCANOUT_LINE_LATENCY (2).
    input wire [9:0]  vline,
    input wire [9:0]  vtotal,
    // NP2kai dispsync_renewalvertical.
    input wire [5:0]  m_vbp,
    input wire        display_page,
    input wire        pegc_256,
    // The packed walk steps PITCH words at 5 MHz and twice that at 2.5 MHz (NP2kai vram/makegrex.c:287-291).
    input wire        gdc_5m,
    input wire        stat_blank,
    input wire        stat_vsync,

    output wire [15:0] gfx_line_addr,
    // The packed page (NP2kai vram/makegrex.c:204, :247; MAME pc9821.cpp:112).
    output wire        gfx_walk_page,
    output wire        gfx_disp,
    output wire        gfx_win_off,
    // NP2kai's graphics window is grph_vbp to grphymax; MAME has none.
    output wire        gfx_grph_on,

    // The EGC route is latched per draw (NP2kai io/gdc_pset.c:117-137), the GRCG's per unit: an off write stops it
    // mid-draw (docs/probes/XAUTO2-XE10-GDCRUN.TXT:272-275 GCH_D104US).
    input  wire        egc_mem_gate,
    input  wire        grcg_cg_gate,
    // NP2kai gdcs.access.
    input  wire        access_page,
    output reg         mem_valid,
    input  wire        mem_ready,
    output reg         mem_write,
    output reg         mem_route_egc,
    output reg         mem_route_grcg,
    output reg         mem_page,
    output reg  [1:0]  mem_plane,
    output reg  [14:0] mem_offset,
    output reg  [31:0] mem_din,
    output reg  [3:0]  mem_be,
    input  wire        mem_resp,
    input  wire [31:0] mem_rdata
);

  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
    pc9821_gdc2_requires_positive_sys_clock_hz u_err ();
  end endgenerate

  // Declared vline / vtotal bounds: vline + SCANOUT_LINE_LATENCY stays inside 10-bit v_oline_next.
  localparam [9:0] SCANOUT_LINE_LATENCY = 10'd2;
  localparam [9:0] VLINE_MAX            = 10'd1023 - SCANOUT_LINE_LATENCY;

  // SCROLL: four partitions of 4 bytes, walked in turn in planar mode (NP2kai io/gdc_cmd.tbl row 0x70, makegrph).
  reg [7:0] gdc2_scr[0:15];
  reg [3:0] gdc2_ptr;
  reg [4:0] gdc2_left;
  // CSRFORM's line repeat, less 1. The BIOS sends that one byte (BANK6@0x787e-0x788c).
  reg [4:0] gdc2_lr;
  // One display flag: 0x0D/0x6B set it, 0x0C/0x05 clear it, 0x0F/0x0E load bit 0 (NP2kai io/gdc.c:268).
  reg       gdc2_grph_start;
  // SYNC bytes 6 and 7 (AL, VBP) set the vertical window (NP2kai vram/dispsync.c). Power-on `90 65` is the firmware's
  // block.
  reg [9:0] gdc2_sal;
  reg [5:0] gdc2_svbp;
  reg       gdc2_sync_pend;
  reg [2:0] gdc2_sync_cnt;

  reg [7:0] gdc2_csrw[0:2];
  // WG is CSRW byte 2 bit 3 alone; a walk through EAD bit 19 moves CSRR's bit but not WG
  // (docs/probes/KIT14-XE10-CSRWG.TXT:70 `W1_00_D6_W C02 lo=0000000000000000 hi=000000000000C33C`).
  reg       gdc2_wg;
  // VECTW takes 11 bytes, MASK 2, PITCH 1 (NP2kai io/gdc_cmd.tbl rows 0x4c, 0x4a, 0x47).
  localparam [2:0] RCV_NONE = 3'd0, RCV_CSRW = 3'd1, RCV_CSRFORM = 3'd2,
                   RCV_VECTW = 3'd3, RCV_CODE = 3'd4, RCV_MASK = 3'd5,
                   RCV_ZOOM = 3'd6, RCV_PITCH = 3'd7;
  reg [3:0] gdc2_recv_left;
  // NP2kai gdc_biosreset, io/gdc.c:1107.
  reg [7:0] gdc2_pitch;
  reg [7:0] gdc2_dpitch;   // the draw's pitch
  reg [2:0] gdc2_recv_tgt;
  reg [3:0] gdc2_recv_ptr;
  // Read-back: CSRR 5 bytes, LPEN 3, replaced by any command (NP2kai gdc_cmd.tbl, io/gdc.c:327).
  reg       gdc2_snd_c0;
  reg [2:0] gdc2_snd_cnt;
  reg [2:0] gdc2_snd_ptr;
  reg [7:0] gdc2_snd_q;

  // WRITE commands are `(cmd & 0x60) == 0x20` and run after the last data byte if `(cmd & 0xe4) == 0x20` (NP2kai
  // gdc_work).
  reg [7:0] gdc2_wcmd;
  reg [7:0] gdc2_code[0:1];
  reg [7:0] gdc2_vect[0:10];
  reg [7:0] gdc2_mask[0:1];

  // CSRW bits 15:14 select plane E, B, R, G (NP2kai gdcplaneseg[], io/gdc_sub.c).
  localparam [3:0] D_IDLE = 4'd0, D_RD = 4'd1, D_RDW = 4'd2,
                   D_WR = 4'd3, D_NEXT = 4'd4,
                   D_FSTEP = 4'd5, D_FADV = 4'd6,
                   D_WPACE = 4'd7, D_RHOLD = 4'd8;
  reg [3:0]  d_state;
  reg [13:0] d_left;
  reg [19:0] d_waddr;
  reg  [1:0] d_rop;
  reg        d_gd;
  reg  [2:0] d_ope;
  reg [15:0] d_color;
  reg [15:0] d_mask;
  reg        d_route_egc;
  reg        pend_egc, pend_page;
  reg        pend_valid;

  // RDAT (A0, B0, B8) reads DC words, not DC + 1, along the WRITE walk: one dot along DIR, the mask rotating and EAD
  // stepping on its wrap; DC 0 reads nothing. A word's bytes are in the GDC's bit order, A0 giving the low byte then
  // the high, B0 the low only, B8 the high only (docs/probes/KIT14-XE10-RDAT.TXT; LNX-XE10-CONF_GDCRDX.TXT
  // X0_DC02_D3 `0c 8c e9 69`, CSRR `b2 87 f0 ff ff`). Data stays ready between the bytes of a long read
  // (X0_DC17_D0, 34 bytes): the walk fetches into a 4-byte queue while it has room for a word.
  reg        rd_pend;
  reg        d_rdat;
  reg  [1:0] rd_type;
  reg [31:0] rd_buf;
  reg  [2:0] rd_cnt;

  // Figures follow the capture (GDCDRAW, GDCGCHR, GDCROP) and MAME upd7220.cpp; where it is silent NP2kai, then the
  // uPD7220 datasheet. NP2kai's lines ignore D and D2, which GDCDRAW RAW_DDA_00/01 refutes.
  localparam [3:0] FIG_PACE = 4'd13;
  localparam [2:0] T_DOT = 3'd0, T_LINE = 3'd1, T_ARC = 3'd2, T_RECT = 3'd3, T_CHAR = 3'd4;
  reg        fig_pend;
  reg        fig_gc;
  // A GCHRD's first dot and its DRAWING bit come 2.24 us after the command
  // (docs/probes/XAUTO2-XE10-GDCRUN.TXT:261-293 GCH_D0, GCH_IDLE, counted in port accesses of
  // docs/probes/XE10T-XE10.TXT:312, :396). A FIGD's bit rises at once (GDCFIFO.CSV DRAW_BURST).
  localparam longint SYS_CLK_SAFE  = (SYS_CLOCK_HZ > 0) ? longint'(SYS_CLOCK_HZ) : 64'd1;
  localparam integer GCH_START_NS  = 2240;
  localparam longint GCH_START_RAW = (longint'(GCH_START_NS) * SYS_CLK_SAFE + 64'd999_999_999) / 64'd1_000_000_000;
  localparam integer GCH_START_W   = (GCH_START_RAW > 0) ? $clog2(GCH_START_RAW + 1) : 1;
  localparam [GCH_START_W-1:0] GCH_START_CYC = GCH_START_W'(GCH_START_RAW);
  reg  [GCH_START_W-1:0] f_wait;
  wire       f_wait_done = (f_wait == '0);
  reg        d_fig;
  reg        d_wgf;      // the figure started with WG set
  reg  [2:0] f_type;
  reg        f_slant;
  reg [13:0] f_d;
  reg [13:0] f_d1;
  reg [13:0] f_d2;
  reg [13:0] f_dm;
  reg        f_sstart;
  reg  [3:0] f_zd, f_zdc;
  reg  [2:0] f_row;
  reg        f_par;
  reg  [3:0] f_pace;
  // Magnification less 1 (NP2kai gdc_cmd.tbl row 0x46).
  reg  [3:0] gdc2_zoom;

  // The 16-entry command FIFO (uPD7220): status reads 0x0C throughout a draw (GDCFIFO DRAW_BURST).
  (* ramstyle = "M10K" *) reg [8:0] cf_mem [0:15];
  reg  [8:0] cf_q;
  reg  [3:0] cf_wp, cf_rp;
  reg  [4:0] cf_cnt;
  reg        cf_pop_v;

  // Bit 0 of a GDC word is the leftmost pixel (GDCCURS.CSV `MASK_0001 ... expected-cpu=0080`); NP2kai stores it
  // unreversed.
  function automatic [7:0] rev8(input [7:0] b);
    begin
      rev8 = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    end
  endfunction
  function automatic [15:0] rev16(input [15:0] w);
    begin
      rev16 = {rev8(w[15:8]), rev8(w[7:0])};
    end
  endfunction

  // Word operations as WDAT_WORD `W_2_FFFF_0001_A55A` -> 5AA5 shows; NP2kai's clear differs.
  function automatic [15:0] gdc_rop16(input [1:0] op, input [15:0] old,
                                      input [15:0] col, input [15:0] msk);
    reg [15:0] paint;
    begin
      paint = col & msk;
      case (op)
        2'd0:    gdc_rop16 = (old & ~msk) | paint;
        2'd1:    gdc_rop16 = old ^ paint;
        2'd2:    gdc_rop16 = old & ~paint;
        default: gdc_rop16 = old | paint;
      endcase
    end
  endfunction

  // RESET runs at the port, ahead of the FIFO: it ends a draw (GDCRESET.CSV RESET_DURING_DRAW), keeps EAD and MASK
  // (docs/probes/KIT14-XE10-GRST.TXT:31 `R09_IDLE csrr0=2341F00FF0`), clears the FIFO, and 00 and 01 blank the display
  // (MAME upd7220.cpp:1214-1236).
  reg        d_kill;
  wire       rst_cmd_w = io_wr && (io_addr == 8'hA2) &&
                         ((io_din == 8'h00) || (io_din == 8'h01) || (io_din == 8'h09));
  wire cf_hold_w = fig_pend || d_fig || pend_valid || rd_pend || (d_state != D_IDLE) || d_kill;
  wire cf_busy_w = (cf_cnt != 5'd0) || cf_pop_v;
  wire wr_gdc_w  = io_wr && ((io_addr == 8'hA0) || (io_addr == 8'hA2)) && !rst_cmd_w;
  wire byp_w     = wr_gdc_w && !cf_hold_w && !cf_busy_w;
  wire cf_push_w = wr_gdc_w && !byp_w && (cf_cnt != 5'd16);
  wire cf_pop_w  = !cf_hold_w && (cf_cnt != 5'd0) && !cf_pop_v && !rst_cmd_w;
  wire cf_take_w = cf_pop_v && !(io_rd && (io_addr == 8'hA2)) && !rst_cmd_w;
  wire       p_cmd = byp_w ? (io_addr == 8'hA2) : (cf_take_w && cf_q[8]);
  wire       p_par = byp_w ? (io_addr == 8'hA0) : (cf_take_w && !cf_q[8]);
  wire [7:0] p_din = byp_w ? io_din : cf_q[7:0];

  wire draw_fire_w = p_par && !gdc2_sync_pend &&
                     (gdc2_recv_tgt == RCV_CODE) && (gdc2_recv_left == 4'd1) &&
                     ((gdc2_wcmd & 8'hE4) == 8'h20);
  // Type 1 (A8) is invalid (uPD7220 datasheet; MAME upd7220.cpp rdat()).
  wire rdat_cmd_w = p_cmd && ((p_din & 8'hE4) == 8'hA0) && (p_din[4:3] != 2'b01);
  wire rd_start_w = rd_pend && (d_state == D_IDLE) && !rst_cmd_w;
  // A byte written while RDAT walks ends it after the GVRAM access in flight; the cursor stays past the last word
  // read (docs/probes/gdc-conformance/xe10-2.5MHz/GDCRDAT.CSV RDAT_ABORT `new-command-aborts-unread-data`).
  wire rd_abort_w = d_rdat && !d_kill && wr_gdc_w;

  // Width: NP2kai gdcsub_write `switch(gdc.s.cmd & 0x18)`. WG is CSRW byte 2 bit 3 (GDCWG rows; BANK4@0xFA73D writes
  // 0x08).
  // CSRR: EAD low, EAD high, 0xF0 | WG | EAD[18:16], MASK (GDCCURS.CSV raw_curd `00-00-F0-01-00`, GDCWG.CSV
  // `28-88-F8-FF-FF`, GDCADDR `BND_3FFFF_D2`). NP2kai answers its CSRW bytes. LPEN: 00 00 F0
  // (docs/probes/XUNI-XE10-GDCM.TXT:26-40).
  reg  [7:0] gdc2_snd_w;
  always @* begin
    case (gdc2_snd_ptr)
      3'd0:    gdc2_snd_w = gdc2_snd_c0 ? 8'h00 : gdc2_csrw[0];
      3'd1:    gdc2_snd_w = gdc2_snd_c0 ? 8'h00 : gdc2_csrw[1];
      3'd2:    gdc2_snd_w = gdc2_snd_c0 ? 8'hF0 : {4'hF, gdc2_csrw[2][3:0]};
      3'd3:    gdc2_snd_w = gdc2_mask[0];
      default: gdc2_snd_w = gdc2_mask[1];
    endcase
  end
  wire  [3:0] pend_wctl  = {gdc2_wcmd[4:3], gdc2_wcmd[1:0]};
  wire        pend_wg    = gdc2_wg;
  wire  [7:0] pend_code0 = gdc2_code[0];
  wire  [7:0] pend_code1 = gdc2_code[1];
  wire  [7:0] pend_csrw0 = gdc2_csrw[0];
  wire  [7:0] pend_csrw1 = gdc2_csrw[1];
  wire  [3:0] pend_csrw2 = gdc2_csrw[2][3:0];
  wire  [7:0] pend_mask0 = gdc2_mask[0];
  wire  [7:0] pend_mask1 = gdc2_mask[1];
  wire  [2:0] pend_dir   = gdc2_vect[0][2:0];
  wire  [7:0] pend_vect1 = gdc2_vect[1];
  wire  [6:0] pend_vect2 = gdc2_vect[2][6:0];
  // A byte WDAT puts its byte in the named half of the data word and writes under the whole MASK, which it leaves as
  // it was; without WG the data word's bit 0 paints every masked bit, so a high byte paints 0
  // (docs/probes/LNX-XE10-CONF_GDCWDAT.TXT B2_R0_O0000_S01_MA55A `00 00 5a a5`, B3_R0_O0000_S01_MFFFF `00 00 00 00`;
  // LNX-XE10-CONF_GDCWG.TXT WGB_W1_X3_S96 `00 00 00 69`, CSRR `28 88 f8 ff ff`).
  wire [15:0] pend_data_w = (pend_wctl[3:2] == 2'b00) ? {pend_code1, pend_code0} :
                            (pend_wctl[3:2] == 2'b11) ? {pend_code0, 8'h00} :
                            {8'h00, pend_code0};
  // A CLEAR WDAT through the GRCG writes no bit, as a CLEAR figure (docs/probes/KIT15-XE10-GGRCG2.TXT:47
  // `W_C0_CLR st=04 ip=4 to=0 B=A55A.A55A.A55A.A55A`).
  wire        pend_grcg_clr_w = (pend_wctl[1:0] == 2'd2) && grcg_cg_gate && !pend_egc;
  wire [15:0] pend_raw_col_w  = pend_wg ? pend_data_w : {16{pend_data_w[0]}};
  wire [15:0] pend_col_w      = pend_grcg_clr_w ? 16'h0000 : pend_raw_col_w;
  wire [15:0] pend_msk_w = {pend_mask1, pend_mask0};
  wire        pend_plain_w = !pend_egc && !grcg_cg_gate;
  wire        pend_need_rd_w = pend_plain_w &&
                               !((pend_wctl[1:0] == 2'd00) && (pend_msk_w == 16'hFFFF));
  wire  [3:0] pend_be_w = pend_csrw0[0] ? 4'b1100 : 4'b0011;
  wire [31:0] pend_din_w = pend_csrw0[0] ? {rev16(pend_col_w & pend_msk_w), 16'h0000}
                                         : {16'h0000, rev16(pend_col_w & pend_msk_w)};

  wire d_plain_w = !d_route_egc && !grcg_cg_gate;
  wire d_need_rd_w = d_plain_w && !((d_rop == 2'd00) && (d_mask == 16'hFFFF));
  // MAME get_pattern; FIGD_ROP rows. A CLEAR figure through the GRCG writes no bit: RMW leaves every plane
  // (docs/probes/KIT14-XE10-GGRCG.TXT:41 `L_C0_CLR st=04 ip=65 to=0 B=A55A.A55A.A55A.A55A`).
  wire        d_grcg_clr_w = (d_rop == 2'd2) && grcg_cg_gate && !d_route_egc;
  wire [15:0] d_col_w = d_fig ? {16{d_color[0] && !d_grcg_clr_w}} : (d_grcg_clr_w ? 16'h0000 : d_color);
  wire [3:0]  d_be_w = d_waddr[0] ? 4'b1100 : 4'b0011;
  wire [31:0] d_din_w = d_waddr[0] ? {rev16(d_col_w & d_mask), 16'h0000}
                                   : {16'h0000, rev16(d_col_w & d_mask)};
  wire [15:0] d_rd_i = rev16(d_waddr[0] ? mem_rdata[31:16] : mem_rdata[15:0]);
  wire        rd_pop_w  = io_rd && (io_addr == 8'hA2) && (gdc2_snd_cnt == 3'd0) && (rd_cnt != 3'd0);
  wire        rd_push_w = d_rdat && !d_kill && (d_state == D_RDW) && mem_resp;
  wire        rd_room_w = (rd_type == 2'b00) ? (rd_cnt <= 3'd2) : (rd_cnt <= 3'd3);
  wire [31:0] rd_buf_p_w = rd_pop_w ? {8'h00, rd_buf[31:8]} : rd_buf;
  wire  [2:0] rd_cnt_p_w = rd_cnt - {2'd0, rd_pop_w};
  wire [31:0] rd_new_w  = (rd_type == 2'b00) ? {16'h0000, d_rd_i} :
                          (rd_type == 2'b11) ? {24'h000000, d_rd_i[15:8]} : {24'h000000, d_rd_i[7:0]};
  wire [15:0] d_res_i = gdc_rop16(d_rop, d_rd_i, d_col_w, d_mask);
  wire [31:0] d_din_merge_w = d_waddr[0] ? {rev16(d_res_i), 16'h0000}
                                         : {16'h0000, rev16(d_res_i)};
  wire d_load_w = pend_valid && (d_state == D_IDLE) && !rst_cmd_w;

  // Partition fields: NP2kai vram/makegrph.c grphput_*.
  wire [15:0] g_start_w [0:3];
  wire [9:0]  g_lines_w [0:3];
  wire [3:0]  g_im_w;
  genvar gp;
  generate for (gp = 0; gp < 4; gp = gp + 1) begin : g_part
    assign g_start_w[gp] = {gdc2_scr[4*gp+1][6:0], gdc2_scr[4*gp], 1'b0};
    assign g_lines_w[gp] = {gdc2_scr[4*gp+3][5:0], gdc2_scr[4*gp+2][7:4]};
    assign g_im_w[gp]    = gdc2_scr[4*gp+3][6];
  end endgenerate

  // A WRITE unit steps one dot in the VECTW direction, and an x step rotates the mask (WDAT_STEP, GDCWDAT.CSV
  // STEP_DC15_D2, GDCADDR.CSV BND_04000_D2); NP2kai adds 2 to the address.
  wire  [2:0] f_eff_w;
  wire  [2:0] adv_dir_w = d_fig ? f_eff_w : d_ope;
  // A RESET leaves the cursor one dot past the last one written (docs/probes/KIT14-XE10-GRST.TXT:27 `csrr=E4 6E F0 80
  // 00 d=71`): an ended draw steps only past a unit it wrote.
  wire        adv_hold_w = d_kill && (d_state != D_WR) && (d_state != D_WPACE) && (d_state != D_FADV);
  wire        adv_xp_w = !adv_hold_w && ((adv_dir_w == 3'd1) || (adv_dir_w == 3'd2) || (adv_dir_w == 3'd3));
  wire        adv_xm_w = !adv_hold_w && ((adv_dir_w == 3'd5) || (adv_dir_w == 3'd6) || (adv_dir_w == 3'd7));
  wire        adv_yp_w = !adv_hold_w && ((adv_dir_w == 3'd0) || (adv_dir_w == 3'd1) || (adv_dir_w == 3'd7));
  wire        adv_ym_w = !adv_hold_w && ((adv_dir_w == 3'd3) || (adv_dir_w == 3'd4) || (adv_dir_w == 3'd5));
  // With WG set a figure's x step moves EAD one word and keeps the mask (docs/probes/KIT15-XE10-CSRWG2.TXT:147
  // `L1_4_D6 st=44 to=0 ip=1 rto=0 csrr=FD FF F7 01 00`).
  wire        adv_word_w = d_fig && d_wgf;
  wire        adv_wrap_p_w = adv_xp_w && (d_mask[15] || adv_word_w);
  wire        adv_wrap_m_w = adv_xm_w && (d_mask[0] || adv_word_w);
  wire [15:0] adv_mask_w = adv_word_w ? d_mask :
                           adv_xp_w ? {d_mask[14:0], d_mask[15]} :
                           adv_xm_w ? {d_mask[0], d_mask[15:1]} :
                           d_mask;
  // The y step is PITCH, halved by DGD (GDPIT P063_D1_VLINE; MAME get_pitch), at either GDC clock
  // (docs/probes/LNX-XE10-GDCPITCH.TXT C5_D0, C5_D1).
  wire [15:0] adv_pitch_w = {8'd0, d_gd ? {1'b0, gdc2_dpitch[7:1]} : gdc2_dpitch};
  // d_waddr, plus or minus the pitch, plus -1 to 2: a wrap's step and the negation's carry.
  wire [19:0] adv_pgate_w = adv_yp_w ? {4'd0, adv_pitch_w} : adv_ym_w ? ~{4'd0, adv_pitch_w} : 20'd0;
  wire        adv_m1_w    = !adv_ym_w && adv_wrap_m_w;
  wire        adv_p2_w    = adv_ym_w && adv_wrap_p_w;
  wire        adv_p1_w    = (adv_ym_w && !adv_wrap_m_w && !adv_wrap_p_w) || (!adv_ym_w && adv_wrap_p_w);
  wire [19:0] adv_sum_w   = d_waddr + adv_pgate_w + {{18{adv_m1_w}}, adv_m1_w || adv_p2_w, adv_m1_w || adv_p1_w};
  // Carries reach plane bits 15:14 and CSRR byte 2 (GDCADDR BND_*, VP_039_D0; GDCDRAW RECT_1x1_D*).
  wire [19:0] adv_waddr_w = adv_sum_w;

  wire p_fig_w   = p_cmd && ((p_din == 8'h6C) || (p_din == 8'h68));
  wire f_start_w = fig_pend && (d_state == D_IDLE) && !pend_valid && f_wait_done && !rst_cmd_w;
  // One figure per command, in NP2kai vectdraw's test order (io/gdc.c:211-225).
  wire [7:0]  v0_w = gdc2_vect[0];
  // FIGD with GC alone runs one GC line (docs/probes/LNX-XE10-GDCGC.TXT, F_FF).
  wire [2:0]  f_ntype_w = (fig_gc && v0_w[4]) ? T_CHAR :
                          v0_w[3] ? T_LINE : v0_w[5] ? T_ARC : v0_w[6] ? T_RECT : v0_w[4] ? T_CHAR : T_DOT;
  wire [13:0] v_dc_w = {gdc2_vect[2][5:0], gdc2_vect[1]};
  wire [13:0] v_d_w  = {gdc2_vect[4][5:0], gdc2_vect[3]};
  wire [13:0] v_d2_w = {gdc2_vect[6][5:0], gdc2_vect[5]};
  wire [13:0] v_d1_w = {gdc2_vect[8][5:0], gdc2_vect[7]};
  wire [13:0] v_dm_w = {gdc2_vect[10][5:0], gdc2_vect[9]};

  // MAME draw_line, draw_arc, draw_rectangle, draw_char. Arc: round(r - sqrt(r^2 - i^2)), r = D + 1; the Xe10's arcs
  // match dot for dot (KIT1-XE10-GDCFIG.BIN hardware capture).
  wire [13:0] f_dd1_w   = f_d + f_d1;
  // An arc steps along the axis while D + D1 >= 0 and adds D1, and D2 on a diagonal step, from the D1 sent
  // (docs/probes/LNX-XE10-GDCRAW.TXT RAW_ARC_02, RAW_ARC_03 and their _DS rows).
  wire        f_axial_w = (f_type == T_LINE) ? f_d[13] : !f_dd1_w[13];
  wire  [2:0] f_ldir_w  = d_ope + {2'd0, d_ope[0] ? f_axial_w : !f_axial_w};
  wire [13:0] f_d1m_w   = f_d1 - 14'd2;
  wire [13:0] f_dsum_w  = (f_type == T_LINE) ? f_d + (f_axial_w ? f_d1 : f_d2) : f_dd1_w + (f_axial_w ? 14'd0 : f_d2);
  // A rectangle side and a GC line add D1 to their count per step and end when it reaches 0 (a count that never
  // does runs until a RESET); a rectangle has DC + 1 sides, the first D long, then DM when an odd number of sides
  // is left and D2 when an even number is (docs/probes/LNX-XE10-GDCRAW.TXT RAW_RECT_01-03, whose rows all have
  // DM = D; MAME and NP2kai take D for those sides). A GC line after the first is D2 long (LNX-XE10-GDCGC.TXT C_D0).
  wire        f_zd_end_w   = (f_zd == gdc2_zoom);
  wire [13:0] f_dd1_left_w = d_left + f_d1;
  wire        f_pix_last_w = (f_dd1_left_w == 14'd0);
  wire        f_pass_end_w = f_zd_end_w && f_pix_last_w;
  // The GC turn is to the +x side of DIR 0 with DM negative and to the other side with DM >= 0
  // (LNX-XE10-GDCGC.TXT C_FF, C_FD0).
  wire  [2:0] f_c0p_w = f_par ? (f_slant ? 3'd5 : 3'd6) : (f_slant ? 3'd1 : 3'd2);
  wire  [2:0] f_c0_w  = f_dm[13] ? f_c0p_w : 3'd0 - f_c0p_w;
  assign f_eff_w = ((f_type == T_LINE) || (f_type == T_ARC)) ? f_ldir_w :
                   (f_type == T_RECT) ? (f_sstart ? d_ope + 3'd2 : d_ope) :
                   ((f_type == T_CHAR) && f_pass_end_w) ? d_ope + f_c0_w :
                   d_ope;
  wire  [2:0] f_nrow_w = (f_zdc == gdc2_zoom) ? f_row + 3'd1 : f_row;
  wire  [7:0] f_rb_w   = gdc2_scr[4'd15 - {1'b0, f_nrow_w}];
  wire [15:0] f_rpat_w = f_par ? {f_rb_w, f_rb_w} : {rev8(f_rb_w), rev8(f_rb_w)};
  wire        f_last_w = (f_type == T_DOT) ||
                         (((f_type == T_LINE) || (f_type == T_ARC)) && (d_left == 14'd0)) ||
                         ((f_type == T_RECT) && f_pix_last_w && (f_d == 14'd0)) ||
                         ((f_type == T_CHAR) && f_pass_end_w && f_zd_end_w &&
                          (f_zdc == gdc2_zoom) && (f_d == 14'd0));
  // A 0 pattern bit paints only on REPLACE (NP2kai psettbl; FIGD_PATTERN rows).
  wire        f_plot_w  = !((f_type == T_ARC) && (f_dm != 14'd0));
  wire        f_visit_w = f_plot_w && (d_color[0] || (d_plain_w && (d_rop == 2'd0)));
  localparam W_PACED = (WRITE_PACE_NS != 0);
  localparam F_PACED = (FIG_PACE_NS != 0);
  wire w_pace_ce, f_pace_ce;
  generate if (W_PACED) begin : g_wpace
    pc9821_gdc2_pace #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .PERIOD_NS(WRITE_PACE_NS)) u_wpace (
        .clk_sys(clk_sys), .restart(d_load_w), .ce(w_pace_ce));
  end else begin : g_wnopace
    assign w_pace_ce = 1'b0;
  end endgenerate
  generate if (F_PACED) begin : g_fpace
    pc9821_gdc2_pace #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .PERIOD_NS(FIG_PACE_NS)) u_fpace (
        .clk_sys(clk_sys), .restart(f_start_w), .ce(f_pace_ce));
  end else begin : g_fnopace
    assign f_pace_ce = 1'b0;
  end endgenerate

  wire        f_adv_go_w = (d_state == D_FADV) &&
                           (F_PACED ? f_pace_ce : ((f_pace == 4'd0) && pixel_ce));
  wire        d_wr_done_w = (d_state == D_WR) && mem_ready && !d_fig;
  wire        d_unit_end_w = W_PACED ? ((d_state == D_WPACE) && w_pace_ce) : d_wr_done_w;
  wire        d_done_this_cyc =
      d_kill ? ((d_state != D_RD) && ((d_state == D_RDW) ? mem_resp : ((d_state != D_WR) || mem_ready)))
             : ((!d_fig && ((d_state == D_WR) || (d_state == D_WPACE)) && d_unit_end_w && (d_left == 14'd0)) ||
                ((d_state == D_FADV) && f_adv_go_w && f_last_w) ||
                ((d_state == D_RDW) && mem_resp && d_rdat && (d_left == 14'd1)));
  wire        d_kill_next = rst_cmd_w ? ((d_state != D_IDLE) && !d_done_this_cyc)
                                      : ((d_kill || rd_abort_w) && !d_done_this_cyc);

  integer i;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      gdc2_ptr <= 4'd0;
      gdc2_left <= 5'd0;
      gdc2_lr <= 5'd0;
      gdc2_grph_start <= 1'b0;
      gdc2_recv_left <= 4'd0;
      gdc2_recv_tgt <= RCV_NONE;
      gdc2_pitch <= 8'd40;
      gdc2_dpitch <= 8'd40;
      gdc2_recv_ptr <= 4'd0;
      gdc2_snd_c0  <= 1'b0;
      gdc2_snd_cnt <= 3'd0;
      gdc2_snd_ptr <= 3'd0;
      gdc2_snd_q   <= 8'hFF;   // docs/probes/PROBE.TXT `05 04 ff`
      gdc2_sync_pend <= 1'b0;
      gdc2_sync_cnt  <= 3'd0;
      gdc2_sal       <= 10'h190;
      gdc2_svbp      <= 6'd25;
      gdc2_wcmd <= 8'h00;
      for (i = 0; i < 16; i = i + 1) gdc2_scr[i] <= 8'h00;
      for (i = 0; i < 3; i = i + 1) gdc2_csrw[i] <= 8'h00;
      gdc2_wg <= 1'b0;
      for (i = 0; i < 2; i = i + 1) begin
        gdc2_code[i] <= 8'h00;
        gdc2_mask[i] <= 8'h00;
      end
      for (i = 0; i < 11; i = i + 1) gdc2_vect[i] <= 8'h00;
      pend_valid <= 1'b0;
      pend_egc <= 1'b0;
      pend_page <= 1'b0;
      rd_pend <= 1'b0;
      d_rdat <= 1'b0;
      rd_type <= 2'd0;
      rd_buf <= 32'd0;
      rd_cnt <= 3'd0;
      d_state <= D_IDLE;
      d_left <= 14'd0;
      d_waddr <= 20'd0;
      d_rop <= 2'd0;
      d_gd <= 1'b0;
      d_ope <= 3'd0;
      d_color <= 16'd0;
      d_mask <= 16'd0;
      d_route_egc <= 1'b0;
      mem_valid <= 1'b0;
      mem_write <= 1'b0;
      mem_route_egc <= 1'b0;
      mem_route_grcg <= 1'b0;
      mem_page <= 1'b0;
      mem_plane <= 2'd0;
      mem_offset <= 15'd0;
      mem_din <= 32'd0;
      mem_be <= 4'd0;
      gdc2_zoom <= 4'd0;
      fig_pend <= 1'b0;
      fig_gc <= 1'b0;
      f_wait <= '0;
      d_fig <= 1'b0;
      d_wgf <= 1'b0;
      f_type <= T_DOT;
      f_slant <= 1'b0;
      f_d <= 14'd0;
      f_d1 <= 14'd0;
      f_d2 <= 14'd0;
      f_dm <= 14'd0;
      f_sstart <= 1'b0;
      f_zd <= 4'd0;
      f_zdc <= 4'd0;
      f_row <= 3'd0;
      f_par <= 1'b0;
      f_pace <= 4'd0;
      cf_wp <= 4'd0;
      cf_rp <= 4'd0;
      cf_cnt <= 5'd0;
      cf_pop_v <= 1'b0;
      d_kill <= 1'b0;
    end else begin
      if (rst_cmd_w) begin
        pend_valid     <= 1'b0;
        fig_pend       <= 1'b0;
        rd_pend        <= 1'b0;
        cf_wp          <= 4'd0;
        cf_rp          <= 4'd0;
        cf_cnt         <= 5'd0;
        cf_pop_v       <= 1'b0;
        gdc2_snd_cnt   <= 3'd0;
        gdc2_snd_ptr   <= 3'd0;
        gdc2_recv_left <= 4'd0;
        gdc2_left      <= 5'd0;
        gdc2_sync_pend <= 1'b1;   // up to eight SYNC bytes may follow (MAME upd7220.cpp:1238-1262)
        gdc2_sync_cnt  <= 3'd0;
        if (io_din != 8'h09) gdc2_grph_start <= 1'b0;
      end else begin
        if (p_cmd) begin
          // A command drops RDAT data the CPU has not read (GDCRDAT.CSV RDAT_ABORT).
          rd_type <= p_din[4:3];
          gdc2_snd_ptr <= 3'd0;
          case (p_din)
            8'hE0: begin
              gdc2_snd_c0  <= 1'b0;
              gdc2_snd_cnt <= 3'd5;
            end
            8'hC0: begin
              gdc2_snd_c0  <= 1'b1;
              gdc2_snd_cnt <= 3'd3;
            end
            default: gdc2_snd_cnt <= 3'd0;
          endcase
          // Every command ends an unfinished SYNC block (NP2kai gdc_work).
          gdc2_sync_pend <= (p_din == 8'h0F) || (p_din == 8'h0E);
          gdc2_sync_cnt  <= 3'd0;
          if (p_din[7:4] == 4'h7) begin
            gdc2_ptr  <= p_din[3:0];
            gdc2_left <= 5'd16 - {1'b0, p_din[3:0]};
            gdc2_recv_left <= 4'd0;
          end else begin
            // 0x0D start, 0x0C stop (NP2kai io/gdc_cmd.tbl:22 `0c CMD_STOP`, :23 `0d CMD_START`); 0x0F/0x0E SYNC on/off
            // with 8 bytes (:24-25 `{GDC_SYNC, 8, 0, 1}`).
            if (p_din == 8'h0D || p_din == 8'h6B) begin
              gdc2_grph_start <= 1'b1;
            end else if (p_din == 8'h0C || p_din == 8'h05) begin
              gdc2_grph_start <= 1'b0;
            end else if (p_din == 8'h0F || p_din == 8'h0E) begin
              gdc2_grph_start <= p_din[0];
            end
            // CSRFORM: one byte here, three in NP2kai.
            if (p_din == 8'h49) begin
              gdc2_recv_tgt  <= RCV_CSRW;
              gdc2_recv_left <= 4'd3;
              gdc2_recv_ptr  <= 4'd0;
            end else if (p_din == 8'h4B) begin
              gdc2_recv_tgt  <= RCV_CSRFORM;
              gdc2_recv_left <= 4'd3;
              gdc2_recv_ptr  <= 4'd0;
            end else if (p_din == 8'h4C) begin
              // VECTW: bytes 1-2 are the WRITE unit count less 1 (NP2kai gdcsub_write).
              gdc2_recv_tgt  <= RCV_VECTW;
              gdc2_recv_left <= 4'd11;
              gdc2_recv_ptr  <= 4'd0;
            end else if (p_din == 8'h47) begin
              gdc2_recv_tgt  <= RCV_PITCH;
              gdc2_recv_left <= 4'd1;
              gdc2_recv_ptr  <= 4'd0;
            end else if (p_din == 8'h4A) begin
              gdc2_recv_tgt  <= RCV_MASK;
              gdc2_recv_left <= 4'd2;
              gdc2_recv_ptr  <= 4'd0;
            end else if (p_din == 8'h46) begin
              gdc2_recv_tgt  <= RCV_ZOOM;
              gdc2_recv_left <= 4'd1;
              gdc2_recv_ptr  <= 4'd0;
            end else if ((p_din & 8'h60) == 8'h20) begin
              // WRITE: width 0x08 takes no data and never runs.
              gdc2_wcmd      <= p_din;
              gdc2_recv_tgt  <= RCV_CODE;
              gdc2_recv_ptr  <= 4'd0;
              case (p_din & 8'h18)
                8'h00:   gdc2_recv_left <= 4'd2;
                8'h08:   gdc2_recv_left <= 4'd0;
                default: gdc2_recv_left <= 4'd1;
              endcase
            end else gdc2_recv_left <= 4'd0;
            gdc2_left <= 5'd0;
          end
        end else if (p_par) begin
          if (gdc2_sync_pend) begin
            // The C/R byte (AW - 2) of RESET's parameters loads the draw's pitch: a draw after RESET 00 with C/R 26
            // steps 38 words (docs/probes/LNX-XE10-GDCGC.TXT P_38 `inb 0xA2` 30 91, eight dots 0x4C bytes apart).
            // SYNC 0E/0F's parameters do the same here; no capture sends them. The display's stride is not measured
            // and stays the PITCH command's.
            if (gdc2_sync_cnt == 3'd1) gdc2_dpitch <= p_din;
            if (gdc2_sync_cnt == 3'd6) gdc2_sal[7:0] <= p_din;
            if (gdc2_sync_cnt == 3'd7) begin
              gdc2_sal[9:8] <= p_din[1:0];
              gdc2_svbp     <= p_din[7:2];
              gdc2_sync_pend <= 1'b0;
              gdc2_sync_cnt  <= 3'd0;
            end else gdc2_sync_cnt <= gdc2_sync_cnt + 3'd1;
          end else if (gdc2_recv_left != 4'd0) begin
            case (gdc2_recv_tgt)
              RCV_CSRW: begin
                gdc2_csrw[gdc2_recv_ptr[1:0]] <= p_din;   // byte 2 bit 2 loads EAD[18] (docs/probes/XAUTO2-XE10-GDCRUN.TXT:251 `FA FF F7`)
                // dAD loads the one-hot mask (uPD7220; GDCCURS CURS_MASK/MASK_ORDER); with WG set the mask is 0001
                // whatever dAD says (docs/probes/KIT15-XE10-CSRWG2.TXT:97 `G1_8_D2 st=04 to=0 ip=1 rto=0 csrr=01 00 F8
                // 01 00`).
                if (gdc2_recv_ptr[1:0] == 2'd2) begin
                  gdc2_wg      <= p_din[3];
                  gdc2_mask[0] <= p_din[3] ? 8'h01 : (p_din[7] == 1'b0) ? (8'h01 << p_din[6:4]) : 8'h00;
                  gdc2_mask[1] <= (p_din[7] == 1'b1) && !p_din[3] ? (8'h01 << p_din[6:4]) : 8'h00;
                end
              end
              RCV_CSRFORM: if (gdc2_recv_ptr == 4'd0)
                gdc2_lr <= p_din[4:0];   // NP2kai vram/makegrph.c:362
              RCV_VECTW:   gdc2_vect[gdc2_recv_ptr[3:0]] <= p_din;
              RCV_CODE:    gdc2_code[gdc2_recv_ptr[0]] <= p_din;
              RCV_MASK:    gdc2_mask[gdc2_recv_ptr[0]] <= p_din;
              RCV_ZOOM:    gdc2_zoom <= p_din[3:0];
              RCV_PITCH:   begin gdc2_pitch <= p_din; gdc2_dpitch <= p_din; end
              default: ;
            endcase
            // WDAT keeps taking data after its last byte (GDCWDAT.CSV `WDAT_STREAM_3`); for byte widths this is
            // inferred.
            if (draw_fire_w) begin
              gdc2_recv_ptr  <= 4'd0;
              gdc2_recv_left <= ((gdc2_wcmd & 8'h18) == 8'h00) ? 4'd2 : 4'd1;
            end else begin
              gdc2_recv_ptr  <= gdc2_recv_ptr + 4'd1;
              gdc2_recv_left <= gdc2_recv_left - 4'd1;
            end
          end else if (gdc2_left != 5'd0) begin
            gdc2_scr[gdc2_ptr] <= p_din;
            gdc2_ptr  <= gdc2_ptr + 4'd1;
            gdc2_left <= gdc2_left - 5'd1;
          end
        end else if (io_rd && (io_addr == 8'hA2)) begin
          if (gdc2_snd_cnt != 3'd0) begin
            gdc2_snd_q   <= gdc2_snd_w;
            gdc2_snd_ptr <= gdc2_snd_ptr + 3'd1;
            gdc2_snd_cnt <= gdc2_snd_cnt - 3'd1;
          end else if (rd_cnt != 3'd0) gdc2_snd_q <= rd_buf[7:0];
          else gdc2_snd_q <= 8'hFF;
        end

        if (draw_fire_w) begin
          // NP2kai gdcpset_prepare, io/gdc_pset.c:117-137.
          pend_egc   <= egc_mem_gate;
          pend_page  <= access_page;
          pend_valid <= 1'b1;
        end else if (d_load_w) begin
          pend_valid <= 1'b0;
        end

        rd_pend  <= p_cmd ? (rdat_cmd_w && (v_dc_w != 14'd0)) : (rd_pend && !rd_start_w);
        if (cf_push_w) cf_wp <= cf_wp + 4'd1;
        if (cf_pop_w)  cf_rp <= cf_rp + 4'd1;
        cf_cnt   <= cf_cnt + {4'd0, cf_push_w} - {4'd0, cf_pop_w};
        cf_pop_v <= cf_pop_w || (cf_pop_v && !cf_take_w);
        fig_pend <= p_fig_w || (fig_pend && !f_start_w);
        if (p_fig_w) fig_gc <= (p_din == 8'h68);
      end
      f_wait <= (p_fig_w && (p_din == 8'h68)) ? GCH_START_CYC :
                f_wait_done ? f_wait : f_wait - 1'b1;
      f_pace <= (f_start_w || f_adv_go_w) ? FIG_PACE :
                (pixel_ce && (f_pace != 4'd0)) ? f_pace - 4'd1 : f_pace;

      // An ended draw first takes its outstanding GVRAM answer.
      if (d_kill) begin
        if (d_state == D_RD) begin
          if (mem_ready) begin
            mem_valid <= 1'b0;
            d_state   <= D_RDW;
          end
        end else if ((d_state == D_RDW) ? mem_resp : (d_state != D_WR) || mem_ready) begin
          mem_valid <= 1'b0;
          d_fig     <= 1'b0;
          d_rdat    <= 1'b0;
          d_state   <= D_IDLE;
          gdc2_csrw[0] <= adv_waddr_w[7:0];
          gdc2_csrw[1] <= adv_waddr_w[15:8];
          gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
          gdc2_mask[0] <= adv_mask_w[7:0];
          gdc2_mask[1] <= adv_mask_w[15:8];
        end
      end else case (d_state)
        D_IDLE: if (d_load_w) begin
          d_rop        <= pend_wctl[1:0];
          d_ope        <= pend_dir;
          d_color      <= pend_raw_col_w;
          d_mask       <= pend_msk_w;
          d_waddr      <= {pend_csrw2, pend_csrw1, pend_csrw0};
          d_route_egc  <= pend_egc;
          // DC is 14 bits and bit 6 of its high byte is DGD (GDPIT `P063_D1_WD0`; MAME); NP2kai takes 16.
          d_left       <= {pend_vect2[5:0], pend_vect1};
          d_gd         <= pend_vect2[6];
          mem_valid      <= 1'b1;
          mem_write      <= !pend_need_rd_w;
          mem_route_egc  <= pend_egc;
          mem_route_grcg <= grcg_cg_gate;
          mem_page       <= pend_page;
          mem_plane      <= pend_csrw1[7:6] - 2'd1;
          mem_offset     <= {pend_csrw1[5:0], pend_csrw0, 1'b0};
          mem_be         <= pend_be_w;
          mem_din        <= pend_need_rd_w ? 32'd0 : pend_din_w;
          d_state      <= pend_need_rd_w ? D_RD : D_WR;
        end else if (f_start_w) begin
          // The figure registers return to their defaults after a draw (NP2kai gdc_vectreset, io/gdc.c:185-197).
          d_fig        <= 1'b1;
          d_wgf        <= gdc2_wg;
          d_gd         <= gdc2_vect[2][6];
          f_type       <= f_ntype_w;
          f_slant      <= v0_w[7];
          d_ope        <= v0_w[2:0];
          d_rop        <= gdc2_wcmd[1:0];
          d_waddr      <= {gdc2_csrw[2][3:0], gdc2_csrw[1], gdc2_csrw[0]};
          d_mask       <= {gdc2_mask[1], gdc2_mask[0]};
          // FIGD's line pattern is PRAM bytes 8-9 (LINE_A53C), GCHRD's first row RA15 (MAME draw_char).
          d_color      <= fig_gc ? {gdc2_scr[15], gdc2_scr[15]} : {gdc2_scr[9], gdc2_scr[8]};
          d_route_egc  <= egc_mem_gate;
          mem_route_egc  <= egc_mem_gate;
          mem_route_grcg <= grcg_cg_gate;
          mem_page       <= access_page;
          d_left <= ((f_ntype_w == T_RECT) || (f_ntype_w == T_CHAR)) ? v_d_w :
                    (f_ntype_w == T_DOT) ? 14'd0 : v_dc_w;
          // f_d: GCHRD's lines left (FIGD's GC: one line), a rectangle's sides left.
          f_d    <= (f_ntype_w == T_CHAR) ? (fig_gc ? v_dc_w : 14'd0) : (f_ntype_w == T_RECT) ? v_dc_w : v_d_w;
          // An arc takes D1 as sent but D2 as 2D: the Xe10's arc rows decide alike with the D2 sent and with 2D
          // (docs/probes/LNX-XE10-GDCRAW.TXT RAW_ARC_02, RAW_ARC_03), and NP2kai's INT 18h sends D2 = D >> 1 for a
          // circle (bios18.c) that its gdcsub_vectc draws from D alone.
          f_d1   <= v_d1_w;
          f_d2   <= (f_ntype_w == T_ARC) ? {v_d_w[12:0], 1'b0} : v_d2_w;
          f_dm   <= v_dm_w;
          f_sstart <= 1'b0;
          f_zd   <= 4'd0;
          f_zdc  <= 4'd0;
          f_row  <= 3'd0;
          f_par  <= 1'b0;
          gdc2_vect[1]  <= 8'h00;
          gdc2_vect[2]  <= 8'h00;
          gdc2_vect[3]  <= 8'h08;
          gdc2_vect[4]  <= 8'h00;
          gdc2_vect[5]  <= 8'h08;
          gdc2_vect[6]  <= 8'h00;
          gdc2_vect[7]  <= 8'hFF;
          gdc2_vect[8]  <= 8'hFF;
          gdc2_vect[9]  <= 8'hFF;
          gdc2_vect[10] <= 8'hFF;
          d_state      <= D_FSTEP;
        end else if (rd_start_w) begin
          d_rdat         <= 1'b1;
          d_ope          <= gdc2_vect[0][2:0];
          d_gd           <= gdc2_vect[2][6];
          d_left         <= v_dc_w;
          d_waddr        <= {gdc2_csrw[2][3:0], gdc2_csrw[1], gdc2_csrw[0]};
          d_mask         <= {gdc2_mask[1], gdc2_mask[0]};
          mem_valid      <= 1'b1;
          mem_write      <= 1'b0;
          mem_route_egc  <= 1'b0;
          mem_route_grcg <= 1'b0;
          mem_page       <= access_page;
          mem_plane      <= gdc2_csrw[1][7:6] - 2'd1;
          mem_offset     <= {gdc2_csrw[1][5:0], gdc2_csrw[0], 1'b0};
          mem_be         <= gdc2_csrw[0][0] ? 4'b1100 : 4'b0011;
          mem_din        <= 32'd0;
          d_state        <= D_RD;
        end
        D_RD: if (mem_ready) begin
          mem_valid <= 1'b0;
          d_state   <= D_RDW;
        end
        D_RDW: if (mem_resp && d_rdat) begin
          d_left  <= d_left - 14'd1;
          d_waddr <= adv_waddr_w;
          d_mask  <= adv_mask_w;
          if (d_left == 14'd1) begin
            d_rdat  <= 1'b0;
            d_state <= D_IDLE;
            gdc2_csrw[0] <= adv_waddr_w[7:0];
            gdc2_csrw[1] <= adv_waddr_w[15:8];
            gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
            gdc2_mask[0] <= adv_mask_w[7:0];
            gdc2_mask[1] <= adv_mask_w[15:8];
          end else d_state <= D_RHOLD;
        end else if (mem_resp) begin
          mem_valid <= 1'b1;
          mem_write <= 1'b1;
          mem_be    <= d_be_w;
          mem_din   <= d_din_merge_w;
          d_state   <= D_WR;
        end
        D_WR, D_WPACE: if ((d_state == D_WR) && mem_ready && d_fig) begin
          mem_valid <= 1'b0;
          d_state   <= D_FADV;
        end else if (d_wr_done_w && !d_unit_end_w) begin
          mem_valid <= 1'b0;
          d_state   <= D_WPACE;
        end else if (d_unit_end_w) begin
          mem_valid <= 1'b0;
          // CSRR shows the cursor one step past the draw's last dot (STEP_DC00_*).
          if (d_left == 14'd0) begin
            d_state <= D_IDLE;
            gdc2_csrw[0] <= adv_waddr_w[7:0];
            gdc2_csrw[1] <= adv_waddr_w[15:8];
            gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
            gdc2_mask[0] <= adv_mask_w[7:0];
            gdc2_mask[1] <= adv_mask_w[15:8];
          end else begin
            d_left  <= d_left - 14'd1;
            d_waddr <= adv_waddr_w;
            d_mask  <= adv_mask_w;
            d_state <= D_NEXT;
          end
        end
        D_NEXT: begin
          mem_valid  <= 1'b1;
          mem_write  <= !d_need_rd_w;
          mem_be     <= d_be_w;
          mem_din    <= d_need_rd_w ? 32'd0 : d_din_w;
          mem_plane  <= d_waddr[15:14] - 2'd1;
          mem_offset <= {d_waddr[13:0], 1'b0};
          mem_route_grcg <= grcg_cg_gate;
          d_state    <= d_need_rd_w ? D_RD : D_WR;
        end
        D_FSTEP: if (f_visit_w) begin
          mem_valid  <= 1'b1;
          mem_write  <= !d_need_rd_w;
          mem_be     <= d_be_w;
          mem_din    <= d_need_rd_w ? 32'd0 : d_din_w;
          mem_plane  <= d_waddr[15:14] - 2'd1;
          mem_offset <= {d_waddr[13:0], 1'b0};
          mem_route_grcg <= grcg_cg_gate;
          d_state    <= d_need_rd_w ? D_RD : D_WR;
        end else d_state <= D_FADV;
        D_FADV: if (f_adv_go_w) begin
          d_waddr <= adv_waddr_w;
          d_mask  <= adv_mask_w;
          case (f_type)
            T_LINE: begin
              f_d    <= f_dsum_w;
              d_left <= d_left - 14'd1;
              d_color <= {d_color[0], d_color[15:1]};
            end
            T_ARC: begin
              f_d  <= f_dsum_w;
              f_d1 <= f_d1m_w;
              if (!f_axial_w) f_d2 <= f_d2 - 14'd2;
              if (f_plot_w) d_color <= {d_color[0], d_color[15:1]};
              else          f_dm <= f_dm - 14'd1;
              d_left <= d_left - 14'd1;
            end
            T_RECT: begin
              d_color  <= {d_color[0], d_color[15:1]};
              if (f_sstart) d_ope <= d_ope + 3'd2;
              f_sstart <= f_pix_last_w;
              if (f_pix_last_w) begin
                f_d    <= f_d - 14'd1;
                d_left <= f_d[0] ? f_d2 : f_dm;
              end else d_left <= f_dd1_left_w;
            end
            T_CHAR: begin
              if (!f_zd_end_w) f_zd <= f_zd + 4'd1;
              else if (!f_pix_last_w) begin
                f_zd    <= 4'd0;
                d_left  <= f_dd1_left_w;
                d_color <= {d_color[0], d_color[15:1]};
              end else begin
                f_zd    <= 4'd0;
                d_left  <= f_d2;
                d_ope   <= d_ope + 3'd4;
                f_par   <= !f_par;
                d_color <= f_rpat_w;
                if (f_zdc != gdc2_zoom) f_zdc <= f_zdc + 4'd1;
                else begin
                  f_zdc <= 4'd0;
                  f_row <= f_row + 3'd1;
                  f_d   <= f_d - 14'd1;
                end
              end
            end
            default: ;
          endcase
          if (f_last_w) begin
            d_fig   <= 1'b0;
            d_state <= D_IDLE;
            gdc2_csrw[0] <= adv_waddr_w[7:0];
            gdc2_csrw[1] <= adv_waddr_w[15:8];
            gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
            gdc2_mask[0] <= adv_mask_w[7:0];
            gdc2_mask[1] <= adv_mask_w[15:8];
          end else d_state <= D_FSTEP;
        end
        D_RHOLD: if (rd_room_w) begin
          mem_valid      <= 1'b1;
          mem_write      <= 1'b0;
          mem_be         <= d_be_w;
          mem_din        <= 32'd0;
          mem_plane      <= d_waddr[15:14] - 2'd1;
          mem_offset     <= {d_waddr[13:0], 1'b0};
          d_state        <= D_RD;
        end
        default: d_state <= D_IDLE;
      endcase
      d_kill <= d_kill_next;
      // The read queue; RESET or a command drops what the CPU has not read (GDCRDAT.CSV RDAT_ABORT).
      if (rst_cmd_w || p_cmd) begin
        rd_buf <= 32'd0;
        rd_cnt <= 3'd0;
      end else if (rd_push_w) begin
        rd_buf <= rd_buf_p_w | (rd_new_w << {rd_cnt_p_w[1:0], 3'b000});
        rd_cnt <= rd_cnt_p_w + ((rd_type == 2'b00) ? 3'd2 : 3'd1);
      end else begin
        rd_buf <= rd_buf_p_w;
        rd_cnt <= rd_cnt_p_w;
      end
    end
  end

  always @(posedge clk_sys) begin
    if (cf_push_w) cf_mem[cf_wp] <= {(io_addr == 8'hA2), io_din};
    if (cf_pop_w)  cf_q <= cf_mem[cf_rp];
  end

  // synthesis translate_off
  // Note: cf_take_w gates out (io_rd && io_addr == 8'hA2) by construction so a FIFO pop never collides with read-back.
  always @(posedge clk_sys) if (rst_n_sys) begin
    if (io_rd && io_wr)
      $fatal(1, "pc9821_gdc2: simultaneous io_rd and io_wr");
    if (byp_w && cf_pop_v)
      $fatal(1, "pc9821_gdc2: a bus byte and a FIFO byte reached the parser together");
    if (p_fig_w && f_start_w)
      $fatal(1, "pc9821_gdc2: a figure was armed in its own start cycle");
    if ((p_cmd || p_par) && cf_hold_w)
      $fatal(1, "pc9821_gdc2: the parser took a byte while a draw held it");
    if (draw_fire_w && (pend_valid || (d_state != D_IDLE)))
      $fatal(1, "pc9821_gdc2: a WRITE fired while a job was queued or walking");
    if (d_load_w && f_start_w)
      $fatal(1, "pc9821_gdc2: a WRITE job and a figure started together");
  end
  // synthesis translate_on

  // Display walk: planar walks partitions 1, 2, 3, 4, 1 ... (NP2kai vram/makegrph.c; compatibility
  // exception for 3-partition games such as Quarth); packed walks 1 and 2 only.
  wire [9:0] v_oline_next = vline + SCANOUT_LINE_LATENCY;
  wire        v_wrap     = (v_oline_next >= vtotal);
  reg         v_wrap_d;
  wire        w_start    = v_wrap && !v_wrap_d;
  // Single atomic frame snapshot at w_start (vline == vtotal - 2): updates arriving between
  // w_start and frame_end take effect at the next frame's w_start so lines 0-1 and 2+ never tear.
  wire [9:0]  v_oline    = v_wrap ? {9'd0, (v_oline_next != vtotal)} : v_oline_next;

  // NP2kai vram/dispsync.c dispsync_renewalvertical.
  reg  [5:0]  v_gvbp;
  reg  [10:0] v_gymax;
  wire [5:0]  n_gvbp  = (gdc2_svbp > m_vbp) ? gdc2_svbp - m_vbp : 6'd0;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_gvbp  <= 6'd0;
      v_gymax <= 11'd400;
    end else if (w_start) begin
      v_gvbp  <= n_gvbp;
      v_gymax <= {(gdc2_sal == 10'd0), gdc2_sal} + {5'd0, n_gvbp};   // AL 0 is 1024 lines
    end
  end
  assign gfx_win_off = (vline < {4'd0, v_gvbp}) || ({1'b0, vline} >= v_gymax);

  reg [15:0] v_gstart1, v_gstart2, v_gstart3, v_gstart4;
  reg [9:0]  v_glines1, v_glines2, v_glines3, v_glines4;
  reg [3:0]  v_gim;
  // Packed stride: PITCH at 5 MHz, twice that at 2.5 MHz, even (NP2kai vram/makegrex.c:286-291). MAME differs. Win95
  // PEGCV8.DRV sends PITCH 0x80.
  reg        v_5m;
  // One PITCH per frame (makegrph.c:147).
  reg [7:0]  v_gpitch;
  reg [4:0]  v_lr2;   // makegrph.c:362
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_gstart1 <= 16'd0; v_gstart2 <= 16'd0; v_gstart3 <= 16'd0; v_gstart4 <= 16'd0;
      v_glines1 <= 10'd0; v_glines2 <= 10'd0; v_glines3 <= 10'd0; v_glines4 <= 10'd0;
      v_gim <= 4'd0;
      v_lr2 <= 5'd0;
      v_5m      <= 1'b0;
      v_gpitch  <= 8'd40;
    end else if (w_start) begin
      v_lr2     <= gdc2_lr;
      v_5m      <= gdc_5m;
      v_gpitch  <= gdc2_pitch;
      v_gstart1 <= g_start_w[0]; v_gstart2 <= g_start_w[1];
      v_gstart3 <= g_start_w[2]; v_gstart4 <= g_start_w[3];
      v_glines1 <= g_lines_w[0]; v_glines2 <= g_lines_w[1];
      v_glines3 <= g_lines_w[2]; v_glines4 <= g_lines_w[3];
      v_gim     <= g_im_w;
    end
  end

  reg  [1:0]  w_part;
  reg  [9:0]  w_remain;
  reg  [4:0]  w_mulc;
  reg  [15:0] w_vad;
  reg         w_ph;
  reg         w_nz;
  // Packed: partitions 1 and 2 only, no line repeat (makegrex.c; MAME agrees).
  wire        w_pk2    = pegc_256 && (w_part == 2'd1);
  wire [4:0]  w_lr     = pegc_256 ? 5'd0 : v_lr2;
  wire [15:0] w_nstart = w_pk2 ? v_gstart1 :
                         (w_part == 2'd0) ? v_gstart2 : (w_part == 2'd1) ? v_gstart3 :
                         (w_part == 2'd2) ? v_gstart4 : v_gstart1;
  wire [9:0]  w_nlines = w_pk2 ? v_glines1 :
                         (w_part == 2'd0) ? v_glines2 : (w_part == 2'd1) ? v_glines3 :
                         (w_part == 2'd2) ? v_glines4 : v_glines1;
  wire        w_single = pegc_256 ? v_5m : v_gim[w_part];
  wire [15:0] w_pitch  = {8'd0, (w_single ? v_gpitch : {v_gpitch[6:0], 1'b0}) & 8'hFE};
  wire        w_s_next = (w_remain == 10'd1);
  wire [15:0] w_s_vad  = w_s_next ? w_nstart :
                         (w_mulc == 5'd0) ? w_vad + w_pitch : w_vad;
  // The BIOS 31 kHz frames are 449 and 525 lines, so the parity phase flips each frame.
  wire        w_lag    = (vline[0] != w_ph) || ((vline == 10'd0) && w_nz);
  wire        w_adv    = w_lag && (v_oline > {4'd0, v_gvbp});
  wire [15:0] w_i_vad  = g_start_w[0];
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_wrap_d <= 1'b0;
      w_part <= 2'd0; w_remain <= 10'd0; w_mulc <= 5'd0; w_vad <= 16'd0; w_ph <= 1'b0; w_nz <= 1'b0;
    end else begin
      v_wrap_d <= v_wrap;
      w_ph     <= vline[0];
      w_nz     <= (vline != 10'd0);
      if (w_start) begin
        w_part   <= 2'd0;
        w_vad    <= w_i_vad;
        w_remain <= g_lines_w[0];
        w_mulc   <= pegc_256 ? 5'd0 : gdc2_lr;
      end else if (w_adv) begin
        w_vad <= w_s_vad;
        if (w_s_next) begin
          w_part   <= w_pk2 ? 2'd0 : (w_part + 2'd1);
          w_remain <= w_nlines;
          w_mulc   <= w_lr;
        end else begin
          w_remain <= w_remain - 10'd1;
          w_mulc   <= (w_mulc == 5'd0) ? w_lr : w_mulc - 5'd1;
        end
      end
    end
  end

  wire [15:0] v_gline = w_start ? w_i_vad : w_adv ? w_s_vad : w_vad;
  assign gfx_line_addr = {display_page, v_gline[14:0]};
  assign gfx_walk_page = v_gline[15];

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (rst_n_sys) begin
      if (vline > VLINE_MAX)
        $fatal(1, "pc9821_gdc2: vline %0d past its declared range %0d", vline, VLINE_MAX);
      if ((vtotal < SCANOUT_LINE_LATENCY) && ((vtotal != 10'd0) || (vline != 10'd0)))
        $fatal(1, "pc9821_gdc2: vtotal %0d < SCANOUT_LINE_LATENCY (%0d) while display walk active (vline=%0d)",
               vtotal, SCANOUT_LINE_LATENCY, vline);
    end
  end
  // synthesis translate_on
  assign gfx_disp = gdc2_grph_start;
  assign gfx_grph_on = gdc2_grph_start && !gfx_win_off;

  // 0xA0: bit 0 read-back ready (NP2kai io/gdc.c:764-765; docs/probes/RDBACK.TXT:172), bit 2 set when idle, bit 3
  // DRAWING (GDCFIFO DRAW_BURST/POST_DRAW: 0x0C, then 0x04). 0xA2 reads 0xFF when empty (docs/probes/PROBE.TXT).
  // RDAT data waiting for the CPU sets DATA READY and clears FIFO EMPTY; a walk waiting for the CPU is not DRAWING.
  wire       gdc2_drawing = ((d_state != D_IDLE) && (d_state != D_RHOLD) && !d_kill) || pend_valid || rd_pend ||
                            (fig_pend && f_wait_done);
  wire [7:0] gdc2_status = {1'b0, stat_blank, stat_vsync, 1'b0, gdc2_drawing,
                            (gdc2_snd_cnt == 3'd0) && (rd_cnt == 3'd0) && !cf_busy_w, (cf_cnt == 5'd16),
                            (gdc2_snd_cnt != 3'd0) || (rd_cnt != 3'd0)};
  assign io_dout = (io_addr == 8'hA0) ? gdc2_status :
                   (io_addr == 8'hA2) ? gdc2_snd_q  : 8'hFF;

endmodule

// One clk_sys cycle in every PERIOD_NS, for the draw pacing.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk_sys, no reset port (acc powers up 0 via PROCASSINIT;
//    synchronous restart clears acc=0 and forces ce=0). SYS_CLOCK_HZ > 0, PERIOD_NS > 0, and
//    PERIOD_NS * SYS_CLOCK_HZ > 1e9 (strictly > 1 clk_sys per pulse) are guarded at elaboration.
// 2. Handshake: synchronous restart strobe; ce pulses high for 1 clk_sys cycle per PERIOD_NS.
// 3. Latency & mode asymmetry: combinational restart -> ce=0 on the same cycle; first ce after restart
//    occurs after floor(PERIOD_NS * SYS_CLOCK_HZ / 1e9) cycles.
// 4. Packing & valid ranges: restart and ce are 1-bit active-high signals.
/* verilator lint_off DECLFILENAME */
module pc9821_gdc2_pace #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter integer PERIOD_NS = 1400
) (
    input  wire clk_sys,
    input  wire restart,
    output wire ce
);
  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
    pc9821_gdc2_pace_requires_positive_sys_clock_hz u_err ();
  end endgenerate
  generate if (PERIOD_NS <= 0) begin : g_bad_period_ns
    pc9821_gdc2_pace_requires_positive_period_ns u_err ();
  end endgenerate

  function automatic longint gcd(input longint a, input longint b);
    longint x, y, t;
    x = a;
    y = b;
    while (y != 0) begin
      t = x % y;
      x = y;
      y = t;
    end
    return x;
  endfunction

  localparam bit     PARAMS_OK = (SYS_CLOCK_HZ > 0) && (PERIOD_NS > 0);
  localparam longint NUM_RAW   = 64'd1_000_000_000;
  localparam longint DEN_RAW   = PARAMS_OK ? (longint'(PERIOD_NS) * longint'(SYS_CLOCK_HZ)) : 64'd2_000_000_000;
  localparam longint G         = gcd(NUM_RAW, DEN_RAW);
  localparam longint NUM       = NUM_RAW / G;
  localparam longint DEN       = DEN_RAW / G;
  localparam integer W         = (DEN + NUM > 0) ? $clog2(DEN + NUM + 1) : 1;

  generate if (PARAMS_OK && (NUM >= DEN)) begin : g_too_fast
    pc9821_gdc2_pace_period_needs_more_than_one_clk_sys too_fast ();
  end endgenerate

  reg  [W-1:0] acc = '0;
  wire [W-1:0] sum = acc + W'(NUM);
  wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN)};
  assign ce = !restart && !dif[W];
  wire [W-1:0] acc_n = restart ? '0 : ce ? dif[W-1:0] : sum;
  always @(posedge clk_sys)
    acc <= acc_n;
endmodule
/* verilator lint_on DECLFILENAME */

`default_nettype wire
