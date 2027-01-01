// Physical PS/2 mouse tracker, wheel/remapped-motion pulse decay counters, 120 Hz analog and
// digital synthetic cursor stepper, and merged PS/2 mouse packet emitter.
//
// Port-group contract:
// 1. Clock / reset:
//    - Single clock `clk`, active-high synchronous `reset`.
//    - `SYS_CLOCK_HZ` defaults to `0` and MUST be overridden >= 120 Hz; `MOUSE_TICK_DIV`
//      defaults to `SYS_CLOCK_HZ / 120` (PC-98 bus mouse 120 Hz native rate, NP2kai
//      `io/mouseif.c:346`) and MUST be >= 2. Both preconditions are elaboration-guarded.
// 2. Handshake / timing:
//    - Physical mouse packets arrive whenever `ps2_mouse_in[24]` toggles relative to its
//      registered value.
//    - `mouse_src_bits[10:0]` is combinational so button/wheel/motion events reach the source
//      scanner with zero extra cycle latency.
//    - `wheel_*_cnt` and `mv_*_cnt` load `4` on a physical trigger and decay by `1` per 120 Hz
//      tick; on a coincident trigger + tick, reload wins over decrement (R2/R4). Clearing
//      `mouse_move_remap` immediately zeros `mv_*_cnt`.
//    - `ps2_mouse_out[24]` toggles on any cycle with `phys_pass`, `synth_move`, or a change in
//      `mouse_btn_eff`, summing physical and synthetic deltas with 9-bit saturation (`-256..+255`).
// 3. Preconditions:
//    - `active_mode` must be `0..4` (`MODE_JOYPAD..MODE_REMAPPED`), checked by simulation `$fatal`.
//    - `drain_active` suppresses synthetic cursor steps during mode/keymap drain.
// 4. Packing / valid ranges:
//    - `ps2_mouse_in` / `ps2_mouse_out`: `{tog, dy[7:0], dx[7:0], 2'b00, dy[8], dx[8], 1'b0, btn[2:0]}`
//      where `+dx` is right and `+dy` is up (PS/2 sign convention).
//    - `ps2_mouse_ext_in`: `{6'd0, ext_btn[1:0], wheel_signed[7:0]}`.
//    - `joy1_ana_in` / `joy2_ana_in`: `{ay_signed[7:0], ax_signed[7:0]}` (`+ay` down, inverted to
//      PS/2 `+dy` up).
//    - `mouse_src_bits`: `{mv_u, mv_d, mv_l, mv_r, wheel_dn, wheel_up, ext_btn[1:0], btn[2:0]}`.
//    - `mouse_dir_eff`: `{up, down, left, right}`; `mouse_btn_eff`: `{middle, right, left}`.
//    - `joy1_stick`, `joy2_stick` (`2=mouse`, others disabled), `mouse_speed` (`.kmp` speed,
//      used outside `MODE_MOUSE`), and `osd_mouse_speed` (OSD speed, used when
//      `active_mode == MODE_MOUSE`) accept the full 2-bit range safely (`1=slow`, `2=fast`,
//      `0`/`3`=normal).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_mouse_synth #(
    parameter integer SYS_CLOCK_HZ   = 0,
    // PC-98 bus mouse native interrupt rate: 120 Hz (NP2kai io/mouseif.c:346 `realclock / 120`).
    parameter [31:0]  MOUSE_TICK_DIV = (SYS_CLOCK_HZ > 0) ? (SYS_CLOCK_HZ / 32'd120) : 32'd1
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        drain_active,
    input  wire  [2:0] active_mode,       // valid 0..4 (MODE_JOYPAD..MODE_REMAPPED)
    input  wire  [1:0] joy1_stick,
    input  wire  [1:0] joy2_stick,
    input  wire  [1:0] mouse_speed,
    input  wire  [1:0] osd_mouse_speed,
    input  wire        mouse_move_remap,

    input  wire [15:0] joy1_ana_in,
    input  wire [15:0] joy2_ana_in,
    input  wire  [2:0] mouse_btn_eff,
    input  wire  [3:0] mouse_dir_eff,
    /* verilator lint_off UNUSEDSIGNAL */ // ps2_mouse_in[3] (sync) and [7:6] (overflow) unused
    input  wire [24:0] ps2_mouse_in,
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off UNUSEDSIGNAL */ // ps2_mouse_ext_in[15:10] reserved by MiSTer hps_io
    input  wire [15:0] ps2_mouse_ext_in,
    /* verilator lint_on UNUSEDSIGNAL */

    output wire [10:0] mouse_src_bits,
    output wire [24:0] ps2_mouse_out
);

  // Parameter contract: require SYS_CLOCK_HZ >= 120 Hz so the default 120 Hz
  // mouse stepper divider does not truncate to 0, and MOUSE_TICK_DIV >= 2.
  generate
    if (SYS_CLOCK_HZ < 120) begin : g_sys_clock_too_low
      pc9821_mouse_synth_sys_clock_hz_below_120 sys_clock_too_low ();
    end
    if (MOUSE_TICK_DIV < 32'd2) begin : g_mouse_tick_div_low
      pc9821_mouse_synth_mouse_tick_div_below_2 mouse_tick_div_low ();
    end
  endgenerate

  localparam [2:0] MODE_MOUSE    = 3'd3;
  localparam [2:0] MODE_REMAPPED = 3'd4;

  localparam integer       MTICK_W   = (MOUSE_TICK_DIV > 32'd1) ? $clog2(MOUSE_TICK_DIV) : 1;
  localparam [MTICK_W-1:0] MTICK_MAX = MTICK_W'((MOUSE_TICK_DIV > 32'd1) ? (MOUSE_TICK_DIV - 32'd1) : 32'd0);

  // Physical mouse tracking (ps2_mouse_in[24] toggles on every packet).
  reg        phys_tog_q;
  reg  [2:0] phys_btn_r;
  reg  [1:0] phys_ext_btn_r;
  reg  [2:0] wheel_up_cnt, wheel_dn_cnt;
  reg  [2:0] mv_r_cnt, mv_l_cnt, mv_d_cnt, mv_u_cnt;
  reg  [MTICK_W-1:0] mtick_cnt;

  wire               phys_pkt         = (ps2_mouse_in[24] != phys_tog_q);
  wire         [2:0] cur_phys_btn     = phys_pkt ? ps2_mouse_in[2:0] : phys_btn_r;
  wire         [1:0] cur_phys_ext_btn = phys_pkt ? ps2_mouse_ext_in[9:8] : phys_ext_btn_r;
  wire signed  [7:0] phys_wheel_s     = ps2_mouse_ext_in[7:0];
  wire signed [10:0] phys_dx_raw      = {{2{ps2_mouse_in[4]}}, ps2_mouse_in[4], ps2_mouse_in[15:8]};
  wire signed [10:0] phys_dy_raw      = {{2{ps2_mouse_in[5]}}, ps2_mouse_in[5], ps2_mouse_in[23:16]};
  wire               stick_mouse_tick = (mtick_cnt == {MTICK_W{1'b0}});

  assign mouse_src_bits = {
      (mv_u_cnt != 3'd0), (mv_d_cnt != 3'd0), (mv_l_cnt != 3'd0), (mv_r_cnt != 3'd0),
      (wheel_dn_cnt != 3'd0), (wheel_up_cnt != 3'd0),
      cur_phys_ext_btn[1:0], cur_phys_btn[2:0]
  };

  function automatic signed [4:0] ana_step(input signed [7:0] v, input [1:0] spd);
    reg [7:0] mag;
    reg [3:0] base;
    reg [4:0] scaled;
    begin
      mag = v[7] ? (~v + 8'd1) : v;
      if (mag < 8'd24)       base = 4'd0;
      else if (mag < 8'd64)  base = 4'd1;
      else if (mag < 8'd104) base = 4'd2;
      else                   base = 4'd4;
      if (base == 4'd0)     scaled = 5'd0;
      else if (spd == 2'd1) scaled = (base == 4'd1) ? 5'd1 : {2'b00, base[3:1]};
      else if (spd == 2'd2) scaled = {base, 1'b0};
      else                  scaled = {1'b0, base};
      ana_step = v[7] ? -$signed(scaled) : $signed(scaled);
    end
  endfunction

  function automatic [8:0] clamp9(input signed [10:0] v);
    begin
      if (v > 11'sd255)       clamp9 = 9'h0FF;
      else if (v < -11'sd256) clamp9 = 9'h100;
      else                    clamp9 = v[8:0];
    end
  endfunction

  wire mouse_stick1_en = (active_mode == MODE_MOUSE) ||
                         ((active_mode == MODE_REMAPPED) && (joy1_stick == 2'd2));
  wire mouse_stick2_en = (active_mode == MODE_REMAPPED) && (joy2_stick == 2'd2);
  wire [1:0] m_spd     = (active_mode == MODE_MOUSE) ? osd_mouse_speed : mouse_speed;

  wire signed [4:0] ana1_dx = mouse_stick1_en ? ana_step(joy1_ana_in[7:0],  m_spd) : 5'sd0;
  wire signed [4:0] ana1_dy = mouse_stick1_en ? ana_step(joy1_ana_in[15:8], m_spd) : 5'sd0;
  wire signed [4:0] ana2_dx = mouse_stick2_en ? ana_step(joy2_ana_in[7:0],  m_spd) : 5'sd0;
  wire signed [4:0] ana2_dy = mouse_stick2_en ? ana_step(joy2_ana_in[15:8], m_spd) : 5'sd0;
  wire signed [4:0] d_step  = (m_spd == 2'd1) ? 5'sd1 : (m_spd == 2'd2) ? 5'sd6 : 5'sd3;
  // PS/2 +Y is up; downstream bus mouse subtracts y_ext so positive dy moves the PC-98 cursor up.
  wire signed [4:0] dir_dx  = (mouse_dir_eff[0] ? d_step : 5'sd0) - (mouse_dir_eff[1] ? d_step : 5'sd0);
  wire signed [4:0] dir_dy  = (mouse_dir_eff[3] ? d_step : 5'sd0) - (mouse_dir_eff[2] ? d_step : 5'sd0);

  wire signed [6:0] synth_dx   = {{2{ana1_dx[4]}}, ana1_dx} + {{2{ana2_dx[4]}}, ana2_dx} + {{2{dir_dx[4]}}, dir_dx};
  wire signed [6:0] synth_dy   = -{{2{ana1_dy[4]}}, ana1_dy} - {{2{ana2_dy[4]}}, ana2_dy} + {{2{dir_dy[4]}}, dir_dy};
  wire              synth_move = !drain_active && stick_mouse_tick && ((synth_dx != 7'sd0) || (synth_dy != 7'sd0));

  wire               phys_pass = phys_pkt && !mouse_move_remap;
  wire signed [10:0] phys_dx_s = phys_pass ? phys_dx_raw : 11'sd0;
  wire signed [10:0] phys_dy_s = phys_pass ? phys_dy_raw : 11'sd0;
  wire signed [10:0] sum_dx    = phys_dx_s + (synth_move ? {{4{synth_dx[6]}}, synth_dx} : 11'sd0);
  wire signed [10:0] sum_dy    = phys_dy_s + (synth_move ? {{4{synth_dy[6]}}, synth_dy} : 11'sd0);

  wire reload_wu  = phys_pkt && (phys_wheel_s > 8'sd0);
  wire reload_wd  = phys_pkt && (phys_wheel_s < 8'sd0);
  wire reload_mvr = phys_pkt && mouse_move_remap && (phys_dx_raw >=  11'sd2);
  wire reload_mvl = phys_pkt && mouse_move_remap && (phys_dx_raw <= -11'sd2);
  wire reload_mvu = phys_pkt && mouse_move_remap && (phys_dy_raw >=  11'sd2);
  wire reload_mvd = phys_pkt && mouse_move_remap && (phys_dy_raw <= -11'sd2);

  reg       out_mouse_tog;
  reg [8:0] out_mouse_dx;
  reg [8:0] out_mouse_dy;
  reg [2:0] out_mouse_btn;
  wire      emit_mouse_pkt = phys_pass || synth_move || (mouse_btn_eff != out_mouse_btn);

  always @(posedge clk) begin
    if (reset) begin
      phys_tog_q     <= ps2_mouse_in[24];
      phys_btn_r     <= 3'd0;
      phys_ext_btn_r <= 2'd0;
      wheel_up_cnt   <= 3'd0;
      wheel_dn_cnt   <= 3'd0;
      mv_r_cnt       <= 3'd0;
      mv_l_cnt       <= 3'd0;
      mv_d_cnt       <= 3'd0;
      mv_u_cnt       <= 3'd0;
      mtick_cnt      <= MTICK_MAX;
      out_mouse_tog  <= 1'b0;
      out_mouse_dx   <= 9'd0;
      out_mouse_dy   <= 9'd0;
      out_mouse_btn  <= 3'd0;
    end else begin
      phys_tog_q <= ps2_mouse_in[24];
      if (phys_pkt) begin
        phys_btn_r     <= ps2_mouse_in[2:0];
        phys_ext_btn_r <= ps2_mouse_ext_in[9:8];
      end

      // Coincident reload + tick: reload wins (R2/R4); disabling remap clears motion counters.
      wheel_up_cnt <= reload_wu ? 3'd4 :
                      (stick_mouse_tick && (wheel_up_cnt != 3'd0)) ? (wheel_up_cnt - 3'd1) : wheel_up_cnt;
      wheel_dn_cnt <= reload_wd ? 3'd4 :
                      (stick_mouse_tick && (wheel_dn_cnt != 3'd0)) ? (wheel_dn_cnt - 3'd1) : wheel_dn_cnt;
      mv_r_cnt     <= !mouse_move_remap ? 3'd0 :
                      reload_mvr        ? 3'd4 :
                      (stick_mouse_tick && (mv_r_cnt != 3'd0)) ? (mv_r_cnt - 3'd1) : mv_r_cnt;
      mv_l_cnt     <= !mouse_move_remap ? 3'd0 :
                      reload_mvl        ? 3'd4 :
                      (stick_mouse_tick && (mv_l_cnt != 3'd0)) ? (mv_l_cnt - 3'd1) : mv_l_cnt;
      mv_u_cnt     <= !mouse_move_remap ? 3'd0 :
                      reload_mvu        ? 3'd4 :
                      (stick_mouse_tick && (mv_u_cnt != 3'd0)) ? (mv_u_cnt - 3'd1) : mv_u_cnt;
      mv_d_cnt     <= !mouse_move_remap ? 3'd0 :
                      reload_mvd        ? 3'd4 :
                      (stick_mouse_tick && (mv_d_cnt != 3'd0)) ? (mv_d_cnt - 3'd1) : mv_d_cnt;

      mtick_cnt    <= stick_mouse_tick ? MTICK_MAX : (mtick_cnt - {{(MTICK_W-1){1'b0}}, 1'b1});

      if (emit_mouse_pkt) begin
        out_mouse_tog <= ~out_mouse_tog;
        out_mouse_dx  <= clamp9(sum_dx);
        out_mouse_dy  <= clamp9(sum_dy);
        out_mouse_btn <= mouse_btn_eff;
      end
    end
  end

  assign ps2_mouse_out = {out_mouse_tog, out_mouse_dy[7:0], out_mouse_dx[7:0],
                          2'b00, out_mouse_dy[8], out_mouse_dx[8], 1'b0, out_mouse_btn};

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && (active_mode > MODE_REMAPPED))
      $fatal(1, "pc9821_mouse_synth: invalid active_mode=%0d (valid 0..4)", active_mode);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
