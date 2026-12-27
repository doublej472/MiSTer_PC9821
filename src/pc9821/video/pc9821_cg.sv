// The character generator: glyph fetch, the row cache, the user glyph RAM and the configuration record the ITF reads
// from it. Captures: docs/dev/cg.md.
`default_nettype none

module pc9821_cg (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire pixel_ce,

    input  wire       io_wr,
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,

    input  wire  [5:0] cg_win_byte_sel,
    input  wire        cg_win_rd,
    output wire  [7:0] cg_win_dout,
    input  wire  [7:0] cg_win_din,
    input  wire        cg_win_we,
    output wire        cg_win_byte_hold,

    output wire  [18:0] font_req_addr,
    output wire         font_req,
    input  wire         font_word_valid,
    input  wire  [31:0] font_word_data,
    output wire         cg_rd_hold,

    /* verilator lint_off UNUSEDSIGNAL */
    input wire [17:0] font_ld_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input wire [15:0] font_ld_data,
    input wire        font_ld_we,

    input  wire        cg_record_restore,
    input  wire [23:0] setup_cfg,

    input  wire  [6:0] cfg_ram_mib,
    input  wire        cfg_seed_en,
    input  wire        cfg_seed_reload,

    input  wire [10:0] ank_rd_addr,
    input  wire        v_font8,
    input  wire        font8,
    input  wire [1:0]  jc_rd_bank,
    input  wire [6:0]  jc_rd_cell,
    input  wire [1:0]  jc_rd_word,
    input  wire [12:0] cg_ram_vid_addr,
    input  wire [7:0]  tram_vid_q,
    input  wire [7:0]  v_pitch,
    input  wire        v_col40,
    input  wire [15:0] v_sad,
    input  wire        wk_go,
    input  wire [9:0]  wk_k,
    input  wire [1:0]  wk_bank_in,
    input  wire [9:0]  hdot,

    output wire [15:0] ank_word,
    output wire [31:0] jc_rd_q,
    output wire [7:0]  cg_ram_vid_q,
    output wire        wk_tr_read,
    output wire [13:0] wk_tr_addr,
    output wire [15:0] dbg_wk_skips
);

  // NP2kai io/cgrom.c.
  /* verilator lint_off PROCASSINIT */
  reg [15:0] cg_code = 16'h0000;
  reg  [4:0] cg_line = 5'd0;
  reg        cg_lr = 1'b0;
  /* verilator lint_on PROCASSINIT */

  // 0xA1 is the JIS column, 0xA3 the row less 0x20 (rec98/th01/hardware/grppsafx.cpp:46-47). NP2kai decodes port 0xA9
  // (io/cgrom.c:189 `cgrom_ia9`) and the window (:11 `cgwindowset`) differently.
  wire        cg_two_byte = |cg_code[15:8];
  wire [6:0]  cg_hi7      = cg_code[14:8];
  wire [6:0]  cg_lo7      = cg_code[6:0];
  wire        cg_gaiji    = cg_two_byte && ((cg_lo7 == 7'h56) || (cg_lo7 == 7'h57));
  // Codes 0x09-0x0B: the port tests the low byte unmasked (cgrom.c:197 `type = cr->code & 0x00ff`), the window's
  // two-byte branch its low 7 bits (:27 `code = cr->code & 0x007f`).
  wire        cg_v078_p   = (cg_code[7:0] >= 8'h09) && (cg_code[7:0] < 8'h0C);
  wire        cg_ver078   = (cg_lo7 >= 7'h09) && (cg_lo7 < 7'h0c);
  // Two-byte codes with the half bit set read 0 (cgrom.c:199 `if (!cr->lr)`); one-byte ones read their ANK glyph
  // (docs/probes/XE10CG3-XE10-CG-USERCG.TXT:729).
  wire        cg_p_blank  = cg_v078_p && cg_lr;
  wire        cg_p_ank    = !cg_two_byte;
  // A two-byte code whose 0xA3 byte has its low seven bits clear reads 00 through the port, both halves, and the
  // window, both pages (docs/probes/KIT13-XE10-CG4A.TXT:1436 `CGX 2100 P20=6A0A P00=6A0A W20E=6A0A W20O=6A0A`;
  // docs/probes/LNX-XE10-CGJIS.TXT cases C2100-C7E80), whatever the font holds where its JIS address would wrap.
  wire        cg_col0     = cg_two_byte && (cg_lo7 == 7'h00);
  wire        cg_jis      = cg_two_byte && !cg_gaiji && !cg_col0;
  wire        cg_wide     = ((cg_lo7 >= 7'h0c) && (cg_lo7 < 7'h10)) ||
                            ((cg_lo7 >= 7'h58) && (cg_lo7 < 7'h60));

  // FONT.ROM's own glyph order, not NP2kai's array index.
  function automatic [18:0] cg_jis_addr(input [6:0] hi7, input [6:0] lo7);
    reg [7:0] ku_i, ten_i;
    begin
      ku_i  = {1'b0, lo7} - 8'h01;
      ten_i = {1'b0, hi7} - 8'h20;
      cg_jis_addr = 19'h1800 + {ku_i, 11'b0} + {1'b0, ku_i, 10'b0}
                              + {6'd0, ten_i, 5'b0};
    end
  endfunction

  // A column below 0x20 reads column 0x20 (docs/probes/KIT1-XE10-CG0-USERCG.TXT:534 `CGX 0101 P20=6A0A P00=6A0A`).
  wire [6:0]  cg_ten7     = (cg_hi7 < 7'h20) ? 7'h20 : cg_hi7;
  wire [18:0] cg_jis_base = cg_jis_addr(cg_ten7, cg_lo7);

  localparam integer BLK_WORDS = 8;
  (* ramstyle = "M10K" *) reg [31:0] cg_blkm [0:BLK_WORDS-1];
  integer blk_i;
  initial begin
    for (blk_i = 0; blk_i < BLK_WORDS; blk_i = blk_i + 1) cg_blkm[blk_i] = 32'h0000_0000;
  end
  reg  [18:0]  fnt_base_r;
  reg          fnt_act;
  reg  [3:0]   fnt_step;

  localparam integer JC_CELLS = 80;
  localparam integer JC_WORDS = 4;
  localparam integer JC_BANK  = JC_CELLS * JC_WORDS;
  localparam integer JC_BANKS = 3, JC_DEPTH = JC_BANKS * JC_BANK;
  localparam integer JC_AW    = $clog2(JC_DEPTH);
  localparam [2:0] W_IDLE=3'd0, W_LO=3'd1, W_LOC=3'd2, W_HI=3'd3, W_HIC=3'd4,
                   W_DEC=3'd5, W_REQ=3'd6;
  reg          wk_act;
  reg  [2:0]   wk_beat;
  reg          wk_req;
  reg  [6:0]   wk_cell;
  reg  [9:0]   wk_row;
  reg  [15:0]  wk_sad;
  reg  [2:0]   wk_state;
  reg          wk_wr_en;
  reg  [JC_AW-1:0] wk_wr_addr;
  reg  [31:0]  wk_wr_data;
  reg  [18:0]  wk_glyph_r;
  reg          wk_half_r;
  reg  [7:0]   wk_code_lo, wk_code_hi;
  reg          wk_jis2nd;
  reg  [7:0]   wk_pair_row, wk_pair_ten;
  reg          wk_pair_in;
  reg  [15:0]  wk_skip_cnt;
  reg  [1:0]   wk_bank;
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  wire [JC_AW-1:0] wk_wr_off = wk_bank * JC_BANK + {wk_cell, 2'b00} + wk_beat[1:0];
  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_on WIDTHTRUNC */

  // The size of FONT.ROM's copy (tools/images/pack_layout.py FONT_SIZE). Rows past it read 0x00, as NP2kai's; the
  // Xe10's change between boots (docs/dev/cg.md).
  localparam [18:0] FONT_ROM_BYTES = 19'h46800;
  wire fnt_past_rom = (fnt_base_r >= FONT_ROM_BYTES);
  wire fnt_start = !fnt_act && (cg_jis_base != fnt_base_r) && cg_jis;
  wire cpu_want  = fnt_start && !wk_act;
  wire start_cpu = cpu_want;
  wire start_wk  = wk_req && !wk_act && !fnt_act && !cpu_want;
  assign font_req      = fnt_act | wk_act | start_cpu | start_wk;
  assign font_req_addr = fnt_act ? fnt_base_r
                       : start_cpu ? cg_jis_base : wk_glyph_r;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      fnt_base_r <= 19'h7FFFF;
      fnt_act    <= 1'b0;
      fnt_step   <= 4'd0;
    end else begin
      if (fnt_start && !wk_act) begin
        fnt_act    <= 1'b1;
        fnt_step   <= 4'd0;
        fnt_base_r <= cg_jis_base;
      end
      if (fnt_act && font_word_valid) begin
        cg_blkm[fnt_step[2:0]] <= fnt_past_rom ? 32'h0000_0000 : font_word_data;
        if (fnt_step == 4'd7) fnt_act  <= 1'b0;
        else                  fnt_step <= fnt_step + 4'd1;
      end
    end
  end

  // The window is writable only in the two-byte class (io/cgrom.c:30 `cgwindow.writable |= 1`).
  wire [12:0] cg_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, cg_line[3:0]};
  wire        cg_ram_we   = io_wr && (io_addr == 8'hA9) &&
                            ((cg_code & 16'h007E) == 16'h0056);
  wire        cg_gaiji_writable = cg_two_byte && ((cg_code & 16'h007E) == 16'h0056);

  wire        win_blank = cg_win_byte_sel[5];
  wire        win_page = cg_win_byte_sel[4];
  wire [3:0]  win_row  = cg_win_byte_sel[3:0];
  wire [12:0] cg_win_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, win_row};

  /* verilator lint_off PROCASSINIT */
  reg         win_rd_d = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) win_rd_d <= cg_win_rd;
  wire        cg_rd_win  = cg_win_rd | win_rd_d;
  wire [12:0] cg_rd_addr = cg_rd_win ? cg_win_ram_addr : cg_ram_addr;
  // A window store that meets an 0xA9 store waits a clock.
  wire        win_st     = cg_win_we && cg_gaiji_writable && win_page;
  reg         win_pend;
  reg  [12:0] win_pend_addr;
  reg   [7:0] win_pend_din;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) win_pend <= 1'b0;
    else if (win_st && (cg_ram_we || win_pend)) begin
      win_pend      <= 1'b1;
      win_pend_addr <= cg_win_ram_addr;
      win_pend_din  <= cg_win_din;
    end else if (!cg_ram_we) win_pend <= 1'b0;
  end
  wire        cg_wr_win  = !cg_ram_we && (win_pend || win_st);
  wire [12:0] cg_wr_addr = !cg_wr_win ? cg_ram_addr : win_pend ? win_pend_addr : cg_win_ram_addr;
  wire  [7:0] cg_wr_data = !cg_wr_win ? io_din : win_pend ? win_pend_din : cg_win_din;
  wire        cg_we      = cg_ram_we || cg_wr_win;
  wire  [7:0] cg_ram_read;

  wire  [7:0] cg_ram_q;

  wire [15:0] font_cg_word;
  wire [11:0] cg_ank_port_addr = {cg_code[7:0], cg_line[3:0]};
  wire [11:0] cg_ank_win_addr  = {cg_code[7:0], win_row};
  // Both paths follow MODE FF1 bit 3: the 8x8 glyph in rows 0-7, the code's simple-graphics blocks in rows 8-15, bits
  // 0-3 the left column top down (docs/probes/KIT14-XE10-FF1C.TXT:29 `W06 p68=10 a9=9BEAD535 a9lo=75B0F92E
  // a9hi=AD08A691 a9rep=0 win=9BEAD535`). NP2kai reads 8x16 on 0xA9 in both (io/cgrom.c:226 `ptr += cr->code << 4`).
  wire [15:0] font8_cg_word;
  wire  [1:0] cg_ank_row   = cg_rd_win ? win_row[2:1] : cg_line[2:1];
  function automatic [7:0] cg_ank8(input [7:0] code, input [3:0] row, input [15:0] word);
    begin
      cg_ank8 = row[3] ? {{4{code[{1'b0, row[2:1]}]}}, {4{code[{1'b1, row[2:1]}]}}} : (row[0] ? word[15:8] : word[7:0]);
    end
  endfunction
  wire  [7:0] cg_ank_port_byte = font8 ? cg_ank8(cg_code[7:0], cg_line[3:0], font8_cg_word) :
                                 cg_ank_port_addr[0] ? font_cg_word[15:8] : font_cg_word[7:0];
  wire  [7:0] cg_ank_win_byte  = font8 ? cg_ank8(cg_code[7:0], win_row, font8_cg_word) :
                                 cg_ank_win_addr[0] ? font_cg_word[15:8] : font_cg_word[7:0];

  localparam [12:0]  CG_RECORD_ADDR  = 13'h810;

  // The record's rows: ITF table BANK4@0x4924. The ITF checks the AA55 marker and a zero sum
  // (BANK4@0xFC677-0xFC6B5). Rows and SETUP items: docs/dev/bios-setup.md.
  function automatic [7:0] cg_record_row(input [3:0] idx);
    begin
      case (idx)
        4'd0:  cg_record_row = 8'h04;
        4'd1:  cg_record_row = 8'hC1;
        4'd2:  cg_record_row = {~setup_cfg[7], 2'b00, ~setup_cfg[4], ~setup_cfg[3], 3'b100};
        4'd3:  cg_record_row = {6'b100000, ~setup_cfg[17:16]};
        4'd4:  cg_record_row = 8'hCF;
        4'd5:  cg_record_row = 8'hFF;
        4'd6:  cg_record_row = 8'h00;
        4'd7:  cg_record_row = 8'h00;
        4'd8:  cg_record_row = 8'hAA;
        4'd9:  cg_record_row = 8'h55;
        4'd11: cg_record_row = 8'h86;
        4'd12: cg_record_row = 8'h8A;
        4'd13: cg_record_row = 8'hFF;
        default: cg_record_row = 8'h00;
      endcase
    end
  endfunction

  wire [7:0] cg_record_cksum = 8'd0 - (8'h8E + cg_record_row(4'd2) + cg_record_row(4'd3));

  function automatic [7:0] cg_record_byte(input [3:0] idx);
    cg_record_byte = (idx == 4'd10) ? cg_record_cksum : cg_record_row(idx);
  endfunction

  localparam [111:0] CG_RECORD_INIT = 112'hff8a_86e5_55aa_0000_ffcf_810c_c104;

  /* verilator lint_off PROCASSINIT */
  reg [6:0] cfg_ram_mib_eff = 7'd16;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) cfg_ram_mib_eff <= cfg_ram_mib;
  end
  /* verilator lint_on PROCASSINIT */

  // The DIP port mirror, store 0x40..0x5B, copied into the ports at BANK4@0xFC42D. Bank A docs/probes/PORTS.TXT:258,
  // bank B BANK4@0x4818. Cell 0x51 is port 0x31's image with bit 4 as odd parity (BANK4@0x4839-0x4849).
  localparam [223:0] CG_MIRROR_BYTES =
      224'h9849_7f7f_bfff_7f7c_3e76_e37c_0000_0000_8080_8080_8080_8080_8080_808f;

  // The saved table's length at store 0x400/0x401 (written at BANK4@0x2136-0x2192, checked at BANK4@0x1D34-0x1D64).
  localparam [5:0]   CG_RESTORE_LEN  = 6'd40;
  localparam [5:0]   CG_RESTORE_LAST = CG_RESTORE_LEN - 6'd1;
  localparam [12:0]  CG_TABLE_LEN_ADDR = 13'h400;
  function automatic [12:0] cg_restore_addr(input [5:0] idx);
    begin
      if (idx < 6'd14)       cg_restore_addr = CG_RECORD_ADDR + {9'd0, idx[3:0]};
      else if (idx < 6'd26)  cg_restore_addr = 13'h040 + {7'd0, (idx - 6'd14)};
      else if (idx < 6'd38)  cg_restore_addr = 13'h050 + {7'd0, (idx - 6'd26)};
      else                   cg_restore_addr = CG_TABLE_LEN_ADDR + {12'd0, idx[0]};
    end
  endfunction
  // Cell 0x51's odd-parity bit (BANK4@0x4843-0x4847 `test al,0xff / jpo / xor al,0x10`).
  wire [7:0] cg_mirror_851e = {setup_cfg[7:5], ~(^(setup_cfg[7:0] & 8'hEF)), setup_cfg[3:0]};
  function automatic [7:0] cg_restore_byte(input [5:0] idx);
    reg [31:0] pos;
    begin
      if (idx < 6'd14) begin
        cg_restore_byte = cg_record_byte(idx[3:0]);
      end else if (idx >= 6'd38) begin
        cg_restore_byte = 8'h00;
      end else begin
        pos = (idx < 6'd26) ? {26'd0, (idx - 6'd14)} : {26'd0, (idx - 6'd26)} + 32'd16;
        // The ITF copies this mirror into the ports at power-on (BANK4@0x4439-0x4465).
        if (idx == 6'd29)      cg_restore_byte = setup_cfg[15:8];
        else if (idx == 6'd28) cg_restore_byte = setup_cfg[23:16];
        else if (idx == 6'd27) cg_restore_byte = cg_mirror_851e;
        else              cg_restore_byte = CG_MIRROR_BYTES[pos*8 +: 8];
      end
    end
  endfunction

  reg         cg_rec_busy;
  reg  [5:0]  cg_rec_idx;
  /* verilator lint_off PROCASSINIT */
  initial begin
    cg_rec_busy = 1'b0;
    cg_rec_idx  = 6'd0;
  end
  /* verilator lint_on PROCASSINIT */
  wire        cg_rec_step = cg_rec_busy && !cg_we && !cg_rd_win && !io_rd;
  wire [12:0] cg_rec_addr = cg_restore_addr(cg_rec_idx);
  wire  [7:0] cg_rec_data = cg_restore_byte(cg_rec_idx);

  always @(posedge clk_sys) begin
    if (cg_record_restore) begin
      cg_rec_busy <= 1'b1;
      cg_rec_idx  <= 6'd0;
    end else if (cg_rec_step) begin
      if (cg_rec_idx == CG_RESTORE_LAST) cg_rec_busy <= 1'b0;
      else                               cg_rec_idx  <= cg_rec_idx + 6'd1;
    end
  end

  // The ITF's CG RAM test wipes the store (@0xF8061-0xF80F4) before it reads CPU mode (@0xF95F3) and memory size
  // (@0xF8BD7, @0xF8ECD-0xF8F02) from it. The machine's record survives that, so it is written again.
  localparam [4:0] CFG_SEED_LEN = 5'd20;
  wire [7:0] cfg_mib8 = {1'b0, cfg_ram_mib_eff};
  function automatic [12:0] cfg_seed_addr(input [4:0] idx);
    reg [3:0] rec_idx;
    begin
      case (idx)
        5'd0: cfg_seed_addr = 13'h0497;
        5'd1: cfg_seed_addr = 13'h1CA7;
        5'd2: cfg_seed_addr = 13'h1C67;
        5'd3: cfg_seed_addr = 13'h1C6D;
        5'd4: cfg_seed_addr = 13'h1C6E;
        5'd5: cfg_seed_addr = 13'h1C6F;
        default: begin
          rec_idx = idx[3:0] - 4'd6;
          cfg_seed_addr = CG_RECORD_ADDR + {9'd0, rec_idx};
        end
      endcase
    end
  endfunction
  function automatic [7:0] cfg_seed_byte(input [4:0] idx);
    reg [3:0] rec_idx;
    begin
      case (idx)
        5'd0: cfg_seed_byte = 8'h01;
        5'd1: cfg_seed_byte = 8'h28;
        5'd2: cfg_seed_byte = (cfg_ram_mib_eff >= 7'd16) ? 8'hF0
                                                      : ((cfg_mib8 - 8'd1) << 4);
        5'd3: cfg_seed_byte = (cfg_ram_mib_eff >= 7'd16) ? 8'h78
                                                      : ((cfg_mib8 - 8'd1) << 3);
        5'd4: cfg_seed_byte = (cfg_ram_mib_eff > 7'd16) ? (cfg_mib8 - 8'd16) : 8'h00;
        5'd5: cfg_seed_byte = (cfg_ram_mib_eff > 7'd16) ? ((cfg_mib8 - 8'd16) >> 8) : 8'h00;
        default: begin
          rec_idx = idx[3:0] - 4'd6;
          cfg_seed_byte = cg_record_byte(rec_idx);
        end
      endcase
    end
  endfunction

  function automatic [5:0] cfg_seed_dec(input [12:0] a);
    begin
      if ((a[12:4] == CG_RECORD_ADDR[12:4]) && (a[3:0] <= 4'd13))
        cfg_seed_dec = {1'b1, 1'b0, a[3:0]} + 6'd6;
      else begin
        case (a)
          13'h0497: cfg_seed_dec = {1'b1, 5'd0};
          13'h1CA7: cfg_seed_dec = {1'b1, 5'd1};
          13'h1C67: cfg_seed_dec = {1'b1, 5'd2};
          13'h1C6D: cfg_seed_dec = {1'b1, 5'd3};
          13'h1C6E: cfg_seed_dec = {1'b1, 5'd4};
          13'h1C6F: cfg_seed_dec = {1'b1, 5'd5};
          default:  cfg_seed_dec = 6'd0;
        endcase
      end
    end
  endfunction
  wire [5:0] cfg_seed_rd = cfg_seed_dec(cg_rd_addr);
  reg [CFG_SEED_LEN-1:0] cfg_wt_written;
  wire [5:0] cfg_seed_wr = cfg_seed_dec(cg_wr_addr);
  /* verilator lint_off PROCASSINIT */
  initial begin
    cfg_wt_written = {CFG_SEED_LEN{1'b0}};
  end
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (!rst_n_sys || cfg_seed_reload) begin
      cfg_wt_written <= {CFG_SEED_LEN{1'b0}};
    end else if (cg_we && cfg_seed_en) begin
      if (cfg_seed_wr[5]) cfg_wt_written[cfg_seed_wr[4:0]] <= 1'b1;
    end
  end
  wire [4:0] cfg_seed_sel = cfg_seed_rd[4:0];
  /* verilator lint_off PROCASSINIT */
  reg        cfg_seed_hit_q = 1'b0;
  reg  [7:0] cfg_seed_read_q = 8'd0;
  /* verilator lint_on PROCASSINIT */
  /* verilator lint_off PROCASSINIT */
  reg        cfg_wt_hit_q = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    cfg_seed_hit_q  <= cfg_seed_en && cfg_seed_rd[5];
    cfg_seed_read_q <= cfg_seed_byte(cfg_seed_sel);
    cfg_wt_hit_q    <= cfg_wt_written[cfg_seed_sel];
  end
  assign cg_ram_q = (cfg_seed_hit_q && !cfg_wt_hit_q) ? cfg_seed_read_q : cg_ram_read;

  wire        cg_do_write = cg_we;
  wire        cg_port_we   = cg_do_write || cg_rec_step;
  wire [12:0] cg_port_addr = cg_do_write ? cg_wr_addr :
                             (cg_rec_step ? cg_rec_addr : cg_rd_addr);
  wire  [7:0] cg_port_din  = cg_do_write ? cg_wr_data : cg_rec_data;

  pc9821_dpram #(
      .AW(13),
      .DW(8),
      .INIT_EN(1'b1),
      .INIT_BYTES({144'd0, CG_RECORD_INIT}),
      .INIT_LEN(14),
      .INIT_OFFSET(13'h810),
      .INIT2_EN(1'b1),
      .INIT2_BYTES({32'd0, CG_MIRROR_BYTES}),
      .INIT2_LEN(28),
      .INIT2_OFFSET(13'h040)
  ) u_cg_ram (
      .clock_a(clk_sys), .address_a(cg_port_addr), .data_a(cg_port_din),
      .wren_a(cg_port_we), .q_a(cg_ram_read),
      .clock_b(clk_sys), .en_b(pixel_ce), .address_b(cg_ram_vid_addr),
      .data_b(8'h00), .wren_b(1'b0), .q_b(cg_ram_vid_q)
  );

  wire [4:0]  cg_blk_idx     = {cg_lr, cg_line[3:0]};
  wire        cg_win_blk_pg  = cg_ver078 ? 1'b0 : (cg_wide ? cg_lr : win_page);
  wire [4:0]  cg_win_blk_idx = {cg_win_blk_pg, win_row};
  reg  [31:0] cg_port_word_q, cg_win_word_q;
  reg  [1:0]  cg_port_byte_q, cg_win_byte_q;
  always @(posedge clk_sys) begin
    cg_port_word_q <= cg_blkm[cg_blk_idx[4:2]];
    cg_port_byte_q <= cg_blk_idx[1:0];
    cg_win_word_q  <= cg_blkm[cg_win_blk_idx[4:2]];
    cg_win_byte_q  <= cg_win_blk_idx[1:0];
  end
  // The machine takes about 826 ns here (docs/probes/IO.TXT, 61-port arm; 0xA9 itself is not in it).
  reg blk_wr_q;
  always @(posedge clk_sys) blk_wr_q <= fnt_act && font_word_valid;
  wire  [7:0] cg_port_blk_byte = cg_port_word_q[{cg_port_byte_q, 3'b000} +: 8];
  wire  [7:0] cg_win_blk_byte  = cg_win_word_q[{cg_win_byte_q, 3'b000} +: 8];
  wire        cg_blk_here = cg_jis && !fnt_act && (fnt_base_r == cg_jis_base);
  wire  [7:0] cg_jis_port_data = cg_port_blk_byte;
  assign cg_rd_hold = (cg_jis && (!cg_blk_here || blk_wr_q)) ||
                      (cg_gaiji && (io_addr == 8'hA9) && !cg_port_live && !cg_port_have);

  // The user-CG RAM port serves the window too, so the port's own byte is kept, and IN 0xA9 waits while there is none.
  wire       cg_port_sel = !cg_port_we && !cg_rd_win;
  reg        cg_port_live, cg_port_have;
  reg  [7:0] cg_port_byte_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cg_port_live <= 1'b0;
      cg_port_have <= 1'b0;
    end else begin
      cg_port_live <= cg_port_sel && !io_wr;
      cg_port_have <= (cg_port_live || cg_port_have) && !io_wr && !cg_port_we;
    end
    if (cg_port_live) cg_port_byte_r <= cg_ram_q;
  end

  // In cgrom_ia9's branch order (io/cgrom.c:198 `if ((type >= 0x09) && (type < 0x0c))`).
  wire [7:0] cg_pattern = cg_gaiji      ? (cg_port_live ? cg_ram_q : cg_port_byte_r) :
                          cg_p_ank      ? (cg_line[4] ? 8'h00 : cg_ank_port_byte) :
                          (cg_p_blank || cg_col0) ? 8'h00 :
                                          cg_jis_port_data;

  // Unused low pages read 0x8F or 0xFF by class and row on the Xe10; NP2kai has one dummy page. Table:
  // docs/dev/cg.md. A one-byte code's odd bytes read 00 where window address bit 5 is set
  // (docs/probes/KIT13-XE10-CG4A.TXT:1456 `block 01: even FF, odd 00`).
  localparam [7:0] CG_LOW_DUMMY = 8'h8F;
  localparam [7:0] CG_LOW_FF    = 8'hFF;
  wire       cg_wide_ff = ((cg_lo7 >= 7'h0C) && (cg_lo7 < 7'h10)) ||
                          ((cg_lo7 >= 7'h59) && (cg_lo7 < 7'h5D));
  reg  [7:0] cg_win_byte_r;
  always @(*) begin
    if (cg_gaiji)          cg_win_byte_r = win_page ? cg_ram_q : CG_LOW_DUMMY;
    else if (!cg_two_byte) cg_win_byte_r = !win_page ? CG_LOW_FF : win_blank ? 8'h00 : cg_ank_win_byte;
    else if (cg_ver078)    cg_win_byte_r = !win_page ? CG_LOW_FF
                                         : !cg_lr    ? cg_win_blk_byte
                                         : 8'h00;
    else if (cg_col0)      cg_win_byte_r = 8'h00;
    else if (cg_wide)      cg_win_byte_r = win_page ? cg_win_blk_byte
                                         : (cg_wide_ff ? CG_LOW_FF : CG_LOW_DUMMY);
    else                   cg_win_byte_r = cg_win_blk_byte;
  end
  assign cg_win_dout = cg_win_byte_r;
  assign cg_win_byte_hold = cg_jis && !cg_blk_here;

  localparam integer JIS_ROWS  = 92;
  localparam integer ANK_WORDS = 2048;
  localparam integer ANK_AW    = $clog2(ANK_WORDS);

  wire [ANK_AW-1:0] font_word_addr = cg_rd_win ? cg_ank_win_addr[11:1]
                                               : cg_ank_port_addr[11:1];

  pc9821_dpram #(
      .AW(ANK_AW),
      .DW(16),
      .DEPTH(ANK_WORDS)
  ) u_ank (
      .clock_a(clk_sys),
      .address_a(font_ld_we ? font_ld_addr[ANK_AW-1:0] : font_word_addr),
      .data_a(font_ld_data),
      .wren_a(font_ld_we && !font_ld_addr[ANK_AW]),
      .q_a(font_cg_word),
      .clock_b(clk_sys),
      .en_b(pixel_ce),
      .address_b(ank_rd_addr),
      .data_b(16'h0000),
      .wren_b(1'b0),
      .q_b(ank16_word)
  );

  // The 8x8 font, loaded at words 0x800-0xBFF.
  wire [15:0] ank16_word, ank8_word;
  pc9821_dpram #(
      .AW(10),
      .DW(16)
  ) u_ank8 (
      .clock_a(clk_sys),
      .address_a(font_ld_we ? font_ld_addr[9:0] : {cg_code[7:0], cg_ank_row}),
      .data_a(font_ld_data),
      .wren_a(font_ld_we && font_ld_addr[ANK_AW]),
      .q_a(font8_cg_word),
      .clock_b(clk_sys),
      .en_b(pixel_ce),
      .address_b({ank_rd_addr[10:3], ank_rd_addr[1:0]}),
      .data_b(16'h0000),
      .wren_b(1'b0),
      .q_b(ank8_word)
  );
  assign ank_word = v_font8 ? ank8_word : ank16_word;

  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  wire [JC_AW-1:0] jc_rd_addr = jc_rd_bank * JC_BANK + {jc_rd_cell, 2'b00} + jc_rd_word;
  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_on WIDTHTRUNC */
  wire [31:0] jc_wr_q_unused;
  pc9821_dpram #(
      .AW(JC_AW), .DW(32), .DEPTH(JC_DEPTH)
  ) u_jis_cache (
      .clock_a(clk_sys), .address_a(wk_wr_addr), .data_a(wk_wr_data),
      .wren_a(wk_wr_en), .q_a(jc_wr_q_unused),
      .clock_b(clk_sys), .en_b(pixel_ce), .address_b(jc_rd_addr),
      .data_b(32'h0000_0000), .wren_b(1'b0), .q_b(jc_rd_q)
  );

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (int'(wk_bank_in) >= JC_BANKS || int'(jc_rd_bank) >= JC_BANKS)
      $fatal(1, "pc9821_cg: row-cache bank wk_bank_in %0d / jc_rd_bank %0d outside JC_BANKS", wk_bank_in, jc_rd_bank);
  end
  // synthesis translate_on

`ifdef VERILATOR
  always @(posedge clk_sys)
    if (wk_wr_en && (wk_bank == jc_rd_bank))
      $error("pc9821_cg: the row-cache walker wrote the bank the scanout is reading (wk_row=%0d)",
             wk_row);
`endif

  wire [2:0] adot = hdot[2:0];
  wire wk_two    = |wk_code_hi;
  wire wk_gaiji  = wk_two && (((wk_code_lo & 8'h7F) == 8'h56) ||
                              ((wk_code_lo & 8'h7F) == 8'h57));
  wire wk_ver078 = (wk_code_lo[6:0] >= 7'h09) && (wk_code_lo[6:0] < 7'h0c);
  // Two-byte classes: gaiji 0x56/0x57 alternate halves, 0x09-0x0B draw one cell, the rest pair (NP2kai
  // maketext.c:282 `if ((kc == 0x56) || (kc == 0x57))`, :293 `if ((kc < 0x09) || (kc >= 0x0c))`).
  wire wk_jis_any  = wk_two && !wk_gaiji;
  wire wk_jis_pair = wk_jis_any && !wk_ver078;
  wire [7:0] wk_ku  = {1'b0, wk_code_lo[6:0]} - 8'h01;
  wire [7:0] wk_ten = {1'b0, wk_code_hi[6:0]} - 8'h20;
  wire wk_row_in   = (wk_ku < JIS_ROWS[7:0]) && !wk_ten[7];
  // A code outside the grid still pairs (NP2kai, QEMU).
  wire wk_new_pair = wk_jis_pair && !wk_jis2nd;
  wire wk_half_cell = wk_jis_any && wk_ver078 && wk_row_in && !wk_jis2nd;
  wire [7:0] wk_use_row = wk_jis2nd ? wk_pair_row : wk_ku;
  wire [7:0] wk_use_ten = wk_jis2nd ? wk_pair_ten : wk_ten;
  wire wk_fetch = (wk_new_pair && wk_row_in) || (wk_jis2nd && wk_pair_in) || wk_half_cell;
  wire [18:0] wk_glyph_next = 19'h1800 + {wk_use_row, 11'b0} + {1'b0, wk_use_row, 10'b0}
                            + {6'd0, wk_use_ten, 5'b0};

  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] wk_wordidx = {6'd0, wk_row} * {8'd0, v_pitch}
                         + (v_col40 ? {8'd0, wk_cell, 1'b0} : {9'd0, wk_cell})
                         + wk_sad;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [13:0] wk_lo_addr = {1'b0, wk_wordidx[11:0], 1'b0};
  wire [13:0] wk_hi_addr = {1'b0, wk_wordidx[11:0], 1'b1};
  assign wk_tr_read = ((wk_state == W_LO) || (wk_state == W_HI)) && (adot[2:0] == 3'd0);
  assign wk_tr_addr = (wk_state == W_HI) ? wk_hi_addr : wk_lo_addr;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      wk_state <= W_IDLE; wk_cell <= 7'd0; wk_row <= 10'd0; wk_sad <= 16'd0; wk_bank <= 2'd0;
      wk_req <= 1'b0; wk_act <= 1'b0; wk_beat <= 3'd0;
      wk_wr_en <= 1'b0; wk_wr_addr <= {JC_AW{1'b0}}; wk_wr_data <= 32'd0;
      wk_glyph_r <= 19'd0; wk_half_r <= 1'b0;
      wk_code_lo <= 8'd0; wk_code_hi <= 8'd0;
      wk_jis2nd <= 1'b0; wk_pair_row <= 8'd0; wk_pair_ten <= 8'd0; wk_pair_in <= 1'b0;
      wk_skip_cnt <= 16'd0;
    end else begin
      wk_wr_en <= 1'b0;

      if (pixel_ce && wk_go && (hdot == 10'd0)) begin
        if (wk_state == W_IDLE) begin
          wk_row   <= wk_k;
          wk_sad   <= v_sad;
          wk_bank  <= wk_bank_in;
          wk_cell  <= 7'd0;
          wk_jis2nd <= 1'b0;
          wk_state <= W_LO;
        end else if (wk_skip_cnt != 16'hFFFF) wk_skip_cnt <= wk_skip_cnt + 16'd1;
      end

      if (start_wk) begin
        wk_act  <= 1'b1;
        wk_beat <= 3'd0;
        wk_req  <= 1'b0;
      end

      if (wk_act && font_word_valid) begin
        if (wk_beat[2] == wk_half_r) begin
          wk_wr_en   <= 1'b1;
          wk_wr_addr <= wk_wr_off;
          wk_wr_data <= font_word_data;
        end
        if (wk_beat == 3'd7) begin
          wk_act <= 1'b0;
          if (wk_cell == 7'd79) wk_state <= W_IDLE;
          else begin wk_cell <= wk_cell + 7'd1; wk_state <= W_LO; end
        end else wk_beat <= wk_beat + 3'd1;
      end

      case (wk_state)
        W_LO:  if (pixel_ce && (adot[2:0] == 3'd0)) wk_state <= W_LOC;
        W_LOC: if (pixel_ce && (adot[2:0] == 3'd1)) begin
          wk_code_lo <= tram_vid_q; wk_state <= W_HI;
        end
        W_HI:  if (pixel_ce && (adot[2:0] == 3'd0)) wk_state <= W_HIC;
        W_HIC: if (pixel_ce && (adot[2:0] == 3'd1)) begin
          wk_code_hi <= tram_vid_q; wk_state <= W_DEC;
        end
        W_DEC: begin
          wk_jis2nd <= (wk_new_pair && (wk_cell != 7'd79));
          if (wk_new_pair) begin
            wk_pair_row <= wk_ku; wk_pair_ten <= wk_ten; wk_pair_in <= wk_row_in;
          end
          if (wk_fetch) begin
            wk_glyph_r <= wk_glyph_next;
            wk_half_r  <= wk_jis2nd;
            wk_req   <= 1'b1;
            wk_state <= W_REQ;
          end else begin
            if (wk_cell == 7'd79) wk_state <= W_IDLE;
            else begin wk_cell <= wk_cell + 7'd1; wk_state <= W_LO; end
          end
        end
        W_REQ: ;
        default: ;
      endcase
    end
  end

  assign dbg_wk_skips = wk_skip_cnt;

  // 0xA1/0xA3/0xA5 read back (docs/probes/PORTS.TXT `00A1=2F 00A3=57 00A5=0F`); in NP2kai only 0xA9 does.
  reg [7:0] io_dout_r;
  always @(*) begin
    case (io_addr)
      8'hA1: io_dout_r = cg_code[15:8];
      8'hA3: io_dout_r = cg_code[7:0];
      8'hA5: io_dout_r = {2'b00, ~cg_lr, cg_line};
      8'hA9: io_dout_r = cg_pattern;
      default: io_dout_r = 8'hFF;
    endcase
  end
  assign io_dout = io_dout_r;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cg_code <= 16'h0000;
      cg_line <= 5'd0;
      cg_lr   <= 1'b0;
    end else if (io_wr) begin
      if (io_addr == 8'hA1) cg_code[15:8] <= io_din;
      else if (io_addr == 8'hA3) cg_code[7:0] <= io_din;
      else if (io_addr == 8'hA5) begin
        cg_line <= io_din[4:0];
        cg_lr   <= ~io_din[5];
      end
    end
  end

endmodule

`default_nettype wire
