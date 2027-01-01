// EGC register bank for PC-9821 I/O ports 0x04A0..0x04AF (NP2kai io/egc.c:24-125).
//
// Port-group contract:
// 1. Clock/reset: single clock `clk`, active-high synchronous `reset`. Reset values match NP2kai `egc_reset()`
//    (`access=0xFFF0`, `fgbg=0x00FF`, `ope=0x0000`, `fg=0x0000`, `mask=0xFFFF`, `bg=0x0000`, `sft=0x0000`,
//    `leng=0x000F`).
// 2. Handshake:
//    - `we`: 1-cycle write commit pulse for byte offset `addr[3:0]` (`0x0..0xF` -> `0x04A0..0x04AF`).
//    - `egc_gate`: held level sampled on `we` (all writes are ignored when `egc_gate == 0`) and on every
//      cycle while a deferred `0x4AE` arm is pending.
//    - `hi_follows`: held level sampled on `we && egc_gate && (addr == 4'hE)` indicating a 16-bit write
//      whose `0x4AF` high byte follows in the same bus access.
//    - `access_done`: 1-cycle pulse signaling end of the enclosing I/O access.
//    - `egc_shift_we`: registered 1-cycle pulse re-arming the EGC shifter.
//    - `egc_*`: registered level outputs holding the current EGC register state.
// 3. Latency, Mode Asymmetry & Gating:
//    - Register outputs (`egc_*`) commit 1 `clk` after `we && egc_gate`.
//    - `egc_shift_we` commits 1 `clk` after `we && egc_gate` on `0x4AE` when `hi_follows == 0`, or is
//      deferred (`arm_wait_q`) until the following `0x4AF` lane arrives (`we && addr == 4'hF`, whether
//      gated or not) or `egc_gate` drops (`!egc_gate`), emitting 1 `clk` later (2+ `clk` after `0x4AE`)
//      so a 16-bit word write to `0x4AE` sets all 16 length bits before arming. Standalone byte writes
//      to `0x4AC`, `0x4AD`, or `0x4AF` never emit `egc_shift_we` (`docs/probes/KIT15-XE10-SHRA2.TXT`,
//      `docs/probes/LNX-XE10-EGC4AE.TXT`).
//    - `0x04A6..0x04A7` (`egc_fg`) and `0x04AA..0x04AB` (`egc_bg`) accept writes only when `egc_fgbg[14:13] != 2'b00`.
//    - `0x04A8..0x04A9` (`egc_mask`) accepts writes only when `egc_fgbg[14:13] == 2'b00`.
//    - R3/R7 invariant: `arm_wait_q` set (`0x4AE` with `hi_follows == 1`) wins over clear (`arm_release || access_done`).
//      If `egc_gate` stays high and `access_done` arrives without the promised `0x4AF` lane (`arm_wait_q && !arm_release`),
//      simulation triggers `$fatal` (R7).
// 4. Packing / valid ranges: even `addr` writes low byte `[7:0]`, odd `addr` writes high byte `[15:8]`; all
//    16 offsets `0..15` are handled.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_iobus_egc_regs (
    input  wire        clk,
    input  wire        reset,
    input  wire        egc_gate,
    input  wire        we,
    input  wire [3:0]  addr,
    input  wire [7:0]  wdata,
    input  wire        hi_follows,
    input  wire        access_done,
    output wire [15:0] egc_access,
    output wire [15:0] egc_fgbg,
    output wire [15:0] egc_ope,
    output wire [15:0] egc_fg,
    output wire [15:0] egc_mask,
    output wire [15:0] egc_bg,
    output wire [15:0] egc_sft,
    output wire [15:0] egc_leng,
    output wire        egc_shift_we
);
  reg [15:0] access_q;
  reg [15:0] fgbg_q;
  reg [15:0] ope_q;
  reg [15:0] fg_q;
  reg [15:0] mask_q;
  reg [15:0] bg_q;
  reg [15:0] sft_q;
  reg [15:0] leng_q;
  reg        shift_we_q;
  // A 0x4AE lane whose 0x4AF lane follows in the same access: the arm waits for the high byte.
  reg        arm_wait_q;

  wire wr_ok       = we && egc_gate;
  wire arm_set     = wr_ok && (addr == 4'hE) && hi_follows;
  wire arm_immed   = wr_ok && (addr == 4'hE) && !hi_follows;
  // Release a pending 0x4AE arm when the 0x4AF lane arrives (whether gated or not) or when
  // egc_gate drops mid-access, so the committed 0x4AE arm is delivered once and never leaks
  // into a later standalone 0x4AF write. Also clear on access_done as a synthesis fail-safe.
  wire arm_release = arm_wait_q && ((we && (addr == 4'hF)) || !egc_gate);
  wire arm_clear   = arm_release || access_done;
  // R2/R3: single next-state expression with named set-wins rule.
  wire arm_wait_nx = (arm_wait_q && !arm_clear) || arm_set;
  wire shift_we_nx = arm_immed || arm_release;

  always @(posedge clk) begin
    if (reset) begin
      // NP2kai egc_reset(), io/egc.c:118-125.
      access_q   <= 16'hFFF0;
      fgbg_q     <= 16'h00FF;
      ope_q      <= 16'h0000;
      fg_q       <= 16'h0000;
      mask_q     <= 16'hFFFF;
      bg_q       <= 16'h0000;
      sft_q      <= 16'h0000;
      leng_q     <= 16'h000F;
      shift_we_q <= 1'b0;
      arm_wait_q <= 1'b0;
    end else begin
      // Mid-run, only a 0x4AE write re-arms the shifter; 0x4AC, 0x4AD and 0x4AF do not, and a new shift takes
      // effect (docs/probes/KIT15-XE10-SHRA2.TXT:49, :51, :57). A word write sets all sixteen length bits
      // before the arm (NP2kai io/iocore.c:721, io/egc.c:184-185).
      shift_we_q <= shift_we_nx;
      arm_wait_q <= arm_wait_nx;
      if (wr_ok) begin
        case (addr)
          4'h0: access_q[7:0]  <= wdata;
          4'h1: access_q[15:8] <= wdata;
          4'h2: fgbg_q[7:0]    <= wdata;
          4'h3: fgbg_q[15:8]   <= wdata;
          4'h4: ope_q[7:0]     <= wdata;
          4'h5: ope_q[15:8]    <= wdata;
          // Written only with the EGC on, and the mask only while 0x4A2 bits 13-14 are 0 (NP2kai egc_o4a0).
          4'h6: if (fgbg_q[14:13] != 2'b00) fg_q[7:0]    <= wdata;
          4'h7: if (fgbg_q[14:13] != 2'b00) fg_q[15:8]   <= wdata;
          4'h8: if (fgbg_q[14:13] == 2'b00) mask_q[7:0]  <= wdata;
          4'h9: if (fgbg_q[14:13] == 2'b00) mask_q[15:8] <= wdata;
          4'hA: if (fgbg_q[14:13] != 2'b00) bg_q[7:0]    <= wdata;
          4'hB: if (fgbg_q[14:13] != 2'b00) bg_q[15:8]   <= wdata;
          4'hC: sft_q[7:0]     <= wdata;
          4'hD: sft_q[15:8]    <= wdata;
          4'hE: leng_q[7:0]    <= wdata;
          4'hF: leng_q[15:8]   <= wdata;
        endcase
      end
    end
  end

  assign egc_access   = access_q;
  assign egc_fgbg     = fgbg_q;
  assign egc_ope      = ope_q;
  assign egc_fg       = fg_q;
  assign egc_mask     = mask_q;
  assign egc_bg       = bg_q;
  assign egc_sft      = sft_q;
  assign egc_leng     = leng_q;
  assign egc_shift_we = shift_we_q;

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && access_done && arm_wait_q && !arm_release)
      $fatal(1, "pc9821_iobus_egc_regs: a 0x4AE arm waited for a 0x4AF lane that never came - the arm is lost (R7)");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
