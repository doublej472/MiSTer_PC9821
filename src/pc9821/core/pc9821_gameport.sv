// The PC-9801-118's 9-pin game port at 0x1480-0x1487 (NP2kai cbus/board118.c:389-512, :860-866). The byte layout is
// the IBM game port's (ao486 rtl/soc/joystick.v); NP2kai has one stick (:397).
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain (`SYS_CLOCK_HZ >= 1_000_000`, default `0` rejected at
//    elaboration); active-high synchronous `reset` clears analog-mode latches, one-shot timers, and
//    cached discharge counts.
// 2. Host I/O handshake (`io_wr`, `io_rd`, `io_dout[7:0]`):
//    - `io_wr` and `io_rd` must be 1-cycle active-high strobes.
//    - Priority: `io_wr` wins over `io_rd` on the same cycle (reloads one-shot timers from cached discharge
//      values and resets the 1.1 us tick accumulator).
//    - `io_dout[7:0]` is 0-cycle combinational: `8'hFF` when `mode == 2'd3`; otherwise
//      `{button_bits[3:0], axis_bits[3:0]} | dis_mask` (buttons active-low, running axis timers active-high).
// 3. Latency / mode asymmetry:
//    - `disch_phase` computes one axis per clock (4-cycle round-robin settle latency after input/mode/`timed`
//      changes before `io_wr` sees all four updated discharge values).
//    - `timed[1:0]`: `2'd0` = real-time 1.1 us discharge tick; `2'd1`/`2'd2`/`2'd3` = poll-decremented modes
//      where each `io_rd` strobe decrements active counters (`2'd1` ~half-range+8, `2'd2` `pos`, `2'd3` `pos+6`).
//    - `mode[1:0]`: `2'd0`/`2'd2` = 2-stick 2-button (`dig_1[5:4]`, `dig_2[5:4]`); `2'd1` = 1-stick 4-button
//      (`dig_1[7:4]`, buttons 3/4 disable follows `dis[0]`); `2'd3` = disabled (`io_dout = 8'hFF`).
//    - `dis[1:0]`: active-high per-stick disable (`dis[0]` = stick 1, `dis[1]` = stick 2; disabled lines read
//      `1`, and `dis[0] = 1` forces `switch_lines = 6'b111111`).
// 4. Packing / valid ranges:
//    - `dig_1[13:0]`, `dig_2[13:0]`: active-high (`[0]` right, `[1]` left, `[2]` down, `[3]` up, `[4]` btn1,
//      `[5]` btn2, `[6]` btn3 and `[7]` btn4 on `dig_1` in `mode == 2'd1`; `dig_1[13:8]` and `dig_2[13:6]` unused).
//    - `ana_1[15:0]`, `ana_2[15:0]`: packed `{y[7:0], x[7:0]}` two's-complement signed 8-bit axes (`-128..+127`);
//      deflection beyond +/-60 enters analog mode, any d-pad bit `[3:0]` returns to digital.
//    - `switch_lines[5:0]`: active-low combinational output `~{dig_1[5], dig_1[4], dig_1[0], dig_1[1],
//      dig_1[2], dig_1[3]}` (`[5]=btn2, [4]=btn1, [3]=right, [2]=left, [1]=down, [0]=up`; `6'b111111` if `dis[0]`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gameport #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        io_wr,
    input  wire        io_rd,
    output wire  [7:0] io_dout,

    input  wire  [1:0] dis,
    input  wire  [1:0] mode,
    input  wire  [1:0] timed,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [13:0] dig_1,
    input  wire [13:0] dig_2,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [15:0] ana_1,
    input  wire [15:0] ana_2,

    // OPNA register 0x0E: NP2kai sound/fmboard.c:55 `REG8 fmboard_getjoy(POPNA opna)`.
    output wire  [5:0] switch_lines
);

  // ao486 joystick.v:35 `ANALOG_ACTIVITY_THRESHOLD = 8'd60`
  localparam signed [7:0] ANA_ACTIVITY = 8'sd60;
  wire signed [7:0] ax_1 = ana_1[7:0];
  wire signed [7:0] ay_1 = ana_1[15:8];
  wire signed [7:0] ax_2 = ana_2[7:0];
  wire signed [7:0] ay_2 = ana_2[15:8];
  wire ana_1_moved = (ax_1 > ANA_ACTIVITY) || (ax_1 < -ANA_ACTIVITY) ||
                     (ay_1 > ANA_ACTIVITY) || (ay_1 < -ANA_ACTIVITY);
  wire ana_2_moved = (ax_2 > ANA_ACTIVITY) || (ax_2 < -ANA_ACTIVITY) ||
                     (ay_2 > ANA_ACTIVITY) || (ay_2 < -ANA_ACTIVITY);
  reg ana_mode_1, ana_mode_2;

  always @(posedge clk) begin
    if (reset) begin
      ana_mode_1 <= 1'b0;
      ana_mode_2 <= 1'b0;
    end else begin
      if (ana_1_moved)    ana_mode_1 <= 1'b1;
      else if (|dig_1[3:0]) ana_mode_1 <= 1'b0;
      if (ana_2_moved)    ana_mode_2 <= 1'b1;
      else if (|dig_2[3:0]) ana_mode_2 <= 1'b0;
    end
  end

  function automatic [7:0] axis_pos(input signed [7:0] v, input analog,
                                    input end_lo, input end_hi);
    begin
      if (analog)      axis_pos = {~v[7], v[6:0]};
      else if (end_lo) axis_pos = 8'd0;
      else if (end_hi) axis_pos = 8'd255;
      else             axis_pos = 8'd128;
    end
  endfunction

  wire [7:0] pos_1x = axis_pos(ax_1, ana_mode_1, dig_1[1], dig_1[0]);
  wire [7:0] pos_1y = axis_pos(ay_1, ana_mode_1, dig_1[3], dig_1[2]);
  wire [7:0] pos_2x = axis_pos(ax_2, ana_mode_2, dig_2[1], dig_2[0]);
  wire [7:0] pos_2y = axis_pos(ay_2, ana_mode_2, dig_2[3], dig_2[2]);

  // IBM's one-shot, 24.2 us + 0.011 us * R (ao486 joystick.v:83 `IBM joystick time in us = 24.2 us + 0.011 * (r_pot)`),
  // with 1000/255 as 4 - 1/16 - 1/64 - 1/256.
  function automatic [9:0] discharge(input [7:0] pos, input [1:0] form);
    begin
      case (form)
        2'd0:    discharge = 10'd22 + ((pos == 8'd255) ? 10'd1000 :
                                       ({2'b00, pos} << 2) - ({2'b00, pos} >> 4) -
                                       ({2'b00, pos} >> 6) - ({2'b00, pos} >> 8));
        2'd1:    discharge = 10'd8 + ({2'b00, pos} >> 1) + ({2'b00, pos} >> 4) -
                             ({2'b00, pos} >> 7) - ({2'b00, pos} >> 7);
        2'd2:    discharge = {2'b00, pos};
        default: discharge = 10'd6 + {2'b00, pos};
      endcase
    end
  endfunction

  generate if (SYS_CLOCK_HZ < 32'd1_000_000) begin : g_bad_sysclk
    pc9821_gameport_requires_sys_clock_hz_ge_1mhz bad_sysclk ();
  end endgenerate

  // 1.1 us tick (10_000_000 / 11 Hz, as ao486): GCD-reduced rational accumulator gives 0% drift at
  // non-integer multiples like 95 MHz (STEP=2, LIM=209 -> 104.5 clk) and a plain counter at 50/90/100/120 MHz.
  function automatic [63:0] gcd64(input [63:0] a, input [63:0] b);
    reg [63:0] x, y, t;
    integer k;
    begin
      x = a; y = b;
      for (k = 0; k < 64; k = k + 1) begin
        if (y != 64'd0) begin
          t = x % y;
          x = y;
          y = t;
        end
      end
      gcd64 = (x == 64'd0) ? 64'd1 : x;
    end
  endfunction

  localparam [63:0] TICK_GCD  = gcd64(64'd10_000_000, 64'(SYS_CLOCK_HZ) * 64'd11);
  localparam [63:0] TICK_STEP_64 = 64'd10_000_000 / TICK_GCD;
  localparam [63:0] TICK_LIM_64  = (64'(SYS_CLOCK_HZ) * 64'd11) / TICK_GCD;
  localparam integer TICKC_W  = (TICK_LIM_64 <= 64'd1) ? 1 : $clog2(TICK_LIM_64);
  localparam [TICKC_W:0] TICK_STEP = TICK_STEP_64[TICKC_W:0];
  localparam [TICKC_W:0] TICK_LIM  = TICK_LIM_64[TICKC_W:0];
  reg  [TICKC_W-1:0] tick_cnt;
  wire [TICKC_W:0]   tick_sum = {1'b0, tick_cnt} + TICK_STEP;
  wire               tick     = (tick_sum >= TICK_LIM);
  wire [TICKC_W-1:0] tick_rem = tick_sum[TICKC_W-1:0] - TICK_LIM[TICKC_W-1:0];

  always @(posedge clk) begin
    if (reset || io_wr) tick_cnt <= {TICKC_W{1'b0}};
    else if (tick)      tick_cnt <= tick_rem;
    else                tick_cnt <= tick_sum[TICKC_W-1:0];
  end

  reg [1:0]  disch_phase;
  reg [7:0]  disch_pos;
  reg [9:0] disch_1x, disch_1y, disch_2x, disch_2y;
  always @* begin
    case (disch_phase)
      2'd0:    disch_pos = pos_1x;
      2'd1:    disch_pos = pos_1y;
      2'd2:    disch_pos = pos_2x;
      default: disch_pos = pos_2y;
    endcase
  end
  wire [9:0] disch = discharge(disch_pos, timed);

  reg [9:0] cnt_1x, cnt_1y, cnt_2x, cnt_2y;
  wire discharge_now = (timed == 2'd0) ? tick : io_rd;

  always @(posedge clk) begin
    if (reset) begin
      disch_phase <= 2'd0;
      disch_1x <= 10'd0;
      disch_1y <= 10'd0;
      disch_2x <= 10'd0;
      disch_2y <= 10'd0;
    end else begin
      disch_phase <= disch_phase + 2'd1;
      case (disch_phase)
        2'd0:    disch_1x  <= disch;
        2'd1:    disch_1y <= disch;
        2'd2:    disch_2x <= disch;
        default: disch_2y <= disch;
      endcase
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      cnt_1x <= 10'd0;
      cnt_1y <= 10'd0;
      cnt_2x <= 10'd0;
      cnt_2y <= 10'd0;
    end else if (io_wr) begin
      cnt_1x <= disch_1x;
      cnt_1y <= disch_1y;
      cnt_2x <= disch_2x;
      cnt_2y <= disch_2y;
    end else if (discharge_now) begin
      if (cnt_1x != 10'd0) cnt_1x <= cnt_1x - 10'd1;
      if (cnt_1y != 10'd0) cnt_1y <= cnt_1y - 10'd1;
      if (cnt_2x != 10'd0) cnt_2x <= cnt_2x - 10'd1;
      if (cnt_2y != 10'd0) cnt_2y <= cnt_2y - 10'd1;
    end
  end

  wire [3:0] axis_bits = {cnt_2y != 10'd0, cnt_2x != 10'd0,
                          cnt_1y != 10'd0, cnt_1x != 10'd0};
  wire m2_buttons = (mode == 2'd1);
  wire [3:0] button_bits = ~{ m2_buttons ? dig_1[7] : dig_2[5],
                              m2_buttons ? dig_1[6] : dig_2[4],
                              dig_1[5], dig_1[4] };
  // A disabled stick reads absent, 0xFF with no joystick (NP2kai board118.c:441-443); untriggered axes read 0 (:368).
  wire dis_34 = m2_buttons ? dis[0] : dis[1];
  wire [7:0] dis_mask = {{2{dis_34}}, {2{dis[0]}}, {2{dis[1]}}, {2{dis[0]}}};

  assign io_dout = (mode == 2'd3) ? 8'hFF : ({button_bits, axis_bits} | dis_mask);

  assign switch_lines = dis[0] ? 6'b111111 :
                        ~{dig_1[5], dig_1[4], dig_1[0], dig_1[1], dig_1[2], dig_1[3]};

endmodule

`default_nettype wire
