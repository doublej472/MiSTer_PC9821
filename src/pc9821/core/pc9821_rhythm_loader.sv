// Streams the YM2608 ADPCM-A rhythm image from the ROM pack into RHYTHM_ROM's write port.

`default_nettype none

module pc9821_rhythm_loader #(
    parameter [15:0] IOCTL_INDEX = 16'd0,
    parameter [26:0] RHYTHM_PACK_OFFSET = 27'h0049000,
    parameter integer RHYTHM_BYTES = 8192
) (
    input wire clk,
    input wire reset,

    input wire        ioctl_download,
    input wire [15:0] ioctl_index,
    input wire        ioctl_wr,
    input wire [26:0] ioctl_addr,
    input wire [15:0] ioctl_dout,

    output reg         we,
    output reg  [11:0] waddr,
    output reg  [15:0] wdata
);

  wire selected = ioctl_download && (ioctl_index == IOCTL_INDEX);

  wire [26:0] offset   = ioctl_addr - RHYTHM_PACK_OFFSET;
  wire        in_region = selected && (ioctl_addr >= RHYTHM_PACK_OFFSET) &&
                          (offset < RHYTHM_BYTES[26:0]);
  wire        write     = ioctl_wr && in_region;

  always @(posedge clk) begin
    we <= write;
    if (reset && !write) begin
      waddr <= 12'd0;
      wdata <= 16'd0;
    end else begin
      waddr <= offset[12:1];
      wdata <= ioctl_dout;
    end
  end

endmodule

`default_nettype wire
