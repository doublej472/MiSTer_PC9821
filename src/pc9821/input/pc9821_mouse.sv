// The bus mouse: an 8255 at 0x7FD9-0x7FDF and IRQ13, after NP2kai io/mouseif.c and real Xe10 probes. Port C bit 7 rising latches and
// clears x/y, clamped to 8 bits (mouseif.c:144 `if ((value & 0x80) && (!(mouseif.upd8255.portc & 0x80)))`); bit 6
// selects Y (mouseif.c:250 `if (portc & 0x40)`), bit 5 the high nibble; bit 4 low enables the interrupt (MAME
// pc9801.cpp:1558-1560). Buttons are active low: L bit 7, R bit 5, middle bit 6 (MAME pc9801.cpp:1545-1552; NP2kai
// has no middle button). A four-read clamp follows each latch (mouseif.c:253 `if (mouseif_limitcounter > 0)`).
// 0xBFDB sets the period, (1/120 s) << timing (mouseif.c:311 `mouseif.timing = dat & 3`, :346
// `mouseif.intrclock = pccore.realclock / 120`). On the Xe10 (docs/probes/D3-XE10-MOUI.TXT:29-47), IRQ13 is driven
// by a free-running timer from reset and outputs an active-high level (low out of reset) that dips low for 2 ARTIC
// ticks (~6.51 us) at each enabled tick, holds its level across INT# disable, and is not cleared by 0x7FD9 reads.
// Not modelled: slowmous and calc_mousexy's pacing. The Xe10 reads
// 0x7FDD = 18 as found (docs/probes/KIT1-XE10-CFG0.TXT:23 `PORT 7FDD=18 18`; mouseif.c:301 `ret |= 0x08`, qemu
// pc98-mouse.c:274-291). Port B as an input reads FF (docs/probes/KIT15-XE10-DMAMS2.TXT:32 `m92=FF m82=FF m9b=FF`), where NP2kai
// returns 0x40 (mouseif.c:282 `return (0x40)`). A mode write clears Port C (mouseif.c:197 `mouseif_o7fdf`, qemu pc98_mouse_ctrl_write).
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-high `reset`.
//    - Parameter `SYS_CLOCK_HZ` (32-bit unsigned, default 0; must be >= 240 and satisfy
//      `DIP_CYCLES < TICKS_120HZ`, guarded at elaboration).
//    - Reset state: `porta=0`, `portb=0`, `portc=8'hF0`, `mode=8'h93`, `timing=2'd0` (120 Hz),
//      `latch_x=latch_y=8'hFF`, `cnt_x=cnt_y=0`, `limitcounter=0`, `buttons=4'b1110`,
//      `ps2_tog <= ps2_mouse[24]` (absorbs current toggle level), `base_ctr=TICKS_120HZ-1`,
//      `sub_ctr=0`, `dip_ctr=0`, `irq=0`.
// 2. Handshake:
//    - Register port (`cs`, `addr[2:0]`, `wr`, `rd`, `din`, `dout`): 1-cycle synchronous `cs && wr`
//      or `cs && rd` strobes; simultaneous `cs && wr && rd` while `!reset` is forbidden (sim-only
//      `$fatal`). `dout` is combinational (`8'hFF` when `!cs`).
//    - `ps2_mouse[24:0]`: synchronous to `clk`, toggle-strobed on bit 24 (each flip delivers one
//      packet; caller must hold packet stable across the toggled `posedge clk`).
//    - `irq`: registered active-high level-with-dips IRQ13 output (`0` out of reset). A free-running
//      120 Hz base counter + 3-bit prescaler (`0xBFDB[1:0]` -> 120/60/30/15 Hz) ticks continuously
//      from reset regardless of `portc[4]`. While `~portc[4]` (INT#=0), each tick drives `irq` low
//      for `DIP_CYCLES = max(1, SYS_CLOCK_HZ * 2 / 307200)` clocks (~6.51 us) and then drives `irq`
//      high, giving one rising edge per period. While `portc[4] == 1` (INT#=1), dips are suppressed
//      and `irq` holds its level without creating rising edges.
// 3. Latency & Mode Asymmetry:
//    - `dout`: 0-cycle combinational. Reading Port A (`addr == 3'd0`) while `mode[4] == 1`
//      decrements the 4-read post-latch clamp counter (`limitcounter`) on `posedge clk`; reading
//      Port A never clears `irq`.
//    - Writing `addr == 3'd3` with `din[7] == 1` updates `mode` and clears `portc` to `8'h00`;
//      with `din[7] == 0` performs 8255 BSR set/clear on `portc[din[3:1]]`.
//    - `addr == 3'd4` (`0xBFDB`) is write-only (reads return `8'hFF`).
//    - A packet arriving on the same cycle as a `portc[7]` rising-edge latch is excluded from the
//      latched value and becomes the next accumulation base.
// 4. Packing & Valid Ranges:
//    - `addr[2:0]`: `0` = Port A (`0x7FD9`), `1` = Port B (`0x7FDB`), `2` = Port C (`0x7FDD`),
//      `3` = 8255 control/BSR (`0x7FDF`), `4` = interrupt period divider (`0xBFDB`, `din[1:0]` ->
//      120/60/30/15 Hz); `5..7` unused (writes ignored, reads `8'hFF`).
//    - `dip_strap[2:0]`: exposed on Port C read bits `[2:0]` (with bit `[3] == 1`) when `mode[0] == 1`.
//    - `ps2_mouse[24:0]`: `[24]` packet toggle, `[23:16]` dy[7:0], `[15:8]` dx[7:0], `[5]` dy sign,
//      `[4]` dx sign (Y negated for positive-down convention), `[2]` middle, `[1]` right, `[0]` left
//      (active-high in, inverted to active-low `{L_n, M_n, R_n, 1'b0}` on Port A `dout[7:4]`);
//      bits `[7:6]` and `[3]` unused.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_mouse #(
    parameter [31:0] SYS_CLOCK_HZ = 32'd0
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        cs,
    input  wire [2:0]  addr,
    input  wire        wr,
    input  wire        rd,
    input  wire [7:0]  din,
    output wire [7:0]  dout,

    input  wire [2:0]  dip_strap,

    // sys/hps_io.sv:135 `output reg [24:0] ps2_mouse = 0,`. NP2kai's y is positive down (sdl/mousemng.c:229-234).
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [24:0] ps2_mouse,
    /* verilator lint_on UNUSEDSIGNAL */

    output wire        irq
);

  generate if (SYS_CLOCK_HZ < 32'd240) begin : g_bad_sysclk
    pc9821_mouse_requires_sys_clock_hz_ge_240 bad_sysclk ();
  end endgenerate

  localparam [31:0] TICKS_120HZ = SYS_CLOCK_HZ / 32'd120;
  localparam [31:0] BASE_M1     = TICKS_120HZ - 32'd1;
  localparam integer BASE_W     = (TICKS_120HZ <= 32'd1) ? 1 : $clog2(TICKS_120HZ);
  // 2 ARTIC ticks (2 / 307200 s == 1 / 153600 s ~= 6.51 us; docs/probes/D3-XE10-MOUI.TXT:31-43).
  localparam [31:0] DIP_RAW     = SYS_CLOCK_HZ / 32'd153600;
  localparam [31:0] DIP_CYCLES  = (DIP_RAW < 32'd1) ? 32'd1 : DIP_RAW;
  localparam integer DIP_W      = $clog2(DIP_CYCLES + 32'd1);
  localparam [31:0] ONE32       = 32'd1;

  generate if (DIP_CYCLES >= TICKS_120HZ) begin : g_bad_dip
    pc9821_mouse_requires_dip_lt_ticks_120hz bad_dip ();
  end endgenerate

  reg [7:0] porta, portb, portc;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] mode;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [1:0] timing;
  reg signed [7:0]  latch_x, latch_y;
  reg signed [15:0] cnt_x, cnt_y;
  reg [2:0] limitcounter;
  reg [3:0] buttons;

  reg [BASE_W-1:0] base_ctr;
  reg [2:0]        sub_ctr;
  reg [DIP_W-1:0]  dip_ctr;
  reg              irq_r;

  wire int_en = ~portc[4];

  reg        ps2_tog;
  wire       pkt = ps2_mouse[24] != ps2_tog;
  // The sign is in byte 0 bits 4/5 (Main_MiSTer user_io.cpp user_io_mouse).
  wire signed [15:0] x_ext = {{8{ps2_mouse[4]}}, ps2_mouse[15:8]};
  wire signed [15:0] y_ext = {{8{ps2_mouse[5]}}, ps2_mouse[23:16]};
  // One adder per axis: a latch clears the count, a packet adds dx or subtracts y.
  wire signed [15:0] cnt_x_n = (latch_edge ? 16'sd0 : cnt_x) + (pkt ? x_ext : 16'sd0);
  wire signed [15:0] cnt_y_n = (latch_edge ? 16'sd0 : cnt_y) + (pkt ? ~y_ext : 16'sd0) + {15'd0, pkt};

  wire [7:0] bsr_portc = din[0] ? (portc |  (8'h01 << din[3:1]))
                                : (portc & ~(8'h01 << din[3:1]));
  wire portc_we = cs && wr && ((addr == 3'd2) || (addr == 3'd3));
  wire [7:0] portc_in = (addr == 3'd2) ? din : (din[7] ? 8'h00 : bsr_portc);
  wire latch_edge = portc_we && portc_in[7] && ~portc[7];

  function automatic [7:0] clamp8(input [15:0] v);
    clamp8 = ((&v[15:7]) || !(|v[15:7])) ? v[7:0] : {v[15], {7{!v[15]}}};
  endfunction

  wire rd_a_data = cs && rd && (addr == 3'd0) && mode[4];
  wire signed [15:0] sel_axis = portc[6] ? (portc[7] ? {{8{latch_y[7]}}, latch_y} : cnt_y)
                                         : (portc[7] ? {{8{latch_x[7]}}, latch_x} : cnt_x);
  wire [7:0] sel_byte = (limitcounter != 3'd0) ? clamp8(sel_axis) : sel_axis[7:0];
  wire [3:0] data_nibble = portc[5] ? sel_byte[7:4] : sel_byte[3:0];

  wire [7:0] pc_masked = mode[3] ? (portc & 8'h1F) : portc;
  wire [7:0] portc_read = mode[0] ? ((pc_masked & 8'hF0) | 8'h08 | {5'd0, dip_strap})
                                  : pc_masked;

  assign dout = !cs     ? 8'hFF                                            :
                (addr == 3'd0) ? (mode[4] ? {buttons, data_nibble} : porta) :
                (addr == 3'd1) ? (mode[1] ? 8'hFF : portb)                 :
                (addr == 3'd2) ? portc_read                                 :
                8'hFF;

  assign irq = irq_r;

  wire base_zero  = (base_ctr == {BASE_W{1'b0}});
  wire sub_match  = (timing == 2'd0) ? 1'b1 :
                    (timing == 2'd1) ? (sub_ctr[0] == 1'b1) :
                    (timing == 2'd2) ? (sub_ctr[1:0] == 2'b11) :
                                       (sub_ctr[2:0] == 3'b111);
  wire tick_zero  = base_zero && sub_match;
  wire tick_start = tick_zero && int_en;
  wire dip_run    = (dip_ctr != {DIP_W{1'b0}}) && int_en;
  wire dip_end    = (dip_ctr == ONE32[DIP_W-1:0]) && int_en;

  always @(posedge clk) begin
    if (reset) begin
      porta <= 8'h00; portb <= 8'h00; portc <= 8'hF0;
      mode  <= 8'h93;
      timing <= 2'd0;
      latch_x <= 8'hFF; latch_y <= 8'hFF;
      cnt_x <= 16'sd0; cnt_y <= 16'sd0;
      limitcounter <= 3'd0;
      buttons <= 4'b1110;
      // hps_io flips bit 24 on each packet and is not reset with the core.
      ps2_tog <= ps2_mouse[24];
      base_ctr <= BASE_M1[BASE_W-1:0];
      sub_ctr  <= 3'd0;
      dip_ctr  <= {DIP_W{1'b0}};
      irq_r    <= 1'b0;
    end else begin
      ps2_tog <= ps2_mouse[24];

      if (cs && wr && (addr == 3'd0)) porta <= din;
      if (cs && wr && (addr == 3'd1)) portb <= din;
      if (portc_we) portc <= portc_in;
      if (cs && wr && (addr == 3'd3) && din[7]) mode <= din;
      if (cs && wr && (addr == 3'd4)) timing <= din[1:0];

      if (latch_edge) begin
        latch_x <= clamp8(cnt_x);
        latch_y <= clamp8(cnt_y);
      end

      // A packet arriving with the latch waits for the next one (mouseif.c:21 `mouseif.x += mouseif.rx`).
      cnt_x <= cnt_x_n;
      cnt_y <= cnt_y_n;

      limitcounter <= latch_edge ? 3'd4
                    : (rd_a_data && (limitcounter != 3'd0)) ? (limitcounter - 3'd1)
                    : limitcounter;

      if (pkt) buttons <= {~ps2_mouse[0], ~ps2_mouse[2], ~ps2_mouse[1], 1'b0};

      base_ctr <= base_zero ? BASE_M1[BASE_W-1:0] : (base_ctr - ONE32[BASE_W-1:0]);
      sub_ctr  <= base_zero ? (sub_ctr + 3'd1) : sub_ctr;
      dip_ctr  <= tick_start ? DIP_CYCLES[DIP_W-1:0]
                : dip_run    ? (dip_ctr - ONE32[DIP_W-1:0])
                :              {DIP_W{1'b0}};
      irq_r    <= tick_start ? 1'b0
                : dip_end    ? 1'b1
                :              irq_r;
    end
  end

  // synthesis translate_off
  reg irq_q;
  reg int_en_q;
  always @(posedge clk) begin
    if (reset) begin
      irq_q    <= 1'b0;
      int_en_q <= 1'b0;
    end else begin
      irq_q    <= irq_r;
      int_en_q <= int_en;
    end
    if (!reset && cs && wr && rd)
      $fatal(1, "pc9821_mouse: cs, wr, and rd asserted in the same cycle");
    if (!reset && tick_start && (dip_ctr != {DIP_W{1'b0}}))
      $fatal(1, "pc9821_mouse: tick_start collided with active dip (DIP_CYCLES=%0d TICKS_120HZ=%0d)",
             DIP_CYCLES, TICKS_120HZ);
    if (!reset && irq_r && !irq_q && !int_en_q)
      $fatal(1, "pc9821_mouse: IRQ13 rising edge while INT# disabled");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
