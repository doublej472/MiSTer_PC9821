// PC-98 bus mouse: uPD8255 at 0x7FD9-0x7FDF, IRQ13 (slave IR5). Reference: NP2kai io/mouseif.c; qemu-pc98 hw/input/pc98-mouse.c, MAME pc9801.cpp.
// Registers: mouseif_o7fd9..o7fdf, i7fd9..i7fdd (mouseif.c:179-307), direction bits lsidef.h:9-17; 0xBFDB timing field dat & 3 (mouseif.c:309-312).
// Port C bit 7 0->1 latches x/y clamped to signed 8 bits and clears them (mouseif.c:144-163); bit 6 selects Y (:250-252), bit 5 the high nibble (:267-271).
// Buttons L bit 7, R bit 5, active low (mousemng.h:2-5); middle on bit 6 from MAME pc9801.cpp:1545-1552, NP2kai forces bit 6 high (mouseif.c:235).
// A four-read clamp guard follows each latch (mouseif.c:253-266); slowmous and the calc_mousexy pacing (mouseif.c:64-129) are not modelled.
// Period (realclock / 120) << timing (mouseif.c:344-348), MAME pc9801.cpp:1663-1668; INT# is Port C bit 4, active low (pc9801.cpp:1558-1560).
// Strap nibble: mouseif_i7fdd (mouseif.c:296-303) derives it from pccore.dipsw[] (io/dipsw.c:105-111); power-up image docs/probes/PORTS.TXT:258 gives 0xF8; qemu pc98-mouse.c:274-291 agrees on 0x08; the Xe10 reads 0x7FDD = 18 as found (docs/probes/KIT1-XE10-CFG0.TXT:23 `PORT 7FDD=18 18`).
// Port B read with B as input answers 0x40: mouseif_i7fdb (mouseif.c:279-287), the ITF's BANK4@0xF824E test.
// A mode write resets the Port C latch to 0: mouseif_o7fdf (mouseif.c:197-216), qemu pc98_mouse_ctrl_write.

`default_nettype none

module pc9821_mouse #(
    parameter [31:0] SYS_CLOCK_HZ = 32'd50_000_000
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

    // hps_io ps2_mouse packet: sys/hps_io.sv:135 `output reg [24:0] ps2_mouse = 0,`, sys/hps_io.sv:412-414 `1: ps2_mouse[7:0]   <= io_din[7:0];`. NP2kai feeds the down-positive yrel to mouseif.y (sdl/mousemng.c:229-234).
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [24:0] ps2_mouse,
    /* verilator lint_on UNUSEDSIGNAL */

    output wire        irq
);

  localparam [31:0] TICKS_120HZ = SYS_CLOCK_HZ / 32'd120;
  localparam integer MOUSE_TICKS_MAX = (SYS_CLOCK_HZ / 32'd120) << 3;
  localparam integer MOUSE_TICK_W = $clog2(MOUSE_TICKS_MAX + 1);

  reg [7:0] porta, portb, portc;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] mode;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [1:0] timing;
  reg signed [7:0]  latch_x, latch_y;
  reg signed [15:0] cnt_x, cnt_y;
  reg [2:0] limitcounter;
  reg [3:0] buttons;

  reg        tick_armed;
  reg [MOUSE_TICK_W-1:0] tick_ctr;
  reg        irq_r;

  wire int_en = ~portc[4];
  localparam [31:0] PM1_0 = (TICKS_120HZ << 0) - 32'd1;
  localparam [31:0] PM1_1 = (TICKS_120HZ << 1) - 32'd1;
  localparam [31:0] PM1_2 = (TICKS_120HZ << 2) - 32'd1;
  localparam [31:0] PM1_3 = (TICKS_120HZ << 3) - 32'd1;
  wire [MOUSE_TICK_W-1:0] period_m1 = (timing == 2'd0) ? PM1_0[MOUSE_TICK_W-1:0] :
                                      (timing == 2'd1) ? PM1_1[MOUSE_TICK_W-1:0] :
                                      (timing == 2'd2) ? PM1_2[MOUSE_TICK_W-1:0] :
                                                         PM1_3[MOUSE_TICK_W-1:0];

  reg        ps2_tog;
  wire       pkt = ps2_mouse[24] != ps2_tog;
  // 9-bit PS/2 delta, sign in byte 0 bits 4/5: Main_MiSTer user_io.cpp user_io_mouse.
  wire signed [15:0] x_ext = {{8{ps2_mouse[4]}}, ps2_mouse[15:8]};
  wire signed [15:0] y_ext = {{8{ps2_mouse[5]}}, ps2_mouse[23:16]};
  wire signed [15:0] dx = x_ext;
  wire signed [15:0] dy = -y_ext;

  wire [7:0] bsr_portc = din[0] ? (portc |  (8'h01 << din[3:1]))
                                : (portc & ~(8'h01 << din[3:1]));
  wire portc_we = wr && ((addr == 3'd2) || (addr == 3'd3));
  wire [7:0] portc_in = (addr == 3'd2) ? din : (din[7] ? 8'h00 : bsr_portc);
  wire latch_edge = portc_we && portc_in[7] && ~portc[7];

  wire rd_a_data = rd && (addr == 3'd0) && mode[4];
  wire signed [15:0] sel_axis = portc[6] ? (portc[7] ? {{8{latch_y[7]}}, latch_y} : cnt_y)
                                         : (portc[7] ? {{8{latch_x[7]}}, latch_x} : cnt_x);
  wire [7:0] sel_byte = (limitcounter != 3'd0)
                      ? ((sel_axis > 16'sd127) ? 8'h7F :
                         (sel_axis < -16'sd128) ? 8'h80 : sel_axis[7:0])
                      : sel_axis[7:0];
  wire [3:0] data_nibble = portc[5] ? sel_byte[7:4] : sel_byte[3:0];

  wire [7:0] pc_masked = mode[3] ? (portc & 8'h1F) : portc;
  wire [7:0] portc_read = mode[0] ? ((pc_masked & 8'hF0) | 8'h08 | {5'd0, dip_strap})
                                  : pc_masked;

  assign dout = !cs     ? 8'hFF                                            :
                (addr == 3'd0) ? (mode[4] ? {buttons, data_nibble} : porta) :
                (addr == 3'd1) ? (mode[1] ? 8'h40 : portb)                 :
                (addr == 3'd2) ? portc_read                                 :
                8'hFF;

  assign irq = irq_r;

  wire tick_fire = tick_armed && (tick_ctr == {MOUSE_TICK_W{1'b0}}) && int_en;
  wire tick_die  = tick_armed && (tick_ctr == {MOUSE_TICK_W{1'b0}}) && ~int_en;
  wire tick_arm  = ~tick_armed && int_en;

  always @(posedge clk) begin
    if (reset) begin
      porta <= 8'h00; portb <= 8'h00; portc <= 8'hF0;
      mode  <= 8'h93;
      timing <= 2'd0;
      latch_x <= 8'hFF; latch_y <= 8'hFF;
      cnt_x <= 16'sd0; cnt_y <= 16'sd0;
      limitcounter <= 3'd0;
      buttons <= 4'b1110;
      // hps_io flips ps2_mouse[24] only on a new packet and is not reset with the core (sys/hps_io.sv).
      ps2_tog <= ps2_mouse[24];
      tick_armed <= 1'b0; tick_ctr <= {MOUSE_TICK_W{1'b0}}; irq_r <= 1'b0;
    end else begin
      ps2_tog <= ps2_mouse[24];

      if (wr && (addr == 3'd0)) porta <= din;
      if (wr && (addr == 3'd1)) portb <= din;
      if (portc_we) portc <= portc_in;
      if (wr && (addr == 3'd3) && din[7]) mode <= din;
      if (wr && (addr == 3'd4)) timing <= din[1:0];

      if (latch_edge) begin
        latch_x <= (cnt_x > 16'sd127) ? 8'h7F : (cnt_x < -16'sd128) ? 8'h80 : cnt_x[7:0];
        latch_y <= (cnt_y > 16'sd127) ? 8'h7F : (cnt_y < -16'sd128) ? 8'h80 : cnt_y[7:0];
      end

      // The newest packet stays out of the just-taken latch: NP2kai mouseif_sync leaves it in rx (mouseif.c:20-25).
      cnt_x <= latch_edge ? (pkt ? dx : 16'sd0) : (pkt ? (cnt_x + dx) : cnt_x);
      cnt_y <= latch_edge ? (pkt ? dy : 16'sd0) : (pkt ? (cnt_y + dy) : cnt_y);

      limitcounter <= latch_edge ? 3'd4
                    : (rd_a_data && (limitcounter != 3'd0)) ? (limitcounter - 3'd1)
                    : limitcounter;

      if (pkt) buttons <= {~ps2_mouse[0], ~ps2_mouse[2], ~ps2_mouse[1], 1'b0};

      tick_ctr <= (tick_fire || tick_arm || (tick_ctr == {MOUSE_TICK_W{1'b0}})) ? period_m1
                : (tick_ctr - 1'b1);
      tick_armed <= tick_arm ? 1'b1 : (tick_die ? 1'b0 : tick_armed);
      irq_r <= tick_fire;
    end
  end

`ifdef VERILATOR
  reg irq_q;
  always @(posedge clk) begin
    if (reset) irq_q <= 1'b0;
    else irq_q <= irq_r;
    if (!reset && wr && rd)
      $error("pc9821_mouse: wr and rd strobes in the same cycle - the S_BYTE strobes are exclusive");
    if (!reset && irq_r && irq_q)
      $error("pc9821_mouse: back-to-back IRQ13 pulses - one pulse per (SYS_CLOCK_HZ/120)<<timing period");
  end
`endif

endmodule

`default_nettype wire
