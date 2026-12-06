// MT32-Pi on the user port: the MPU-PC98II's MIDI out goes to the Pi and the Pi's I2S audio comes back.
// The pin protocol and the Pi's I2C requests are the framework's sys/mt32pi.sv; the menu fields and the
// UART/Pi routing follow ao486_MiSTer ao486.sv (MT32pi block: mt32_use = available & ~disable, the MPU's
// UART line idle while the Pi is used, a disabled Pi's MIDI line held idle).
`default_nettype none

module pc9821_mt32pi_link (
    input  wire        clk_sys,
    input  wire        clk_audio,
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
    output wire [15:0] pi_r
);

wire reset_audio, reset_ack;
reg  reset_hold;
always @(posedge clk_sys)
    if (reset)          reset_hold <= 1'b1;
    else if (reset_ack) reset_hold <= 1'b0;
synchronizer reset_sync (.clk(clk_audio), .in(reset_hold), .out(reset_audio));
synchronizer reset_ack_sync (.clk(clk_sys), .in(reset_audio), .out(reset_ack));

wire [5:0] req_audio;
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
    .CLK_VIDEO      (1'b0),
    .CE_PIXEL       (1'b0),
    .VGA_VS         (1'b0),
    .VGA_DE         (1'b0),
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
    .mt32_mode      (),
    .mt32_rom       (),
    .mt32_sf        (),
    .mt32_newmode   (),
    .mt32_lcd_en    (),
    .mt32_lcd_pix   (),
    .mt32_lcd_update()
);
/* verilator lint_on PINCONNECTEMPTY */

endmodule

`default_nettype wire
