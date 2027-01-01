// The serial calendar, a uPD4990A with the uPD4993A's extended form. Follows NP2kai
// io/upd4990.c, QEMU hw/misc/pc98-sys.c, and Xe10 captures (KIT2/KIT13/KIT14/KIT15). The firmware's
// reader is BANK7@0x5DA2 and its TIMESET writer BANK7@0x5D76-0x5D8E.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-low `rst_n`.
//    - Parameter `SYS_CLOCK_HZ` (default 0): must satisfy `SYS_CLOCK_HZ > 0`,
//      `(SYS_CLOCK_HZ % 64) == 0`, and `SYS_CLOCK_HZ / 64 >= 2` (i.e., multiple of 64 Hz and
//      >= 128 Hz; guarded at elaboration). Serial TP opcodes 5..7 (256/2048/4096 Hz) require
//      `SYS_CLOCK_HZ >= 4096` (enforced by sim-only assertion when `SYS_CLOCK_HZ < 4096`).
//    - Battery-backed registers ignoring `rst_n`: `c_sec`, `c_min`, `c_hour`, `c_day`, `c_month`,
//      `c_year`, `c_wday`, `hz_pre`, `hz_cnt`, `hz_wrap_r` (powered up via `initial` to
//      `00-01-01 00:00:00` wday `0`; updated via `rtc_load`, guest `TIME SET`, or 1 Hz rollover).
//    - Reset by `!rst_n`: `mode_reg <= 8'hEF`, serial command/shift registers (`cmd_last`,
//      `cmd_serial`, `parallel`, `sreg`, `shifting`, `wave`), TP/interval unit (`tp_mode <= 3'd0`
//      [opcode 4, 64 Hz], `iv_run <= 1'b0`, `iv_sub <= 6'd0`, `iv_sec <= 6'd0`, TP prescaler),
//      and tick unit (`tick_rate <= 2'd1` [/2 -> 32 Hz at default 64 Hz TP], `tick_en <= 1'b1`,
//      `tick_flag <= 1'b0`, `tick_line <= 1'b0` — `irq` is ACTIVE-LOW and resets asserted LOW
//      matching real Xe10 hardware, `tick_ph <= 2'd0`, `tick_low <= '0`).
// 2. Handshake:
//    - `rtc_load` / `rtc_bcd[55:0]`: 1-cycle synchronous host time load strobe (active even during
//      `!rst_n`); resets `hz_pre` and `hz_cnt`. Priority on collision: if `rtc_load` coincides with
//      guest `TIME SET` (`ts_load && rst_n`), `rtc_load` wins for all calendar registers and clears
//      both `hz_pre` and `hz_cnt`, while `timeset_stb` still pulses for 1 cycle.
//    - `cmd_we` / `cmd_din[7:0]`: 1-cycle synchronous write strobe (port `0x20`). Commands execute
//      on rising `cmd_din[3]` (STB) and serial shifts occur on rising `cmd_din[4]` (CLK) relative
//      to the previously written `cmd_last`. Opcodes `4..7` select continuous TP (64/256/2048/
//      4096 Hz); `8..B` select and start the 1/10/30/60 s interval timer (resetting its counter);
//      `C` resets the interval counter without altering TP mode or run state; `D` runs/resumes the
//      interval timer without resetting it or altering TP mode; `E` stops the interval timer
//      without altering TP mode. Opcodes `0..3` preserve TP/interval state.
//    - `mode_we` / `mode_din[7:0]` / `mode_dout[7:0]`: 1-cycle synchronous write strobe (port
//      `0x12A`); `mode_dout` continuously exposes registered `mode_reg`.
//    - `tick_we` / `tick_rd` / `tick_din[7:0]` / `tick_dout[7:0]`: 1-cycle synchronous write/read
//      strobes (port `0x128`). `tick_rd` side effect: clears `tick_flag` (`tick_dout[4]`), unless a
//      tick occurs in the same cycle (set wins). `tick_we` updates `tick_rate`/`tick_en` without
//      restarting the free-running TP divider and takes effect immediately for same-cycle ticks.
//      Coincident `cmd_stb` (`4..E`) and TP/interval ticks merge on the same cycle.
//    - `irq`: registered ACTIVE-LOW pulse output (`tick_line`); resets LOW (`0`), pulses LOW for
//      `round(1889 ns * SYS_CLOCK_HZ)` cycles (>= 1) per enabled tick, then returns HIGH (`1`).
//    - `timeset_stb`: combinational 1-cycle pulse (`ts_load && rst_n`) on a guest `TIME SET` STB
//      rising edge while `rst_n == 1`.
// 3. Latency & Mode Asymmetry:
//    - `cdat`: 0-cycle combinational (`shifting ? sreg[0] : (wave && hz_half)`), emitting LSB-first
//      shift data in SHIFT mode or the 1 Hz half-second wave (low first half, rising at +0.5 s) in
//      HOLD / TIME READ mode (`docs/probes/D3-XE10-CALH.TXT`).
//    - `mode_dout`, `tick_dout`: registered outputs continuously driven (0-cycle read of state).
//      `mode_reg` resets to `0xEF` (bit 5 = uPD4993A extended form).
//    - `TIME READ` snapshots the 48-bit payload into `sreg` and clears `shifting`; a subsequent
//      `SHIFT` command enables bit shifting on rising `CLK`.
//    - `TIME SET` loads the 48-bit `sreg` regardless of shifted bit count (40-bit and 1-bit sets
//      shift into the same 48-bit register without padding/realignment; `docs/probes/LNX-XE10-CAL40.TXT`),
//      clears `hz_cnt` while preserving the free-running 64 Hz `hz_pre` phase (so the first second is
//      short by `< 1/64 s`; `docs/probes/D3-XE10-CALH.TXT`, `docs/probes/KIT15-XE10-CALS3.TXT`,
//      `docs/probes/XE10Z-XE10.TXT`), and clears `shifting`.
//    - `TIME SET` digit folding & BCD rollover (`docs/probes/XE10Z-XE10.TXT`,
//      `docs/probes/KIT14-XE10-CALS2.TXT`): any units nibble with bits 3 and 1 both set (`A/B/E/F`)
//      clears to `0` (seconds carries into tens, all other fields drop the carry); sec/min tens keep
//      3 bits and fold `6..7 -> 0` (seconds tens fold carries into minutes via BCD increment); hour
//      tens keep 2 bits and `tens[1] && units[2]` clears hour to `00`; day units with bits 3 and 1
//      set keep bit 0 alone (`{3'd0, u[0]}`) with tens kept; month `0xD`/`0xF` fold to `1` while
//      `0xE` is kept; weekday keeps 3 bits and `7 -> 0`; year folds both nibbles via `u[3]&&u[1]->0`.
//      During 1 Hz increment, out-of-range units digits count up until `(u+1)` has bits 3 and 1 set,
//      carrying into tens (`0x1C -> 0x1D -> 0x20`).
//    - `0x128` writes do not restart the free-running TP divider (`docs/probes/KIT2-XE10-AUDIT2.TXT`);
//      reading `0x128` clears `tick_flag` (bit 4) only and never raises/clears `irq`
//      (`docs/probes/XE10T-XE10-AUDIT.TXT`, `docs/probes/KIT2-XE10-AUDIT2.TXT`). Disabling `tick_en`
//      or selecting rate `2'd2` suppresses new tick pulses without altering an active low `irq` pulse
//      (`docs/probes/XAUTO2-XE10-IRQS.TXT`, `docs/probes/KIT14-XE10-CALC.TXT`); each enabled tick
//      drives `irq` low for 1889 ns (2 CALW samples; `docs/probes/KIT13-XE10-AUDIT2.TXT`).
// 4. Packing & Valid Ranges:
//    - `rtc_bcd[55:0]`: `{wday[55:48], year[47:40], month[39:32], day[31:24], hour[23:16],
//      min[15:8], sec[7:0]}` (packed BCD; `wday` `0..6`; `month` BCD `0x01..0x12`).
//    - `cmd_din[5:0]` (`[7:6]` unused): `[2:0]` parallel command (`0`=HOLD, `1`=SHIFT, `2`=TIMESET,
//      `3`=TIMEREAD, `7`=serial command mode), `[3]` STB, `[4]` CLK, `[5]` DATA.
//      4-bit serial opcodes: `0`=HOLD, `1`=SHIFT, `2`=TIMESET, `3`=TIMEREAD, `4..7`=TP
//      64/256/2048/4096 Hz, `8..B`=interval 1/10/30/60 s, `C`=interval reset, `D`=interval run,
//      `E`=interval stop, `F`=unused.
//    - `tick_din[7:0]`: `[7]` enable, `[1:0]` TP divider (`0`=/1, `1`=/2, `2`=disabled, `3`=/4;
//      at default 64 Hz TP: 64/32/off/16 Hz); `[6:2]` unused.
//    - `tick_dout[7:0]`: `{tick_en[7], 2'b00, tick_flag[4], 2'b00, tick_rate[1:0]}`.

`timescale 1ns / 1ps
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
    output wire        irq,
    output wire        timeset_stb
);

  localparam [3:0] CMD_HOLD      = 4'h0;
  localparam [3:0] CMD_SHIFT     = 4'h1;
  localparam [3:0] CMD_TIMESET   = 4'h2;
  localparam [3:0] CMD_TIMEREAD  = 4'h3;
  localparam [3:0] CMD_INT_RESET = 4'hC;
  localparam [3:0] CMD_INT_RUN   = 4'hD;
  localparam [3:0] CMD_INT_STOP  = 4'hE;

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
  reg [2:0]  tp_mode;   // 0..3: TP 64/256/2048/4096 Hz (op 4..7); 4..7: interval 1/10/30/60 s (op 8..B)
  reg        iv_run;
  reg [5:0]  iv_sub;
  reg [5:0]  iv_sec;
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

  // Free-running TP divider: a 0x128 write does not restart it (docs/probes/KIT2-XE10-AUDIT2.TXT:31-41).
  // Serial opcodes 4-7 select 64/256/2048/4096 Hz TP and 8-B select 1/10/30/60 s intervals, feeding
  // the 0x128 /1, /2, /4 divider (KIT14-XE10-CALS2.TXT:222-242, KIT15-XE10-CALS3.TXT:40-60).
  // A Bresenham accumulator modulo TICK64_N (= SYS_CLOCK_HZ / 64) stepping by 64 yields exact
  // clock-invariant 4096/2048/256 Hz averages while keeping 64 Hz cycle-exact at TICK64_N cycles.
  localparam integer TICK64_N   = SYS_CLOCK_HZ / 64;
  localparam integer TICK_W     = (TICK64_N > 1) ? $clog2(TICK64_N) : 1;
  localparam integer TICK_W1    = TICK_W + 1;
  localparam integer TP_SUB_K   = (TICK64_N > 64) ? (TICK64_N - 64) : 1;
  localparam integer TP_STEP_K  = (TICK64_N > 64) ? 64 : 1;
  localparam integer TICK64_M2  = (TICK64_N >= 2) ? (TICK64_N - 2) : 0;

  // Two CALW samples low at 944.7 ns a sample (docs/probes/KIT13-XE10-AUDIT2.TXT:31 `art=38040 pulses=4 zeros=8`).
  localparam integer TICK_LOW_NS = 1889;
  localparam [63:0]  TICK_LOW_C  = (64'(SYS_CLOCK_HZ) * 64'(TICK_LOW_NS) + 64'd500_000_000) / 64'd1_000_000_000;
  localparam integer TICK_LOW_N  = (TICK_LOW_C > 64'd0) ? int'(TICK_LOW_C) : 1;
  localparam integer TICK_LOW_W  = $clog2(TICK_LOW_N + 1);
  reg [TICK_LOW_W-1:0] tick_low;

  generate if (SYS_CLOCK_HZ <= 0 || (SYS_CLOCK_HZ % 64) != 0 || TICK64_N < 2) begin : g_bad_clock
    pc9821_calendar_needs_sys_clock_a_multiple_of_64_hz bad_clock ();
  end endgenerate

  wire cmd_stb    = cmd_we && cmd_din[3] && !cmd_last[3];
  wire cmd_tp     = cmd_stb && (command[3:2] == 2'b01); // 4..7: TP 64/256/2048/4096 Hz
  wire cmd_iv     = cmd_stb && (command[3:2] == 2'b10); // 8..B: interval 1/10/30/60 s
  wire cmd_iv_rst = cmd_stb && (command == CMD_INT_RESET);
  wire cmd_iv_run = cmd_stb && (command == CMD_INT_RUN);
  wire cmd_iv_stp = cmd_stb && (command == CMD_INT_STOP);

  wire tp4096_step, tp2048_step, tp256_step, tp64_step;
  generate
    if (TICK64_N > 64) begin : g_tp_frac
      reg  [TICK_W-1:0] tick_div;
      reg  [5:0]        tp_sub;
      wire [TICK_W:0]   tp_sub_diff = {1'b0, tick_div} - TICK_W1'(TP_SUB_K);
      wire              tp_ovf      = !tp_sub_diff[TICK_W];
      wire [TICK_W-1:0] tp_div_nx   = tp_ovf ? tp_sub_diff[TICK_W-1:0] : (tick_div + TICK_W'(TP_STEP_K));
      assign tp4096_step = tp_ovf;
      assign tp2048_step = tp_ovf && tp_sub[0];
      assign tp256_step  = tp_ovf && (&tp_sub[3:0]);
      assign tp64_step   = tp_ovf && (&tp_sub);
      always @(posedge clk) begin
        if (!rst_n) begin
          tick_div <= '0;
          tp_sub   <= 6'd0;
        end else begin
          tick_div <= tp_div_nx;
          if (tp_ovf) tp_sub <= tp_sub + 6'd1;
        end
      end
    end else if (TICK64_N == 64) begin : g_tp_exact
      reg [5:0] tp_sub;
      assign tp4096_step = 1'b1;
      assign tp2048_step = tp_sub[0];
      assign tp256_step  = &tp_sub[3:0];
      assign tp64_step   = &tp_sub;
      always @(posedge clk) begin
        if (!rst_n) tp_sub <= 6'd0;
        else        tp_sub <= tp_sub + 6'd1;
      end
    end else begin : g_tp_64only
      // Scaled simulation clocks < 4096 Hz support 64 Hz TP and interval modes only.
      reg [TICK_W-1:0] tick_div;
      reg              tick_step_r;
      assign tp4096_step = 1'b0;
      assign tp2048_step = 1'b0;
      assign tp256_step  = 1'b0;
      assign tp64_step   = tick_step_r;
      always @(posedge clk) begin
        if (!rst_n) begin
          tick_div    <= '0;
          tick_step_r <= 1'b0;
        end else begin
          tick_div    <= tick_step_r ? '0 : (tick_div + TICK_W'(1));
          tick_step_r <= !tick_step_r && (tick_div == TICK_W'(TICK64_M2));
          // synthesis translate_off
          if (cmd_tp && (command[1:0] != 2'd0)) begin
            $fatal(1, "pc9821_calendar: TP opcode 4'h%0x requires SYS_CLOCK_HZ >= 4096 (got %0d)",
                   command, SYS_CLOCK_HZ);
          end
          // synthesis translate_on
        end
      end
    end
  endgenerate

  // Interval timer (opcodes 8..B: 1/10/30/60 s; C reset, D run, E stop). Opcodes C..E do not
  // alter tp_mode, so continuous TP 4..7 keeps running (KIT14-XE10-CALS2.TXT:238-242).
  wire [2:0] tp_mode_nx = cmd_tp ? {1'b0, command[1:0]} :
                          cmd_iv ? {1'b1, command[1:0]} : tp_mode;
  wire       iv_run_nx  = (cmd_iv || cmd_iv_run) ? 1'b1 :
                          cmd_iv_stp             ? 1'b0 : iv_run;
  wire [5:0] iv_limit   = (tp_mode[1:0] == 2'd0) ? 6'd0  :
                          (tp_mode[1:0] == 2'd1) ? 6'd9  :
                          (tp_mode[1:0] == 2'd2) ? 6'd29 : 6'd59;
  wire       iv_clr     = cmd_iv || cmd_iv_rst;
  wire       iv_tick    = tp64_step && iv_run_nx && !iv_clr;
  wire       iv_sec_end = (iv_sec >= iv_limit);
  wire       iv_step    = iv_tick && (&iv_sub) && iv_sec_end;
  wire [5:0] iv_sub_nx  = iv_clr  ? 6'd0 :
                          iv_tick ? (iv_sub + 6'd1) : iv_sub;
  wire [5:0] iv_sec_nx  = iv_clr                ? 6'd0 :
                          (iv_tick && (&iv_sub)) ? (iv_sec_end ? 6'd0 : (iv_sec + 6'd1)) : iv_sec;

  wire       tick_step     = tp_mode_nx[2]            ? iv_step     :
                             (tp_mode_nx[1:0] == 2'd0) ? tp64_step   :
                             (tp_mode_nx[1:0] == 2'd1) ? tp256_step  :
                             (tp_mode_nx[1:0] == 2'd2) ? tp2048_step : tp4096_step;
  wire [1:0] tick_rate_eff = tick_we ? tick_din[1:0] : tick_rate;
  wire       tick_en_eff   = tick_we ? tick_din[7]   : tick_en;
  wire       tick_now      = tick_step && ((tick_rate_eff == 2'd0) ||
                                           ((tick_rate_eff == 2'd1) && tick_ph[0]) ||
                                           ((tick_rate_eff == 2'd3) && (tick_ph == 2'd3)));
  // Clearing bit 7 or writing rate 2 leaves the line alone (docs/probes/XAUTO2-XE10-IRQS.TXT:50-60, k=D):
  // docs/probes/KIT14-XE10-CALC.TXT:39 `X CALC C cfg=82 d=0 to=1 l0=1 nr=0 nf=0 e= w2f=0`
  wire        tick_line_nx = (tick_now && tick_en_eff) ? 1'b0 :
                             (tick_low == TICK_LOW_W'(1)) ? 1'b1 : tick_line;
  wire [TICK_LOW_W-1:0] tick_low_nx = (tick_now && tick_en_eff) ? TICK_LOW_W'(TICK_LOW_N) :
                             (tick_low != '0) ? (tick_low - TICK_LOW_W'(1)) : '0;
  // Bit 4 (tick flag) is cleared by reading 0x128 (uPD4993A extended status).
  wire        tick_flag_nx = tick_now ? 1'b1 : (tick_rd ? 1'b0 : tick_flag);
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
  assign timeset_stb = ts_load && rst_n;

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
      // docs/probes/KIT2-XE10-AUDIT2.TXT:27 `cfg=FF mode=N first=0 ... rises=3 falls=2`
      tick_line    <= 1'b0;
      tick_ph      <= 2'd0;
      tick_low     <= '0;
      tp_mode      <= 3'd0;
      iv_run       <= 1'b0;
      iv_sub       <= 6'd0;
      iv_sec       <= 6'd0;
    end else begin

      // docs/probes/XE10T-XE10-AUDIT.TXT CAL rows, KIT2-XE10-AUDIT2.TXT:27-41. NP2kai's read lowers the request; the
      // machine's does not.
      tick_line <= tick_line_nx;
      tick_low  <= tick_low_nx;
      tick_flag <= tick_flag_nx;
      tp_mode   <= tp_mode_nx;
      iv_run    <= iv_run_nx;
      iv_sub    <= iv_sub_nx;
      iv_sec    <= iv_sec_nx;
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
