// Access lamps: LED_DISK (every drive's data transfers) and LED_USER (floppy only), held HOLD_MS after activity.
// As ao486: lamps follow data transfers only (ao486.sv `led hdd_led(clk_sys, |mgmt_req[5:0], LED_DISK[0]);`, 50 ms `counter <= 4500000`).
// LED_USER shares the I/O board pin with the VGA DAC clock (sys_top.v `assign LED_USER  = VGA_TX_CLK;`).

`default_nettype none

module pc9821_disk_led #(
    parameter integer CLK_HZ  = 50_000_000,
    parameter integer HOLD_MS = 50
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       ata_xfer,
    input  wire       cd_xfer,
    input  wire [2:0] fdc_x_st,
    output wire       led_disk,
    output wire       led_fdd
);

  localparam integer HOLD = (CLK_HZ / 1000) * HOLD_MS;
  localparam integer W    = $clog2(HOLD + 1);
  localparam [W-1:0] HOLD_W = W'(HOLD);

  wire fdd_xfer  = (fdc_x_st != 3'd0);
  wire disk_xfer = ata_xfer | cd_xfer | fdd_xfer;

  reg [W-1:0] disk_hold, fdd_hold;
  reg         disk_lit, fdd_lit;
  assign led_disk = disk_lit;
  assign led_fdd  = fdd_lit;

  always @(posedge clk) begin
    if (reset) begin
      disk_hold <= '0; disk_lit <= 1'b0;
      fdd_hold  <= '0; fdd_lit  <= 1'b0;
    end else begin
      disk_hold <= disk_xfer ? HOLD_W : (disk_hold != '0) ? disk_hold - 1'b1 : '0;
      disk_lit  <= disk_xfer | (disk_hold != '0);
      fdd_hold  <= fdd_xfer ? HOLD_W : (fdd_hold != '0) ? fdd_hold - 1'b1 : '0;
      fdd_lit   <= fdd_xfer | (fdd_hold != '0);
    end
  end

endmodule

`default_nettype wire
