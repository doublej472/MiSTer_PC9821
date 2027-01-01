// Decodes OSD analog-video mode settings in `clk_sys` and crosses quasi-static video controls
// into their exact consumer clock domains (`clk_sys`, `clk_50m`, and `clk_vid`) without double
// crossings.
//
// Port-group contract:
// 1. Clock / reset & parameters:
//    - Three asynchronous clocks: `clk_sys` (input sampling and `*_sys` outputs), `clk_50m`
//      (`want_31k_50m`, `want_15k_50m`), and `clk_vid` (`vga_sl_vid`, `scale_vid`, `ar_vid`).
//    - Resetless: all internal registers and CDC stages power up to `'0` (Native 24 kHz, zero
//      offsets, scanlines/scale/aspect = 0).
//    - `DBL_EN` (default `1'b1`): compiles in 49 kHz line-doubler mode decode and scanline pass-through.
//    - `TV_EN` (default `1'b1`): compiles in 15 kHz interlaced/240p mode decode and deflicker/H/V offsets.
// 2. Handshake:
//    - Quasi-static level decode (no backpressure): every input is sampled on `clk_sys`.
//    - `clk_sys -> clk_50m`: `core_31k` (registered in `clk_sys`) and `tv_on_sys` cross through
//      independent 2-FF `synchronizer` instances into `clk_50m`.
//    - `clk_sys -> clk_vid`: `{vga_sl_in (gated by DBL_EN), scale_in, ar_in}` crosses via
//      `cdc_vector_handshake_continuous`. Coherent tear-free transfer in `clk_vid` REQUIRES an
//      external STA/SDC `set_max_delay` / skew bound on the `clk_sys -> clk_vid` held vector path
//      (`data_hold_clk_in -> data_out_r`) shorter than the 2-FF `clk_vid` synchronizer latency
//      (`< 2 * T_clk_vid`, e.g. `<= 1 * T_clk_sys`).
//    - `dbl_on_sys`, `prog_on_sys`, `df_sys`, `hoff_sys`, `voff_sys` stay in `clk_sys` because
//      `pc9821_video_out` performs its own coherent `clk_sys -> clk_vid` handshake on those ports.
// 3. Latency & mode asymmetry:
//    - `*_sys` outputs update 1 `clk_sys` cycle after input change.
//    - `want_31k_50m` / `want_15k_50m` settle in 1 `clk_sys` + 2..3 `clk_50m` cycles.
//    - `vga_sl_vid` / `scale_vid` / `ar_vid` settle in `2 clk_vid + 1..2 clk_sys` cycles
//      (depending on sampling phase; coalescing round-trip is `2 clk_vid + 2 clk_sys`, so
//      intermediate transitions faster than one round-trip may coalesce).
// 4. Packing & valid ranges:
//    - `video_sel[1:0]` encoding (matches OSD "Analog video" list):
//        * `DBL_EN=1`: `0` Native 24 kHz (doubled if `forced_scandoubler`), `1` Doubled 49 kHz,
//          `2` 15 kHz (480i, or 240p when `core_200=1`), `3` 15 kHz (240p).
//        * `DBL_EN=0`: `0` Native 24 kHz, `1` 15 kHz, `2` 15 kHz (240p), `3` unused (all off).
//    - Pass-through fields (full bit ranges valid): `video_df_in[1:0]` -> `df_sys[1:0]`,
//      `video_hoff_in[3:0]` -> `hoff_sys[3:0]`, `video_voff_in[3:0]` -> `voff_sys[3:0]`;
//      `clk_vid` handshake vector `vid_cfg_vec[5:0] = {vga_sl_vid[1:0], scale_vid[1:0],
//      ar_vid[1:0]}` from `{vga_sl_gated, scale_in, ar_in}`.
//    - When `DBL_EN=0`, `dbl_on_sys` and `vga_sl_vid` are forced to `0`.
//    - When `TV_EN=0`, `tv_on_sys`, `tv_il_on_sys`, `prog_on_sys`, `want_15k_50m`, `df_sys`,
//      `hoff_sys`, and `voff_sys` are forced to `0`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_video_cfg_cdc #(
    parameter bit DBL_EN = 1'b1,
    parameter bit TV_EN  = 1'b1
) (
    input  wire       clk_sys,
    input  wire       clk_50m,
    input  wire       clk_vid,
    input  wire       forced_scandoubler,
    input  wire       core_200,
    input  wire       core_31k,
    input  wire [1:0] video_sel,
    input  wire [1:0] video_df_in,
    input  wire [3:0] video_hoff_in,
    input  wire [3:0] video_voff_in,
    input  wire [1:0] vga_sl_in,
    input  wire [1:0] scale_in,
    input  wire [1:0] ar_in,
    output wire       dbl_on_sys,
    output wire       tv_on_sys,
    output wire       tv_il_on_sys,
    output wire       prog_on_sys,
    output wire [1:0] df_sys,
    output wire [3:0] hoff_sys,
    output wire [3:0] voff_sys,
    output wire       want_31k_50m,
    output wire       want_15k_50m,
    output wire [1:0] vga_sl_vid,
    output wire [1:0] scale_vid,
    output wire [1:0] ar_vid
);

  localparam [1:0] VIDEO_SEL_DBL = 2'd1;
  localparam [1:0] VIDEO_SEL_TV  = DBL_EN ? 2'd2 : 2'd1;
  localparam [1:0] VIDEO_SEL_TVP = VIDEO_SEL_TV + 2'd1;

  /* verilator lint_off PROCASSINIT */ // resetless video config CDC registers power up to default Native 24 kHz
  reg       dbl_on_r   = 1'b0;
  reg       tv_on_r    = 1'b0;
  reg       tv_il_on_r = 1'b0;
  reg       prog_on_r  = 1'b0;
  reg [1:0] df_r       = 2'd0;
  reg [3:0] hoff_r     = 4'd0;
  reg [3:0] voff_r     = 4'd0;
  reg       want_31k_r = 1'b0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk_sys) begin
    dbl_on_r   <= DBL_EN && ((video_sel == VIDEO_SEL_DBL) || ((video_sel == 2'd0) && forced_scandoubler));
    tv_on_r    <= TV_EN  && ((video_sel == VIDEO_SEL_TV)  || (video_sel == VIDEO_SEL_TVP));
    tv_il_on_r <= TV_EN  && (video_sel == VIDEO_SEL_TV);
    // 15 kHz: 240p for a 200-line picture (graphics on even lines only); 480i otherwise.
    prog_on_r  <= TV_EN  && ((video_sel == VIDEO_SEL_TVP) || ((video_sel == VIDEO_SEL_TV) && core_200));
    df_r       <= TV_EN  ? video_df_in   : 2'd0;
    hoff_r     <= TV_EN  ? video_hoff_in : 4'd0;
    voff_r     <= TV_EN  ? video_voff_in : 4'd0;
    want_31k_r <= core_31k;
  end

  assign dbl_on_sys   = dbl_on_r;
  assign tv_on_sys    = tv_on_r;
  assign tv_il_on_sys = tv_il_on_r;
  assign prog_on_sys  = prog_on_r;
  assign df_sys       = df_r;
  assign hoff_sys     = hoff_r;
  assign voff_sys     = voff_r;

  synchronizer #(.DATA_WIDTH(1)) u_sync_31k (
      .clk(clk_50m),
      .in (want_31k_r),
      .out(want_31k_50m)
  );

  synchronizer #(.DATA_WIDTH(1)) u_sync_15k (
      .clk(clk_50m),
      .in (tv_on_r),
      .out(want_15k_50m)
  );

  wire [1:0] vga_sl_gated = DBL_EN ? vga_sl_in : 2'd0;
  wire [5:0] vid_cfg_vec;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) u_vid_cfg_cdc (
      .clk_in  (clk_sys),
      .clk_out (clk_vid),
      .data_in ({vga_sl_gated, scale_in, ar_in}),
      .data_out(vid_cfg_vec)
  );

  assign ar_vid     = vid_cfg_vec[1:0];
  assign scale_vid  = vid_cfg_vec[3:2];
  assign vga_sl_vid = vid_cfg_vec[5:4];

endmodule

`default_nettype wire
