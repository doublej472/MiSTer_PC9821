`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DISK_CHANGE_RESET: The image slot a mount lands in decides whether the core asks for a platform reset: a mount on hps_io slot 0 (the ATA/HDD image) while the firmware pack is loaded raises reset_req for exactly ONE cycle, a mount on slot 1 (the FDC0 floppy, the OSD's S1,D?8?8D?D?XDF,Mount FDD1 entry) raises nothing at all however long it is held, and a mount on either slot before the pack is loaded raises nothing either (the boot mount is excluded by ordering, since the MGL lists the image before the pack) - so changing a floppy cannot re-POST the machine, which is the rule and a FAIL-FIRST scoping proof against the reset wire that ORed both slots; a held mount level raises nothing on every new clock (the request is the rising edge) and a second separate mount pulses again; a level held across reset_async (a mount in flight, or the IDE bank 1 field at HDD2) raises nothing at the release, since the first clock after it only samples the history, and the first change after it still resets once - FAIL-FIRST against the module whose cleared history read that level as an edge; a mount or eject on slot 3 (the second hard disk) raises nothing while the field puts the CD-ROM on bank 1, where that image is invisible to the guest - FAIL-FIRST against the unqualified slot-3 term - and with the field at HDD2 it resets exactly as slot 0's does (one cycle with the pack loaded, none before it); and every change of the OSD's IDE bank 1 field, in either direction, resets (one cycle each with the pack loaded, none before it).
// ==== DUT ====

module tb_pc9821_disk_change_reset;

  reg clk = 0;
  always #5 clk = ~clk;

  reg        reset_async = 1;
  reg [1:0]  img_mounted = 2'b00;
  reg        pack_loaded = 1'b0;
  reg        hdd1_mounted = 1'b0;
  reg        bank1_hdd = 1'b0;
  reg        reset_go = 1'b0;
  reg        reset_out = 1'b0;
  wire       reset_req;
  wire [1:0] hdd_quiet;

  pc9821_disk_change_reset dut (
      .clk(clk),
      .reset(reset_async),
      .img_mounted(img_mounted),
      .pack_loaded(pack_loaded),
      .hdd1_mounted(hdd1_mounted),
      .ide_bank1_hdd(bank1_hdd),
      .reset_go(reset_go),
      .reset_out(reset_out),
      .reset_req(reset_req),
      .hdd_quiet(hdd_quiet)
  );

  integer fails = 0;

  reg        counting = 1'b0;
  integer    pulses = 0;
  always @(posedge clk) if (counting && reset_req) pulses = pulses + 1;

  integer k;

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_DISK_CHANGE_RESET: watchdog timeout (no verdict reached)");
  end

  task automatic check(input ok, input [8*64-1:0] what);
    begin
      if (!ok) begin
        $display("  FAIL: %0s", what);
        fails = fails + 1;
      end
    end
  endtask

  task automatic mount_slot(input integer slot, input integer cycles, output integer highs);
    begin
      @(negedge clk);
      pulses   = 0;
      counting = 1'b1;
      img_mounted[slot] = 1'b1;
      for (k = 0; k < cycles; k = k + 1) @(negedge clk);
      img_mounted[slot] = 1'b0;
      for (k = 0; k < 4; k = k + 1) @(negedge clk);
      counting = 1'b0;
      highs = pulses;
    end
  endtask

  integer highs;

  // ==== CHECKS ====
  initial begin
    reset_async = 1;
    repeat (6) @(negedge clk);
    reset_async = 0;
    repeat (2) @(negedge clk);

    mount_slot(0, 4, highs);
    check(highs == 0, "C1 an HDD mount before the pack is loaded raises no reset");
    @(negedge clk); pulses = 0; counting = 1'b1;
    hdd1_mounted = 1'b1; repeat (4) @(negedge clk); hdd1_mounted = 1'b0;
    bank1_hdd = 1'b1; repeat (4) @(negedge clk); bank1_hdd = 1'b0; repeat (4) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "C1 HDD2 mount or bank 1 change before the pack raises no reset");
    mount_slot(1, 4, highs);
    check(highs == 0, "C1 a floppy mount before the pack is loaded raises no reset");

    pack_loaded = 1'b1;
    repeat (2) @(negedge clk);
    mount_slot(1, 16, highs);
    check(highs == 0, "C2 a floppy mount with the pack loaded raises NO platform reset");

    @(negedge clk);
    pulses = 0; counting = 1'b1;
    img_mounted = 2'b10;
    repeat (16) @(negedge clk);
    img_mounted = 2'b00;
    repeat (4) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "C2 the floppy bit alone raises no reset");

    repeat (2) @(negedge clk);
    mount_slot(0, 8, highs);
    check(highs == 1, "C3 an HDD mount with the pack loaded raises a ONE-cycle reset");

    repeat (4) @(negedge clk);
    mount_slot(0, 4, highs);
    check(highs == 1, "C3 a second HDD mount raises its own one-cycle reset");

    reset_async = 1;
    img_mounted = 2'b01;
    repeat (4) @(negedge clk);
    pulses = 0; counting = 1'b1;
    reset_async = 0;
    repeat (6) @(negedge clk);
    check(pulses == 0, "C4 a mount level held across the reset release requests nothing");
    pulses = 0;
    repeat (6) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "C4 a still-held mount level raises nothing further");
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    mount_slot(0, 4, highs);
    check(highs == 1, "C4 the next HDD mount after the reset still raises one reset");

    repeat (4) @(negedge clk);
    @(negedge clk); pulses = 0; counting = 1'b1;
    hdd1_mounted = 1'b1; repeat (8) @(negedge clk); hdd1_mounted = 1'b0; repeat (4) @(negedge clk);
    hdd1_mounted = 1'b1; repeat (3) @(negedge clk); hdd1_mounted = 1'b0; repeat (4) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "C5 HDD2 mount/eject with the CD on bank 1 raises no reset");
    check(hdd_quiet[1] == 1'b0, "C5 HDD2 mount in CD-ROM mode leaves hdd_quiet[1] low");

    @(negedge clk); pulses = 0; counting = 1'b1;
    bank1_hdd = 1'b1; repeat (2) @(negedge clk);
    check(hdd_quiet[1] == 1'b1, "C6 bank 1 CD-ROM -> HDD2 asserts hdd_quiet[1] until reset finishes");
    reset_go = 1'b1; reset_out = 1'b1; @(negedge clk); reset_go = 1'b0; @(negedge clk);
    reset_out = 1'b0; repeat (2) @(negedge clk);
    check(hdd_quiet[1] == 1'b0, "C6 hdd_quiet[1] clears once reset_go/reset_out completes");
    repeat (4) @(negedge clk);
    counting = 1'b0;
    check(pulses == 1, "C6 IDE bank 1 CD-ROM -> HDD2 raises a ONE-cycle reset");

    // The Xe10 IDE ROM's IDENTIFY loop registers disks at POST (BANK3@0x0789-0x07B7).
    repeat (4) @(negedge clk);
    @(negedge clk); pulses = 0; counting = 1'b1;
    hdd1_mounted = 1'b1; repeat (8) @(negedge clk); hdd1_mounted = 1'b0; repeat (4) @(negedge clk);
    counting = 1'b0;
    check(pulses == 1, "C5b an HDD2 mount on bank 1 raises a ONE-cycle reset");

    @(negedge clk); pulses = 0; counting = 1'b1;
    bank1_hdd = 1'b0; repeat (8) @(negedge clk);
    counting = 1'b0;
    check(pulses == 1, "C6 IDE bank 1 HDD2 -> CD-ROM raises a ONE-cycle reset");

    @(negedge clk); bank1_hdd = 1'b1; repeat (8) @(negedge clk);
    hdd1_mounted = 1'b1; repeat (2) @(negedge clk);
    pulses = 0; counting = 1'b1;
    reset_async = 1; repeat (4) @(negedge clk);
    reset_async = 0; repeat (8) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "C7 an unchanged bank 1 field across reset_async raises nothing");
    hdd1_mounted = 1'b0; repeat (2) @(negedge clk);
    @(negedge clk); pulses = 0; counting = 1'b1;
    bank1_hdd = 1'b0; repeat (8) @(negedge clk);
    counting = 1'b0;
    check(pulses == 1, "C7 the first field change after reset_async resets once");

    // C8 (V-RTL-03): synchronous reset ignores an asynchronous glitch between clock edges,
    // verified purely at public ports (an immediate img_mounted[0] rise before the next posedge clk
    // still pulses reset_req once; an async reset would have cleared armed and suppressed it).
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    @(posedge clk); #1;
    reset_async = 1;
    #2;
    reset_async = 0;
    #2;
    pulses      = 0;
    counting    = 1'b1;
    img_mounted = 2'b01;
    repeat (4) @(negedge clk);
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    counting    = 1'b0;
    check(pulses == 1, "C8 glitch between clocks did not suppress immediate next mount reset_req");

    if (fails == 0) begin
      // ==== VERDICT ====
      $display("TB_PC9821_DISK_CHANGE_RESET: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_DISK_CHANGE_RESET: FAIL (%0d errors)", fails);
  end

endmodule
