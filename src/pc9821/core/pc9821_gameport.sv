// 9-pin game port as the PC-9801-118 answers it at 0x1480-0x1487, all eight addresses alike:
// NP2kai cbus/board118.c:333-458 gameport_o1480/gameport_i1480, :816-822.
// Byte layout is the IBM game port's (ao486 rtl/soc/joystick.v); NP2kai's single stick: board118.c:341.

`default_nettype none

module pc9821_gameport #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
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

    // OPNA reg 0x0E switch lines: NP2kai sound/fmboard.c:54-90 fmboard_getjoy.
    output wire  [5:0] switch_lines
);

  // Analog/D-pad source latch: ao486 joystick.v:203-206.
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

  // IBM timed one-shot t = 24.2 us + 0.011 us * R; 1000/255 as 4 - 1/16 - 1/64 - 1/256: ao486 joystick.v:251-262.
  // Count-on-read forms: ao486 joystick.v:269-296.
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

  // 1.1 us tick: ao486 derives it as 909091/clock_rate.
  localparam [15:0] TICK_DIV = 16'((SYS_CLOCK_HZ + 454_545) / 909_091);
  localparam integer TICKC_W  = $clog2(TICK_DIV);
  localparam [TICKC_W-1:0] TICK_LAST = TICKC_W'(TICK_DIV - 1);
  reg [TICKC_W-1:0] tick_cnt;
  wire tick = (tick_cnt == TICK_LAST);

  always @(posedge clk) begin
    if (reset || io_wr) tick_cnt <= {TICKC_W{1'b0}};
    else if (tick)      tick_cnt <= {TICKC_W{1'b0}};
    else                tick_cnt <= tick_cnt + 1'b1;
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
  // Disabled stick reads absent, port answers 0xFF with no joystick: NP2kai board118.c:383-386; untriggered axes 0: board118.c:312.
  // ao486 joystick.v:67 masks bits 6/7 on dis[1] only.
  wire dis_34 = m2_buttons ? dis[0] : dis[1];
  wire [7:0] dis_mask = {{2{dis_34}}, {2{dis[0]}}, {2{dis[1]}}, {2{dis[0]}}};

  assign io_dout = (mode == 2'd3) ? 8'hFF : ({button_bits, axis_bits} | dis_mask);

  assign switch_lines = dis[0] ? 6'b111111 :
                        ~{dig_1[5], dig_1[4], dig_1[0], dig_1[1], dig_1[2], dig_1[3]};

endmodule

`default_nettype wire
