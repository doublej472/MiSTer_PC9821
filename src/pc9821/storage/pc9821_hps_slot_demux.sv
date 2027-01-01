// Routes shared host SD buffer stream words exclusively to the acknowledged image group (disks vs CD),
// matching sys/hps_io.sv:362 (`sd_ack <= disk[VD:0];`).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Purely combinational (no clock or reset ports).
//    - Clock-domain & delta-safety assumption: `sd_buff_*`, `disk_ack`, and `cd_ack` are synchronous to a
//      single clock domain and `disk_ack`/`cd_ack` come from registered at-most-one-hot acknowledge outputs
//      that update atomically (or return to `0` between transfers), so they never overlap even transiently on
//      simulation delta cycles. Enforced by a level-sensitive sim-only `$fatal`.
//    - `ZERO_DATA` (default `0`): `0` passes `sd_buff_addr`/`sd_buff_dout` unmodified to both groups (only
//      `*_buff_wr` is gated); non-zero AND-masks inactive group's `*_buff_addr` and `*_buff_dout` to `0`.
// 2. Handshake:
//    - Stateless combinational demultiplexer: `disk_buff_wr = sd_buff_wr && disk_ack`,
//      `cd_buff_wr = sd_buff_wr && cd_ack`.
//    - `disk_ack` and `cd_ack` must be mutually exclusive (`!(disk_ack && cd_ack)`, sim-only `$fatal`).
// 3. Latency & Mode Asymmetry:
//    - 0-cycle combinational routing; symmetric between `disk_*` and `cd_*`.
// 4. Packing & Valid Ranges:
//    - `sd_buff_addr[12:0]` (13-bit word index) and `sd_buff_dout[15:0]` (16-bit word) pass unchanged to the
//      acknowledged group (and are zeroed on the unacknowledged group when `ZERO_DATA != 0`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_hps_slot_demux #(
    parameter ZERO_DATA = 0
) (
    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,

    input  wire        disk_ack,
    input  wire        cd_ack,

    output wire        disk_buff_wr,
    output wire [12:0] disk_buff_addr,
    output wire [15:0] disk_buff_dout,
    output wire        cd_buff_wr,
    output wire [12:0] cd_buff_addr,
    output wire [15:0] cd_buff_dout
);

  assign disk_buff_wr   = sd_buff_wr && disk_ack;
  assign cd_buff_wr     = sd_buff_wr && cd_ack;
  assign disk_buff_addr = ZERO_DATA ? (sd_buff_addr & {13{disk_ack}}) : sd_buff_addr;
  assign cd_buff_addr   = ZERO_DATA ? (sd_buff_addr & {13{cd_ack}})   : sd_buff_addr;
  assign disk_buff_dout = ZERO_DATA ? (sd_buff_dout & {16{disk_ack}}) : sd_buff_dout;
  assign cd_buff_dout   = ZERO_DATA ? (sd_buff_dout & {16{cd_ack}})   : sd_buff_dout;

  // synthesis translate_off
  // Host acknowledges at most one slot at a time (sys/hps_io.sv:362 `sd_ack <= disk[VD:0];`, registered
  // one-hot-or-zero in one clock domain), so disk_ack and cd_ack never overlap even on simulation deltas.
  always @(disk_ack or cd_ack)
    if (disk_ack === 1'b1 && cd_ack === 1'b1)
      $fatal(1, "pc9821_hps_slot_demux %m: disk_ack and cd_ack both high");
  // synthesis translate_on

endmodule

`default_nettype wire
