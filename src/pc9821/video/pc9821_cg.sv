// PC-9821 character generator: glyph fetch, JIS row cache, user-CG window, software-DIP configuration record.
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

    input  wire  [4:0] cg_win_byte_sel,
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

    input  wire  [3:0] bios_set,

    input  wire  [6:0] cfg_ram_mib,
    input  wire        cfg_seed_en,
    input  wire        cfg_seed_reload,

    input  wire [10:0] ank_rd_addr,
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

  // Register semantics follow NP2kai io/cgrom.c.
  /* verilator lint_off PROCASSINIT */
  reg [15:0] cg_code = 16'h0000;
  reg  [4:0] cg_line = 5'd0;
  reg        cg_lr = 1'b0;
  /* verilator lint_on PROCASSINIT */

  // 0xA1 is the JIS column, 0xA3 the row minus 0x20 (rec98/th01/hardware/grppsafx.cpp:46-47).
  // Classes follow NP2kai's two decoders: port 0xA9 cgrom_ia9 (io/cgrom.c:193-226), window cgwindowset (:11-53).
  wire        cg_two_byte = |cg_code[15:8];
  wire [6:0]  cg_hi7      = cg_code[14:8];
  wire [6:0]  cg_lo7      = cg_code[6:0];
  wire        cg_gaiji    = cg_two_byte && ((cg_lo7 == 7'h56) || (cg_lo7 == 7'h57));
  // ver0.78 test: unmasked low byte on the port (cgrom.c:197), masked low7 in the window's two-byte branch (:27); the window's one-byte branch is ANK for every low byte (:21-25).
  wire        cg_v078_p   = (cg_code[7:0] >= 8'h09) && (cg_code[7:0] < 8'h0C);
  wire        cg_ver078   = (cg_lo7 >= 7'h09) && (cg_lo7 < 7'h0c);
  // Two-byte ver0.78 with the half bit set returns 0 (cgrom.c:198-207). The one-byte codes 0x09-0x0B read their ANK glyph on the Xe10 (docs/probes/XE10CG3-XE10-CG-USERCG.TXT:729 `CGX 0009 P20=0461 P00=0461 W20E=6A4B W20O=0461`), where NP2kai reads a zeroed fontrom slot (font/font.c:145-151).
  wire        cg_p_blank  = cg_v078_p && cg_lr;
  wire        cg_p_ank    = !cg_two_byte;
  wire        cg_jis      = cg_two_byte && !cg_gaiji;
  wire        cg_wide     = ((cg_lo7 >= 7'h0c) && (cg_lo7 < 7'h10)) ||
                            ((cg_lo7 >= 7'h58) && (cg_lo7 < 7'h60));

  // JIS glyph address in FONT.ROM, checked by rendering glyphs of bios/xe10/FONT.ROM; NP2kai's (code & 0x7f7f) << 4 indexes a private array and does not match a verbatim copy.
  function automatic [18:0] cg_jis_addr(input [6:0] hi7, input [6:0] lo7);
    reg [7:0] ku_i, ten_i;
    begin
      ku_i  = {1'b0, lo7} - 8'h01;
      ten_i = {1'b0, hi7} - 8'h20;
      cg_jis_addr = 19'h1800 + {ku_i, 11'b0} + {1'b0, ku_i, 10'b0}
                              + {6'd0, ten_i, 5'b0};
    end
  endfunction

  // A column below 0x20 reads column 0x20's glyph of the same row on the Xe10: docs/probes/KIT1-XE10-CG0-USERCG.TXT:534 `CGX 0101 P20=6A0A P00=6A0A`.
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
  localparam integer JC_DEPTH = 3 * JC_BANK;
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

  // A block past the FONT.ROM copy (tools/images/pack_layout.py FONT_SIZE = 0x46800: rows 0x5D-0x7F) reads 0x00, NP2kai's zeroed fontrom (font/font.c `ZeroMemory(fontrom, FONTMEMORYSIZE)`, rows loaded to 0x5C); the Xe10's reads there change between boots (docs/dev/cg.md).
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

  // The window store gate needs the two-byte class: NP2kai sets cgwindow.writable only there (io/cgrom.c:29-31).
  wire [12:0] cg_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, cg_line[3:0]};
  wire        cg_ram_we   = io_wr && (io_addr == 8'hA9) &&
                            ((cg_code & 16'h007E) == 16'h0056);
  wire        cg_gaiji_writable = cg_two_byte && ((cg_code & 16'h007E) == 16'h0056);

  wire        win_page = cg_win_byte_sel[4];
  wire [3:0]  win_row  = cg_win_byte_sel[3:0];
  wire [12:0] cg_win_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, win_row};

  /* verilator lint_off PROCASSINIT */
  reg         win_rd_d = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) win_rd_d <= cg_win_rd;
  wire        cg_rd_win  = cg_win_rd | win_rd_d;
  wire [12:0] cg_rd_addr = cg_rd_win ? cg_win_ram_addr : cg_ram_addr;
  // A window store and an OUT 0xA9 store are separate bus cycles on the machine (NP2kai cgwindow
  // and cgrom_oa9 both write font[], io/cgrom.c); one that meets an 0xA9 store waits a clk_sys.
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
  wire  [7:0] cg_ank_port_byte = cg_ank_port_addr[0] ? font_cg_word[15:8]
                                                     : font_cg_word[7:0];
  wire  [7:0] cg_ank_win_byte  = cg_ank_win_addr[0]  ? font_cg_word[15:8]
                                                     : font_cg_word[7:0];

  localparam [12:0]  CG_RECORD_ADDR  = 13'h810;

  // Record rows: Xe10 ITF table BANK4@0x4924, Xe bios/xe/BANK4.BIN@0x48E8; the ITF checks the AA55 marker and a zero sum (BANK4@0xFC677-0xFC6B5).
  // Row 0: qemu-pc98 roms/pc98bios/memsw.inc. Row 2 is SETUP's DIP switch 2 inverted (BANK4@0x46A1-0x46AB), bit 7 = GDC clock (BANK3@0x37A3).
  // Row 4 bit 1 is SETUP's Sound item, 1 = not used (docs/probes/XE10CFG-XE10-CFG0.TXT 0x881E=7C; sound POST BANK4@0x2967).
  function automatic [7:0] cg_record_row(input [3:0] idx, input model_xe);
    begin
      case (idx)
        4'd0:  cg_record_row = 8'h04;
        4'd1:  cg_record_row = 8'hC1;
        4'd2:  cg_record_row = {~setup_cfg[7], 2'b00, ~setup_cfg[4], ~setup_cfg[3], 3'b100};
        4'd3:  cg_record_row = model_xe ? 8'h80 : {6'b100000, ~setup_cfg[17:16]};
        4'd4:  cg_record_row = 8'hCF;
        4'd5:  cg_record_row = 8'hFF;
        4'd6:  cg_record_row = 8'h00;
        4'd7:  cg_record_row = 8'h00;
        4'd8:  cg_record_row = 8'hAA;
        4'd9:  cg_record_row = 8'h55;
        4'd11: cg_record_row = 8'h86;
        4'd12: cg_record_row = model_xe ? 8'h82 : 8'h8A;
        4'd13: cg_record_row = 8'hFF;
        default: cg_record_row = 8'h00;
      endcase
    end
  endfunction

  function automatic [7:0] cg_record_cksum(input model_xe);
    cg_record_cksum = 8'd0 - (8'h8E + cg_record_row(4'd2, model_xe) + cg_record_row(4'd3, model_xe));
  endfunction

  function automatic [7:0] cg_record_byte(input [3:0] idx, input model_xe);
    cg_record_byte = (idx == 4'd10) ? cg_record_cksum(model_xe)
                                    : cg_record_row(idx, model_xe);
  endfunction

  localparam [111:0] CG_RECORD_INIT = 112'hff8a_86e5_55aa_0000_ffcf_810c_c104;

  /* verilator lint_off PROCASSINIT */
  reg [3:0] bios_set_eff   = 4'd0;
  reg [6:0] cfg_ram_mib_eff = 7'd16;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      bios_set_eff    <= bios_set;
      cfg_ram_mib_eff <= cfg_ram_mib;
    end
  end
  /* verilator lint_on PROCASSINIT */
  wire model_xe = (bios_set_eff == 4'd1);

  // DIP port mirror, store 0x40..0x5B: copied into the ports at BANK4@0xFC42D; SETUP accessors BANK3@0x21ED-0x2321. Bank A docs/probes/PORTS.TXT:258, bank B BANK4@0x4818.
  // Cell 0x51 holds port 0x31's image with bit 4 odd parity (BANK4@0x4839-0x4849, BANK3@0x220B-0x221D; qemu-pc98 memsw.inc `.byte 0x01, 0x01, 0x73`).
  localparam [223:0] CG_MIRROR_BYTES =
      224'h9849_7f7f_bfff_7f7c_3e76_e37c_0000_0000_8080_8080_8080_8080_8080_808f;

  // Saved-table length at store 0x400/0x401: written by the ITF from code 0x5610 (BANK4@0x2136-0x2192), checked at BANK4@0x1D34-0x1D64, wiped by the KANJI CG-RAM test (BANK4@0x0076-0x00F4); qemu-pc98 memsw.inc `.byte 0x10, 0x20, 0x5a`.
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
  // BANK4@0x4843-0x4847 `test al,0xff / jpo / xor al,0x10`.
  wire [7:0] cg_mirror_851e = {setup_cfg[7:5], ~(^(setup_cfg[7:0] & 8'hEF)), setup_cfg[3:0]};
  function automatic [7:0] cg_restore_byte(input [5:0] idx);
    reg [31:0] pos;
    begin
      if (idx < 6'd14) begin
        cg_restore_byte = cg_record_byte(idx[3:0], model_xe);
      end else if (idx >= 6'd38) begin
        cg_restore_byte = 8'h00;
      end else begin
        pos = (idx < 6'd26) ? {26'd0, (idx - 6'd14)} : {26'd0, (idx - 6'd26)} + 32'd16;
        // The ITF copies this mirror into the ports at BANK4@0x4439-0x4465; cell 0x851E per BANK4@0x4843-0x4847.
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

  // The ITF reads CPU mode (0x0497 bit 2, @0xF95F3) and extended-memory size (@0xF8BD7, @0xF8ECD-0xF8EEC, @0xF8EEE-0xF8F02) from this store; image flag @0xF8DC8, @0xF8A62; the KANJI CG-RAM test (@0xF8061-0xF80F4) wipes it.
  // The machine's record survives that wipe: qemu-pc98 roms/pc98bios/memsw.inc code 0x2056 rows 0..0xD.
  // The KANJI CG-RAM test reads back its own writes (error message BANK4@0x2AD5).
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
          cfg_seed_byte = cg_record_byte(rec_idx, model_xe);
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
  // Machine cost of this port class: ~15.3 clk_a = 826 ns (docs/probes/IO.TXT, 61-port arm; 0xA9 itself is not in that census).
  reg blk_wr_q;
  always @(posedge clk_sys) blk_wr_q <= fnt_act && font_word_valid;
  wire  [7:0] cg_port_blk_byte = cg_port_word_q[{cg_port_byte_q, 3'b000} +: 8];
  wire  [7:0] cg_win_blk_byte  = cg_win_word_q[{cg_win_byte_q, 3'b000} +: 8];
  wire        cg_blk_here = cg_jis && !fnt_act && (fnt_base_r == cg_jis_base);
  wire  [7:0] cg_jis_port_data = cg_port_blk_byte;
  assign cg_rd_hold = cg_jis && (!cg_blk_here || blk_wr_q);

  // Arms in cgrom_ia9's branch order (io/cgrom.c:193-226).
  wire [7:0] cg_pattern = cg_gaiji      ? cg_ram_q :
                          cg_p_ank      ? (cg_line[4] ? 8'h00 : cg_ank_port_byte) :
                          cg_p_blank    ? 8'h00 :
                                          cg_jis_port_data;

  // NP2kai cgwindowset reads one shared dummy page for unused low pages (cgrom.c:18, :33-36); the Xe10 differs per class and row:
  // gaiji 0x8F (docs/probes/VRAM.TXT, KIT1-XE10-CG0-USERCG.TXT:518), ANK 0xFF (:533), rows 0x58/0x5D-0x5F 0x8F and other wide rows 0xFF
  // (KIT2-XE10-CG2-USERCG.TXT:758-822, XE10CG3-XE10-CG-USERCG.TXT:906-1290). Per-row table: docs/dev/cg.md.
  localparam [7:0] CG_LOW_DUMMY = 8'h8F;
  localparam [7:0] CG_LOW_FF    = 8'hFF;
  wire       cg_wide_ff = ((cg_lo7 >= 7'h0C) && (cg_lo7 < 7'h10)) ||
                          ((cg_lo7 >= 7'h59) && (cg_lo7 < 7'h5D));
  reg  [7:0] cg_win_byte_r;
  always @(*) begin
    if (cg_gaiji)          cg_win_byte_r = win_page ? cg_ram_q : CG_LOW_DUMMY;
    else if (!cg_two_byte) cg_win_byte_r = win_page ? cg_ank_win_byte : CG_LOW_FF;
    else if (cg_ver078)    cg_win_byte_r = !win_page ? CG_LOW_FF
                                         : !cg_lr    ? cg_win_blk_byte
                                         : 8'h00;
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
      .wren_a(font_ld_we),
      .q_a(font_cg_word),
      .clock_b(clk_sys),
      .en_b(pixel_ce),
      .address_b(ank_rd_addr),
      .data_b(16'h0000),
      .wren_b(1'b0),
      .q_b(ank_word)
  );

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
  // Row-cache decode: NP2kai maketext.c:278-296; ver0.78 kc 0x09-0x0B draw the left half only (:292-294).
  wire wk_jis_any  = wk_two && !wk_gaiji;
  wire wk_jis_pair = wk_jis_any && !wk_ver078;
  wire [7:0] wk_ku  = {1'b0, wk_code_lo[6:0]} - 8'h01;
  wire [7:0] wk_ten = {1'b0, wk_code_hi[6:0]} - 8'h20;
  wire wk_row_in   = (wk_ku < JIS_ROWS[7:0]) && !wk_ten[7];
  // An out-of-grid code still pairs: NP2kai/QEMU set kanji2nd.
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

  // 0xA1/0xA3/0xA5 read back their latches on the Xe10 (docs/probes/PORTS.TXT `00A1=2F 00A3=57 00A5=0F`); NP2kai only has a read handler for 0xA9 (io/cgrom.c:240-243).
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
