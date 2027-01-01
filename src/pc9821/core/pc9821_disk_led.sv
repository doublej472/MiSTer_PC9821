// Access lamps, held 50 ms after a data transfer as ao486 does (ao486.sv `counter <= 4500000`): LED_DISK for every
// drive, LED_USER for the floppy. LED_USER shares its pin with the VGA DAC clock (sys_top.v `assign LED_USER  =
// VGA_TX_CLK;`).
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain (`SYS_CLOCK_HZ >= 1000`, default `0` rejected at elaboration);
//    active-high synchronous `reset` extinguishes `led_disk` and `led_fdd` (`disk_ctr`/`fdd_ctr` are
//    free-running and ignored while dark).
// 2. Handshakes: none — `ata_xfer`, `cd_xfer`, and `fdc_x_st[2:0]` are synchronous activity inputs sampled
//    every `clk`.
// 3. Latency / mode asymmetry:
//    - `led_disk` and `led_fdd` are 1-cycle registered active-high outputs held lit for
//      `HOLD = (SYS_CLOCK_HZ / 1000) * HOLD_MS` cycles after the last active sample.
//    - `ata_xfer` and `cd_xfer` are active-high retriggering indicators driving `led_disk` only; non-zero
//      `fdc_x_st` retriggers both `led_disk` and `led_fdd`.
// 4. Packing / valid ranges:
//    - `fdc_x_st[2:0]`: `3'd0` = idle, `3'd1..3'd7` = active floppy transfer.
//    - Elaboration guard enforces `SYS_CLOCK_HZ >= 1000`, `HOLD_MS >= 1`, and `HOLD < (1 << 30)` (prevents
//      `W = 0` / `[-1:0]` vector ranges and 32-bit `1 << W` overflow).

`timescale 1ns / 1ps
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

  localparam [63:0] HOLD_64 = (64'(SYS_CLOCK_HZ) / 64'd1000) * 64'(HOLD_MS);
  localparam bit    BAD_HOLD = (SYS_CLOCK_HZ < 1000) || (HOLD_MS < 1) || (HOLD_64 >= 64'h4000_0000);
  generate if (BAD_HOLD) begin : g_bad_hold
    pc9821_disk_led_invalid_sys_clock_or_hold_ms bad_hold ();
  end endgenerate
  localparam integer HOLD  = BAD_HOLD ? 1 : ((SYS_CLOCK_HZ / 1000) * HOLD_MS);
  localparam integer W     = $clog2(HOLD + 1);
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
