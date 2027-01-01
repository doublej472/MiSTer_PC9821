// The character generator: glyph fetch, the row cache, the user glyph RAM and the ITF
// configuration record/overlay (`pc9821_itf_setup`, sharing `u_cg_ram` with zero extra M10Ks).
//
// Port-group contract:
// 1. Clock / Reset / Parameters:
//    - Single clock `clk_sys`, active-low synchronous reset `rst_n_sys`, scanout enable `pixel_ce`.
//      No parameters.
//    - Persistence across `!rst_n_sys`: `u_itf_setup`'s `cg_rec_busy`/`cg_rec_idx` intentionally
//      run across `!rst_n_sys` so the 40-byte SETUP record and DIP mirror finish restoring before
//      CPU reset release. `win_rd_d` (power-up `0`) and `blk_wr_q` are resetless 1-cycle pipeline
//      registers that persist across `!rst_n_sys` (a window read or burst beat on reset entry can
//      hold `win_rd_d`/`blk_wr_q` for 1 cycle).
// 2. Handshake:
//    - CPU I/O (`io_wr`, `io_rd`, `io_addr`, `io_din`, `io_dout`): 1-cycle strobes on ports `0xA1`
//      (JIS high / column), `0xA3` (JIS low / row - 0x20), `0xA5` (bit 5 inverted half, bits 4:0
//      line), and `0xA9` (pattern byte); `0xA1`/`0xA3`/`0xA5` read back directly per Xe10 hardware
//      (docs/probes/PORTS.TXT).
//    - CG Window (`cg_win_byte_sel[5:0]`, `cg_win_rd`, `cg_win_dout`, `cg_win_din`, `cg_win_we`,
//      `cg_win_byte_hold`): `cg_win_rd` is a 1-`clk_sys` strobe internally extended 1 cycle via
//      `win_rd_d` (`cg_rd_win = cg_win_rd | win_rd_d`); caller must keep `cg_win_byte_sel` stable
//      through the following `clk_sys` cycle when `cg_win_dout` is sampled. `cg_win_we` is a
//      1-cycle writable-gaiji store (`0x56`/`0x57` two-byte class, `win_page=1`); a single
//      same-cycle collision with an `0xA9` write is deferred in `win_pend` (R7), and a second
//      window store while `win_pend && cg_ram_we` triggers sim-only `$fatal`.
//    - Wait/hold outputs (combinational): `cg_rd_hold` asserts while a JIS 8-dword SDRAM burst is
//      pending/in-flight (`!cg_blk_here`), during `blk_wr_q`, or while shared port-A read data
//      for `0xA9` (`cg_blkm`, `u_cg_ram` gaiji, or `u_ank`/`u_ank8` ANK) is not yet captured.
//      `cg_win_byte_hold` asserts ONLY for JIS window reads while the 8-dword burst or its final
//      `cg_blkm` write is pending (`cg_jis && (!cg_blk_here || blk_wr_q)`); gaiji/ANK window reads
//      have no hold and rely on the 1-`clk_sys` RAM read cycle.
//    - Font SDRAM Fetch (`font_req`, `font_req_addr[18:0]`, `font_word_valid`,
//      `font_word_data[31:0]`): shared 8-dword burst client for CPU JIS misses (`fnt_act`,
//      priority) and row-cache walker (`wk_act`), mutually exclusive (sim-only `$fatal`); beats
//      arriving while idle are ignored.
//    - ANK Load (`font_ld_addr[17:0]`, `font_ld_data[15:0]`, `font_ld_we`): 1-cycle write strobe
//      for `0x000..0x7FF` (8x16) and `0x800..0xBFF` (8x8); `font_ld_addr < ANK_LOAD_MAX`
//      (`18'h00C00`) and mutually exclusive with active `cg_win_rd || io_rd` (sim-only `$fatal`).
//    - Row-cache walker (`wk_go`, `wk_k`, `wk_bank_in`, `v_sad`, `v_pitch`, `v_col40`, `hdot`,
//      `wk_tr_read`, `wk_tr_addr`, `tram_vid_q`, `dbg_wk_skips`): `wk_go` is a level sampled ONLY
//      on `pixel_ce && (hdot == 10'd0)`; accepted in `W_IDLE` (latching `wk_k`/`v_sad`/`wk_bank_in`),
//      otherwise increments saturating `dbg_wk_skips`. Per cell `0..79`, walker drives `wk_tr_read`
//      high at `adot == 3'd0` (`hdot[2:0] == 0`) with `wk_tr_addr` (`lo` in `W_LO`, `hi` in `W_HI`)
//      and captures `tram_vid_q` at `adot == 3'd1` (`W_LOC`/`W_HIC`).
// 3. Latency & Mode Asymmetry:
//    - `io_dout`: 0-`clk_sys` combinational on `io_addr` (`0xA1`/`0xA3`/`0xA5` live registers;
//      unmapped `8'hFF`; `0xA9` combinational from held/live port-A bytes, stalling via
//      `cg_rd_hold` for 1-`clk_sys` port-A recapture after writes/window reads/ANK loads or for
//      an 8-dword JIS SDRAM burst + 1-`clk_sys` `blk_wr_q` + 1-`clk_sys` `cg_blkm` read).
//    - `cg_win_dout`: 1-`clk_sys` registered RAM read latency after `cg_win_rd` (`u_cg_ram` +
//      `u_itf_setup` overlay, `u_ank`/`u_ank8`, or `cg_blkm`), plus JIS burst + `blk_wr_q` wait
//      (`cg_win_byte_hold`) on a JIS miss; dummy/blank bytes (`CG_LOW_DUMMY`, `CG_LOW_FF`, `8'h00`)
//      are combinational.
//    - Video scanout reads (`ank_rd_addr` -> `ank_word`, `jc_rd_*` -> `jc_rd_q`,
//      `cg_ram_vid_addr` -> `cg_ram_vid_q`): exact 1-`pixel_ce` registered read latency
//      (`u_ank`/`u_ank8`, `u_jis_cache`, `u_cg_ram` port B); `jc_rd_en` gates off
//      `jc_rd_cell >= JC_CELLS` during horizontal blanking.
//    - Walker TRAM read: expects exact 1-`pixel_ce` registered read latency from `wk_tr_read`/
//      `wk_tr_addr` (at `adot == 0`) to `tram_vid_q` (sampled at `adot == 1`).
//    - Mode asymmetry & Xe10 CG rules:
//      * `font8` (live) selects 8x8 + simple-graphics rows `8..15` on `0xA9`/window, packing
//        left column (`code[3:0]` top-down) in bits `[7:4]` and right column (`code[7:4]`) in
//        bits `[3:0]` (`docs/probes/KIT14-XE10-FF1C.TXT`); `v_font8` (frame snapshot) selects
//        `u_ank8` vs `u_ank` on scanout `ank_word`.
//      * Two-byte codes with `cg_code[6:0] == 7'h00` (JIS rows `0x00`/`0x80`) read `0x00`
//        across port `0xA9` (both halves) and both window pages (`docs/probes/KIT13-XE10-CG4A.TXT`,
//        `docs/probes/LNX-XE10-CGJIS.TXT`); JIS columns `< 0x20` clamp to column `0x20`
//        (`docs/probes/KIT1-XE10-CG0-USERCG.TXT`). Rows past `FONT.ROM` (`0x46800`) read `0x00`
//        (uninitialized on real Xe10 hardware).
//      * One-byte codes (`cg_code[15:8] == 8'h00`, including `0x0056`/`0x0057`) ignore both
//        port `0xA9` and `0xA4000` window writes — only two-byte gaiji (`0x8056`/`0x8057`) are
//        writable (`docs/probes/LNX-XE10-CG_A9_1B.TXT`) — and read their ANK glyph regardless of
//        `cg_lr` (`docs/probes/XE10CG3-XE10-CG-USERCG.TXT`).
//      * Unused low window pages (`win_page == 0`) read `0x8F` (`CG_LOW_DUMMY`: gaiji and wide
//        rows outside `0x0C..0x0F`/`0x59..0x5C`) or `0xFF` (`CG_LOW_FF`: one-byte, `0x09..0x0B`,
//        and wide rows `0x0C..0x0F`/`0x59..0x5C`), while one-byte odd bytes with window bit 5 set
//        read `0x00` (`docs/probes/KIT13-XE10-CG4A.TXT`). Real Xe10 port access timing (~826 ns)
//        is referenced in `docs/probes/IO.TXT`.
// 4. Packing & Valid Ranges:
//    - `cg_win_byte_sel[5:0]`: `[5]` blank (one-byte odd bytes), `[4]` page (`1` active/high,
//      `0` dummy/low), `[3:0]` glyph row.
//    - `ank_rd_addr[10:0]`: `{code[7:0], line[3:1]}` (`u_ank8` indexes `{ank_rd_addr[10:3],
//      ank_rd_addr[1:0]}`). `cg_ram_vid_addr[12:0]`: `{code_hi[6:0], code_lo[0], half, line[3:0]}`.
//    - `jc_rd_bank`/`wk_bank_in`: valid `0..JC_BANKS-1` (`0..2`), and walker writes must stay
//      bank-disjoint from `jc_rd_bank` (sim-only `$fatal`). `jc_rd_cell[6:0]`: `0..79` active
//      (`>= 80` gated off); `jc_rd_word[1:0]`: `0..3`. `wk_tr_addr[13:0]`: `{1'b0, wordidx[11:0],
//      hi_byte}` (`0..8191`). `wk_k[9:0]`, `v_pitch[7:0]`, `v_col40`, `v_sad[15:0]`: full width.
//    - `cg_record_restore`/`setup_cfg[23:0]`/`cfg_ram_mib[6:0]`/`cfg_seed_en`/`cfg_seed_reload`:
//      delegated to `u_itf_setup` sharing `u_cg_ram` port A. Precondition: `cfg_ram_mib >= 1`
//      when `cfg_seed_en=1` (sim-only `$fatal`).
`timescale 1ns / 1ps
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

    // Window byte selector: [5] blank (one-byte odd bytes), [4] page (1=active, 0=low dummy),
    // [3:0] glyph row.
    input  wire  [5:0] cg_win_byte_sel,
    input  wire        cg_win_rd,
    output wire  [7:0] cg_win_dout,
    input  wire  [7:0] cg_win_din,
    // Producer precondition: a second writable-gaiji window store must not collide with an
    // 0xA9 write while `win_pend` still holds an undrained earlier window store (enforced below).
    input  wire        cg_win_we,
    output wire        cg_win_byte_hold,

    output wire  [18:0] font_req_addr,
    output wire         font_req,
    // Beats arriving while neither CPU nor walker fetch is active (`!(fnt_act || wk_act)`) are ignored.
    input  wire         font_word_valid,
    input  wire  [31:0] font_word_data,
    // Combinational wait request while JIS burst / blk_wr_q or shared port-A read capture is pending.
    output wire         cg_rd_hold,

    // ANK ROM load port: word address must stay < ANK_LOAD_MAX (18'h00C00; 0x000..0x7FF 8x16,
    // 0x800..0xBFF 8x8) and not overlap active CG reads (enforced by sim-only $fatal).
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [17:0] font_ld_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input wire [15:0] font_ld_data,
    input wire        font_ld_we,

    // `cg_rec_busy` intentionally runs across `!rst_n_sys`: pc9821_system.sv pulses
    // `sdip_seed_pulse` around reset so the configuration record is written before release.
    input  wire        cg_record_restore,
    input  wire [23:0] setup_cfg,

    // Must be >= 1 when cfg_seed_en=1 (cfg_seed_byte subtracts 1 MiB; enforced by sim-only $fatal).
    input  wire  [6:0] cfg_ram_mib,
    input  wire        cfg_seed_en,
    input  wire        cfg_seed_reload,

    input  wire [10:0] ank_rd_addr,
    input  wire        v_font8,
    input  wire        font8,
    // Row-cache scanout read: jc_rd_bank and wk_bank_in must stay in 0..JC_BANKS-1 and walker
    // writes must remain bank-disjoint from jc_rd_bank (sim-only $fatal). jc_rd_cell is
    // 0..JC_CELLS-1 during active scanout; values >= JC_CELLS during horizontal blanking are
    // cleanly gated off by jc_rd_en.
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

  // Declared ANK font-load bound (enforced by sim-only $fatal): 0x000..0x7FF 8x16, 0x800..0xBFF 8x8.
  localparam [17:0]  ANK_LOAD_MAX = 18'h00C00;

  // Declared row-cache bounds: jc_rd_bank/wk_bank_in in 0..JC_BANKS-1; jc_rd_cell >= JC_CELLS during
  // horizontal blanking is gated off by jc_rd_en.
  localparam integer JC_BANKS = 3;
  localparam integer JC_CELLS = 80;
  localparam integer JC_WORDS = 4;
  localparam integer JC_BANK  = JC_CELLS * JC_WORDS;
  localparam integer JC_DEPTH = JC_BANKS * JC_BANK;
  localparam integer JC_AW    = $clog2(JC_DEPTH);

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

  // The size of FONT.ROM's copy (tools/images/pack_layout.py FONT_SIZE). Rows past it read 0x00, as NP2kai's;
  // on a real Xe10 they are uninitialized and vary between boots.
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

  // User CG RAM is writable only in the two-byte class (io/cgrom.c:30 `cgwindow.writable |= 1`;
  // docs/probes/LNX-XE10-CG_A9_1B.TXT:1205 `O 0xa5` and :1249 `O 0xa5` unchanged after 0x0056 port/window writes).
  wire [12:0] cg_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, cg_line[3:0]};
  wire        cg_ram_we   = io_wr && (io_addr == 8'hA9) && cg_two_byte &&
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
  // synthesis translate_off
  always @(posedge clk_sys)
    if (rst_n_sys && win_st && win_pend && cg_ram_we)
      $fatal(1, "pc9821_cg: back-to-back window gaiji write dropped pending write during 0xA9 collision");
  // synthesis translate_on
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

  /* verilator lint_off UNUSEDSIGNAL */ // Observed by legacy tb_pc9821_gdc_text via u_cg.cg_rec_busy
  wire        cg_rec_busy;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        cg_rec_step;
  wire [12:0] cg_rec_addr;
  wire  [7:0] cg_rec_data;

  pc9821_itf_setup u_itf_setup (
      .clk_sys          (clk_sys),
      .rst_n_sys        (rst_n_sys),
      .cg_record_restore(cg_record_restore),
      .setup_cfg        (setup_cfg),
      .cfg_ram_mib      (cfg_ram_mib),
      .cfg_seed_en      (cfg_seed_en),
      .cfg_seed_reload  (cfg_seed_reload),
      .restore_can_step (!cg_we && !cg_rd_win && !io_rd),
      .rd_addr          (cg_rd_addr),
      .wr_addr          (cg_wr_addr),
      .wr_en            (cg_we),
      .ram_rd_data      (cg_ram_read),
      .rec_busy         (cg_rec_busy),
      .rec_step         (cg_rec_step),
      .rec_addr         (cg_rec_addr),
      .rec_data         (cg_rec_data),
      .ovl_rd_data      (cg_ram_q)
  );

  wire        cg_do_write = cg_we;
  wire        cg_port_we   = cg_do_write || cg_rec_step;
  wire [12:0] cg_port_addr = cg_do_write ? cg_wr_addr :
                             (cg_rec_step ? cg_rec_addr : cg_rd_addr);
  wire  [7:0] cg_port_din  = cg_do_write ? cg_wr_data : cg_rec_data;

  pc9821_dpram #(
      .AW(13),
      .DW(8),
      .INIT_EN(1'b1),
      .INIT_BYTES({144'd0, pc9821_itf_setup_pkg::CG_RECORD_INIT}),
      .INIT_LEN(14),
      .INIT_OFFSET(pc9821_itf_setup_pkg::CG_RECORD_ADDR),
      .INIT2_EN(1'b1),
      .INIT2_BYTES({32'd0, pc9821_itf_setup_pkg::CG_MIRROR_BYTES}),
      .INIT2_LEN(28),
      .INIT2_OFFSET(13'h040)
  ) u_cg_ram (
      .clock_a(clk_sys), .address_a(cg_port_addr), .data_a(cg_port_din),
      .wren_a(cg_port_we), .q_a(cg_ram_read),
      .clock_b(clk_sys), .en_b(pixel_ce), .address_b(cg_ram_vid_addr),
      .data_b(8'h00), .wren_b(1'b0), .q_b(cg_ram_vid_q)
  );

  localparam integer JIS_ROWS  = 92;
  localparam integer ANK_WORDS = 2048;
  localparam integer ANK_AW    = $clog2(ANK_WORDS);
  wire font_ld_ank16 = font_ld_we && (font_ld_addr[17:ANK_AW] == 7'd0);
  wire font_ld_ank8  = font_ld_we && (font_ld_addr[17:10] == 8'b0000_0010);

  wire [4:0]  cg_blk_idx      = {cg_lr, cg_line[3:0]};
  wire        cg_win_blk_pg   = cg_ver078 ? 1'b0 : (cg_wide ? cg_lr : win_page);
  wire [4:0]  cg_win_blk_idx  = {cg_win_blk_pg, win_row};
  wire [4:0]  cg_blk_sel      = cg_rd_win ? cg_win_blk_idx : cg_blk_idx;
  wire        cg_blk_wr       = fnt_act && font_word_valid;
  wire        cg_blk_sel_port = !cg_rd_win && !io_wr && !cg_blk_wr;
  reg  [31:0] cg_blk_word_q;
  reg  [1:0]  cg_blk_byte_q;
  reg         cg_blk_live, cg_blk_have;
  reg  [7:0]  cg_blk_hold_r;
  wire  [7:0] cg_blk_byte     = cg_blk_word_q[{cg_blk_byte_q, 3'b000} +: 8];
  always @(posedge clk_sys) begin
    cg_blk_word_q <= cg_blkm[cg_blk_sel[4:2]];
    cg_blk_byte_q <= cg_blk_sel[1:0];
    if (!rst_n_sys) begin
      cg_blk_live   <= 1'b0;
      cg_blk_have   <= 1'b0;
      cg_blk_hold_r <= 8'd0;
    end else begin
      cg_blk_live <= cg_blk_sel_port;
      cg_blk_have <= (cg_blk_live || cg_blk_have) && !io_wr && !cg_blk_wr;
      if (cg_blk_live) cg_blk_hold_r <= cg_blk_byte;
    end
  end
  // The machine takes about 826 ns here (docs/probes/IO.TXT, 61-port arm; 0xA9 itself is not in it).
  reg blk_wr_q;
  always @(posedge clk_sys) blk_wr_q <= cg_blk_wr;
  wire  [7:0] cg_port_blk_byte = cg_blk_live ? cg_blk_byte : cg_blk_hold_r;
  wire  [7:0] cg_win_blk_byte  = cg_blk_byte;
  wire        cg_blk_here      = cg_jis && !fnt_act && (fnt_base_r == cg_jis_base);
  wire  [7:0] cg_jis_port_data = cg_port_blk_byte;

  // u_ank / u_ank8 port A is shared with cg_rd_win; mirror u_cg_ram's live/have hold discipline.
  wire        cg_ank_ld  = font_ld_ank16 || font_ld_ank8;
  wire        cg_ank_sel = !cg_rd_win && !io_wr && !cg_ank_ld;
  reg         font8_q;
  reg         cg_ank_live, cg_ank_have;
  reg   [7:0] cg_ank_hold_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      font8_q       <= 1'b0;
      cg_ank_live   <= 1'b0;
      cg_ank_have   <= 1'b0;
      cg_ank_hold_r <= 8'd0;
    end else begin
      font8_q     <= font8;
      cg_ank_live <= cg_ank_sel;
      cg_ank_have <= (cg_ank_live || (cg_ank_have && (font8 == font8_q))) && !io_wr && !cg_ank_ld;
      if (cg_ank_live) cg_ank_hold_r <= cg_ank_port_byte;
    end
  end
  wire [7:0] cg_ank_port_data = cg_ank_live ? cg_ank_port_byte : cg_ank_hold_r;

  // The user-CG RAM port serves the window too, so the port's own byte is kept, and IN 0xA9 waits while there is none.
  wire        cg_port_sel = !cg_port_we && !cg_rd_win;
  reg         cg_port_live, cg_port_have;
  reg   [7:0] cg_port_byte_r;
  assign cg_rd_hold = (cg_jis && (!cg_blk_here || blk_wr_q || (!cg_blk_live && !cg_blk_have))) ||
                      (cg_gaiji && (io_addr == 8'hA9) && !cg_port_live && !cg_port_have) ||
                      (cg_p_ank && !cg_line[4] && (io_addr == 8'hA9) && !cg_ank_live && !cg_ank_have);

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
                          cg_p_ank      ? (cg_line[4] ? 8'h00 : cg_ank_port_data) :
                          (cg_p_blank || cg_col0) ? 8'h00 :
                                          cg_jis_port_data;

  // Unused low pages read 0x8F or 0xFF by class and row on the Xe10; NP2kai has one dummy page.
  // A one-byte code's odd bytes read 00 where window address bit 5 is set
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
  assign cg_win_byte_hold = cg_jis && (!cg_blk_here || blk_wr_q);

  wire [ANK_AW-1:0] font_word_addr = cg_rd_win ? cg_ank_win_addr[11:1]
                                               : cg_ank_port_addr[11:1];
  wire [15:0] ank16_word, ank8_word;

  // synthesis translate_off
  always @(posedge clk_sys)
    if (rst_n_sys && font_ld_we && (font_ld_addr >= ANK_LOAD_MAX))
      $fatal(1, "pc9821_cg: font_ld_addr 0x%05x >= ANK_LOAD_MAX (0x%05x)", font_ld_addr, ANK_LOAD_MAX);
  // synthesis translate_on

  pc9821_dpram #(
      .AW(ANK_AW),
      .DW(16),
      .DEPTH(ANK_WORDS)
  ) u_ank (
      .clock_a(clk_sys),
      .address_a(font_ld_ank16 ? font_ld_addr[ANK_AW-1:0] : font_word_addr),
      .data_a(font_ld_data),
      .wren_a(font_ld_ank16),
      .q_a(font_cg_word),
      .clock_b(clk_sys),
      .en_b(pixel_ce),
      .address_b(ank_rd_addr),
      .data_b(16'h0000),
      .wren_b(1'b0),
      .q_b(ank16_word)
  );

  // The 8x8 font, loaded at words 0x800-0xBFF.
  pc9821_dpram #(
      .AW(10),
      .DW(16)
  ) u_ank8 (
      .clock_a(clk_sys),
      .address_a(font_ld_ank8 ? font_ld_addr[9:0] : {cg_code[7:0], cg_ank_row}),
      .data_a(font_ld_data),
      .wren_a(font_ld_ank8),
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
  wire        jc_rd_en = pixel_ce && (jc_rd_cell < JC_CELLS[6:0]) && (jc_rd_bank < JC_BANKS[1:0]);
  wire [31:0] jc_wr_q_unused;
  pc9821_dpram #(
      .AW(JC_AW), .DW(32), .DEPTH(JC_DEPTH)
  ) u_jis_cache (
      .clock_a(clk_sys), .address_a(wk_wr_addr), .data_a(wk_wr_data),
      .wren_a(wk_wr_en), .q_a(jc_wr_q_unused),
      .clock_b(clk_sys), .en_b(jc_rd_en), .address_b(jc_rd_addr),
      .data_b(32'h0000_0000), .wren_b(1'b0), .q_b(jc_rd_q)
  );

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (rst_n_sys && (int'(wk_bank_in) >= JC_BANKS || int'(jc_rd_bank) >= JC_BANKS))
      $fatal(1, "pc9821_cg: row-cache bank wk_bank_in %0d / jc_rd_bank %0d outside JC_BANKS", wk_bank_in, jc_rd_bank);
    if (rst_n_sys && wk_wr_en && (wk_bank == jc_rd_bank))
      $fatal(1, "pc9821_cg: the row-cache walker wrote the bank the scanout is reading (wk_row=%0d)",
             wk_row);
    if (rst_n_sys && cfg_seed_en && (cfg_ram_mib == 7'd0))
      $fatal(1, "pc9821_cg: cfg_ram_mib must be >= 1 when cfg_seed_en=1 (cfg_ram_mib=%0d)",
             cfg_ram_mib);
    if (rst_n_sys && fnt_act && wk_act)
      $fatal(1, "pc9821_cg: CPU and walker font fetches active simultaneously");
    if (rst_n_sys && font_ld_we && (cg_win_rd || io_rd))
      $fatal(1, "pc9821_cg: font_ld_we collided with active CG read (cg_win_rd=%0b io_rd=%0b)",
             cg_win_rd, io_rd);
  end
  // synthesis translate_on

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
