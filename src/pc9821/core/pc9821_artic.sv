// 307.2 kHz Bresenham ARTIC timestamp counter (QEMU pc98-sys.c TIMESTAMP_HZ; NP2kai io/artic.c).
//
// Port-group contract:
// 1. Clock/reset: single clock `clk`, active-high synchronous `reset`. `SYS_CLOCK_HZ` (32-bit unsigned)
//    defaults to 0 and MUST be overridden >= 307_200 Hz (enforced by an elaboration guard; full 32-bit
//    unsigned range up to 32'hFFFF_FFFF Hz is supported via 64-bit unsigned parameter arithmetic).
//    `soft_reboot` is an active-high synchronous held level that zeros the counter and fractional phase
//    identically to `reset` (docs/probes/KIT1-XE10-BOOTLOG.TXT:3).
// 2. Handshake / freeze: `freeze` is an active-high held level that holds `cnt`/`hi` stable for atomic
//    multi-byte reads (NP2kai io/artic.c artic_r16) while continuing to advance the fractional phase and
//    deferring at most one 307.2 kHz tick in `artic_pend` (R7). When `freeze` deasserts, any deferred
//    tick is folded into `cnt` on the next rising edge together with any coincident fresh tick (R4).
//    Precondition: a single `freeze` window must not span two 307.2 kHz ticks (~3.255 us); a second tick
//    arriving while `freeze && artic_pend` triggers a simulation `$fatal` (R7/R8).
// 3. Latency & mode asymmetry: 0-cycle read latency on registered outputs `cnt` and `hi`; no mode
//    asymmetry. `reset`/`soft_reboot` and counter advances take effect on `posedge clk`.
// 4. Packing / valid ranges: `cnt[31:0]` is the full unsigned 32-bit tick count (wrapping modulo 2^32);
//    `hi[15:0]` is `cnt[23:8]`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_artic #(
    parameter [31:0] SYS_CLOCK_HZ = 32'd0
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        soft_reboot,
    input  wire        freeze,
    output wire [31:0] cnt,
    output wire [15:0] hi
);
  // 307200 Hz (QEMU pc98-sys.c TIMESTAMP_HZ; NP2kai io/artic.c).
  localparam [31:0] ARTIC_HZ = 32'd307200;

  generate
    if (SYS_CLOCK_HZ < ARTIC_HZ) begin : g_bad_sysclk
      pc9821_artic_requires_valid_sys_clock_hz u_err ();
    end
  endgenerate

  localparam [31:0] EFF_SYS_CLOCK_HZ = (SYS_CLOCK_HZ >= ARTIC_HZ) ? SYS_CLOCK_HZ : ARTIC_HZ;
  localparam [63:0] ARTIC_HZ_64      = 64'd307200;
  localparam [63:0] EFF_SYS_64       = {32'd0, EFF_SYS_CLOCK_HZ};

  function automatic [63:0] artic_gcd(input [63:0] a, input [63:0] b);
    reg [63:0] x, y, t;
    begin
      x = a;
      y = b;
      while (y != 64'd0) begin
        t = y;
        y = x % y;
        x = t;
      end
      artic_gcd = x;
    end
  endfunction

  localparam [63:0] ARTIC_GCD    = artic_gcd(ARTIC_HZ_64, EFF_SYS_64);
  localparam [63:0] ARTIC_INC_64 = ARTIC_HZ_64 / ARTIC_GCD;
  localparam [63:0] ARTIC_MOD_64 = EFF_SYS_64 / ARTIC_GCD;
  localparam integer ARTIC_W     = ($clog2(ARTIC_MOD_64 + 64'd1) < 1) ? 1 : $clog2(ARTIC_MOD_64 + 64'd1);
  localparam [63:0] ARTIC_TH_64  = ARTIC_MOD_64 - ARTIC_INC_64;
  localparam [63:0] ARTIC_ADJ_64 = ARTIC_INC_64 - ARTIC_MOD_64;
  localparam [ARTIC_W-1:0] ARTIC_INC = ARTIC_INC_64[ARTIC_W-1:0];
  localparam [ARTIC_W-1:0] ARTIC_TH  = ARTIC_TH_64[ARTIC_W-1:0];
  localparam [ARTIC_W-1:0] ARTIC_ADJ = ARTIC_ADJ_64[ARTIC_W-1:0];

  reg  [ARTIC_W-1:0] artic_phase;
  reg  [31:0]        artic_cnt;
  reg                artic_pend;

  wire [ARTIC_W-1:0] artic_sum  = artic_phase + ARTIC_INC;
  wire               artic_tick = (artic_phase >= ARTIC_TH);
  wire [ARTIC_W-1:0] artic_wrap = artic_phase + ARTIC_ADJ;

  always @(posedge clk) begin
    if (reset || soft_reboot) begin
      artic_phase <= {ARTIC_W{1'b0}};
      artic_cnt   <= 32'd0;
      artic_pend  <= 1'b0;
    end else begin
      artic_phase <= artic_tick ? artic_wrap : artic_sum;
      if (freeze) begin
        if (artic_tick) artic_pend <= 1'b1;
      end else begin
        artic_cnt  <= artic_cnt + {31'd0, artic_tick} + {31'd0, artic_pend};
        artic_pend <= 1'b0;
      end
    end
  end

  assign cnt = artic_cnt;
  assign hi  = artic_cnt[23:8];

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && !soft_reboot && freeze && artic_tick && artic_pend)
      $fatal(1, "pc9821_artic: a second ARTIC tick inside one freeze window - the deferral holds one");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
