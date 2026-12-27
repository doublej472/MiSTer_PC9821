// Access lamps, held 50 ms after a data transfer as ao486 does (ao486.sv `counter <= 4500000`): LED_DISK for every
// drive, LED_USER for the floppy. LED_USER shares its pin with the VGA DAC clock (sys_top.v `assign LED_USER  =
// VGA_TX_CLK;`).

`default_nettype none

module pc9821_disk_led #(
    parameter integer SYS_CLOCK_HZ  = 0,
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

  localparam integer HOLD = (SYS_CLOCK_HZ / 1000) * HOLD_MS;
  localparam integer W    = $clog2(HOLD + 1);
  // Counts up from here and carries out HOLD clocks after the load; a lamp that is off ignores its counter.
  localparam [W-1:0] START = W'((1 << W) - 1 - HOLD);

  wire fdd_xfer  = (fdc_x_st != 3'd0);
  wire disk_xfer = ata_xfer | cd_xfer | fdd_xfer;

  reg [W-1:0] disk_ctr, fdd_ctr;
  reg         disk_lit, fdd_lit;
  assign led_disk = disk_lit;
  assign led_fdd  = fdd_lit;
  wire [W:0] disk_next = {1'b0, disk_xfer ? START : disk_ctr} + {{W{1'b0}}, !disk_xfer};
  wire [W:0] fdd_next  = {1'b0, fdd_xfer ? START : fdd_ctr} + {{W{1'b0}}, !fdd_xfer};

  always @(posedge clk) begin
    disk_ctr <= disk_next[W-1:0];
    fdd_ctr  <= fdd_next[W-1:0];
    if (reset) begin
      disk_lit <= 1'b0;
      fdd_lit  <= 1'b0;
    end else begin
      disk_lit <= disk_xfer | (disk_lit & !disk_next[W]);
      fdd_lit  <= fdd_xfer | (fdd_lit & !fdd_next[W]);
    end
  end

endmodule

`default_nettype wire
