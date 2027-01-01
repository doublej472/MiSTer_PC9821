// Battery-backed RTC host-load policy for the uPD4990A calendar clock.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain.
//    - `cal_rst` is the calendar's warm-reset condition (`reset || !cpu_run`); internal battery-backed
//      latches (`rtc_set`, `rtc_guest`, `rtc_guest_set`, `rtc_upd_q`) NEVER reset on `cal_rst` and
//      power up to `0` via internal initializers.
// 2. Host RTC Inputs (`rtc[55:0]`, `rtc_upd`):
//    - `rtc[39:32]` (BCD month) and `rtc[31:24]` (BCD day) must both be non-zero for a host date
//      to be treated as valid (`rtc_date_valid`).
//    - `rtc_upd` is toggle-coded by the host: any edge (`rtc_upd ^ rtc_upd_q`) signals a new update.
// 3. Guest Write Feedback (`cal_timeset`):
//    - Active-high 1-cycle pulse asserted when the guest issues `CMD_TIMESET`; once observed,
//      `rtc_guest_set` latches permanently across warm resets so host updates never overwrite a
//      guest-programmed clock.
// 4. Load Strobe Output (`rtc_load`):
//    - Combinational 1-cycle load pulse asserted when a valid host date arrives before the guest
//      has run, on the first non-reset cycle with a valid date before any load/timeset, or on the
//      first late valid host update after `cpu_run` if neither load nor guest `CMD_TIMESET` occurred.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_rtc_load (
    input  wire        clk,
    input  wire        cal_rst,
    /* verilator lint_off UNUSEDSIGNAL */ // only BCD month [39:32] and day [31:24] determine date validity
    input  wire [55:0] rtc,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        rtc_upd,
    input  wire        cal_timeset,

    output wire        rtc_load
);

  wire rtc_date_valid = (rtc[31:24] != 8'h00) && (rtc[39:32] != 8'h00);

  /* verilator lint_off PROCASSINIT */ // battery-backed state intentionally survives warm resets
  reg rtc_upd_q     = 1'b0;
  reg rtc_set       = 1'b0;
  reg rtc_guest     = 1'b0;
  reg rtc_guest_set = 1'b0;
  /* verilator lint_on PROCASSINIT */

  wire rtc_upd_edge = rtc_upd ^ rtc_upd_q;

  assign rtc_load = (rtc_upd_edge && rtc_date_valid && (!rtc_guest || (!rtc_set && !rtc_guest_set))) ||
                    (!cal_rst && !rtc_set && !rtc_guest_set && rtc_date_valid);

  always @(posedge clk) begin
    rtc_upd_q <= rtc_upd;
    if (rtc_load)    rtc_set       <= 1'b1;
    if (!cal_rst)    rtc_guest     <= 1'b1;
    if (cal_timeset) rtc_guest_set <= 1'b1;
  end

endmodule

`default_nettype wire
