// Which image-slot mounts request a platform reset: HDD slots and the IDE bank 1 field do, the floppy does not.
// A floppy swap resets nothing in NP2kai: its media test is live (`fdd_diskready`, diskimage/fddfile.c:94-100) and a mount swaps the handle in place.
// NP2kai raises a media-change interrupt from the DOR (0x94) write when chgreg bit 2 is set (io/fdc.c:1106-1118); not modelled.
// The IDE BIOS probes its drives at POST (Xe10 IDE ROM IDENTIFY loop, BANK3@0x0789-0x07B7).
`default_nettype none

module pc9821_disk_change_reset (
    input  wire       clk,
    input  wire       reset_async,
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

  always @(posedge clk or posedge reset_async) begin
    if (reset_async) begin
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

  wire [1:0] swap = {hdd1_mounted & ~hdd1_mounted_d, img_mounted[0] & ~hdd_mounted_d} &
                    {2{pack_loaded & armed}};

  reg  [1:0] quiet, taken;
  wire [1:0] release_now = quiet & taken & {2{~reset_out}};
  wire [1:0] quiet_nx    = swap | (quiet & ~release_now);
  wire [1:0] taken_nx    = quiet_nx & ({2{reset_go}} | (taken & ~swap));

  always @(posedge clk or posedge reset_async) begin
    if (reset_async) begin
      quiet <= 2'b00;
      taken <= 2'b00;
    end else begin
      quiet <= quiet_nx;
      taken <= taken_nx;
    end
  end

  assign hdd_quiet = quiet;

endmodule

`default_nettype wire
