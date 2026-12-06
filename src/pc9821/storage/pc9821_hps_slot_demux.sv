// Qualifies hps_io's shared sd_buff_wr/addr/dout by each group's own sd_ack
// (sys/hps_io.sv:362 `sd_ack <= disk[VD:0];`), so one slot's words never reach another group. Groups: disk (hdd, fdd0, fdd1) and CD.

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

endmodule

`default_nettype wire
