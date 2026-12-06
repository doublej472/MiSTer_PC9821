// Bench-only copy of the plane-parallel EGC as shipped before the serial EGC (pc9821 81c98be5, pc9821_egc.sv): the old
// side of tb_pc9821_egc_serial_equiv. Never part of a build list.

// State names are NP2kai's (mem/memegc.c, io/egc.c). Descending direction: bytemask_d0/d1 and `(cur >> l) | (prev << r)`.
// The source stream is NP2kai's egc.buf: the feed writes at inptr, the produce reads at outptr, which trails it.

`default_nettype none

module pc9821_egc_par (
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
    // Shifter re-arm: NP2kai egcshift(), mem/memegc.c:51-107.
    input wire        reg_shift_we,
  /* verilator lint_on UNUSEDSIGNAL */

    input wire        cpu_page,
    input wire [14:0] cpu_offset,
    input wire [1:0]  cpu_plane,
    input wire [31:0] cpu_din,
    input wire [3:0]  cpu_be,
    input wire        cpu_valid,
    input wire        cpu_write,
    output reg [31:0] cpu_dout,
    output reg        cpu_ready,
    output reg        cpu_resp_valid,

    output reg         cl_valid,
    input  wire        cl_ready,
    output reg         cl_write,
    output reg  [15:0] cl_addr,
    output reg  [31:0] cl_wdata,
    output reg  [3:0]  cl_datum0,
    output reg  [3:0]  cl_wbe,
    output reg         cl_burst,
    output reg  [63:0] cl_wdata2,
    input  wire [31:0] cl_rdata,
    input  wire        cl_done,

    output wire        dbg_busy,

    output wire        dbg_egc_txn,
    output wire        dbg_egc_unit
);

  import pc9821_egc_pkg::*;

  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] acc_access, acc_fgbg, acc_ope, acc_fg, acc_mask, acc_bg, acc_sft, acc_leng;
  /* verilator lint_on UNUSEDSIGNAL */

  wire        plane_en[0:3];
  assign plane_en[0] = !acc_access[0];   // NP2kai: active LOW (memegc.c:1157)
  assign plane_en[1] = !acc_access[1];
  assign plane_en[2] = !acc_access[2];
  assign plane_en[3] = !acc_access[3];

  wire [1:0]  fgbg_sel   = acc_fgbg[14:13];
  wire [1:0]  read_plane = acc_fgbg[9:8];
  // NP2kai egc_opeb: the byte path feeds the shifter and returns egc_src in the defaults of its fgbg switch (0x6000 falls into it); only 0x2000/0x4000 bypass it.
  wire        byte_no_color = (fgbg_sel == 2'b00) || (fgbg_sel == 2'b11);
  // COMPAREREAD is unconditional on 0x4A2's pattern source: EGCREAD.CSV RD22_PATSEL (the Xe10 returns the retained-FG mask 4492),
  // RD21 fixes the reference as the retained FG. NP2kai has no compare (mem/memegc.c:1170-1172); MAME gates it on the selector
  // (pc9801_v.cpp:866-874). See docs/probes/egc-conformance/.
  wire        ope_cmprd  = acc_ope[13];
  wire        ope_sftcpu = acc_ope[10];
  wire [1:0]  ope_mode   = acc_ope[12:11];
  wire        pat_rd     = (acc_ope[9:8] == 2'b01);
  wire        pat_wr     = (acc_ope[9:8] == 2'b10);

  // NP2kai maskword[value & 15] (io/egc.c:12-27).
  function [15:0] colour_plane(input [15:0] colour, input [1:0] p);
    begin
      colour_plane = colour[{2'b0, p}] ? 16'hFFFF : 16'h0000;
    end
  endfunction

  // Equivalent to NP2kai's opefn[] class decode (mem/memegc.c:935-997) for all 256 codes.
  wire rop_needs_dst = |((acc_ope[7:0] ^ (acc_ope[7:0] >> 2)) & 8'h33);

  reg [15:0] patreg [0:3];
  reg [15:0] sdata  [0:3];
  reg [15:0] srcmask;
  reg [12:0] remain;
  reg [5:0]  stack;
  reg [3:0]  dstbit;
  reg [3:0]  srcbit;
  // NP2kai egc.buf row buffer and egc.inptr/egc.outptr; efunc/e_s8l/e_s8r are egc.func/sft8bitl/sft8bitr (egcshift()).
  reg [5:0]  inptr, outptr;
  wire [2:0] efunc   = sft_dir ? (sft_right ? 3'd5 : (sft_moved ? 3'd3 : 3'd1))
                               : (sft_right ? 3'd4 : (sft_moved ? 3'd2 : 3'd0));
  wire [3:0] e_s8l   = sft_right ? (sft_src8 - sft_dst8) : (8 - (sft_dst8 - sft_src8));
  wire [3:0] e_s8r   = sft_right ? (8 - (sft_src8 - sft_dst8)) : (sft_dst8 - sft_src8);

  reg [31:0] lastvram [0:3];

  wire [2:0] sft_src8 = acc_sft[2:0];
  wire [2:0] sft_dst8 = acc_sft[6:4];
  wire       sft_dir  = acc_sft[12];
  wire       sft_moved = (sft_src8 != sft_dst8);
  wire       sft_right = (sft_src8 > sft_dst8);

  // NP2kai mem/memegc.c: bytemask_d0/d1 are bytemask_u0/u1 bit-reversed (:20-38 versus :40-54).
  function [7:0] bitrev8(input [7:0] v);
    integer k;
    begin
      for (k = 0; k < 8; k = k + 1) bitrev8[k] = v[7 - k];
    end
  endfunction

  // NP2kai bytemask_u0/u1: mem/memegc.c:26-38.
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

  // NP2kai egcsftb_upn_sub/upl_sub head: mem/memegc.c:109-137, :288-320.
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

  // 16-bit units: NP2kai memegc_wr16/rd16 split a 32-bit access into low 16 at addr and high 16 at addr+2; an odd start is two byte units
  // (memegc.c:1421-1424 over :1397-1413).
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
             S_WR = EGC_WR, S_WR_ACC = EGC_WR_ACC, S_RESP2 = EGC_RESP2, S_HOLD = EGC_HOLD,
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
  /* verilator lint_off UNUSEDSIGNAL */
  reg [14:0] acc_off;
  reg [1:0]  acc_plane;
  reg        acc_page;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [31:0] resp_data;
  reg        dword_valid;

  wire [4:0]  unit_shift = unit_lane[1] ? 5'd16 : 5'd0;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [14:0] unit_off   = {acc_off[14:2], unit_lane[1:0]};
  wire        unit_ext   = unit_lane[0];
  /* verilator lint_on UNUSEDSIGNAL */
  wire [14:0] unit_dword = {unit_off[14:2], 2'b00};

  wire [2:0] cpu_col0 = next_be_col(cpu_be, 3'd0);
  wire [2:0] acc_col0 = next_be_col(acc_be, 3'd0);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [2:0] acc_col1_full = last_be_col(acc_be);
  wire [1:0] acc_col1 = acc_col1_full[1:0];
  /* verilator lint_on UNUSEDSIGNAL */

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
      assign quad_word_q[gp] = lastvram[gp][unit_shift_q +: 16];
      assign quad_byte_q[gp] = lastvram[gp][{unit_lane_q, 3'b000} +: 8];
    end
  endgenerate

  /* verilator lint_on WIDTHTRUNC */
  // RL_MEMWRITE latches the pattern register from the destination before the ROP: mem/memegc.c:1337-1343.
  wire        produce_commit_step = (state == S_EVAL) || (state == S_COMMIT);
  wire        pat_latch_now = produce_commit_step &&
                              ((unit_read && pat_rd) || (unit_write && pat_wr));
  wire [15:0] pat_quad [0:3];
  wire [15:0] patreg_lat [0:3];
  wire [15:0] fgc_quad [0:3];
  wire [15:0] bgc_quad [0:3];
  wire [15:0] patreg_data [0:3];
  wire [15:0] cmp_w_eq [0:3];
  wire [7:0]  cmp_b_eq [0:3];
  wire [15:0] quad_word_q [0:3];
  wire [7:0]  quad_byte_q [0:3];
  wire [15:0] src_word [0:3];
  // A write's PLOAD_W loads all four planes: W10_PLOADW_CAPTURE, EGCWRITE.CSV.
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_quad
      wire pat_latch_plane = !(unit_read && pat_rd) || (gp[1:0] == read_plane);
      assign patreg_lat[gp] = (!pat_latch_now || !pat_latch_plane) ? patreg[gp] :
                              unit_word     ? quad_word[gp] :
                              unit_ext      ? {quad_byte[gp], patreg[gp][7:0]}
                                            : {patreg[gp][15:8], quad_byte[gp]};
      assign fgc_quad[gp] = colour_plane(acc_fg, gp[1:0]);
      assign bgc_quad[gp] = colour_plane(acc_bg, gp[1:0]);
      assign cmp_w_eq[gp] = plane_en[gp] ? ~(quad_word_q[gp] ^ fgc_quad[gp]) : 16'hFFFF;
      assign cmp_b_eq[gp] = plane_en[gp] ? ~(quad_byte_q[gp] ^ fgc_quad[gp][7:0]) : 8'hFF;
      assign pat_quad[gp] =
          (fgbg_sel == 2'b01) ? bgc_quad[gp] :
          (fgbg_sel == 2'b10) ? fgc_quad[gp] :
          (fgbg_sel == 2'b11) ? (gp[1] ? bgc_quad[gp] : fgc_quad[gp]) :
          (pat_rd ? src_word[gp] : patreg_lat[gp]);
      assign patreg_data[gp] =
          (fgbg_sel == 2'b01) ? bgc_quad[gp] :
          (fgbg_sel == 2'b10) ? fgc_quad[gp] : patreg_lat[gp];
    end
  endgenerate

  // NP2kai feeds: the byte WS_PATREG feed lives only in the switch default, so bgc/fgc never reach it (memegc.c egc_opeb/egc_opew).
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

  // NP2kai egcsftb_*_sub: mem/memegc.c:109-369; feed gate `if (egc.stack <= 16)` in shiftinput_byte/incw/decw: :590-637.
  wire       feed_gate   = (stack <= 6'd16);
  wire [5:0]  fd_lo = (unit_word && sft_dir) ? (inptr - 6'd1) : inptr;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [5:0]  fd_hi = (unit_word && sft_dir) ? inptr : (inptr + 6'd1);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [5:0]  outptr_feed = outptr + ((feed_gate && unit_word && (srcbit >= 4'd8))
                                      ? (sft_dir ? -6'd1 : 6'd1) : 6'd0);
  wire [5:0]  ebuf_base = outptr_feed - (sft_dir ? 6'd2 : 6'd1);
  wire [4:0]  ebuf_m    = ebuf_base[5:1];
  wire [31:0] ebuf_e_q0, ebuf_e_q1, ebuf_o_q0, ebuf_o_q1;
  function [7:0] rd(input [1:0] p, input [5:0] a);
    reg [31:0] w;
    begin
      case (a - ebuf_base)
        6'd0:    w = ebuf_base[0] ? ebuf_o_q0 : ebuf_e_q0;
        6'd1:    w = ebuf_base[0] ? ebuf_e_q0 : ebuf_o_q0;
        6'd2:    w = ebuf_base[0] ? ebuf_o_q1 : ebuf_e_q1;
        default: w = ebuf_base[0] ? ebuf_e_q1 : ebuf_o_q1;
      endcase
      rd = w[{p, 3'b000} +: 8];
    end
  endfunction

  function [7:0] sub_data(input [1:0] p, input [5:0] o, input [3:0] db);
    reg [7:0] b0, b1, bm0, bm1;
    begin
      b0 = rd(p, o); b1 = rd(p, o + 6'd1);
      case (efunc)
        3'd0, 3'd1: sub_data = b0;
        3'd2: sub_data = (db != 4'd0) ? (b0 >> e_s8r)
                                      : ((b0 << e_s8l) | (b1 >> e_s8r));
        3'd4: sub_data = (b0 << e_s8l) | (b1 >> e_s8r);
        3'd3: begin bm0 = rd(p, o - 6'd1); bm1 = rd(p, o);
                    sub_data = (db != 4'd0) ? (b0 << e_s8r)
                                            : ((bm1 >> e_s8l) | (bm0 << e_s8r)); end
        default: begin bm0 = rd(p, o - 6'd1); bm1 = rd(p, o);
                    sub_data = (bm1 >> e_s8l) | (bm0 << e_s8r); end
      endcase
    end
  endfunction

  // A dstbit >= 8 step emits nothing and does not move: memegc.c:109-119.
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
  // NP2kai egc.srcmask is 16-bit; a byte feed writes only srcmask._b[ext] (memegc.c shiftinput_byte + egcsftb_*0).
  wire [15:0] srcmask_u   = unit_word ? srcmask_n :
                            (unit_ext ? {m_lo_c, srcmask[7:0]} : {srcmask[15:8], m_lo_c});
  wire        produce_now = (state == S_STEP_HI) && do_produce;
  // NP2kai shiftinput_* add to the stack unconditionally; only the produce step is gated.
  wire [5:0] stack_n     = produce_gated ? stack_fed : (stack_fed - stack_room);
  // NP2kai updates srcbit only inside the feed's `if (egc.stack <= 16)` block (mem/memegc.c:590-637).
  wire [3:0]  srcbit_n    = !feed_gate ? srcbit
                            : unit_word ? 4'd0
                            : ((srcbit >= 4'd8) ? (srcbit - 4'd8) : 4'd0);
  wire        shifter_rearm = !produce_gated && (pr_remain_n == 13'd0);

  // A byte unit runs one sub call: NP2kai egcsftb_*0 (memegc.c:145-179, :331-369).
  reg [7:0] prod_lo [0:3];
  reg [7:0] prod_hi [0:3];
  reg [7:0] pr_prod_lo [0:3];
  reg [7:0] sbyte_next [0:3];
  reg [7:0] pr_prod_hi [0:3];
  reg       commit_q;
  reg       do_prod_q;
  reg       sbyte_held_q;
  reg [3:0] unit_lane_q;
  reg       unit_word_q;
  wire [4:0] unit_shift_q = unit_lane_q[1] ? 5'd16 : 5'd0;
  wire       unit_ext_q   = unit_lane_q[0];
  wire [15:0] sdata_next [0:3];
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_src_word
      assign sdata_next[gp] = unit_word_q ? {pr_prod_hi[gp], pr_prod_lo[gp]} :
                              unit_ext_q  ? {pr_prod_lo[gp], sdata[gp][7:0]} :
                                            {sdata[gp][15:8], pr_prod_lo[gp]};
      assign src_word[gp] = sbyte_held_q ? sdata[gp] : sdata_next[gp];
    end
  endgenerate
  wire db_early   = (dstbit >= 4'd8);
  wire prod_hi_ok = unit_word && (sft_dir ? (!produce_gated && !db_early) : produce_hi);
  wire prod_lo_ok = !produce_gated && (unit_word && sft_dir ? produce_hi : !db_early);
  wire [5:0] mv1 = sub_move(dstbit);
  wire [5:0] mv2 = produce_hi ? sub_move(pr_db_lo) : 6'd0;
  wire [5:0] mv_total = produce_gated ? 6'd0 : (mv1 + mv2);
  // NP2kai shiftinput_incw/decw move inptr +2, skipped when the stack is past 16 (memegc.c:590-640).
  wire [5:0] inptr_n     = sft_dir ? (inptr - (unit_word ? 6'd2 : 6'd1))
                                   : (inptr + (unit_word ? 6'd2 : 6'd1));
  wire        lane_hi_phase = produce_commit_step;
  wire  [5:0] lane_o  = lane_hi_phase ? (sft_dir ? outptr_feed : outptr_feed + mv1)
                                      : ((unit_word && sft_dir) ? outptr_feed + mv1 : outptr_feed);
  wire  [3:0] lane_db = lane_hi_phase ? (sft_dir ? dstbit : pr_db_lo)
                                      : ((unit_word && sft_dir) ? pr_db_lo : dstbit);
  integer pp;
  always @* begin
    for (pp = 0; pp < 4; pp = pp + 1) begin
      prod_lo[pp] = prod_lo_ok
                      ? sub_data(pp[1:0], lane_o, lane_db)
                      : (unit_ext ? sdata[pp][15:8] : sdata[pp][7:0]);
      prod_hi[pp] = prod_hi_ok
                      ? sub_data(pp[1:0], lane_o, lane_db)
                      : sdata[pp][15:8];
      // NP2kai byte WS_PATREG default returns egc_src.
      sbyte_next[pp] = sbyte_held_q
                         ? (unit_ext_q ? sdata[pp][15:8] : sdata[pp][7:0]) : pr_prod_lo[pp];
    end
  end

  // NP2kai opefn[] table: mem/memegc.c:935-997, class bodies :709-960.
  wire [15:0] rop_out [0:3];
  wire [7:0]  rop_out_byte [0:3];
  genvar gb;
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_rop
      wire [15:0] pat = pat_quad[gp];
      wire [15:0] src = src_word[gp];
      wire [15:0] dst = quad_word[gp];
      for (gb = 0; gb < 16; gb = gb + 1) begin : g_rop_bit
        assign rop_out[gp][gb] =
            acc_ope[{1'b0, src[gb], dst[gb], pat[gb]}];
      end
      assign rop_out_byte[gp] = unit_ext ? rop_out[gp][15:8] : rop_out[gp][7:0];
    end
  endgenerate

  // NP2kai egc_opew: `egc.mask2.w &= egc.srcmask.w` reads the register the feed commits at the same step.
  wire [15:0] mask2_w = acc_mask & (produce_now ? srcmask_u : srcmask);
  wire [15:0] word_data [0:3];
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_word_data
      assign word_data[gp] =
          (ope_mode == 2'b10) ? patreg_data[gp] :
          (ope_mode == 2'b01) ? rop_out[gp] : cpu_word;
    end
  endgenerate

  // NP2kai egc_opeb.
  wire [7:0] mask_b_sft = mask2_w[8*{2'b0, unit_ext} +: 8];
  wire [7:0] mask_b_reg = acc_mask[8*{2'b0, unit_ext} +: 8];
  wire [7:0] sbyte_fed [0:3];
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_sbyte_fed
      assign sbyte_fed[gp] = unit_ext ? src_word[gp][15:8] : src_word[gp][7:0];
    end
  endgenerate
  wire [7:0] byte_data [0:3];
  wire [7:0] byte_mask [0:3];
  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_byte_data
      assign byte_data[gp] =
          (ope_mode == 2'b01) ? rop_out_byte[gp] :
          (ope_mode == 2'b10) ? ((fgbg_sel == 2'b01) ? bgc_quad[gp][{unit_ext,3'b000} +: 8] :
                                 (fgbg_sel == 2'b10) ? fgc_quad[gp][{unit_ext,3'b000} +: 8] :
                                 sbyte_fed[gp]) :
          cpu_byte;
      // Colour-quad byte cases return before mask2 &= srcmask (memegc.c egc_opeb case 0x1000); 0x6000 takes the default.
      assign byte_mask[gp] =
          (ope_mode == 2'b01) ? mask_b_sft :
          (ope_mode == 2'b10) ? (byte_no_color ? mask_b_sft : mask_b_reg) :
          mask_b_reg;
    end
  endgenerate

  wire [15:0] wdata_bits [0:3];
  wire [15:0] wmask_bits [0:3];
  wire [7:0]  wold_lo    [0:3];
  wire [7:0]  wold_hi    [0:3];
  wire [3:0]  wr_be_p    [0:3];
  wire [31:0] wr_din_p   [0:3];
  wire [3:0]  col_wbe    [0:3];
  wire [31:0] col_wdata  [0:3];
  wire        col_en     [0:3];
  wire        unit_needs_rmw_p [0:3];

  generate
    for (gp = 0; gp < 4; gp = gp + 1) begin : g_col_plane
      wire [7:0] wmask_lo = wmask_bits[gp][7:0];
      wire [7:0] wmask_hi;
      wire [7:0] wdata_lo;
      wire [7:0] wdata_hi;
      wire       wr_lane_lo;
      wire       wr_lane_hi;
      wire [7:0] wr_byte_lo;
      wire [7:0] wr_byte_hi;

      assign wdata_bits[gp] = unit_word ? word_data[gp] : {2{byte_data[gp]}};
      assign wmask_bits[gp] = unit_word ? mask2_w : {2{byte_mask[gp]}};
      assign wmask_hi = unit_word ? wmask_bits[gp][15:8] : 8'h00;
      assign wdata_lo = wdata_bits[gp][7:0];
      assign wdata_hi = wdata_bits[gp][15:8];
  /* verilator lint_off WIDTHTRUNC */
      assign wold_lo[gp] = lastvram[gp][{unit_lane, 3'b000} +: 8];
  /* verilator lint_on WIDTHTRUNC */
      assign wold_hi[gp] = (unit_lane == 4'd0) ? lastvram[gp][15:8] :
                           (unit_lane == 4'd1) ? lastvram[gp][23:16] :
                                                 lastvram[gp][31:24];
      assign wr_lane_lo = plane_en[gp] && (wmask_lo != 8'h00);
      assign wr_lane_hi = plane_en[gp] && unit_word && (wmask_hi != 8'h00);

      assign wr_be_p[gp] = (unit_lane == 4'd0) ? {2'b0, wr_lane_hi, wr_lane_lo} :
                           (unit_lane == 4'd1) ? {1'b0, wr_lane_hi, wr_lane_lo, 1'b0} :
                           (unit_lane == 4'd2) ? {wr_lane_hi, wr_lane_lo, 2'b0} :
                                                 {wr_lane_lo, 3'b0};
      assign wr_byte_lo = (wdata_lo & wmask_lo) | (wold_lo[gp] & ~wmask_lo);
      assign wr_byte_hi = (wdata_hi & wmask_hi) | (wold_hi[gp] & ~wmask_hi);
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
      assign wr_din_p[gp] = ({24'd0, wr_byte_lo} << {unit_lane, 3'b000}) |
                            (unit_word ? ({24'd0, wr_byte_hi} <<
                                          ({unit_lane, 3'b000} + 5'd8)) : 32'd0);

  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_on WIDTHTRUNC */
      assign unit_needs_rmw_p[gp] = (wmask_lo != 8'hFF && wr_lane_lo) ||
                                    (unit_word && wmask_hi != 8'hFF && wr_lane_hi);

      assign col_wbe[gp]   = {wr_be_p[3][gp], wr_be_p[2][gp],
                              wr_be_p[1][gp], wr_be_p[0][gp]};
      assign col_wdata[gp] = {wr_din_p[3][8*gp +: 8], wr_din_p[2][8*gp +: 8],
                              wr_din_p[1][8*gp +: 8], wr_din_p[0][8*gp +: 8]};
      assign col_en[gp]    = (col_wbe[gp] != 4'h0);
    end
  endgenerate

  wire need_read_w = rop_needs_dst || (pat_wr && unit_write) ||
                     unit_needs_rmw_p[0] || unit_needs_rmw_p[1] ||
                     unit_needs_rmw_p[2] || unit_needs_rmw_p[3];
  wire eval_fetch = (unit_read || need_read_w) && !dword_valid;

  wire [31:0] feed_lo_w = {feed_lo[3], feed_lo[2], feed_lo[1], feed_lo[0]};
  wire [31:0] feed_hi_w = {feed_hi[3], feed_hi[2], feed_hi[1], feed_hi[0]};
  // NP2kai EGCOPE_SHIFTB/SHIFTW write egc.inptr[] before shiftinput_* runs (mem/memegc.c:639-706): last writer wins past stack 16.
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
  wire [4:0]  ea0 = ebuf_m + {4'd0, ebuf_base[0]};
  wire [4:0]  ea1 = ea0 + 5'd1;
  wire [4:0]  oa0 = ebuf_m;
  wire [4:0]  oa1 = ebuf_m + 5'd1;
  reg  [4:0] scrub;
  reg        scrubbing;
  wire       scrub_we = scrubbing;
  pc9821_dpram #(.AW(5), .DW(32)) u_ebuf_e (
      .clock_a(clk), .address_a(scrub_we ? scrub : (we_e ? wa_e : ea0)),
      .data_a(scrub_we ? 32'd0 : wd_e), .wren_a(scrub_we | we_e), .q_a(ebuf_e_q0),
      .clock_b(clk), .en_b(1'b1), .address_b(ea1), .data_b(32'd0), .wren_b(1'b0), .q_b(ebuf_e_q1));
  pc9821_dpram #(.AW(5), .DW(32)) u_ebuf_o (
      .clock_a(clk), .address_a(scrub_we ? scrub : (we_o ? wa_o : oa0)),
      .data_a(scrub_we ? 32'd0 : wd_o), .wren_a(scrub_we | we_o), .q_a(ebuf_o_q0),
      .clock_b(clk), .en_b(1'b1), .address_b(oa1), .data_b(32'd0), .wren_b(1'b0), .q_b(ebuf_o_q1));

  wire wr_burst_lo = !col_en[2] && !col_en[3] && col_en[0] && col_en[1] &&
                     (col_wbe[0] == 4'hF) && (col_wbe[1] == 4'hF);
  wire wr_burst_hi = !col_en[0] && !col_en[1] && col_en[2] && col_en[3] &&
                     (col_wbe[2] == 4'hF) && (col_wbe[3] == 4'hF);
  wire wr_burst2 = wr_burst_lo || wr_burst_hi;
  wire [1:0]  wb_c0    = wr_burst_hi ? 2'd2 : 2'd0;
  wire [63:0] wb_data2 = wr_burst_hi ? {col_wdata[3], col_wdata[2]}
                                     : {col_wdata[1], col_wdata[0]};

  // NP2kai odd memegc_wr16/rd16 pair order (memegc.c:1421-1424 over :1397-1413); the cross-beat order against the 486's beat order is capture-pending on real hardware.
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

  // memegc_wr32/rd32 call wr16/rd16 at addr then addr+2; an odd address is two byte operations.
  wire       byte_walk = (acc_be == 4'b0110) || (acc_be == 4'b1110) || (acc_be == 4'b0111);
  /* verilator lint_off WIDTHTRUNC */
  wire [3:0] next_lane = unit_lane + (unit_word ? 4'd2 : 4'd1);
  wire [3:0] next_set  = byte_walk ? byte_walk_next(acc_be, acc_sft[12], unit_lane)
                                   : next_set_lane(acc_be, next_lane);
  wire       more_units = (next_set <= 4'd3);
  wire       next_word = word_unit(acc_be, next_set[1:0]);
  /* verilator lint_on WIDTHTRUNC */

  // SHIFT_CPU read returns the read plane: mem/memegc.c:1091-1098 `mem[ad + planead[pl]]`, pl = fgbg[9:8]; COMPAREREAD returns the retained-FG mask (EGCREAD.CSV RD21/RD22).
  wire [15:0] cmp_word = cmp_w_eq[0] & cmp_w_eq[1] & cmp_w_eq[2] & cmp_w_eq[3];
  wire [7:0]  cmp_byte = cmp_b_eq[0] & cmp_b_eq[1] & cmp_b_eq[2] & cmp_b_eq[3];
  wire [15:0] resp_word = ope_cmprd  ? cmp_word :
                          ope_sftcpu ? quad_word_q[read_plane] :
                          {pr_prod_hi[read_plane], pr_prod_lo[read_plane]};
  wire [7:0]  resp_byte = ope_cmprd  ? cmp_byte :
                          ope_sftcpu ? quad_byte_q[read_plane] :
                          sbyte_next[read_plane];

  assign dbg_egc_txn  = (state == S_IDLE) && cpu_valid && !scrubbing;
  assign dbg_egc_unit = produce_commit_step;

  reg  shift_arm_pend;
  wire shifter_arm = (state == S_IDLE) && (shift_arm_pend || reg_shift_we);
  wire cl_valid_set = ((state == S_STEP_HI) && !unit_read && eval_fetch &&
                       (acc_col0 != 3'd4)) ||
                      ((state == S_IDLE) && cpu_valid && !scrubbing && !cpu_write &&
                       (cpu_col0 != 3'd4)) ||
                      ((state == S_WR) && ((wr_burst2 && (plane_idx == 2'd0)) ||
                                           col_en[plane_idx]));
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
      acc_plane <= 2'd0;
      acc_page  <= 1'b0;
      resp_data <= 32'hFFFF_FFFF;
      dword_valid <= 1'b0;
      cpu_dout <= 32'hFFFF_FFFF;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cl_valid <= 1'b0;
      cl_write <= 1'b0;
      cl_addr  <= 16'd0;
      cl_wdata <= 32'd0;
      cl_datum0 <= 4'b1111;
      cl_wbe   <= 4'hF;
      cl_burst  <= 1'b0;
      cl_wdata2 <= 64'd0;
      req_acc   <= 1'b0;
      for (sp = 0; sp < 4; sp = sp + 1) begin
        patreg[sp] <= 16'h0000;
        sdata[sp]  <= 16'h0000;
        lastvram[sp] <= 32'h0000;
      end
      srcmask <= 16'hFFFF;
      // NP2kai egc_reset ends in egcshift() at leng 0x000F (io/egc.c:69-80): remain is 16.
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
      for (sp = 0; sp < 4; sp = sp + 1) pr_prod_lo[sp] <= 8'h00;
      for (sp = 0; sp < 4; sp = sp + 1) pr_prod_hi[sp] <= 8'h00;
      commit_q     <= 1'b0;
      do_prod_q    <= 1'b0;
      sbyte_held_q <= 1'b0;
      unit_word_q  <= 1'b0;
      unit_lane_q  <= 4'd0;
      acc_access <= 16'hFFF0;
      acc_fgbg   <= 16'h00FF;
      acc_ope    <= 16'h0000;
      acc_fg     <= 16'h0000;
      acc_mask   <= 16'hFFFF;
      acc_bg     <= 16'h0000;
      acc_sft    <= 16'h0000;
      acc_leng   <= 16'h000F;
      shift_arm_pend <= 1'b0;
      scrub          <= 5'd0;
      scrubbing      <= 1'b1;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      commit_q  <= 1'b0;
      do_prod_q <= 1'b0;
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
        for (sp = 0; sp < 4; sp = sp + 1) pr_prod_lo[sp] <= prod_lo[sp];
      end

      cl_valid <= cl_valid_set | (cl_valid & ~cl_ready);
      if (cl_valid && cl_ready) req_acc <= 1'b1;

      // 0x4AC/0x4AE: egcshift() then srcmask = 0xffff (io/egc.c:91-113); egc_opew ANDs srcmask into mask2 in all three mode cases (mem/memegc.c:1046-1078).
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

      if (produce_commit_step) begin
        if (unit_read && pat_rd) begin
          // PLOAD_R: COMPAREREAD captures all four planes from one read (EGCREAD.CSV RD17_P_*), a normal read the selected PAT plane only;
          // NP2kai egc_opew case 0x1000 returns &egc.patreg.
          if (ope_cmprd) begin
            for (sp = 0; sp < 4; sp = sp + 1) begin
              if (unit_word) patreg[sp] <= quad_word[sp];
              else if (unit_ext) patreg[sp][15:8] <= quad_byte[sp];
              else patreg[sp][7:0] <= quad_byte[sp];
            end
          end else begin
            if (unit_word) patreg[read_plane] <= quad_word[read_plane];
            else if (unit_ext) patreg[read_plane][15:8] <= quad_byte[read_plane];
            else patreg[read_plane][7:0] <= quad_byte[read_plane];
          end
        end else if (unit_write && pat_wr) begin
          // PLOAD_W captures all four planes: W10_PLOADW_CAPTURE.
          for (sp = 0; sp < 4; sp = sp + 1) begin
            if (unit_word) patreg[sp] <= quad_word[sp];
            else if (unit_ext) patreg[sp][15:8] <= quad_byte[sp];
            else patreg[sp][7:0] <= quad_byte[sp];
          end
        end
        if (do_produce) begin
          srcmask <= srcmask_u;
          stack   <= shifter_rearm ? 6'd0 : stack_n;
          dstbit  <= shifter_rearm ? acc_sft[7:4] : pr_db_n;
          srcbit  <= shifter_rearm ? acc_sft[3:0] : srcbit_n;
          remain  <= shifter_rearm ? ({1'd0, acc_leng[11:0]} + 13'd1) : pr_remain_n;
          if (shifter_rearm) begin
            inptr  <= sft_dir ? 6'd32 : 6'd0;
            outptr <= sft_dir ? 6'd32 : 6'd0;
          end else begin
            if (feed_gate) inptr <= inptr_n;
            outptr <= outptr_feed + (produce_gated ? 6'd0 : mv_total);
          end
          for (sp = 0; sp < 4; sp = sp + 1) pr_prod_hi[sp] <= prod_hi[sp];
        end
        commit_q     <= 1'b1;
        do_prod_q    <= do_produce;
        sbyte_held_q <= (produce_gated || !do_produce);
        unit_word_q  <= unit_word;
        unit_lane_q  <= unit_lane;
      end

      if (do_prod_q) begin
        for (sp = 0; sp < 4; sp = sp + 1) sdata[sp] <= sdata_next[sp];
      end
      if (commit_q && unit_read) begin
        if (unit_word_q) resp_data[unit_shift_q +: 16] <= resp_word;
  /* verilator lint_off WIDTHTRUNC */
        else           resp_data[{unit_lane_q, 3'b000} +: 8] <= resp_byte;
  /* verilator lint_on WIDTHTRUNC */
      end

      case (state)
        S_FEED:    state <= S_STEP_LO;
        S_STEP_LO: state <= S_STEP_HI;
        S_STEP_HI: if (unit_read) state <= S_EVAL;
                   else if (eval_fetch && (acc_col0 != 3'd4)) begin
                     plane_idx <= acc_col0[1:0];
                     cl_write <= 1'b0;
                     cl_burst <= 1'b1;
                     cl_addr  <= {acc_page, unit_dword + {13'd0, acc_col0[1:0]}};
                     cl_wbe   <= acc_be;
                     cl_wdata <= 32'd0;
                     cl_datum0 <= 4'b1111;
                     req_acc  <= 1'b0;
                     state    <= S_RD_RESP;
                   end else begin
                     if (eval_fetch) dword_valid <= 1'b1;
                     state <= S_COMMIT;
                   end
        S_COMMIT: begin
          plane_idx <= 2'd0;
          cl_burst  <= 1'b0;
          state     <= S_WR;
        end

        S_IDLE: if (cpu_valid && !scrubbing) begin
          acc_din <= cpu_din;
          acc_be <= cpu_be;
          acc_off <= cpu_offset;
          acc_plane <= cpu_plane;
          acc_page  <= cpu_page;
          acc_access <= reg_access;
          acc_fgbg   <= reg_fgbg;
          acc_ope    <= reg_ope;
          acc_fg     <= reg_fg;
          acc_mask   <= reg_mask;
          acc_bg     <= reg_bg;
          acc_sft    <= reg_sft;
          acc_leng   <= reg_leng;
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
            cl_wbe   <= cpu_be;
            cl_wdata <= 32'd0;
            cl_datum0 <= 4'b1111;
            req_acc  <= 1'b0;
            state    <= S_RD_RESP;
          end else if (!cpu_write) begin
            dword_valid <= 1'b1;
            state <= S_FEED;
          end else state <= S_FEED;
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
          if (more_units) begin
            unit_lane <= next_set;
            unit_word <= next_word;
            state <= S_FEED;
          end else begin
            state <= S_RESP2;
          end
        end

        S_WR: begin
          if (wr_burst2 && plane_idx == 2'd0) begin
            cl_burst  <= 1'b1;
            cl_wdata2 <= wb_data2;
            cl_write  <= 1'b1;
            cl_addr   <= {acc_page, unit_dword + {13'd0, wb_c0}};
            cl_wbe    <= 4'hF;
            cl_wdata  <= col_wdata[wb_c0];
            cl_datum0 <= {(col_wdata[wb_c0][31:24] == 8'h00),
                          (col_wdata[wb_c0][23:16] == 8'h00),
                          (col_wdata[wb_c0][15:8]  == 8'h00),
                          (col_wdata[wb_c0][7:0]   == 8'h00)};
            req_acc   <= 1'b0;
            state     <= S_WR_B_ACC;
          end else if (col_en[plane_idx]) begin
            cl_burst <= 1'b0;
            cl_write <= 1'b1;
            cl_addr  <= {acc_page, unit_dword + {13'd0, plane_idx}};
            cl_wbe   <= col_wbe[plane_idx];
            cl_wdata <= col_wdata[plane_idx];
            cl_datum0 <= {(col_wdata[plane_idx][31:24] == 8'h00),
                          (col_wdata[plane_idx][23:16] == 8'h00),
                          (col_wdata[plane_idx][15:8]  == 8'h00),
                          (col_wdata[plane_idx][7:0]   == 8'h00)};
            req_acc  <= 1'b0;
            state    <= S_WR_ACC;
          end else if (plane_idx == 2'd3) begin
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
          if (plane_idx != 2'd3) begin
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

        S_RESP2: begin
          cpu_ready <= 1'b1;
          state <= S_HOLD;
        end

        S_HOLD: begin
          if (unit_read) begin
            cpu_dout <= resp_data;
            cpu_resp_valid <= 1'b1;
          end
          state <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end

`ifdef VERILATOR
  reg hold_q;
  reg req_live;
  wire cpu_take = (state == S_IDLE) && cpu_valid && !scrubbing;
  always @(posedge clk) begin
    if (reset) begin
      hold_q   <= 1'b0;
      req_live <= 1'b0;
    end else begin
      if ((state == S_HOLD) && hold_q)
        $error("pc9821_egc: S_HOLD lasted more than one cycle - the bubble must not observe cpu_valid (R6)");
      if (cpu_take && req_live)
        $error("pc9821_egc: cpu_valid was never released between two EGC accesses - the CPU's accept gap is what the unconditional S_HOLD bubble rests on (R6/R8)");
      hold_q <= (state == S_HOLD);
      if (!cpu_valid)  req_live <= 1'b0;
      else if (cpu_take) req_live <= 1'b1;
    end
  end
`endif

endmodule

`default_nettype wire
