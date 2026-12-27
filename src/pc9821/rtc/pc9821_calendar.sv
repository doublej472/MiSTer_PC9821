// The serial calendar, a uPD4990A with the uPD4993A's extended form (docs/dev/calendar.md). Follows NP2kai
// io/upd4990.c and QEMU hw/misc/pc98-sys.c. The firmware's reader is BANK7@0x5DA2 and its TIMESET writer
// BANK7@0x5D76-0x5D8E.

`default_nettype none

module pc9821_calendar #(
    parameter integer SYS_CLOCK_HZ = 0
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

  // In the serial command mode DATA passes the 4-bit command register before it enters the 48-bit shift
  // register (MAME src/devices/machine/upd1990a.cpp clk_w `in = m_shift_reg[6] & 1;`), which a TIME SET loads
  // whatever the bit count: a 40-bit or 1-bit set lands as docs/probes/LNX-XE10-CAL40.TXT reads (S40, S1 cases).
  reg [47:0] sreg;
  reg        shifting;
  reg        wave;      // REGISTER HOLD or TIME READ

  reg [1:0]  tick_rate;
  reg        tick_en;
  reg        tick_flag;
  reg        tick_line;
  reg [1:0]  tick_ph;
  reg        hz_wrap_r;

  // The month is decimal in the high nibble (NP2kai calendar.c:163, :177).
  function [3:0] month_bcd_to_dec(input [7:0] m);
    month_bcd_to_dec = (m[7:4] != 4'd0) ? (m[3:0] + 4'd10) : m[3:0];
  endfunction
  function [7:0] month_dec_to_bcd(input [3:0] v);
    month_dec_to_bcd = (v >= 4'd10) ? (8'h10 | {4'h0, v - 4'd10}) : {4'h0, v};
  endfunction

  wire [7:0]  month_wday = {month_bcd_to_dec(c_month), c_wday[3:0]};

  // Seconds first, each byte LSB first (BANK7@0x5DA2, NP2kai).
  wire [47:0] emit_payload = {c_year, month_wday, c_day, c_hour, c_min, c_sec};

  assign mode_dout = mode_reg;
  assign tick_dout = {tick_en, 2'b00, tick_flag, 2'b00, tick_rate};
  // REGISTER HOLD puts the 1 Hz wave on DATA OUT: low for the first half of each second, rising half a second
  // after the seconds change (docs/probes/D3-XE10-CALH.TXT:36 `X CALH CDN d=25 l0=00 n=5 e=153479,307109,...`,
  // ARTIC ticks of 3.26 us). TIME READ does too (MAME upd1990a.cpp MODE_TIME_READ `data out pulse: uPD4990A: 1Hz`).
  wire       hz_half;
  assign cdat      = shifting ? sreg[0] : (wave && hz_half);
  wire   sreg_in   = (parallel == 3'd7) ? cmd_serial[0] : cmd_din[5];
  assign irq       = tick_line;

  // Field 7 selects the serial command (NP2kai io/upd4990.c:24-31, QEMU pc98-sys.c:55).
  wire [3:0] command = (cmd_din[2:0] == 3'd7) ? cmd_serial[3:0] : {1'b0, cmd_din[2:0]};

  // A units digit counts on until bits 3 and 1 are both set, so C and D count to D and 20, as a set 1C or 1D does:
  // docs/probes/KIT14-XE10-CALS2.TXT:30 `X CALS2 FOLD set=1C3012156320 r0=1C3012156320 r1=1D3012156320`
  // docs/probes/KIT14-XE10-CALS2.TXT:32 `X CALS2 FOLD set=1D3012156320 r0=1D3012156320 r1=203012156320`
  function [7:0] bcd_next(input [7:0] v);
    reg [3:0] u;
    begin
      u = v[3:0] + 4'd1;
      bcd_next = (u[3] && u[1]) ? {v[7:4] + 4'd1, 4'd0} : {v[7:4], u};
    end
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

  // Free-running: a 0x128 write does not restart it (docs/probes/KIT2-XE10-AUDIT2.TXT:31-41).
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
  // Two CALW samples low at 944.7 ns a sample (docs/probes/KIT13-XE10-AUDIT2.TXT:31 `art=38040 pulses=4 zeros=8`).
  localparam integer TICK_LOW_NS = 1889;
  localparam [63:0]  TICK_LOW_C  = (64'(SYS_CLOCK_HZ) * 64'(TICK_LOW_NS) + 64'd500_000_000) / 64'd1_000_000_000;
  localparam integer TICK_LOW_N  = (TICK_LOW_C > 64'd0) ? int'(TICK_LOW_C) : 1;
  localparam integer TICK_LOW_W = $clog2(TICK_LOW_N + 1);
  reg [TICK_LOW_W-1:0] tick_low;
  generate if ((SYS_CLOCK_HZ % 64) != 0 || TICK64_N < 2 || TICK_LOW_N < 1) begin : g_bad_clock
    pc9821_calendar_needs_sys_clock_a_multiple_of_64_hz bad_clock ();
  end endgenerate
  // Clearing bit 7 or writing rate 2 leaves the line alone (docs/probes/XAUTO2-XE10-IRQS.TXT:50-60, k=D):
  // docs/probes/KIT14-XE10-CALC.TXT:39 `X CALC C cfg=82 d=0 to=1 l0=1 nr=0 nf=0 e= w2f=0`
  wire        tick_line_nx = (tick_now && tick_en_eff) ? 1'b0 :
                             (tick_low == TICK_LOW_W'(1)) ? 1'b1 : tick_line;
  wire [TICK_LOW_W-1:0] tick_low_nx = (tick_now && tick_en_eff) ? TICK_LOW_W'(TICK_LOW_N) :
                             (tick_low != '0) ? (tick_low - TICK_LOW_W'(1)) : '0;
  wire        tick_flag_nx = tick_now ? 1'b1 : ((tick_we || tick_rd) ? 1'b0 : tick_flag);
  // The second is 64 periods of a 64 Hz stage (hz_pre) counted by hz_cnt. A TIME SET clears the count and leaves the
  // stage running, so the first second after a set is short by the stage's phase, under 1/64 s:
  // docs/probes/D3-XE10-CALH.TXT:32 `X CALH CDS d=23 l0=00 n=6 e=149528,...` (the first rise 4083 ticks before half
  // a second), :34 `X CALH CDW d=92187 l0=00 n=6 e=58956,...` (2491), docs/probes/KIT15-XE10-CALS3.TXT:64
  // `X CALS3 CDAT l0=00 n=6 e=149447,...` (4187), and KIT14-XE10-CALS2.TXT's first TICK second, 302758 ticks (4510);
  // a set a whole number of 1/16 s after a seconds change leaves every first second the same length
  // (KIT15-XE10-CALS3.TXT:38 `X CALS3 TICK16 off=256,19454,...` `tk=306994,307022,...`).
  localparam integer HZ_PRE_N = SYS_CLOCK_HZ / 64;
  localparam integer HZ_PRE_W = (HZ_PRE_N > 1) ? $clog2(HZ_PRE_N) : 1;
  reg [HZ_PRE_W-1:0] hz_pre;
  reg [5:0]          hz_cnt;
  wire hz_pre_end = (hz_pre == HZ_PRE_W'(HZ_PRE_N - 1));
  assign hz_half = hz_cnt[5];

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

  // Out-of-range digits fold as on the Xe10 (docs/probes/XE10Z-XE10.TXT:234-247, docs/probes/KIT14-XE10-CALS2.TXT
  // FOLD and FOLD2 rows). A units digit with bits 3 and 1 set clears; seconds carry it into the tens, every other
  // field drops it: docs/probes/KIT14-XE10-CALS2.TXT:28 `X CALS2 FOLD set=1B3012156320 r0=203012156320`
  // docs/probes/KIT14-XE10-CALS2.TXT:150 `X CALS2 FOLD2 set=001B12156320 r0=001012156320`
  function [3:0] ts_u(input [3:0] u);
    ts_u = (u[3] && u[1]) ? 4'h0 : u;
  endfunction
  // Seconds and minute tens keep three bits, and 6 or 7 clears; the seconds carry into the minute:
  // docs/probes/KIT14-XE10-CALS2.TXT:40 `X CALS2 FOLD set=009012156320 r0=001012156320`
  // docs/probes/KIT14-XE10-CALS2.TXT:204 `X CALS2 FOLD2 set=653012156320 r0=053112156320`
  wire [6:0] ts_sec_b  = sreg[6:0];
  wire       ts_sec_uc = ts_sec_b[3] && ts_sec_b[1];
  wire [2:0] ts_sec_t  = ts_sec_b[6:4] + {2'd0, ts_sec_uc};
  wire       ts_sec_tc = ts_sec_t[2] && ts_sec_t[1];
  wire [7:0] ts_sec    = {1'b0, ts_sec_tc ? 3'd0 : ts_sec_t, ts_u(ts_sec_b[3:0])};
  wire [6:0] ts_min_b  = sreg[14:8];
  wire [7:0] ts_min    = {1'b0, (ts_min_b[6] && ts_min_b[5]) ? 3'd0 : ts_min_b[6:4], ts_u(ts_min_b[3:0])};
  wire [7:0] ts_min_c  = !ts_sec_tc ? ts_min : (ts_min == 8'h59) ? 8'h00 : bcd_next(ts_min);
  // Hour tens keep two bits; tens 2 or 3 with units bit 2 set clears the hour:
  // docs/probes/KIT14-XE10-CALS2.TXT:76 `X CALS2 FOLD set=003030156320 r0=003030156320`
  // docs/probes/KIT14-XE10-CALS2.TXT:86 `X CALS2 FOLD set=003035156320 r0=003000156320`
  wire [5:0] ts_hour_b = sreg[21:16];
  wire [7:0] ts_hour   = (ts_hour_b[5] && ts_hour_b[2]) ? 8'h00 : {2'b00, ts_hour_b[5:4], ts_u(ts_hour_b[3:0])};
  // Day units with bits 3 and 1 set keep bit 0; the tens are kept:
  // docs/probes/KIT14-XE10-CALS2.TXT:166 `X CALS2 FOLD2 set=5959231B6320 r0=595923116320`
  wire [7:0] ts_day_b  = sreg[31:24];
  wire [7:0] ts_day    = {ts_day_b[7:4], (ts_day_b[3] && ts_day_b[1]) ? {3'd0, ts_day_b[0]} : ts_day_b[3:0]};
  // Month D and F become 1, E is kept; the weekday keeps three bits and 7 clears:
  // docs/probes/KIT14-XE10-CALS2.TXT:108 `X CALS2 FOLD set=00301215E320 r0=00301215E320`
  // docs/probes/KIT14-XE10-CALS2.TXT:114 `X CALS2 FOLD set=003012156920 r0=003012156120`
  wire [3:0] ts_month_b = sreg[39:36];
  wire [3:0] ts_month  = (ts_month_b[3] && ts_month_b[2] && ts_month_b[0]) ? 4'd1 : ts_month_b;
  wire [3:0] ts_wday   = (sreg[34:32] == 3'd7) ? 4'd0 : {1'b0, sreg[34:32]};
  // docs/probes/KIT14-XE10-CALS2.TXT:130 `X CALS2 FOLD set=0030121563C0 r0=0030121563C0`
  wire [7:0] ts_year   = {ts_u(sreg[47:44]), ts_u(sreg[43:40])};
  wire ts_load = cmd_we && cmd_din[3] && !cmd_last[3] && (command == CMD_TIMESET);

  // A set restarts the second (docs/probes/XE10Z-XE10.TXT:234-247) but for the 64 Hz stage's phase.
  wire hz_cnt_clr = rtc_load || (ts_load && rst_n);

  // The uPD4990A is battery-backed, so it has no reset: the host's time loads at rtc_load.
  initial begin
    c_sec = 8'h00; c_min = 8'h00; c_hour = 8'h00;
    c_day = 8'h01; c_month = 8'h01; c_year = 8'h00; c_wday = 8'h00;
    hz_pre = '0; hz_cnt = 6'd0; hz_wrap_r = 1'b0;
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
    end else if (ts_load && rst_n) begin
      c_sec   <= ts_sec;
      c_min   <= ts_min_c;
      c_hour  <= ts_hour;
      c_day   <= ts_day;
      c_month <= month_dec_to_bcd(ts_month);
      c_wday  <= {4'h0, ts_wday};
      c_year  <= ts_year;
    end else if (hz_wrap_r) begin
      c_wday  <= hour_roll ? ((c_wday >= 8'h06) ? 8'h00 : wday_inc) : c_wday;
      c_sec   <= sec_roll  ? 8'h00 : bcd_inc;
      c_min   <= min_roll  ? 8'h00 : (sec_roll  ? bcd_inc : c_min);
      c_hour  <= hour_roll ? 8'h00 : (min_roll  ? bcd_inc : c_hour);
      c_day   <= day_roll  ? 8'h01 : (hour_roll ? bcd_inc : c_day);
      c_month <= mon_roll  ? 8'h01 : (day_roll  ? bcd_inc : c_month);
      c_year  <= year_roll ? 8'h00 : (mon_roll  ? bcd_inc : c_year);
    end
    hz_pre    <= (rtc_load || hz_pre_end) ? '0 : (hz_pre + HZ_PRE_W'(1));
    hz_cnt    <= hz_cnt_clr ? 6'd0 : hz_pre_end ? (hz_cnt + 6'd1) : hz_cnt;
    hz_wrap_r <= !hz_cnt_clr && hz_pre_end && (hz_cnt == 6'd63);
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      mode_reg     <= 8'hEF;   // The Xe10's value at first touch; bit 5 = 4993 extended form
      cmd_last     <= 8'h00;
      cmd_serial   <= 5'h00;
      parallel     <= 3'h0;
      sreg         <= 48'h0;
      shifting     <= 1'b0;
      wave         <= 1'b0;
      tick_rate    <= 2'd1;
      tick_en      <= 1'b1;
      tick_flag    <= 1'b0;
      tick_line    <= 1'b0;
      tick_div     <= '0;
      tick_step_r  <= 1'b0;
      tick_ph      <= 2'd0;
      tick_low     <= '0;
    end else begin

      // docs/probes/XE10T-XE10-AUDIT.TXT CAL rows, KIT2-XE10-AUDIT2.TXT:27-41. NP2kai's read lowers the request; the
      // machine's does not.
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
          // The opcode is on DATA before the STB pulse (BANK7@0x5DA2).
          wave <= (command == CMD_HOLD) || (command == CMD_TIMEREAD);
          if (command == CMD_TIMEREAD) begin
            // TIMEREAD does not arm the shift; the firmware sends SHIFT after it (NP2kai io/upd4990.c:40-49,
            // BANK7@0x5D25-0x5D2A).
            sreg     <= emit_payload;
            shifting <= 1'b0;
          end else if (command == CMD_SHIFT) begin
            shifting <= 1'b1;
          end else if (command == CMD_TIMESET) begin
            shifting <= 1'b0;
          end else if (command == CMD_HOLD) begin
            // Opcode 0 holds the register (NP2kai io/upd4990.c:29-30).
            shifting <= 1'b0;
          end
        end else if (cmd_din[4] && !cmd_last[4]) begin
          // NP2kai io/upd4990.c:87-90
          if (shifting) sreg <= {sreg_in, sreg[47:1]};
          if (parallel == 3'd7) cmd_serial <= {1'b0, cmd_serial[4:1]};
        end else if (!cmd_din[3] && !cmd_din[4]) begin
          // NP2kai io/upd4990.c:81-90
          parallel <= cmd_din[2:0];
          if (cmd_din[2:0] == 3'd7) cmd_serial[4] <= cmd_din[5];
        end
        cmd_last <= cmd_din;
      end
    end
  end

endmodule

`default_nettype wire
