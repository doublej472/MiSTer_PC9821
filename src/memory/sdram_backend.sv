// Single SDRAM backend wrapper over src/memory/sdram.v.
//   Port 0: full R/W + read burst (<=15) + 2-word write (din_hi, burst==2) + single-row gather-RMW (<=GATHER_K)
//   Port 1: read-only burst (<=15)
//   Port 2: single-word R/W (burst = 1)
//   Port 3: read-only burst (<=15) with bounded starvation deadline (SB_WAIT_MAX = 3)
//
// Port-group contract:
//   1. Clock / reset: single clock `clk` at `SYS_CLOCK_HZ` Hz. Active-high synchronous `reset` triggers
//      full 200 us SDRAM power-up/init (clock loss only). Active-high synchronous `warm_reset` aborts
//      active requests (suppressing ready/resp_valid until the drained access and any pre-ACT row reach
//      IDLE) while preserving SDRAM contents and refresh. Power-up exception: `busy` powers up 1 through
//      the internal registers of `sdram`.
//   2. Handshake: `memN_valid`/`memN_ready` hold contract on all 4 ports — the requester must keep
//      `memN_valid` asserted and its request payload unchanged until the 1-cycle `memN_ready` accept
//      pulse (enforced in simulation below). `refresh_allowed` gates AUTO REFRESH in `IDLE` and must
//      not be held low long enough to exceed `tREFI` (`64 ms / 8192 = 7.8125 us`, less the controller's
//      in-flight drain margin) between refreshes or SDRAM contents may be lost. `nce` is tied low (`0`),
//      so `busy` is `1` during init and any in-flight access/refresh and `0` in `IDLE` (not an accept enable).
//   3. Latency / mode asymmetry: `memN_ready` pulses on accept (1 cycle), not completion; `memN_resp_valid`
//      pulses 1 cycle per read beat (with `memN_dout` valid in that cycle only) and never fires on writes
//      (accept-to-first-beat latency matches `sdram`: `rd_cas0 + CAS + 4` cycles for a normal read, or
//      `(rd_cas0 - (pnd_age + 1)) + CAS + 4` for a pre-ACT reserved read, 2 cycles per subsequent in-row
//      beat, plus `rd_cas0_2 + CAS + 2` extra cycles on a row crossing; `burst_doneN` is unused here).
//      Ports 1 and 3 are read-only (1..15 dwords; Port 3 has `SB_WAIT_MAX = 3` accepts); Port 2 is
//      single-word R/W (`burst_cnt2` fixed to 1). Port 0 non-gather writes (`mem0_write == 1 && !mem0_gath`)
//      execute a 2-word write (`mem0_din` then `mem0_din_hi`, requiring `mem0_be == 4'hF`, sim-`$fatal`
//      checked) ONLY when `mem0_burst == 4'd2`; every other `mem0_burst` (`0, 1, 3..15`) writes 1 dword.
//      Port 0 gather-RMW (`mem0_gath == 1`) requires `mem0_write == 1`, `1 <= mem0_burst <= GATHER_K`
//      (`mem0_burst == 0` is fatal, unlike reads), all active entries in entry 0's physical row, and when
//      `ADQM == 0`, no later entry may merge a partial 16-bit half already touched by an earlier entry in
//      the same session (all enforced by sim-only `$fatal` in `sdram`).
//   4. Packing / valid ranges: inherits all `sdram` elaboration guards — `0 < SYS_CLOCK_HZ <= 133_000_000`
//      (default `0` rejected), timing-shape and LFSR feasibility (`T_RAS_WR_I <= T_RCD_I + 1`,
//      `T_RAS_I <= T_RCD_I + 4`, `T_RCD_I + T_DAL_I + 2 - EXIT_TRIM >= T_RC_I`, `T_RP_I <= CAS_I + 2`,
//      `RST_TERM < 32767`), `1 <= GATHER_K <= 8`, `DBG_CL in {0, 2, 3}`, `DBG_TRCD_TRP >= 0` (`0` =
//      derived), `sdram_pkg::GENT_W == 63`, `sdram_pkg::GATH_EXTRA_W == 441` — plus boolean (`1'b0`/`1'b1`)
//      `ADQM` (1: DQM rides `A[12:11]`, 0: partial store uses RMW), `FAST_GRADE` (1: -6, 0: -7),
//      `DQ_IN_DDIO`/`OUT_DDIO` (1: Cyclone V `altddio_in`/`altddio_out` cells, 0: fabric flops).
//      `sdram_size` selects geometry (1/2/3 = 32/64/128 MB; 0 = 32 MB). `memN_addr` is a 27-bit byte
//      address (`[1:0]` ignored) within the selected capacity; 32-bit words are little-endian. For reads
//      (`mem0_burst`, `mem1_burst`, `mem3_burst`), `0` acts as `1` dword (1..15 dwords); for Port 0
//      non-gather writes only `mem0_burst == 2` writes 2 words (else 1); for gather writes (`mem0_gath == 1`)
//      `1 <= mem0_burst <= GATHER_K` is required. `mem0_gath_extra` packs 7 x 63-bit slots
//      `{addr[26:0], din[31:0], be[3:0]}`.

`timescale 1ns / 1ps
`default_nettype none

module sdram_backend #(
    parameter SYS_CLOCK_HZ = 0,
    parameter ADQM = 1'b0,
    parameter FAST_GRADE = 1'b0,
    parameter integer GATHER_K = 4,
    parameter DQ_IN_DDIO = 1'b0,
    parameter OUT_DDIO = 1'b0,
    parameter integer DBG_CL = 0,
    parameter integer DBG_TRCD_TRP = 0
) (
    input  wire         clk,
    input  wire         reset,           // clock lost: full power-up sequence
    input  wire         warm_reset,      // drop active requests, keep contents and refresh
    input  wire         refresh_allowed,
    input  wire  [1:0]  sdram_size,
    output wire         busy,

    // Port 0: full R/W + burst + 2-word write + gather-RMW
    input  wire         mem0_valid,
    output wire         mem0_ready,
    input  wire         mem0_write,
    input  wire [26:0]  mem0_addr,
    input  wire [31:0]  mem0_din,
    input  wire [31:0]  mem0_din_hi,
    input  wire         mem0_gath,
    input  wire [sdram_pkg::GATH_EXTRA_W-1:0] mem0_gath_extra,
    output wire [31:0]  mem0_dout,
    output wire         mem0_resp_valid,
    input  wire  [3:0]  mem0_be,
    input  wire  [3:0]  mem0_burst,

    // Port 1: read-only burst (<=15 dwords)
    input  wire         mem1_valid,
    output wire         mem1_ready,
    input  wire [26:0]  mem1_addr,
    output wire [31:0]  mem1_dout,
    output wire         mem1_resp_valid,
    input  wire  [3:0]  mem1_burst,

    // Port 2: single-word R/W (burst = 1)
    input  wire         mem2_valid,
    output wire         mem2_ready,
    input  wire         mem2_write,
    input  wire [26:0]  mem2_addr,
    input  wire [31:0]  mem2_din,
    output wire [31:0]  mem2_dout,
    output wire         mem2_resp_valid,
    input  wire  [3:0]  mem2_be,

    // Port 3: read-only burst (<=15 dwords, bounded starvation deadline)
    input  wire         mem3_valid,
    output wire         mem3_ready,
    input  wire [26:0]  mem3_addr,
    output wire [31:0]  mem3_dout,
    output wire         mem3_resp_valid,
    input  wire  [3:0]  mem3_burst,

    inout  wire [15:0]  sdram_dq,
    output wire [12:0]  sdram_a,
    output wire  [1:0]  sdram_ba,
    output wire  [1:0]  sdram_dqm,
    output wire         sdram_nwe,
    output wire         sdram_nras,
    output wire         sdram_ncas,
    output wire         sdram_ncs,
    output wire         sdram_cke
);

  /* verilator lint_off PINCONNECTEMPTY */
  sdram #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ),
      .ADQM(ADQM),
      .FAST_GRADE(FAST_GRADE),
      .GATHER_K(GATHER_K),
      .DQ_IN_DDIO(DQ_IN_DDIO),
      .OUT_DDIO(OUT_DDIO),
      .DBG_CL(DBG_CL),
      .DBG_TRCD_TRP(DBG_TRCD_TRP),
      .GENT_W(sdram_pkg::GENT_W),
      .GATH_EXTRA_W(sdram_pkg::GATH_EXTRA_W)
  ) ctrl (
      .clk(clk),
      .resetn(~reset),
      .warm_reset(warm_reset),
      .nce(1'b0),
      .refresh_allowed(refresh_allowed),
      .busy(busy),
      .sdram_size(sdram_size),

      .valid0(mem0_valid), .ready0(mem0_ready), .wr0(mem0_write), .addr0(mem0_addr),
      .din0(mem0_din), .din0_hi(mem0_din_hi), .gath0(mem0_gath), .gath0_extra(mem0_gath_extra),
      .dout0(mem0_dout), .resp_valid0(mem0_resp_valid), .be0(mem0_be),
      .burst_cnt0(mem0_burst), .burst_done0(),

      .valid1(mem1_valid), .ready1(mem1_ready), .wr1(1'b0), .addr1(mem1_addr),
      .din1(32'd0), .dout1(mem1_dout), .resp_valid1(mem1_resp_valid), .be1(4'hF),
      .burst_cnt1(mem1_burst), .burst_done1(),

      .valid2(mem2_valid), .ready2(mem2_ready), .wr2(mem2_write), .addr2(mem2_addr),
      .din2(mem2_din), .dout2(mem2_dout), .resp_valid2(mem2_resp_valid), .be2(mem2_be),
      .burst_cnt2(4'd1), .burst_done2(),

      .valid3(mem3_valid), .ready3(mem3_ready), .wr3(1'b0), .addr3(mem3_addr),
      .din3(32'd0), .dout3(mem3_dout), .resp_valid3(mem3_resp_valid), .be3(4'hF),
      .burst_cnt3(mem3_burst), .burst_done3(),

      .SDRAM_DQ(sdram_dq), .SDRAM_A(sdram_a), .SDRAM_DQM(sdram_dqm), .SDRAM_BA(sdram_ba),
      .SDRAM_nWE(sdram_nwe), .SDRAM_nRAS(sdram_nras), .SDRAM_nCAS(sdram_ncas),
      .SDRAM_nCS(sdram_ncs), .SDRAM_CKE(sdram_cke)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // synthesis translate_off
  initial begin
    if (sdram_pkg::GENT_W != 63)
      $fatal(1, "sdram_backend: sdram_pkg::GENT_W=%0d, expected 63", sdram_pkg::GENT_W);
    if (sdram_pkg::GATH_EXTRA_W != 441)
      $fatal(1, "sdram_backend: sdram_pkg::GATH_EXTRA_W=%0d, expected 441", sdram_pkg::GATH_EXTRA_W);
  end
  localparam integer REQ_PAYLOAD_W = 1 + sdram_pkg::GENT_AW + 32 + 32 + 1 + sdram_pkg::GATH_EXTRA_W + 4 + 4;
  wire [3:0] req_valid = {mem3_valid, mem2_valid, mem1_valid, mem0_valid};
  wire [3:0] req_ready = {mem3_ready, mem2_ready, mem1_ready, mem0_ready};
  reg [sdram_pkg::GATH_EXTRA_W-1:0] gath0_extra_used;
  always @* begin : gath0_used
    integer gj;
    gath0_extra_used = {sdram_pkg::GATH_EXTRA_W{1'b0}};
    for (gj = 1; gj < GATHER_K; gj = gj + 1)
      if (mem0_gath && (4'(gj) < ((mem0_burst == 4'd0) ? 4'd1 : mem0_burst)))
        gath0_extra_used[(gj-1)*sdram_pkg::GENT_W +: sdram_pkg::GENT_W] =
            mem0_gath_extra[(gj-1)*sdram_pkg::GENT_W +: sdram_pkg::GENT_W];
  end
  wire [31:0] din0_hi_used = (mem0_write && !mem0_gath && (mem0_burst == 4'd2)) ? mem0_din_hi : 32'd0;
  wire [3:0][REQ_PAYLOAD_W-1:0] req_payload = {
      {1'b0,       mem3_addr, 32'd0,    32'd0,        1'b0,      {sdram_pkg::GATH_EXTRA_W{1'b0}}, 4'hF,    mem3_burst},
      {mem2_write, mem2_addr, mem2_din, 32'd0,        1'b0,      {sdram_pkg::GATH_EXTRA_W{1'b0}}, mem2_be, 4'd1},
      {1'b0,       mem1_addr, 32'd0,    32'd0,        1'b0,      {sdram_pkg::GATH_EXTRA_W{1'b0}}, 4'hF,    mem1_burst},
      {mem0_write, mem0_addr, mem0_din, din0_hi_used, mem0_gath, gath0_extra_used,               mem0_be, mem0_burst}};
  reg [3:0]                    waiting;
  reg [3:0][REQ_PAYLOAD_W-1:0] held_payload;
  always @(posedge clk) begin
    if (reset || warm_reset) begin
      waiting      <= 4'b0000;
      held_payload <= '0;
    end else begin
      for (int p = 0; p < 4; p = p + 1) begin
        if (waiting[p] && !req_ready[p]) begin
          if (!req_valid[p])
            $fatal(1, "sdram_backend: port %0d dropped valid before its ready - the controller has no launched copy of the request in the same-clock build", p);
          if (req_payload[p] !== held_payload[p])
            $fatal(1, "sdram_backend: port %0d moved its request payload under a held valid - the controller samples it on the cycle it takes the request", p);
        end
        waiting[p] <= req_valid[p] && !req_ready[p];
        if (req_valid[p] && !waiting[p]) held_payload[p] <= req_payload[p];
      end
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
