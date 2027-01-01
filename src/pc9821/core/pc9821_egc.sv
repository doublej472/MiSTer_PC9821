// The EGC: shifter, raster operation, compare read and write mask over the four GVRAM planes. State names and the
// shifter follow NP2kai mem/memegc.c; compare reads follow docs/probes/egc-conformance/ (README.md there).
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Post-reset, an
//    internal 32-cycle scrub clears the M10K ring banks (scrubbing=1), holding off
//    S_IDLE acceptance until complete.
// 2. Handshake:
//    - reg_* / reg_shift_we: live EGC register inputs latched at S_IDLE accept.
//      reg_shift_we is a 1-cycle re-arm pulse; if pulsed while busy, it is latched
//      in shift_arm_pend and deferred until S_IDLE. In addition, when the shifter is
//      already armed (`sft_fresh`), a live change in `{reg_sft[12], reg_sft[7:0]}`
//      relative to the last armed value (`sft_rewritten`) re-arms the shifter at
//      S_IDLE without requiring a separate `reg_shift_we` pulse.
//    - cpu_*: registered request/response (`cpu_valid` held level -> 1-cycle
//      `cpu_ready` accept pulse; reads return 1-cycle `cpu_resp_valid` + `cpu_dout`).
//      Caller MUST release `cpu_valid` low between consecutive accesses (`S_HOLD`
//      bubble; enforced by sim-only `$fatal`).
//    - cl_*: 4-plane column-access client port. `cl_valid` holds with stable
//      `cl_write`/`cl_addr`/`cl_wbe`/`cl_burst`/`cl_wdata`/`cl_wdata2` until the
//      1-cycle `cl_ready` accept pulse; `cl_done` is a 1-cycle completion pulse
//      (paired with `cl_rdata` on reads, 1 pulse per fetched column on read bursts,
//      and 1 completion pulse for single-column writes).
//    - dbg_*: observability outputs (`dbg_busy` held level; `dbg_egc_txn` and
//      `dbg_egc_unit` 1-cycle event pulses).
// 3. Latency & mode asymmetry:
//    - cpu_ready: asserted at S_IDLE accept for writes and `cpu_be==4'b0000` no-ops;
//      asserted at S_EVAL->S_HOLD completion for reads, with `cpu_resp_valid` 1 cycle
//      later in S_HOLD (so a `cpu_be==4'b0000` read asserts `cpu_ready` in S_IDLE and
//      `cpu_resp_valid` with `32'hFFFF_FFFF` in S_HOLD).
//    - cl_burst writes vs single writes: 2-column full-plane writes (`cl_burst=1`,
//      `cl_write=1`, `S_WR_B_ACC`) advance immediately on `cl_valid && cl_ready`
//      without waiting for `cl_done`; single-column writes (`cl_burst=0`, `cl_write=1`,
//      `S_WR_ACC`) wait for `cl_done` after `cl_ready`; reads (`cl_burst=1`,
//      `cl_write=0`, `S_RD_RESP`) collect one `cl_done` beat per fetched column from
//      `acc_col0` to `acc_col1`. Store latency is independent of the enabled plane
//      count (`docs/probes/XE10T-XE10.TXT`).
//    - Xe10 mode & shifter rules:
//      * `fgbg_sel == 2'b11` (`0x6000`) selects FG colour (same as `2'b10`) for both
//        word and byte direct stores (`ope_mode == 2'b10`; `docs/probes/XAUTO2-XE10-GVST.TXT`,
//        `docs/probes/KIT15-XE10-BS11.TXT`).
//      * A byte read under `PLOAD` (`reg_ope[9:8] == 2'b01`, or `2'b10` on writes)
//        fetches and loads the full aligned 16-bit word of the pattern register
//        (`docs/probes/XAUTO2-XE10-GVST.TXT`); byte stores with `ope_mode == 2'b10`
//        and `fgbg_sel == 2'b00` write the pattern register byte (`docs/probes/KIT14-XE10-PWD.TXT`).
//      * Writing `0x4AC` (`reg_sft`) mid-run does not re-arm an active shifter run;
//        `sft_rewritten` re-arms only while `sft_fresh == 1` before the first unit
//        (`docs/probes/KIT15-XE10-SHRA2.TXT`).
// 4. Packing & valid ranges:
//    - `cpu_offset[14:0]`: byte offset inside a 32 KiB GVRAM plane; `cpu_offset[1:0]`
//      is ignored (dword-aligned base `{cpu_offset[14:2], 2'b00}`; active byte lanes
//      within the dword travel in `cpu_be[3:0]`).
//    - `cl_*` column-access packing:
//      * `cl_addr[15:0]` = `{cpu_page, dword_offset[14:2], column[1:0]}` (1-byte column
//        address across the 4-plane 64 KiB GVRAM space).
//      * `cl_wbe[3:0]`: on writes (`cl_write=1`), a 4-plane write enable mask (`bit p`
//        enables plane `p` in `0..3`, always `4'hF` on `cl_burst=1`); on read bursts
//        (`cl_write=0, cl_burst=1`), a 4-column span mask (`bit c` marks column `c` in
//        the dword that must be fetched).
//      * `cl_wdata[31:0]` / `cl_rdata[31:0]`: plane `p` (`0..3`) byte lives in
//        `[8*p +: 8]` (little-endian plane-per-byte packing).
//      * `cl_wdata2[63:0]`: 2-column write burst payload with beat 0 in `[31:0]`
//        (matching `cl_wdata`) and beat 1 (next column) in `[63:32]`.
//    - Used reg_* bit slices (all other bits ignored):
//      reg_access[3:0] (active-low plane enables 0..3);
//      reg_fgbg[14:13] (fgbg_sel), reg_fgbg[9:8] (read_plane);
//      reg_ope[13:0] ([13] cmprd, [12:11] mode, [10] sftcpu, [9:8] pat, [7:0] ROP);
//      reg_fg[15:0], reg_mask[15:0], reg_bg[15:0];
//      reg_sft[12] (dir), reg_sft[7:4] (dstbit), reg_sft[3:0] (srcbit);
//      reg_leng[11:0] (bit length - 1; remain in 1..4096).
//    - cpu_be[3:0]: full 4-bit range handled safely (`4'b0000` is accepted in S_IDLE,
//      with read response `32'hFFFF_FFFF` in S_HOLD; contiguous patterns 0001, 0010,
//      0100, 1000, 0011, 0110, 1100, 0111, 1110, 1111 decompose into byte/aligned-word
//      units matching NP2kai; non-contiguous patterns with holes have no x86/NP2kai
//      counterpart and step their set lanes deterministically via word_unit/
//      next_set_lane without stalling).

`timescale 1ns / 1ps
`default_nettype none

/* verilator lint_off DECLFILENAME */
package pc9821_egc_pkg;
  typedef enum logic [3:0] {
    EGC_IDLE     = 4'd0,
    EGC_RD_RESP  = 4'd1,
    EGC_EVAL     = 4'd2,
    EGC_WR       = 4'd3,
    EGC_WR_ACC   = 4'd4,
    EGC_RESP2    = 4'd5,
    EGC_HOLD     = 4'd6,
    EGC_WR_B_ACC = 4'd7,
    EGC_FEED     = 4'd8,
    EGC_STEP_LO  = 4'd9,
    EGC_STEP_HI  = 4'd10,
    EGC_COMMIT   = 4'd11
  } egc_state_e;
endpackage
/* verilator lint_on DECLFILENAME */

module pc9821_egc (
    input wire clk,
    input wire reset,

    /* verilator lint_off UNUSEDSIGNAL */
    input wire [15:0] reg_access,
    input wire [15:0] reg_fgbg,
    input wire [15:0] reg_ope,
    input wire [15:0] reg_fg,
    input wire [15:0] reg_mask,
    input wire [15:0] reg_bg,
    input wire [15:0] reg_sft,
    input wire [15:0] reg_leng,
    // Re-arms the shifter (memegc.c:50 `void egcshift(void)`).
    input wire        reg_shift_we,
    /* verilator lint_on UNUSEDSIGNAL */

    input wire        cpu_page,
    input wire [14:0] cpu_offset,
    input wire [31:0] cpu_din,
    input wire [3:0]  cpu_be,
    input wire        cpu_valid,
    input wire        cpu_write,
    output wire [31:0] cpu_dout,
    output reg        cpu_ready,
    output reg        cpu_resp_valid,

    output reg         cl_valid,
    input  wire        cl_ready,
    output reg         cl_write,
    output reg  [15:0] cl_addr,
    output wire [31:0] cl_wdata,
    output reg  [3:0]  cl_wbe,
    output reg         cl_burst,
    output wire [63:0] cl_wdata2,
    input  wire [31:0] cl_rdata,
    input  wire        cl_done,

    output wire        dbg_busy,

    output wire        dbg_egc_txn,
    output wire        dbg_egc_unit
);

  import pc9821_egc_pkg::*;

  reg [3:0]  acc_access;
  reg [3:0]  acc_fgbg;
  reg [13:0] acc_ope;
  reg [15:0] acc_fg;
  reg [15:0] acc_mask;
  reg [15:0] acc_bg;
  reg [8:0]  acc_sft;
  reg [11:0] acc_leng;

  wire        plane_en[0:3];
  assign plane_en[0] = !acc_access[0];
  assign plane_en[1] = !acc_access[1];
  assign plane_en[2] = !acc_access[2];
  assign plane_en[3] = !acc_access[3];

  wire [1:0]  fgbg_sel   = acc_fgbg[1:0];
  wire [1:0]  read_plane = acc_fgbg[3:2];
  // A byte store under 0x6000 takes FG, as 0x4000 (docs/probes/KIT15-XE10-BS11.TXT:45 `cfg=F11_BL c16=1
  // p0=00010203FF05`); NP2kai feeds the shifter (memegc.c:1024 `default:` of egc_opeb's fgbg switch).
  wire        byte_no_color = (fgbg_sel == 2'b00);
  // OPE bit 13 compares whatever 0x4A2 selects (RD21, RD22_PATSEL, CK00_*_MASK, B08_CMP_*, RD10_RAMP_*). NP2kai has
  // no compare (memegc.c:1318 `return(LOADINTELWORD(mem + addr))`); MAME makes it depend on the selector
  // (pc9801_v.cpp:878 `egc_color_pat(0)`).
  wire        ope_cmprd  = acc_ope[13];
  wire        ope_sftcpu = acc_ope[10];
  wire [1:0]  ope_mode   = acc_ope[12:11];
  wire        pat_rd     = (acc_ope[9:8] == 2'b01);
  wire        pat_wr     = (acc_ope[9:8] == 2'b10);

  // NP2kai io/egc.c:11 `static const UINT16 maskword[16][4]`.
  function [15:0] colour_plane(input [15:0] colour, input [1:0] p);
    begin
      colour_plane = colour[{2'b0, p}] ? 16'hFFFF : 16'h0000;
    end
  endfunction

  // The operations that read the destination: NP2kai's opefn[] classes (memegc.c:935 `opefn[256]`).
  wire rop_needs_dst = |((acc_ope[7:0] ^ (acc_ope[7:0] >> 2)) & 8'h33);

  reg [15:0] pat_r0, pat_r1, pat_r2, pat_r3;
  reg [15:0] sd_r0, sd_r1, sd_r2, sd_r3;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] sdata  [0:3];
  assign sdata[0] = sd_r0;
  assign sdata[1] = sd_r1;
  assign sdata[2] = sd_r2;
  assign sdata[3] = sd_r3;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [15:0] srcmask;
  reg [12:0] remain;
  reg [5:0]  stack;
  reg [3:0]  dstbit;
  reg [3:0]  srcbit;
  // NP2kai's egc.buf and its pointers.
  reg [5:0]  inptr, outptr;
  wire [2:0] sft_src8 = acc_sft[2:0];
  wire [2:0] sft_dst8 = acc_sft[6:4];
  wire       sft_dir  = acc_sft[8];
  wire       sft_moved = (sft_src8 != sft_dst8);
  wire       sft_right = (sft_src8 > sft_dst8);
  wire [2:0] efunc   = sft_dir ? (sft_right ? 3'd5 : (sft_moved ? 3'd3 : 3'd1))
                               : (sft_right ? 3'd4 : (sft_moved ? 3'd2 : 3'd0));
  wire [3:0] e_s8l   = sft_right ? (sft_src8 - sft_dst8) : (8 - (sft_dst8 - sft_src8));
  wire [3:0] e_s8r   = sft_right ? (8 - (sft_src8 - sft_dst8)) : (sft_dst8 - sft_src8);

  reg [31:0] lastvram [0:3];

  // bytemask_d0/d1 are u0/u1 reversed (memegc.c:36 `bytemask_d0[64]`, :23 `bytemask_u0[64]`).
  function [7:0] bitrev8(input [7:0] v);
    integer k;
    begin
      for (k = 0; k < 8; k = k + 1) bitrev8[k] = v[7 - k];
    end
  endfunction

  // memegc.c:23 `bytemask_u0[64]`, :33 `bytemask_u1[8]`
  function [7:0] mask_u0(input [5:0] idx);
    begin
      mask_u0 = (8'hFF << (3'd7 - idx[5:3])) >> idx[2:0];
    end
  endfunction

  function [7:0] mask_u1(input [2:0] idx);
    begin
      mask_u1 = 8'hFF << (3'd7 - idx);
    end
  endfunction

  // memegc.c:109 `egcsftb_upn_sub`, :285 `egcsftb_upl_sub`
  function [24:0] mask_step(input [3:0] db, input [12:0] rm);
    reg [7:0]  m;
    reg [12:0] rm_out;
    reg [3:0]  db_out;
    begin
      if (db >= 4'd8) begin
        m = 8'h00; rm_out = rm; db_out = db - 4'd8;
      end else if (db != 4'd0) begin
        if ({9'd0, db} + rm >= 13'd8) begin
          m = mask_u0({2'b0, db} + 6'd56);
          rm_out = rm - (13'd8 - {9'd0, db});
        end else begin
          /* verilator lint_off WIDTHEXPAND */
          /* verilator lint_off WIDTHTRUNC */
          m = mask_u0({2'b0, db} + ((rm - 13'd1) << 3)); rm_out = 13'd0;
        end
        /* verilator lint_on WIDTHEXPAND */
        /* verilator lint_on WIDTHTRUNC */
        db_out = 4'd0;
      end else if (rm >= 13'd8) begin
        m = 8'hFF; rm_out = rm - 13'd8; db_out = 4'd0;
      end else begin
        m = mask_u1(rm[2:0] - 3'd1); rm_out = 13'd0; db_out = 4'd0;
      end
      mask_step = {sft_dir ? bitrev8(m) : m, rm_out, db_out};
    end
  endfunction

  function [1:0] first_lane(input [3:0] be);
    begin
      first_lane = be[0] ? 2'd0 :
                   be[1] ? 2'd1 :
                   be[2] ? 2'd2 :
                   be[3] ? 2'd3 : 2'd0;
    end
  endfunction

  // A 3-byte access is two odd words, so three byte operations (memegc.c:1422 `memegc_wr16(address, (REG16)value)`,
  // :1406 `egc_writebyte(addr, (REG8)value)`).
  function word_unit(input [3:0] be, input [1:0] lane);
    begin
      word_unit = !lane[0] && (lane != 2'd3) && be[lane] && be[lane + 2'd1] &&
                  (be != 4'b1110) && (be != 4'b0111);
    end
  endfunction

  function [2:0] next_be_col(input [3:0] be, input [2:0] from);
    integer i;
    begin
      next_be_col = 3'd4;
      for (i = 3; i >= 0; i = i - 1)
        if (be[i] && (i[2:0] >= from)) next_be_col = i[2:0];
    end
  endfunction

  function [2:0] last_be_col(input [3:0] be);
    integer i;
    begin
      last_be_col = 3'd4;
      for (i = 0; i <= 3; i = i + 1)
        if (be[i]) last_be_col = i[2:0];
    end
  endfunction

  // Byte-enable sets with a hole have no counterpart in NP2kai.
  function [3:0] next_set_lane(input [3:0] be, input [3:0] from);
    integer i;
    begin
      next_set_lane = 4'd4;
      for (i = 3; i >= 0; i = i - 1)
        if (be[i] && (i[3:0] >= from)) next_set_lane = i[3:0];
    end
  endfunction

  wire [1:0] cpu_lane0 = (((cpu_be == 4'b0110) || (cpu_be == 4'b1110)) && reg_sft[12])
                           ? 2'd2 : first_lane(cpu_be);

  localparam egc_state_e S_IDLE = EGC_IDLE, S_RD_RESP = EGC_RD_RESP, S_EVAL = EGC_EVAL,
             S_WR = EGC_WR, S_WR_ACC = EGC_WR_ACC, S_HOLD = EGC_HOLD,
             S_WR_B_ACC = EGC_WR_B_ACC, S_FEED = EGC_FEED, S_STEP_LO = EGC_STEP_LO,
             S_STEP_HI = EGC_STEP_HI, S_COMMIT = EGC_COMMIT;

  pc9821_egc_pkg::egc_state_e state;
  assign dbg_busy = (state != S_IDLE);
  reg        req_acc;
  reg [1:0]  plane_idx;
  reg [3:0]  unit_lane;
  reg        unit_word;
  reg        unit_write;
  reg        unit_read;
  reg [31:0] acc_din;
  reg [3:0]  acc_be;
  /* verilator lint_off UNUSEDSIGNAL */ // acc_off[1:0] replaced by unit_lane[1:0]
  reg [14:0] acc_off;
  /* verilator lint_on UNUSEDSIGNAL */
  reg        acc_page;
  reg [31:0] resp_data;
  assign cpu_dout = resp_data;
  reg        dword_valid;

  wire [4:0]  unit_shift = unit_lane[1] ? 5'd16 : 5'd0;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [14:0] unit_off   = {acc_off[14:2], unit_lane[1:0]};
  wire        unit_ext   = unit_lane[0];
  /* verilator lint_on UNUSEDSIGNAL */
  wire [14:0] unit_dword = {unit_off[14:2], 2'b00};

  // A byte read loads the whole aligned word of the pattern register (docs/probes/XAUTO2-XE10-GVST.TXT:31 `cfg=PWB`, :33 `cfg=PRB`).
  function [3:0] word_cols(input [3:0] be);
    begin
      word_cols = be | {be[2], be[3], be[0], be[1]};
    end
  endfunction
  wire [3:0] cpu_fetch_be = (reg_ope[9:8] == 2'b01) ? word_cols(cpu_be) : cpu_be;
  wire [3:0] acc_fetch_be = (unit_write ? pat_wr : pat_rd) ? word_cols(acc_be) : acc_be;
  wire [2:0] cpu_col0 = next_be_col(cpu_fetch_be, 3'd0);
  wire [2:0] acc_col0 = next_be_col(acc_fetch_be, 3'd0);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [2:0] acc_col1_full = last_be_col(acc_fetch_be);
  wire [1:0] acc_col1 = acc_col1_full[1:0];
  /* verilator lint_on UNUSEDSIGNAL */

  // Store time does not depend on the enabled planes (docs/probes/XE10T-XE10.TXT:175 `EGCWP1`, :182 `EGCWP2`, :189 `EGCWP3`, :196 `EGCWP4`).
  reg  [2:0]  pl;
  wire        in_loop   = (state == S_EVAL) || (state == S_COMMIT);
  wire        loop_last = in_loop && pl[2];
  wire [1:0]  pa        = (state == S_STEP_HI) ? 2'd0 : pl[1:0];
  wire        st_load   = (state == S_STEP_HI) || (in_loop && !pl[2]);
  wire [1:0]  pb        = pl[1:0] - 2'd1;
  reg  [7:0]  st_lo, st_hi;
  reg  [31:0] wacc_lo, wacc_hi;
  reg  [3:0]  wbe_lo, wbe_hi;
  reg  [15:0] cmp_acc;
  reg  [15:0] rp_pick;

  wire        produce_commit_step = loop_last;

  wire [15:0] quad_word [0:3];
  wire [7:0]  quad_byte [0:3];
  /* verilator lint_off WIDTHTRUNC */
  wire [15:0] cpu_word = acc_din[unit_shift +: 16];
  wire [7:0]  cpu_byte = acc_din[{unit_lane, 3'b000} +: 8];

  genvar gp;

  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_extract
      assign quad_word[gp] = lastvram[gp][unit_shift +: 16];
      assign quad_byte[gp] = lastvram[gp][{unit_lane, 3'b000} +: 8];
    end
  endgenerate

  wire [31:0] lv_b = lastvram[pb];
  wire [15:0] dq_w = lv_b[unit_shift +: 16];
  wire [7:0]  dq_b = lv_b[{unit_lane, 3'b000} +: 8];
  /* verilator lint_on WIDTHTRUNC */
  wire [7:0]  wold_hi = (unit_lane == 4'd0) ? lv_b[15:8] :
                        (unit_lane == 4'd1) ? lv_b[23:16] : lv_b[31:24];

  // Which writes feed the shifter (memegc.c:1004 `egc_opeb`, :1042 `egc_opew`).
  wire feed_from_cpu = unit_write &&
                       ((ope_mode == 2'b10 && (unit_word || (ope_sftcpu && byte_no_color))) ||
                        (ope_mode == 2'b01 && ope_sftcpu) ||
                        (ope_mode == 2'b00 && unit_word));
  wire feed_from_mem = unit_read && !ope_sftcpu;
  wire do_produce    = feed_from_cpu || feed_from_mem;

  wire [7:0] feed_lo [0:3];
  wire [7:0] feed_hi [0:3];
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_feed
      assign feed_lo[gp] = unit_write ? (unit_word ? cpu_word[7:0] : cpu_byte)
                                      : (unit_word ? quad_word[gp][7:0]
                                                   : quad_byte[gp]);
      assign feed_hi[gp] = unit_write ? cpu_word[15:8] : quad_word[gp][15:8];
    end
  endgenerate

  // The feed is gated at stack <= 16 (memegc.c:613 `if (egc.stack <= 16)`), the ring write is not (memegc.c:642
  // `egc.inptr[ 0] = (UINT8)value`).
  wire       feed_gate   = (stack <= 6'd16);
  wire [5:0]  fd_lo = (unit_word && sft_dir) ? (inptr - 6'd1) : inptr;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [5:0]  fd_hi = (unit_word && sft_dir) ? inptr : (inptr + 6'd1);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [5:0]  outptr_feed = outptr + ((feed_gate && unit_word && (srcbit >= 4'd8))
                                      ? (sft_dir ? -6'd1 : 6'd1) : 6'd0);
  wire [5:0]  base3  = sft_dir ? (outptr_feed - 6'd2) : outptr_feed;
  wire [4:0]  b3_m   = base3[5:1];
  wire [4:0]  b3_m1  = b3_m + 5'd1;
  wire [4:0]  ra_e   = (state == S_FEED) ? b3_m : b3_m1;
  wire [4:0]  ra_o   = (state == S_FEED) ? b3_m : (b3_m + {4'd0, base3[0]});
  reg  [31:0] ebuf_e_q, ebuf_o_q;
  reg  [31:0] win_s0;
  reg         byp0_hit;
  wire [7:0]  win_0 = win_s0[{pa, 3'b000} +: 8];
  wire [7:0]  win_e = ebuf_e_q[{pa, 3'b000} +: 8];
  wire [7:0]  win_o = ebuf_o_q[{pa, 3'b000} +: 8];
  wire [5:0]  win_k = sft_dir ? 6'd2 : 6'd0;
  function [7:0] rd(input [5:0] r);
    begin
      case (r + win_k)
        6'd0:    rd = win_0;
        6'd1:    rd = base3[0] ? win_e : win_o;
        default: rd = base3[0] ? win_o : win_e;
      endcase
    end
  endfunction

  function [7:0] sub_data(input [5:0] o, input [3:0] db);
    reg [7:0] b0, nb;
    reg       z;
    reg [3:0] k;
    reg [15:0] f;
    begin
      b0 = rd(o);
      nb = rd(o + (sft_dir ? 6'h3F : 6'd1));
      z  = !sft_moved || (!sft_right && (db != 4'd0));
      k  = !sft_moved ? 4'd0 : sft_dir ? e_s8r : e_s8l;
      if (sft_dir || !sft_moved) f = z ? {b0, 8'd0} : {nb, b0};
      else                       f = z ? {8'd0, b0} : {b0, nb};
      f = f << k;
      sub_data = f[15:8];
    end
  endfunction

  // A step with dstbit >= 8 emits nothing (memegc.c:111 `if (egc.dstbit >= 8)`).
  function [5:0] sub_move(input [3:0] db);
    begin
      if (db >= 4'd8) sub_move = 6'd0;
      else case (efunc)
        3'd0, 3'd4: sub_move = 6'd1;
        3'd2:       sub_move = (db != 4'd0) ? 6'd0 : 6'd1;
        3'd1, 3'd5: sub_move = 6'h3F;
        default:    sub_move = (db != 4'd0) ? 6'd0 : 6'h3F;
      endcase
    end
  endfunction

  // A feed adds 16 - srcbit, or 8 - srcbit for a byte (memegc.c:618 `egc.stack += (16 - egc.srcbit)`, :597
  // `egc.stack += (8 - egc.srcbit)`).
  wire [5:0] stack_add = unit_word ? (6'd16 - {2'd0, srcbit})
                                    : ((srcbit >= 4'd8) ? 6'd0
                                                        : (6'd8 - {2'd0, srcbit[2:0]}));
  wire [5:0] stack_fed = feed_gate ? (stack + stack_add) : stack;
  wire [5:0] stack_room = unit_word ? (6'd16 - {2'd0, dstbit})
                                    : (6'd8 - {2'd0, dstbit});
  wire        produce_gated = (stack_fed < stack_room);

  wire [24:0] step_lo = mask_step(dstbit, remain);
  wire [7:0]  m_lo_c  = produce_gated ? 8'h00 : step_lo[24:17];
  wire [12:0] rem1_c  = produce_gated ? remain : step_lo[16:4];
  wire [3:0]  dblo_c  = produce_gated ? dstbit : step_lo[3:0];
  reg  [12:0] pr_remain_1;
  reg  [3:0]  pr_db_lo;

  wire        produce_hi = !produce_gated && unit_word && (pr_remain_1 != 13'd0);
  wire [24:0] step_hi = mask_step(pr_db_lo, pr_remain_1);
  wire [7:0]  m_hi_c   = produce_hi ? step_hi[24:17] : 8'h00;
  wire [12:0] remn_c   = produce_hi ? step_hi[16:4] : pr_remain_1;
  wire [3:0]  dbn_c    = produce_hi ? step_hi[3:0] : pr_db_lo;
  reg  [12:0] pr_remain_n;
  reg  [3:0]  pr_db_n;

  wire [15:0] srcmask_n   = (unit_word && sft_dir) ? {m_lo_c, m_hi_c} : {m_hi_c, m_lo_c};
  // A byte feed leaves the other lane's srcmask (memegc.c:607 `egc.srcmask._b[ext] = 0xff`).
  wire [15:0] srcmask_u   = unit_word ? srcmask_n :
                            (unit_ext ? {m_lo_c, srcmask[7:0]} : {srcmask[15:8], m_lo_c});
  // egc_opew uses the srcmask from after the step (memegc.c:1050 `egc.mask2.w &= egc.srcmask.w`).
  wire [15:0] srcmask_eff = do_produce ? srcmask_u : srcmask;
  reg  [15:0] srcmask_q;
  wire [5:0] stack_n     = produce_gated ? stack_fed : (stack_fed - stack_room);
  // srcbit moves only inside the gate (memegc.c:592 `if (egc.stack <= 16)`).
  wire [3:0]  srcbit_n    = !feed_gate ? srcbit
                            : unit_word ? 4'd0
                            : ((srcbit >= 4'd8) ? (srcbit - 4'd8) : 4'd0);
  wire        shifter_rearm = !produce_gated && (pr_remain_n == 13'd0);

  // memegc.c:145 `egcsftb_dnn_sub`, :331 `egcsftb_dnl_sub`
  wire db_early   = (dstbit >= 4'd8);
  wire prod_hi_ok = unit_word && (sft_dir ? (!produce_gated && !db_early) : produce_hi);
  wire prod_lo_ok = !produce_gated && (unit_word && sft_dir ? produce_hi : !db_early);
  wire [5:0] mv1 = sub_move(dstbit);
  wire [5:0] mv2 = produce_hi ? sub_move(pr_db_lo) : 6'd0;
  wire [5:0] mv_total = produce_gated ? 6'd0 : (mv1 + mv2);
  // memegc.c:614 `egc.inptr += 2`, :628 `egc.inptr -= 2`
  wire [5:0] inptr_n     = sft_dir ? (inptr - (unit_word ? 6'd2 : 6'd1))
                                   : (inptr + (unit_word ? 6'd2 : 6'd1));
  wire  [5:0] lane_d_lo  = (unit_word && sft_dir) ? mv1 : 6'd0;
  wire  [3:0] lane_db_lo = (unit_word && sft_dir) ? pr_db_lo : dstbit;
  wire  [5:0] lane_d_hi  = sft_dir ? 6'd0 : mv1;
  wire  [3:0] lane_db_hi = sft_dir ? dstbit : pr_db_lo;
  wire [15:0] sd_a     = (state == S_STEP_HI) ? sd_r0 : sd_r1;
  wire [7:0]  prod_lo  = prod_lo_ok ? sub_data(lane_d_lo, lane_db_lo)
                                    : (unit_ext ? sd_a[15:8] : sd_a[7:0]);
  wire [7:0]  prod_hi  = prod_hi_ok ? sub_data(lane_d_hi, lane_db_hi) : sd_a[15:8];

  // A unit that feeds nothing keeps egc_src (memegc.c:1027 `return(&egc_src)`).
  wire        held_src = produce_gated || !do_produce;
  wire [15:0] sd_b  = sd_r0;
  wire [15:0] sdn_b = unit_word ? {st_hi, st_lo} :
                      unit_ext  ? {st_lo, sd_b[7:0]} : {sd_b[15:8], st_lo};
  wire [15:0] src_b = held_src ? sd_b : sdn_b;
  // The pattern register latches before the raster operation (memegc.c:1337 `if ((egc.ope & 0x0300) == 0x0200)`).
  // A compare read latches all four planes, a normal read the selected one, PLOAD_W all four (EGCREAD.CSV RD17_P_*,
  // RD02_PAT_S0..S3, B05_PLOAD_READ; EGCWRITE.CSV W10_PLOADW_CAPTURE). Games read once per word so (ReC98 th01/hardware/egcrect.cpp:23).
  wire        lat_b = (unit_write && pat_wr) ||
                      (unit_read && pat_rd && (ope_cmprd || (pb == read_plane)));
  wire [15:0] pr_b  = pat_r0;
  wire [15:0] patreg_new = lat_b ? dq_w : pr_b;
  wire [15:0] fgc_b = colour_plane(acc_fg, pb);
  wire [15:0] bgc_b = colour_plane(acc_bg, pb);
  wire [15:0] pat_b = (fgbg_sel == 2'b01) ? bgc_b :
                      (fgbg_sel == 2'b10) ? fgc_b :
                      (fgbg_sel == 2'b11) ? (pb[1] ? bgc_b : fgc_b) :
                      (pat_rd ? src_b : patreg_new);
  wire [15:0] patreg_data_b = (fgbg_sel == 2'b01) ? bgc_b :
                              fgbg_sel[1]         ? fgc_b : patreg_new;   // 11 is FG (docs/probes/XAUTO2-XE10-GVST.TXT:65)

  // memegc.c:935 `opefn[256]`
  wire [15:0] rop_b;
  genvar gb;
  generate
    for (gb = 0; gb < 16; gb = gb + 1) begin : g_rop_bit
      assign rop_b[gb] = acc_ope[{1'b0, src_b[gb], dq_w[gb], pat_b[gb]}];
    end
  endgenerate

  // Words (memegc.c:1042 `egc_opew`).
  wire [15:0] mask2_w = acc_mask & ((state == S_STEP_HI) ? srcmask_eff : srcmask_q);
  wire [15:0] word_data_b = (ope_mode == 2'b10) ? patreg_data_b :
                            (ope_mode == 2'b01) ? rop_b : cpu_word;
  // Bytes (memegc.c:1004 `egc_opeb`). Only shifter data is masked with srcmask (:1012
  // `egc.mask2.w &= egc.srcmask.w`). Selector 00 stores the pattern byte, as the word path
  // (docs/probes/KIT14-XE10-PWD.TXT:29-30 `cfg=PWD c16=0 p0=000102030405`, `cfg=PWD0 c16=0 p0=00010203040B`).
  wire [7:0] mask_b_sft = mask2_w[8*{2'b0, unit_ext} +: 8];
  wire [7:0] mask_b_reg = acc_mask[8*{2'b0, unit_ext} +: 8];
  wire [7:0] byte_data_b =
      (ope_mode == 2'b01) ? (unit_ext ? rop_b[15:8] : rop_b[7:0]) :
      (ope_mode == 2'b10) ? ((fgbg_sel == 2'b01) ? bgc_b[7:0] :
                             fgbg_sel[1]         ? fgc_b[7:0] :
                             (unit_ext ? patreg_new[15:8] : patreg_new[7:0])) :
      cpu_byte;
  wire [7:0] byte_mask =
      (ope_mode == 2'b01) ? mask_b_sft :
      (ope_mode == 2'b10) ? (byte_no_color ? mask_b_sft : mask_b_reg) :
      mask_b_reg;
  wire [15:0] wmask_w  = unit_word ? mask2_w : {2{byte_mask}};
  wire [7:0]  wmask_lo = wmask_w[7:0];
  wire [7:0]  wmask_hi = unit_word ? wmask_w[15:8] : 8'h00;
  wire [15:0] wdata_b  = unit_word ? word_data_b : {2{byte_data_b}};
  wire [7:0]  wr_byte_lo = (wdata_b[7:0]  & wmask_lo) | (dq_b    & ~wmask_lo);
  wire [7:0]  wr_byte_hi = (wdata_b[15:8] & wmask_hi) | (wold_hi & ~wmask_hi);
  wire        wr_lane_lo = plane_en[pb] && (wmask_lo != 8'h00);
  wire        wr_lane_hi = plane_en[pb] && unit_word && (wmask_hi != 8'h00);

  wire any_plane_en = plane_en[0] || plane_en[1] || plane_en[2] || plane_en[3];
  wire unit_needs_rmw = any_plane_en &&
                        ((wmask_lo != 8'hFF && wmask_lo != 8'h00) ||
                         (unit_word && wmask_hi != 8'hFF && wmask_hi != 8'h00));
  wire need_read_w = rop_needs_dst || (pat_wr && unit_write) || unit_needs_rmw;
  wire eval_fetch = (unit_read || need_read_w) && !dword_valid;

  // A SHIFT_CPU read returns the READ plane (memegc.c:1120 `return(mem[ad + planead[pl]])`). A compare read
  // returns a pixel mask against FG over the enabled planes, not shifted (EGCREAD.CSV RD13/RD14/RD21/RD22); NP2kai
  // returns memory, and MAME ignores the enables.
  wire [15:0] eq_b = !plane_en[pb] ? 16'hFFFF :
                     unit_word     ? ~(dq_w ^ fgc_b) : {8'hFF, ~(dq_b ^ fgc_b[7:0])};
  wire [15:0] cmp_now  = (pb == 2'd0) ? eq_b : (cmp_acc & eq_b);
  wire [15:0] pick_b   = ope_sftcpu ? (unit_word ? dq_w : {8'h00, dq_b}) :
                         unit_word  ? {st_hi, st_lo} :
                                      {8'h00, held_src ? (unit_ext ? sd_b[15:8] : sd_b[7:0]) : st_lo};
  wire [15:0] pick_now = (pb == read_plane) ? pick_b : rp_pick;
  wire [15:0] resp_piece = ope_cmprd ? cmp_now : pick_now;

  wire [31:0] feed_lo_w = {feed_lo[3], feed_lo[2], feed_lo[1], feed_lo[0]};
  wire [31:0] feed_hi_w = {feed_hi[3], feed_hi[2], feed_hi[1], feed_hi[0]};
  // Not gated by the stack (memegc.c:642 `egc.inptr[ 0] = (UINT8)value`).
  wire        feed_commit = (state == S_FEED) && do_produce;
  wire        fd_even = !fd_lo[0];
  wire [4:0]  fd_lo_k = fd_lo[5:1];
  wire [4:0]  fd_hi_k = fd_hi[5:1];
  wire        we_e    = feed_commit && (fd_even || unit_word);
  wire        we_o    = feed_commit && (!fd_even || unit_word);
  wire [4:0]  wa_e    = fd_even ? fd_lo_k : fd_hi_k;
  wire [4:0]  wa_o    = fd_even ? fd_hi_k : fd_lo_k;
  wire [31:0] wd_e    = fd_even ? feed_lo_w : feed_hi_w;
  wire [31:0] wd_o    = fd_even ? feed_hi_w : feed_lo_w;
  reg  [4:0] scrub;
  reg        scrubbing;
  wire       scrub_we = scrubbing;
  // Simple dual-port 32x32 M10K banks (1 M10K each): S_FEED reads slot 0 into win_s0 on S_STEP_LO
  // (with same-cycle write bypass), then S_STEP_LO reads slots 1 and 2 onto ebuf_e_q/ebuf_o_q.
  wire       eb_we_e = scrub_we || we_e;
  wire       eb_we_o = scrub_we || we_o;
  wire [4:0] eb_wa_e = scrub_we ? scrub : wa_e;
  wire [4:0] eb_wa_o = scrub_we ? scrub : wa_o;
  wire [31:0] eb_wd_e = scrub_we ? 32'd0 : wd_e;
  wire [31:0] eb_wd_o = scrub_we ? 32'd0 : wd_o;
  generate
    if (1) begin : u_ebuf_e
      (* ramstyle = "M10K, no_rw_check" *) reg [31:0] ram [0:31];
      always @(posedge clk) begin
        if (eb_we_e) ram[eb_wa_e] <= eb_wd_e;
        ebuf_e_q <= ram[ra_e];
      end
    end
    if (1) begin : u_ebuf_o
      (* ramstyle = "M10K, no_rw_check" *) reg [31:0] ram [0:31];
      always @(posedge clk) begin
        if (eb_we_o) ram[eb_wa_o] <= eb_wd_o;
        ebuf_o_q <= ram[ra_o];
      end
    end
  endgenerate
  always @(posedge clk) begin
    if (reset) begin
      byp0_hit <= 1'b0;
      win_s0   <= 32'd0;
    end else begin
      if (state == S_FEED)
        byp0_hit <= base3[0] ? (we_o && (wa_o == b3_m)) : (we_e && (wa_e == b3_m));
      if (state == S_STEP_LO)
        win_s0 <= base3[0] ? (byp0_hit ? wd_o : ebuf_o_q)
                           : (byp0_hit ? wd_e : ebuf_e_q);
    end
  end

  wire [1:0] col_lo   = unit_lane[1:0];
  wire [1:0] col_last = unit_word ? (col_lo + 2'd1) : col_lo;
  wire       wsel_hi  = (plane_idx != col_lo);
  wire [3:0] cur_wbe  = wsel_hi ? wbe_hi : wbe_lo;
  wire       cur_en   = (cur_wbe != 4'h0);
  wire       wr_burst2 = unit_word && (wbe_lo == 4'hF) && (wbe_hi == 4'hF);
  assign cl_wdata  = wsel_hi ? wacc_hi : wacc_lo;
  assign cl_wdata2 = {wacc_hi, wacc_lo};

  // Odd word order (memegc.c:1405 `else if (!(egc.sft & 0x1000))`). The order across beats is not captured.
  function [3:0] byte_walk_next(input [3:0] be, input desc, input [3:0] cur);
    begin
      if (be == 4'b1110)
        byte_walk_next = desc ? ((cur == 4'd2) ? 4'd1 : (cur == 4'd1) ? 4'd3 : 4'd4)
                              : ((cur == 4'd1) ? 4'd2 : (cur == 4'd2) ? 4'd3 : 4'd4);
      else if (be == 4'b0111)
        byte_walk_next = desc ? ((cur == 4'd0) ? 4'd2 : (cur == 4'd2) ? 4'd1 : 4'd4)
                              : ((cur == 4'd0) ? 4'd1 : (cur == 4'd1) ? 4'd2 : 4'd4);
      else
        byte_walk_next = desc ? ((cur == 4'd2) ? 4'd1 : 4'd4)
                              : ((cur == 4'd1) ? 4'd2 : 4'd4);
    end
  endfunction

  // A 32-bit access is two words, low first (memegc.c:1422 `memegc_wr16(address, (REG16)value)`); an odd word is
  // two bytes.
  wire       byte_walk = (acc_be == 4'b0110) || (acc_be == 4'b1110) || (acc_be == 4'b0111);
  /* verilator lint_off WIDTHTRUNC */
  wire [3:0] next_lane = unit_lane + (unit_word ? 4'd2 : 4'd1);
  wire [3:0] next_set  = byte_walk ? byte_walk_next(acc_be, sft_dir, unit_lane)
                                   : next_set_lane(acc_be, next_lane);
  wire       more_units = (next_set <= 4'd3);
  wire       next_word = word_unit(acc_be, next_set[1:0]);
  /* verilator lint_on WIDTHTRUNC */

  assign dbg_egc_txn  = (state == S_IDLE) && cpu_valid && !scrubbing;
  assign dbg_egc_unit = produce_commit_step;

  reg  shift_arm_pend;
  // A shift written before a run's first unit re-arms with it: NP2kai re-arms on 0x4AC (io/egc.c:92
  // `egc.sft |= value;`, :93 `egcshift();`); the Xe10 keeps a run 0x4AC is written into
  // (docs/probes/KIT15-XE10-SHRA2.TXT:49 `cfg=W4AC5 c16=1 p0=000141270AD7935E`).
  reg        sft_fresh;
  reg  [8:0] sft_armed;
  wire       sft_rewritten = sft_fresh && ({reg_sft[12], reg_sft[7:0]} != sft_armed);
  wire shifter_arm = (state == S_IDLE) && (shift_arm_pend || reg_shift_we || sft_rewritten);
  wire cl_valid_set = ((state == S_STEP_HI) && !unit_read && eval_fetch &&
                       (acc_col0 != 3'd4)) ||
                      ((state == S_IDLE) && cpu_valid && !scrubbing && !cpu_write &&
                       (cpu_col0 != 3'd4)) ||
                      ((state == S_WR) && ((wr_burst2 && (plane_idx == col_lo)) || cur_en));
  integer sp;
  integer rp;
  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      plane_idx <= 2'd0;
      unit_lane <= 4'd0;
      unit_word <= 1'b0;
      unit_write <= 1'b0;
      unit_read <= 1'b0;
      acc_din <= 32'd0;
      acc_be <= 4'd0;
      acc_off <= 15'd0;
      acc_page  <= 1'b0;
      resp_data <= 32'hFFFF_FFFF;
      dword_valid <= 1'b0;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cl_valid <= 1'b0;
      cl_write <= 1'b0;
      cl_addr  <= 16'd0;
      cl_wbe   <= 4'hF;
      cl_burst  <= 1'b0;
      req_acc   <= 1'b0;
      pat_r0 <= 16'h0000; pat_r1 <= 16'h0000; pat_r2 <= 16'h0000; pat_r3 <= 16'h0000;
      sd_r0  <= 16'h0000; sd_r1  <= 16'h0000; sd_r2  <= 16'h0000; sd_r3  <= 16'h0000;
      for (sp = 0; sp < 4; sp = sp + 1) begin
        lastvram[sp] <= 32'h0000;
      end
      srcmask <= 16'hFFFF;
      // NP2kai io/egc.c:124 `egc.leng = 0x000f`.
      remain  <= 13'd16;
      stack   <= 6'd0;
      dstbit  <= 4'd0;
      srcbit  <= 4'd0;
      inptr   <= 6'd0;
      outptr  <= 6'd0;
      pr_remain_1 <= 13'd0;
      pr_db_lo <= 4'd0;
      pr_remain_n <= 13'd0;
      pr_db_n <= 4'd0;
      srcmask_q <= 16'hFFFF;
      pl       <= 3'd1;
      st_lo    <= 8'h00;
      st_hi    <= 8'h00;
      wacc_lo  <= 32'd0;
      wacc_hi  <= 32'd0;
      wbe_lo   <= 4'd0;
      wbe_hi   <= 4'd0;
      cmp_acc  <= 16'hFFFF;
      rp_pick  <= 16'h0000;
      acc_access <= 4'h0;
      acc_fgbg   <= 4'h0;
      acc_ope    <= 14'h0000;
      acc_fg     <= 16'h0000;
      acc_mask   <= 16'hFFFF;
      acc_bg     <= 16'h0000;
      acc_sft    <= 9'h000;
      acc_leng   <= 12'h00F;
      // synthesis translate_off
      acc_ref_access <= 16'hFFF0;
      acc_ref_fgbg   <= 16'h00FF;
      acc_ref_ope    <= 16'h0000;
      acc_ref_sft    <= 16'h0000;
      acc_ref_leng   <= 16'h000F;
      // synthesis translate_on
      shift_arm_pend <= 1'b0;
      sft_fresh      <= 1'b1;
      sft_armed      <= 9'h000;
      scrub          <= 5'd0;
      scrubbing      <= 1'b1;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      if (scrubbing) begin
        if (scrub == 5'd31) scrubbing <= 1'b0;
        scrub <= scrub + 5'd1;
      end
      if (state == S_STEP_LO) begin
        pr_remain_1 <= rem1_c;
        pr_db_lo    <= dblo_c;
      end
      if (state == S_STEP_HI) begin
        pr_remain_n <= remn_c;
        pr_db_n     <= dbn_c;
        srcmask_q   <= srcmask_eff;
      end

      if (st_load) begin
        st_lo <= prod_lo;
        st_hi <= prod_hi;
      end
      if (in_loop) begin
        {sd_r3, sd_r2, sd_r1, sd_r0} <= {do_produce ? sdn_b : sd_r0, sd_r3, sd_r2, sd_r1};
        {pat_r3, pat_r2, pat_r1, pat_r0} <= {patreg_new, pat_r3, pat_r2, pat_r1};
        wacc_lo <= {wr_byte_lo, wacc_lo[31:8]};
        wacc_hi <= {wr_byte_hi, wacc_hi[31:8]};
        wbe_lo  <= {wr_lane_lo, wbe_lo[3:1]};
        wbe_hi  <= {wr_lane_hi, wbe_hi[3:1]};
        cmp_acc <= cmp_now;
        rp_pick <= pick_now;
      end

      cl_valid <= cl_valid_set | (cl_valid & ~cl_ready);
      if (cl_valid && cl_ready) req_acc <= 1'b1;

      // A re-arm (pulsed on a 0x4AE write) sets srcmask to 0xFFFF (NP2kai io/egc.c:93
      // `egcshift();`, :94 `egc.srcmask.w = 0xffff`).
      if (shifter_arm) begin
        remain  <= {1'd0, reg_leng[11:0]} + 13'd1;
        stack   <= 6'd0;
        srcbit  <= reg_sft[3:0];
        dstbit  <= reg_sft[7:4];
        srcmask <= 16'hFFFF;
        inptr   <= reg_sft[12] ? 6'd32 : 6'd0;
        outptr  <= reg_sft[12] ? 6'd32 : 6'd0;
      end
      if (shifter_arm)    shift_arm_pend <= 1'b0;
      else if (reg_shift_we) shift_arm_pend <= 1'b1;
      if (shifter_arm) begin
        sft_fresh <= 1'b1;
        sft_armed <= {reg_sft[12], reg_sft[7:0]};
      end

      if (produce_commit_step) begin
        if (do_produce) begin
          sft_fresh <= shifter_rearm;
          if (shifter_rearm) sft_armed <= acc_sft;
          srcmask <= srcmask_u;
          stack   <= shifter_rearm ? 6'd0 : stack_n;
          dstbit  <= shifter_rearm ? acc_sft[7:4] : pr_db_n;
          srcbit  <= shifter_rearm ? acc_sft[3:0] : srcbit_n;
          remain  <= shifter_rearm ? ({1'b0, acc_leng} + 13'd1) : pr_remain_n;
          if (shifter_rearm) begin
            inptr  <= sft_dir ? 6'd32 : 6'd0;
            outptr <= sft_dir ? 6'd32 : 6'd0;
          end else begin
            if (feed_gate) inptr <= inptr_n;
            outptr <= outptr_feed + (produce_gated ? 6'd0 : mv_total);
          end
        end
        if (unit_read) begin
          if (unit_word) resp_data[unit_shift +: 16] <= resp_piece;
          /* verilator lint_off WIDTHTRUNC */
          else           resp_data[{unit_lane, 3'b000} +: 8] <= resp_piece[7:0];
        /* verilator lint_on WIDTHTRUNC */
        end
      end

      case (state)
        S_FEED:    state <= S_STEP_LO;
        S_STEP_LO: state <= S_STEP_HI;
        S_STEP_HI: begin
          pl <= 3'd1;
          if (unit_read) state <= S_EVAL;
          else if (eval_fetch && (acc_col0 != 3'd4)) begin
            plane_idx <= acc_col0[1:0];
            cl_write <= 1'b0;
            cl_burst <= 1'b1;
            cl_addr  <= {acc_page, unit_dword + {13'd0, acc_col0[1:0]}};
            cl_wbe   <= acc_fetch_be;
            req_acc  <= 1'b0;
            state    <= S_RD_RESP;
          end else begin
            if (eval_fetch) dword_valid <= 1'b1;
            state <= S_COMMIT;
          end
        end
        S_COMMIT: begin
          if (!pl[2]) pl <= pl + 3'd1;
          else begin
            plane_idx <= col_lo;
            cl_burst  <= 1'b0;
            state     <= S_WR;
          end
        end

        S_IDLE: if (cpu_valid && !scrubbing) begin
          if (cpu_be == 4'b0000) begin
            cpu_ready  <= 1'b1;
            unit_write <= cpu_write;
            unit_read  <= !cpu_write;
            resp_data  <= 32'hFFFF_FFFF;
            state      <= S_HOLD;
          end else begin
          acc_din <= cpu_din;
          acc_be <= cpu_be;
          acc_off <= cpu_offset;
          acc_page  <= cpu_page;
          acc_access <= reg_access[3:0];
          acc_fgbg   <= {reg_fgbg[9:8], reg_fgbg[14:13]};
          acc_ope    <= reg_ope[13:0];
          acc_fg     <= reg_fg;
          acc_mask   <= reg_mask;
          acc_bg     <= reg_bg;
          acc_sft    <= {reg_sft[12], reg_sft[7:0]};
          acc_leng   <= reg_leng[11:0];
          // synthesis translate_off
          acc_ref_access <= reg_access;
          acc_ref_fgbg   <= reg_fgbg;
          acc_ref_ope    <= reg_ope;
          acc_ref_sft    <= reg_sft;
          acc_ref_leng   <= reg_leng;
          // synthesis translate_on
          unit_lane <= {2'b0, cpu_lane0};
          unit_write <= cpu_write;
          unit_read <= !cpu_write;
          if (cpu_write) cpu_ready <= 1'b1;
          unit_word <= word_unit(cpu_be, cpu_lane0);
          resp_data <= 32'hFFFF_FFFF;
          dword_valid <= 1'b0;
          if (!cpu_write && (cpu_col0 != 3'd4)) begin
            plane_idx <= cpu_col0[1:0];
            cl_write <= 1'b0;
            cl_burst <= 1'b1;
            cl_addr  <= {cpu_page, cpu_offset[14:2], cpu_col0[1:0]};
            cl_wbe   <= cpu_fetch_be;
            req_acc  <= 1'b0;
            state    <= S_RD_RESP;
          end else if (!cpu_write) begin
            dword_valid <= 1'b1;
            state <= S_FEED;
          end else state <= S_FEED;
          end
        end

        S_RD_RESP: if (cl_done && req_acc) begin
          for (rp = 0; rp < 4; rp = rp + 1)
            lastvram[rp][{plane_idx, 3'b000} +: 8] <=
                cl_rdata[{rp[1:0], 3'b000} +: 8];
          if (plane_idx == acc_col1) begin
            cl_burst    <= 1'b0;
            dword_valid <= 1'b1;
            state <= unit_write ? S_COMMIT : S_FEED;
          end else begin
            plane_idx <= plane_idx + 2'd1;
          end
        end

        S_EVAL: begin
          if (!pl[2]) pl <= pl + 3'd1;
          else if (more_units) begin
            unit_lane <= next_set;
            unit_word <= next_word;
            state <= S_FEED;
          end else begin
            cpu_ready <= 1'b1;
            state <= S_HOLD;
          end
        end

        S_WR: begin
          if (wr_burst2 && plane_idx == col_lo) begin
            cl_burst  <= 1'b1;
            cl_write  <= 1'b1;
            cl_addr   <= {acc_page, unit_dword + {13'd0, col_lo}};
            cl_wbe    <= 4'hF;
            req_acc   <= 1'b0;
            state     <= S_WR_B_ACC;
          end else if (cur_en) begin
            cl_burst <= 1'b0;
            cl_write <= 1'b1;
            cl_addr  <= {acc_page, unit_dword + {13'd0, plane_idx}};
            cl_wbe   <= cur_wbe;
            req_acc  <= 1'b0;
            state    <= S_WR_ACC;
          end else if (plane_idx == col_last) begin
            if (more_units) begin
              unit_lane <= next_set;
              unit_word <= next_word;
              state <= S_FEED;
            end else begin
              state <= S_HOLD;
            end
          end else begin
            plane_idx <= plane_idx + 2'd1;
          end
        end
        S_WR_ACC: if (cl_done && req_acc) begin
          if (plane_idx != col_last) begin
            plane_idx <= plane_idx + 2'd1;
            state <= S_WR;
          end else if (more_units) begin
            unit_lane <= next_set;
            unit_word <= next_word;
            state <= S_FEED;
          end else begin
            state <= S_HOLD;
          end
        end

        S_WR_B_ACC: if (cl_valid && cl_ready) begin
          cl_burst <= 1'b0;
          if (more_units) begin
            unit_lane <= next_set;
            unit_word <= next_word;
            state <= S_FEED;
          end else begin
            state <= S_HOLD;
          end
        end

        S_HOLD: begin
          if (unit_read) cpu_resp_valid <= 1'b1;
          state <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end

  // Declared ranges (checked in simulation): LENG is 12 bits and remain = LENG + 1
  // (NP2kai mem/memegc.c:54 `egc.remain = LOW12(egc.leng) + 1`); a feed adds at most 16 while stack <= 16
  // (mem/memegc.c:613 `if (egc.stack <= 16)`).
  localparam [12:0] REMAIN_MAX = 13'd4096;
  localparam [5:0]  STACK_MAX  = 6'd32;
  // synthesis translate_off
  always @(posedge clk) if (!reset) begin
    if (stack > STACK_MAX)
      $fatal(1, "pc9821_egc: stack %0d past its declared range %0d", stack, STACK_MAX);
    if (remain == 13'd0 || remain > REMAIN_MAX)
      $fatal(1, "pc9821_egc: remain %0d outside 1..%0d", remain, REMAIN_MAX);
  end
  // synthesis translate_on

  // synthesis translate_off
  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] acc_ref_access, acc_ref_fgbg, acc_ref_ope, acc_ref_sft, acc_ref_leng;
  /* verilator lint_on UNUSEDSIGNAL */
  integer fi;
  always @(posedge clk) if (!reset) begin
    if (acc_access !== acc_ref_access[3:0])
      $fatal(1, "pc9821_egc snapshot fence: acc_access %0h != %0h", acc_access, acc_ref_access[3:0]);
    if (acc_fgbg !== {acc_ref_fgbg[9:8], acc_ref_fgbg[14:13]})
      $fatal(1, "pc9821_egc snapshot fence: acc_fgbg %0h != %0h", acc_fgbg,
             {acc_ref_fgbg[9:8], acc_ref_fgbg[14:13]});
    if (acc_ope !== acc_ref_ope[13:0])
      $fatal(1, "pc9821_egc snapshot fence: acc_ope %0h != %0h", acc_ope, acc_ref_ope[13:0]);
    if (acc_sft !== {acc_ref_sft[12], acc_ref_sft[7:0]})
      $fatal(1, "pc9821_egc snapshot fence: acc_sft %0h != %0h", acc_sft,
             {acc_ref_sft[12], acc_ref_sft[7:0]});
    if (acc_leng !== acc_ref_leng[11:0])
      $fatal(1, "pc9821_egc snapshot fence: acc_leng %0h != %0h", acc_leng, acc_ref_leng[11:0]);
    for (fi = 0; fi < 4; fi = fi + 1)
      if (plane_en[fi] !== !acc_ref_access[fi])
        $fatal(1, "pc9821_egc snapshot fence: plane_en[%0d]", fi);
    if (fgbg_sel !== acc_ref_fgbg[14:13])   $fatal(1, "pc9821_egc snapshot fence: fgbg_sel");
    if (read_plane !== acc_ref_fgbg[9:8])   $fatal(1, "pc9821_egc snapshot fence: read_plane");
    if (ope_cmprd !== acc_ref_ope[13])      $fatal(1, "pc9821_egc snapshot fence: ope_cmprd");
    if (ope_sftcpu !== acc_ref_ope[10])     $fatal(1, "pc9821_egc snapshot fence: ope_sftcpu");
    if (ope_mode !== acc_ref_ope[12:11])    $fatal(1, "pc9821_egc snapshot fence: ope_mode");
    if (pat_rd !== (acc_ref_ope[9:8] == 2'b01)) $fatal(1, "pc9821_egc snapshot fence: pat_rd");
    if (pat_wr !== (acc_ref_ope[9:8] == 2'b10)) $fatal(1, "pc9821_egc snapshot fence: pat_wr");
    if (rop_needs_dst !==
        |((acc_ref_ope[7:0] ^ (acc_ref_ope[7:0] >> 2)) & 8'h33))
      $fatal(1, "pc9821_egc snapshot fence: rop_needs_dst");
    if (sft_src8 !== acc_ref_sft[2:0])      $fatal(1, "pc9821_egc snapshot fence: sft_src8");
    if (sft_dst8 !== acc_ref_sft[6:4])      $fatal(1, "pc9821_egc snapshot fence: sft_dst8");
    if (sft_dir  !== acc_ref_sft[12])       $fatal(1, "pc9821_egc snapshot fence: sft_dir");
    if (sft_moved !== (acc_ref_sft[2:0] != acc_ref_sft[6:4]))
      $fatal(1, "pc9821_egc snapshot fence: sft_moved");
    if (sft_right !== (acc_ref_sft[2:0] > acc_ref_sft[6:4]))
      $fatal(1, "pc9821_egc snapshot fence: sft_right");
    for (fi = 0; fi < 16; fi = fi + 1)
      if (rop_b[fi] !== acc_ref_ope[{1'b0, src_b[fi], dq_w[fi], pat_b[fi]}])
        $fatal(1, "pc9821_egc snapshot fence: rop_b[%0d]", fi);
  end
  // synthesis translate_on

  // synthesis translate_off
  reg        sf_win;
  reg        sf_hi;
  reg [5:0]  sf_outptr, sf_inptr, sf_stack, sf_outptr_feed, sf_ebuf_base;
  reg [3:0]  sf_srcbit, sf_dstbit, sf_db_lo;
  reg [12:0] sf_remain, sf_remain_1;
  reg [15:0] sf_srcmask;
  reg        sf_unit_word;
  always @(posedge clk) begin
    if (reset) begin
      sf_win <= 1'b0;
      sf_hi  <= 1'b0;
    end else begin
      if (sf_win) begin
        if ({outptr, inptr, stack, srcbit, dstbit, remain, srcmask, unit_word} !==
            {sf_outptr, sf_inptr, sf_stack, sf_srcbit, sf_dstbit, sf_remain, sf_srcmask,
             sf_unit_word})
          $fatal(1, "pc9821_egc stability fence: shifter state moved inside a produce (state %0d: outptr %0h/%0h stack %0h/%0h remain %0h/%0h)",
                 state, outptr, sf_outptr, stack, sf_stack, remain, sf_remain);
        if ({outptr_feed, base3} !== {sf_outptr_feed, sf_ebuf_base})
          $fatal(1, "pc9821_egc stability fence: the ring window moved inside a produce");
        if (sf_hi && ({pr_db_lo, pr_remain_1} !== {sf_db_lo, sf_remain_1}))
          $fatal(1, "pc9821_egc stability fence: the step_lo latches moved after S_STEP_LO");
      end
      if (state == S_FEED) begin
        sf_win         <= 1'b1;
        sf_outptr      <= outptr;
        sf_inptr       <= inptr;
        sf_stack       <= stack;
        sf_srcbit      <= srcbit;
        sf_dstbit      <= dstbit;
        sf_remain      <= remain;
        sf_srcmask     <= srcmask;
        sf_unit_word   <= unit_word;
        sf_outptr_feed <= outptr_feed;
        sf_ebuf_base   <= base3;
      end else if (produce_commit_step)
        sf_win <= 1'b0;
      if (state == S_STEP_LO) begin
        sf_hi       <= 1'b1;
        sf_db_lo    <= dblo_c;
        sf_remain_1 <= rem1_c;
      end else if (produce_commit_step)
        sf_hi <= 1'b0;
    end
  end
  // synthesis translate_on

  // synthesis translate_off
  reg hold_q;
  reg req_live;
  wire cpu_take = (state == S_IDLE) && cpu_valid && !scrubbing;
  always @(posedge clk) begin
    if (reset) begin
      hold_q   <= 1'b0;
      req_live <= 1'b0;
    end else begin
      if ((state == S_HOLD) && hold_q)
        $fatal(1, "pc9821_egc: S_HOLD lasted more than one cycle - the bubble must not observe cpu_valid (R6)");
      if (cpu_take && req_live)
        $fatal(1, "pc9821_egc: cpu_valid was never released between two EGC accesses - the accept gap is what the unconditional S_HOLD bubble rests on (R6/R8)");
      hold_q <= (state == S_HOLD);
      if (!cpu_valid)  req_live <= 1'b0;
      else if (cpu_take) req_live <= 1'b1;
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
