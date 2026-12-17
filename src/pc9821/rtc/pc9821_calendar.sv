// PC-9821 serial calendar (uPD4990A, uPD4993A extended form): NP2kai io/upd4990.c, QEMU hw/misc/pc98-sys.c, reader BANK7@0x5DA2.
// The firmware's TIMESET writer holds the command field at 7 and puts data on DATA (BANK7@0x5D76-0x5D8E); 4993A captures are 52 bits ending 1,0,0,0.
// Tick and TIMESET probe rows: docs/dev/calendar.md.

`default_nettype none

module pc9821_calendar #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
  input  wire        clk,
  input  wire        rst_n,

  input  wire [55:0] rtc_bcd,
  input  wire        rtc_load,

  input  wire        cmd_we,
  input  wire [7:0]  cmd_din,
  input  wire        mode_we,
  input  wire [7:0]  mode_din,
  output wire [7:0]  mode_dout,
  input  wire        tick_we,
  input  wire        tick_rd,
  /* verilator lint_off UNUSEDSIGNAL */
  input  wire [7:0]  tick_din,
  /* verilator lint_on UNUSEDSIGNAL */
  output wire [7:0]  tick_dout,
  output wire        cdat,
  output wire        irq
);

  localparam [3:0] CMD_HOLD     = 4'd0;
  localparam [3:0] CMD_SHIFT    = 4'd1;
  localparam [3:0] CMD_TIMESET  = 4'd2;
  localparam [3:0] CMD_TIMEREAD = 4'd3;

  reg [7:0] c_sec, c_min, c_hour, c_day, c_month, c_year, c_wday;
  reg [7:0] mode_reg;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] cmd_last;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [4:0] cmd_serial;
  reg [2:0] parallel;

  reg [51:0] sreg;
  reg        shifting;
  reg [47:0] in_sreg;
  reg [5:0]  in_bits;

  reg [1:0]  tick_rate;
  reg        tick_en;
  reg        tick_flag;
  reg        tick_line;
  reg [1:0]  tick_ph;
  reg [26:0] hz_div;
  reg        hz_wrap_r;

  // The month|weekday byte carries the month's decimal value in its high nibble: NP2kai calendar.c:177, :163.
  function [3:0] month_bcd_to_dec(input [7:0] m);
    month_bcd_to_dec = (m[7:4] != 4'd0) ? (m[3:0] + 4'd10) : m[3:0];
  endfunction
  function [7:0] month_dec_to_bcd(input [3:0] v);
    month_dec_to_bcd = (v >= 4'd10) ? (8'h10 | {4'h0, v - 4'd10}) : {4'h0, v};
  endfunction

  wire [7:0]  month_wday = {month_bcd_to_dec(c_month), c_wday[3:0]};

  // LSB-first per byte, seconds first: BANK7@0x5DA2, NP2kai.
  wire [47:0] emit_payload = {c_year, month_wday, c_day, c_hour, c_min, c_sec};

  assign mode_dout = mode_reg;
  assign tick_dout = {tick_en, 2'b00, tick_flag, 2'b00, tick_rate};
  assign cdat      = shifting ? sreg[0] : 1'b0;
  assign irq       = tick_line;

  // Field 7 selects the serial channel: NP2kai io/upd4990.c:24-31 decodes all four bits (`cmd = serial & 0x0f`); QEMU CAL_CMD_EXTEND, pc98-sys.c:55.
  wire [3:0] command = (cmd_din[2:0] == 3'd7) ? cmd_serial[3:0] : {1'b0, cmd_din[2:0]};

  function [7:0] bcd_next(input [7:0] v);
    bcd_next = (v[3:0] == 4'd9) ? {v[7:4] + 4'd1, 4'd0} : {v[7:4], v[3:0] + 4'd1};
  endfunction

  function is_leap(input [7:0] y);
    /* verilator lint_off UNUSEDSIGNAL */
    reg [4:0] v;
    /* verilator lint_on UNUSEDSIGNAL */
    begin
      v = {1'b0, y[7:4]} * 5'd2 + {1'b0, y[3:0]};
      is_leap = (v[1:0] == 2'b00);
    end
  endfunction

  function [7:0] days_in_month(input [7:0] m, input [7:0] y);
    case (m)
      8'h01: days_in_month = 8'h31;
      8'h02: days_in_month = is_leap(y) ? 8'h29 : 8'h28;
      8'h03: days_in_month = 8'h31;
      8'h04: days_in_month = 8'h30;
      8'h05: days_in_month = 8'h31;
      8'h06: days_in_month = 8'h30;
      8'h07: days_in_month = 8'h31;
      8'h08: days_in_month = 8'h31;
      8'h09: days_in_month = 8'h30;
      8'h10: days_in_month = 8'h31;
      8'h11: days_in_month = 8'h30;
      8'h12: days_in_month = 8'h31;
      default: days_in_month = 8'h31;
    endcase
  endfunction

  // The tick is free-running, a 0x128 write does not restart it: docs/probes/KIT2-XE10-AUDIT2.TXT:31-41 (docs/dev/calendar.md).
  localparam integer TICK64_N = SYS_CLOCK_HZ / 64;
  localparam integer TICK_W = (TICK64_N > 1) ? $clog2(TICK64_N) : 1;
  reg [TICK_W-1:0] tick_div;
  reg              tick_step_r;
  wire             tick_step = tick_step_r;
  wire [1:0]  tick_rate_eff = tick_we ? tick_din[1:0] : tick_rate;
  wire        tick_en_eff   = tick_we ? tick_din[7]   : tick_en;
  wire        tick_now      = tick_step && ((tick_rate_eff == 2'd0) ||
                                            ((tick_rate_eff == 2'd1) && tick_ph[0]) ||
                                            ((tick_rate_eff == 2'd3) && (tick_ph == 2'd3)));
  // Low pulse of 1-2 ARTIC ticks: docs/probes/KIT2-XE10-AUDIT2.TXT:27-41.
  localparam integer TICK_LOW_N = (SYS_CLOCK_HZ / 200_000 > 0) ? SYS_CLOCK_HZ / 200_000 : 1;
  localparam integer TICK_LOW_W = $clog2(TICK_LOW_N + 1);
  reg [TICK_LOW_W-1:0] tick_low;
  generate if ((SYS_CLOCK_HZ % 64) != 0 || TICK64_N < 2 || TICK_LOW_N < 1) begin : g_bad_clock
    pc9821_calendar_needs_sys_clock_a_multiple_of_64_hz bad_clock ();
  end endgenerate
  wire        tick_off_wr  = tick_we && (!tick_din[7] || tick_din[1:0] == 2'd2);
  wire        tick_line_nx = tick_off_wr ? 1'b0 :
                             tick_now    ? 1'b0 :
                             (tick_low == TICK_LOW_W'(1)) ? 1'b1 : tick_line;
  wire [TICK_LOW_W-1:0] tick_low_nx = tick_off_wr ? '0 :
                             (tick_now && tick_en_eff) ? TICK_LOW_W'(TICK_LOW_N) :
                             (tick_low != '0) ? (tick_low - TICK_LOW_W'(1)) : '0;
  wire        tick_flag_nx = tick_now ? 1'b1 : ((tick_we || tick_rd) ? 1'b0 : tick_flag);
  localparam [26:0] HZ_DIV_MAX = 27'(SYS_CLOCK_HZ) - 27'd1;

  wire sec_roll  = (c_sec == 8'h59);
  wire min_roll  = sec_roll  && (c_min  == 8'h59);
  wire hour_roll = min_roll  && (c_hour == 8'h23);
  wire day_roll  = hour_roll && (c_day  >= days_in_month(c_month, c_year));
  wire mon_roll  = day_roll  && (c_month == 8'h12);
  wire year_roll = mon_roll  && (c_year  == 8'h99);
  wire [7:0] bcd_src = !sec_roll  ? c_sec   :
                       !min_roll  ? c_min   :
                       !hour_roll ? c_hour  :
                       !day_roll  ? c_day   :
                       !mon_roll  ? c_month : c_year;
  wire [7:0] bcd_inc  = bcd_next(bcd_src);
  wire [7:0] wday_inc = c_wday + 8'd1;

  // TIMESET folds out-of-range digits as the Xe10 does: docs/probes/XE10Z-XE10.TXT:234-247 (docs/dev/calendar.md). NP2kai's TIMESET loads nothing (io/upd4990.c `case 0x02`).
  wire [7:0] ts_sec_b  = in_sreg[7:0];
  wire       ts_sec_uc = (ts_sec_b[3:0] >= 4'hA);
  wire [4:0] ts_sec_t  = {1'b0, ts_sec_b[7:4]} + {4'd0, ts_sec_uc};
  wire       ts_sec_tc = (ts_sec_t >= 5'd6);
  wire [7:0] ts_sec    = ts_sec_tc ? 8'h59 : {ts_sec_t[3:0], ts_sec_uc ? 4'h0 : ts_sec_b[3:0]};
  function [7:0] ts_units(input [7:0] v);
    ts_units = {v[7:4], (v[3:0] >= 4'hA) ? 4'h0 : v[3:0]};
  endfunction
  wire [7:0] ts_min_u  = ts_units(in_sreg[15:8]);
  wire [7:0] ts_min    = (ts_min_u[7:4] >= 4'h6) ? {4'h0, ts_min_u[3:0]} : ts_min_u;
  wire [7:0] ts_hour_u = ts_units(in_sreg[23:16]);
  wire [7:0] ts_hour   = (ts_hour_u >= 8'h24) ? 8'h00 : ts_hour_u;
  wire [7:0] ts_day    = ts_units(in_sreg[31:24]);
  wire [3:0] ts_month  = (in_sreg[39:36] >= 4'd13) ? 4'd1 : in_sreg[39:36];
  wire [3:0] ts_wday   = (in_sreg[35:32] >= 4'd7) ? 4'd0 : in_sreg[35:32];
  wire [7:0] ts_year_u = ts_units(in_sreg[47:40]);
  wire [7:0] ts_year   = (ts_year_u[7:4] >= 4'hA) ? {4'h0, ts_year_u[3:0]} : ts_year_u;
  wire ts_load = cmd_we && cmd_din[3] && !cmd_last[3] && (command == CMD_TIMESET) &&
                 (in_bits == 6'd48);

  // The time is battery-backed: a reset of the machine does not stop or reload it (the uPD4990A runs on the backup battery), so it has no reset; it loads from the host at rtc_load.
  initial begin
    c_sec = 8'h00; c_min = 8'h00; c_hour = 8'h00;
    c_day = 8'h01; c_month = 8'h01; c_year = 8'h00; c_wday = 8'h00;
    hz_div = 27'd0; hz_wrap_r = 1'b0;
  end
  always @(posedge clk) begin
    if (rtc_load) begin
      c_sec   <= rtc_bcd[7:0];
      c_min   <= rtc_bcd[15:8];
      c_hour  <= rtc_bcd[23:16];
      c_day   <= rtc_bcd[31:24];
      c_month <= rtc_bcd[39:32];
      c_year  <= rtc_bcd[47:40];
      c_wday  <= rtc_bcd[55:48];
      hz_div  <= 27'd0;
    end else if (ts_load && rst_n) begin
      c_sec   <= ts_sec;
      c_min   <= ts_min;
      c_hour  <= ts_hour;
      c_day   <= ts_day;
      c_month <= month_dec_to_bcd(ts_month);
      c_wday  <= {4'h0, ts_wday};
      c_year  <= ts_year;
      // A set restarts the second: docs/probes/XE10Z-XE10.TXT:234-247 (docs/dev/calendar.md).
      hz_div  <= ts_sec_tc ? HZ_DIV_MAX : 27'd0;
    end else if (hz_wrap_r) begin
      hz_div <= 27'd0;
      // The ITF reads month|weekday at BANK7@0x5D22.
      c_wday  <= hour_roll ? ((c_wday >= 8'h06) ? 8'h00 : wday_inc) : c_wday;
      c_sec   <= sec_roll  ? 8'h00 : bcd_inc;
      c_min   <= min_roll  ? 8'h00 : (sec_roll  ? bcd_inc : c_min);
      c_hour  <= hour_roll ? 8'h00 : (min_roll  ? bcd_inc : c_hour);
      c_day   <= day_roll  ? 8'h01 : (hour_roll ? bcd_inc : c_day);
      c_month <= mon_roll  ? 8'h01 : (day_roll  ? bcd_inc : c_month);
      c_year  <= year_roll ? 8'h00 : (mon_roll  ? bcd_inc : c_year);
    end else hz_div <= hz_div + 27'd1;
    hz_wrap_r <= rtc_load ? 1'b0 : (ts_load && rst_n) ? ts_sec_tc :
                 (!hz_wrap_r && (hz_div == HZ_DIV_MAX - 27'd1));
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      mode_reg     <= 8'hEF;   // first touch measured on the real machine; bit 5 = 4993 extended format
      cmd_last     <= 8'h00;
      cmd_serial   <= 5'h00;
      parallel     <= 3'h0;
      sreg         <= 52'h0;
      shifting     <= 1'b0;
      in_sreg      <= 48'h0;
      in_bits      <= 6'd0;
      tick_rate    <= 2'd1;
      tick_en      <= 1'b1;
      tick_flag    <= 1'b0;
      tick_line    <= 1'b0;
      tick_div     <= '0;
      tick_step_r  <= 1'b0;
      tick_ph      <= 2'd0;
      tick_low     <= '0;
    end else begin

      // Tick rates, line shape and enable semantics: docs/probes/XE10T-XE10-AUDIT.TXT CAL rows, KIT2-XE10-AUDIT2.TXT:27-41 (docs/dev/calendar.md).
      // NP2kai upd4990_i128 lowers the request on a read (`pic_resetirq(15)`); the machine does not.
      tick_line <= tick_line_nx;
      tick_low  <= tick_low_nx;
      tick_flag <= tick_flag_nx;
      tick_div    <= tick_step ? '0 : (tick_div + TICK_W'(1));
      tick_step_r <= !tick_step && (tick_div == TICK_W'(TICK64_N - 2));
      if (tick_step) tick_ph <= tick_ph + 2'd1;
      if (tick_we) begin
        tick_rate <= tick_din[1:0];
        tick_en   <= tick_din[7];
      end

      if (mode_we) mode_reg <= mode_din;

      if (cmd_we) begin
        if (cmd_din[3] && !cmd_last[3]) begin
          // Serial opcode on DATA before the STB pulse: BANK7@0x5DA2. NP2kai's `parallel` field is updated only by a DATA write.
          if (command == CMD_TIMEREAD) begin
            // TIMEREAD does not arm the shift (NP2kai io/upd4990.c:40-49); the firmware clocks the SHIFT opcode after it (BANK7@0x5D25-0x5D2A).
            // The payload leaves first, then 1,0,0,0: NP2kai io/upd4990.c:43-49; the reader at BANK7@0x5D22 consumes exactly 48 clocks.
            sreg     <= {4'b0001, emit_payload};
            shifting <= 1'b0;
          end else if (command == CMD_SHIFT) begin
            shifting <= 1'b1;
            in_sreg  <= 48'h0;
            in_bits  <= 6'd0;
          end else if (command == CMD_TIMESET) begin
            // Field order is the reader's (BANK7@0x5D22); the high nibble of month|weekday is the decimal month, as NP2kai packs it.
            shifting <= 1'b0;
          end else if (command == CMD_HOLD) begin
            // Opcode 0 holds the register: NP2kai io/upd4990.c:29-30 (regsft = 0).
            shifting <= 1'b0;
          end
        end else if (cmd_din[4] && !cmd_last[4]) begin
          // NP2kai io/upd4990.c:87-90.
          if (shifting) sreg <= {cmd_din[5], sreg[51:1]};
          // The accumulator freezes at 48: the TIMESET writer holds the field at 7 (BANK7@0x5D76-0x5D8E); NP2kai does not gate on it (io/upd4990.c:81-90).
          if (in_bits != 6'd48) begin
            in_sreg <= {cmd_din[5], in_sreg[47:1]};
            in_bits <= in_bits + 6'd1;
          end
          if (parallel == 3'd7) cmd_serial <= {1'b0, cmd_serial[4:1]};
        end else if (!cmd_din[3] && !cmd_din[4]) begin
          // DATA goes in at bit 4 and CLK shifts it down: NP2kai io/upd4990.c:81-90.
          parallel <= cmd_din[2:0];
          if (cmd_din[2:0] == 3'd7) cmd_serial[4] <= cmd_din[5];
        end
        cmd_last <= cmd_din;
      end
    end
  end

endmodule

`default_nettype wire
