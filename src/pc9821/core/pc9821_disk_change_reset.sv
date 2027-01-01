// Which image mounts reset the machine: a hard disk (HDD1/HDD2) or IDE bank-1 switch does;
// a floppy or CD does not (hot-swappable; NP2kai diskimage/fddfile.c:94 `BOOL fdd_diskready(REG8 drv)`).
// The IDE BIOS looks for its drives only at POST (BANK3@0x0789-0x07B7). Not modelled: the media-change
// interrupt of port 0x94 (NP2kai io/fdc.c:1111 `fdc.int_stat[i] = FDCRLT_AI | i`).
//
// Port contract:
// - Clock / reset: single `clk` domain; active-high synchronous cold-only `reset` MUST NOT
//   be driven by `reset_out` (so `hdd_quiet` and `taken` survive the triggered machine reset).
//   On the first clock after `reset` deasserts (`!armed`), `img_mounted[0]`, `hdd1_mounted`,
//   and `ide_bank1_hdd` levels are absorbed into edge-detector history without asserting
//   `reset_req` or `hdd_quiet` (preventing false reset-edge triggers on `ide_bank1_hdd` or
//   already-mounted drives).
// - Handshake: edge-detected swap events (`img_mounted[0]` rising, `hdd1_mounted` rising while
//   `ide_bank1_hdd`, or `ide_bank1_hdd` toggle), qualified by `pack_loaded && armed`;
//   combinational 1-cycle `reset_req` output; registered `hdd_quiet[1:0]` levels latched on
//   swap and held until `reset_go` acknowledges the reset and `reset_out` then deasserts.
// - Latency / mode asymmetry: `reset_req` is combinational (0-cycle from edge to pulse);
//   `hdd_quiet` asserts on the next `clk` edge (1-cycle) and clears 1 cycle after
//   `taken && !reset_out`. R3/R4: a new `swap` wins over `release_now`, and coincident
//   `swap && reset_go` marks the new swap `taken` while a new `swap` without `reset_go`
//   clears stale `taken`.
// - Packing / valid ranges: `img_mounted[1:0]` bit 0 = HDD0 (triggers reset), bit 1 =
//   hot-swappable floppy slot (intentionally unused); `hdd_quiet[0]` = HDD0 quiet mask,
//   `hdd_quiet[1]` = HDD1 / bank-1 quiet mask; all other ports 1-bit active-high.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_disk_change_reset (
    input  wire       clk,
    input  wire       reset,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [1:0] img_mounted,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire       pack_loaded,
    input  wire       hdd1_mounted,
    input  wire       ide_bank1_hdd,
    input  wire       reset_go,
    input  wire       reset_out,
    output wire       reset_req,
    output wire [1:0] hdd_quiet
);

  reg hdd_mounted_d, hdd1_mounted_d, ide_bank1_hdd_d, armed;

  always @(posedge clk) begin
    if (reset) begin
      hdd_mounted_d   <= 1'b0;
      hdd1_mounted_d  <= 1'b0;
      ide_bank1_hdd_d <= 1'b0;
      armed           <= 1'b0;
    end else begin
      hdd_mounted_d   <= img_mounted[0];
      hdd1_mounted_d  <= hdd1_mounted;
      ide_bank1_hdd_d <= ide_bank1_hdd;
      armed           <= 1'b1;
    end
  end

  assign reset_req = ((img_mounted[0] & ~hdd_mounted_d) |
                      (hdd1_mounted & ~hdd1_mounted_d & ide_bank1_hdd) |
                      (ide_bank1_hdd ^ ide_bank1_hdd_d)) & pack_loaded & armed;

  wire [1:0] swap = {(hdd1_mounted & ~hdd1_mounted_d & ide_bank1_hdd) |
                     (ide_bank1_hdd ^ ide_bank1_hdd_d),
                     img_mounted[0] & ~hdd_mounted_d} &
                    {2{pack_loaded & armed}};

  // R3/R4: `swap` wins over `release_now` in `quiet_nx`, and when `swap` and `reset_go` fire on
  // the same cycle `taken_nx` latches taken=1 for the newly issued swap while clearing stale
  // `taken` when a new `swap` arrives without `reset_go`.
  reg  [1:0] quiet, taken;
  wire [1:0] release_now = quiet & taken & {2{~reset_out}};
  wire [1:0] quiet_nx    = swap | (quiet & ~release_now);
  wire [1:0] taken_nx    = quiet_nx & ({2{reset_go}} | (taken & ~swap));

  always @(posedge clk) begin
    if (reset) begin
      quiet <= 2'b00;
      taken <= 2'b00;
    end else begin
      quiet <= quiet_nx;
      taken <= taken_nx;
    end
  end

  assign hdd_quiet = quiet;

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && !armed && pack_loaded && img_mounted[0]) begin
      if (reset_req)
        $fatal(1, "pc9821_disk_change_reset: reset_req asserted while !armed");
      $display("pc9821_disk_change_reset: absorbed img_mounted[0] on first cycle after reset deasserts (!armed)");
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
