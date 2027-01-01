// Streams the YM2608 ADPCM-A rhythm image from the ROM pack into RHYTHM_ROM's write port.
//
// WARNING — INTENTIONAL DOWNLOAD-DURING-RESET PASS-THROUGH:
//   `we` is intentionally NOT gated by `reset`, and active `write` cycles still update `waddr`/`wdata` while
//   `reset` is asserted. The host streams the firmware pack (including OPNA_ADPCM.ROM) while holding the core
//   in `reset`; gating `we` on `reset` leaves the rhythm ROM zero-filled, turning every drum into a loud sawtooth.
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain; active-high synchronous `reset` clears `waddr`/`wdata` only
//    on idle cycles (`!write`) and intentionally passes through `we`/`waddr`/`wdata` during active downloads.
// 2. Handshakes:
//    - `ioctl_*` slave (`ioctl_download`, `ioctl_index[15:0]`, `ioctl_wr`, `ioctl_addr[26:0]`,
//      `ioctl_dout[15:0]`): passive snoop of the 16-bit halfword stream with no wait/backpressure output
//      (accepts up to one halfword per `clk`).
//    - RAM write master (`we`, `waddr[11:0]`, `wdata[15:0]`): 1-cycle registered active-high write strobe,
//      halfword address, and 16-bit write data.
// 3. Latency / mode asymmetry:
//    - 1-cycle registered pipeline from `ioctl_wr` (when `ioctl_download && ioctl_index == IOCTL_INDEX` and
//      `ioctl_addr` lies in `[RHYTHM_PACK_OFFSET, RHYTHM_PACK_OFFSET + RHYTHM_BYTES)`) to `we`/`waddr`/`wdata`.
//    - Out-of-region addresses or non-matching `ioctl_index` emit `we = 1'b0`.
// 4. Packing / valid ranges:
//    - `RHYTHM_BYTES`: even byte size in `2..8192` (fits 12-bit halfword `waddr[11:0]`), elaboration-guarded.
//    - `RHYTHM_PACK_OFFSET`: even byte offset with `RHYTHM_PACK_OFFSET + RHYTHM_BYTES <= 27-bit space`
//      (`0x0800_0000`), elaboration-guarded.
//    - `ioctl_addr[0]` must be `0` on in-region writes (sim-asserted `$fatal`).

`timescale 1ns / 1ps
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

  generate
    if ((RHYTHM_BYTES < 2) || (RHYTHM_BYTES > 8192) || RHYTHM_BYTES[0] || RHYTHM_PACK_OFFSET[0] ||
        (({5'd0, RHYTHM_PACK_OFFSET} + RHYTHM_BYTES[31:0]) > 32'h0800_0000)) begin : g_bad_region
      pc9821_rhythm_loader_invalid_region bad_region ();
    end
  endgenerate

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

  // synthesis translate_off
  always @(posedge clk) begin
    if (write && ioctl_addr[0])
      $fatal(1, "pc9821_rhythm_loader: unaligned odd ioctl_addr %07h", ioctl_addr);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
