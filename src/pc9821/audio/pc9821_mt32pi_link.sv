// MT32-Pi on the user port: the MPU-PC98II's MIDI out goes to the Pi and the Pi's I2S audio comes back.
// The pin protocol and the Pi's I2C requests are the framework's sys/mt32pi.sv; the menu fields and the
// Pi select follow ao486_MiSTer ao486.sv:810 `wire mt32_use  = mt32_available & ~mt32_disable;`.
// The line states differ from ao486.sv:408 `(mpu_tx & ~mt32_use)` (UART low while the Pi is used) and
// :820 `.midi_tx(mpu_tx | mt32_mute)` (MIDI passed through with no Pi): here the UART line is held idle
// high while the Pi is used, and the Pi's MIDI line is held idle unless the Pi is used. The display
// overlay and the mode popup follow the same block: "Show Info" (status[42:41] No/Yes/LCD-On/LCD-Auto), the info code
// `mt32_info_disp`, `mt32_lcd_on` with its auto hold `to <= 90000000 * 2` (two seconds of its 90 MHz clk_vga),
// and the gamma input `{{2{mt32_lcd_pix}},R[7:2], ...}`.
`default_nettype none

module pc9821_mt32pi_link #(
    parameter integer CLK_SYS_HZ = 90_000_000
) (
    input  wire        clk_sys,
    input  wire        clk_audio,
    input  wire        clk_vid,
    input  wire        vid_ce,
    input  wire        vid_vs,
    input  wire        vid_de,
    input  wire [23:0] rgb_in,
    output wire [23:0] rgb_out,
    input  wire  [1:0] osd_info,
    output wire        info_req,
    output wire  [3:0] info,
    input  wire        reset,
    input  wire        osd_off,
    input  wire        osd_fluidsynth,
    input  wire  [1:0] osd_rom,
    input  wire  [2:0] osd_soundfont,
    input  wire        mpu_tx,
    input  wire        uart_midi,
    input  wire  [4:0] level_code,
    input  wire  [6:0] user_in,
    output wire  [6:0] user_out,
    output wire        use_pi,
    output wire        mpu_present,
    output wire        uart_tx,
    output wire        present,
    output wire  [4:0] vol_code,
    output wire [15:0] pi_l,
    output wire [15:0] pi_r,
    output wire        pi_stb            // the cycle pi_l/pi_r first hold a new pair
);

wire reset_audio, reset_ack;
reg  reset_hold;
always @(posedge clk_sys)
    if (reset)          reset_hold <= 1'b1;
    else if (reset_ack) reset_hold <= 1'b0;
synchronizer reset_sync (.clk(clk_audio), .in(reset_hold), .out(reset_audio));
synchronizer reset_ack_sync (.clk(clk_sys), .in(reset_audio), .out(reset_ack));

wire [5:0] req_audio;
wire [7:0] pi_mode, pi_rom;
/* verilator lint_off UNUSEDSIGNAL */   // the popup names SoundFonts 0-7 only (ao486 `mt32_sf[2:0]`)
wire [7:0] pi_sf;
/* verilator lint_on UNUSEDSIGNAL */
wire       pi_newmode, lcd_en, lcd_pix, lcd_update;
cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) req_cdc (
    .clk_in  (clk_sys),
    .clk_out (clk_audio),
    .data_in ({osd_fluidsynth, osd_rom, osd_soundfont}),
    .data_out(req_audio)
);

wire available_audio;
synchronizer avail_sync (.clk(clk_sys), .in(available_audio), .out(present));
assign use_pi = present && !osd_off;
assign vol_code = use_pi ? level_code : 5'd0;
assign mpu_present = uart_midi || use_pi;
assign uart_tx = mpu_tx || use_pi;

/* verilator lint_off PINCONNECTEMPTY */
mt32pi u_mt32pi (
    .CLK_AUDIO      (clk_audio),
    .CLK_VIDEO      (clk_vid),
    .CE_PIXEL       (vid_ce),
    .VGA_VS         (vid_vs),
    .VGA_DE         (vid_de),
    .USER_IN        (user_in),
    .USER_OUT       (user_out),
    .reset          (reset_audio),
    .midi_tx        (mpu_tx || !use_pi),
    .midi_rx        (),
    .mt32_i2s_r     (pi_r),
    .mt32_i2s_l     (pi_l),
    .mt32_available (available_audio),
    .mt32_mode_req  (req_audio[5]),
    .mt32_rom_req   (req_audio[4:3]),
    .mt32_sf_req    ({5'd0, req_audio[2:0]}),
    .mt32_mode      (pi_mode),
    .mt32_rom       (pi_rom),
    .mt32_sf        (pi_sf),
    .mt32_newmode   (pi_newmode),
    .mt32_lcd_en    (lcd_en),
    .mt32_lcd_pix   (lcd_pix),
    .mt32_lcd_update(lcd_update)
);
/* verilator lint_on PINCONNECTEMPTY */

// The Pi's word strobe, re-derived from the same pins as the framework's receiver: its cable
// detection (sys/mt32pi.sv:88 `crossed <= (clk_rate[0].cnt <= clk_rate[1].cnt);`), pin selection
// (sys/mt32pi.sv:91 `wire   i2s_ws   = crossed ? USER_IN[2] : USER_IN[5];`) and word-select edge
// (sys/mt32pi.sv:124 `if (old_ws != i2s_ws) i2s_next <= 1;`). The right word loads last
// (sys/mt32pi.sv:133 `else        mt32_i2s_r <= i2s_buf;`), so the pair is complete in the cycle
// after a load with WS low.
/* verilator lint_off PROCASSINIT */   // power-up values on internal registers (tools/check/check_powerup_init.py)
reg  [1:0] rate_sr = 2'd0, rate_clk = 2'd0, rate_old = 2'd0;
reg  [4:0] rate_tmp [0:1];
reg  [4:0] rate_cnt [0:1];
reg        crossed = 1'b0;
reg        bclk_sr = 1'b0, bclk = 1'b0, bclk_old = 1'b0;
reg        ws_old = 1'b0, ws_next = 1'b0, stb = 1'b0;
/* verilator lint_on PROCASSINIT */
initial begin
    rate_tmp[0] = 5'd0; rate_tmp[1] = 5'd0;
    rate_cnt[0] = 5'd0; rate_cnt[1] = 5'd0;
end
wire [1:0] rate_in = {user_in[6], user_in[4]};
integer ri;
always @(posedge clk_audio) begin
    for (ri = 0; ri < 2; ri = ri + 1) begin
        rate_sr[ri]  <= rate_in[ri];
        if (rate_sr[ri] == rate_in[ri]) rate_clk[ri] <= rate_sr[ri];
        rate_old[ri] <= rate_clk[ri];
        if (!rate_old[ri] && rate_clk[ri]) begin
            rate_cnt[ri] <= rate_tmp[ri];
            rate_tmp[ri] <= 5'd0;
        end else begin
            if (rate_tmp[ri] != 5'd31) rate_tmp[ri] <= rate_tmp[ri] + 5'd1;
            else rate_cnt[ri] <= 5'd31;
        end
    end
    crossed <= (rate_cnt[0] <= rate_cnt[1]);
end
wire ws_pin   = crossed ? user_in[2] : user_in[5];
wire bclk_pin = crossed ? user_in[4] : user_in[6];
wire bclk_rise = bclk && !bclk_old;
always @(posedge clk_audio) begin
    bclk_sr  <= bclk_pin;
    if (bclk_sr == bclk_pin) bclk <= bclk_sr;
    bclk_old <= bclk;
    if (bclk_rise) ws_old <= ws_pin;
    ws_next  <= !ws_next && bclk_rise && (ws_old != ws_pin);
    stb      <= ws_next && !ws_pin;
end
assign pi_stb = stb;

wire [3:0] info_audio = (pi_mode == 8'hA2)                  ? 4'd1 + {1'b0, pi_sf[2:0]} :
                        (pi_mode == 8'hA1 && pi_rom == 8'd0) ? 4'd9 :
                        (pi_mode == 8'hA1 && pi_rom == 8'd1) ? 4'd10 :
                        (pi_mode == 8'hA1 && pi_rom == 8'd2) ? 4'd11 : 4'd12;

wire [5:0] ev_sys;
cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) ev_cdc (
    .clk_in  (clk_audio),
    .clk_out (clk_sys),
    .data_in ({lcd_update, pi_newmode, info_audio}),
    .data_out(ev_sys)
);

localparam integer LCD_HOLD = 2 * CLK_SYS_HZ;
localparam integer HOLD_W = $clog2(LCD_HOLD + 1);
/* verilator lint_off PROCASSINIT */   // power-up values on internal registers (tools/check/check_powerup_init.py)
reg              old_update = 1'b0;
reg              old_newmode = 1'b0;
reg [HOLD_W-1:0] hold = '0;
reg              lcd_on = 1'b0;
reg              info_req_r = 1'b0;
reg        [3:0] info_r = 4'd0;
/* verilator lint_on PROCASSINIT */
assign info_req = info_req_r;
assign info     = info_r;
wire             update_ev = ev_sys[5] ^ old_update;
always @(posedge clk_sys) begin
    old_update  <= ev_sys[5];
    old_newmode <= ev_sys[4];
    info_req_r  <= (ev_sys[4] ^ old_newmode) && osd_info == 2'd1;
    info_r      <= ev_sys[3:0];
    hold        <= update_ev ? HOLD_W'(LCD_HOLD) : (hold != '0) ? hold - 1'd1 : hold;
    lcd_on      <= (osd_info == 2'd2) || (osd_info == 2'd3 && (update_ev || (lcd_on && hold != '0)));
end

wire lcd_on_vid;
synchronizer lcd_on_sync (.clk(clk_vid), .in(lcd_on), .out(lcd_on_vid));
wire lcd = lcd_on_vid && lcd_en;
assign rgb_out = lcd ? {{2{lcd_pix}}, rgb_in[23:18], {2{lcd_pix}}, rgb_in[15:10], {2{lcd_pix}}, rgb_in[7:2]} : rgb_in;

endmodule

`default_nettype wire
