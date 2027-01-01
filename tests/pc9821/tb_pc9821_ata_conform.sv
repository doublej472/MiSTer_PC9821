`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// A conformance sweep of the PC-9821 ATA interface against NP2kai's cbus/ideio.c: the port register file (0x0430/0x0432/0x0433/0x0435 and the 0x064x/0x074x block), a PIO sector read and write, the status/error semantics (a command abort, an ERROR-register read, READ VERIFY) and the reset paths (software reset, DEVICE RESET, EXECUTE DEVICE DIAGNOSTIC, NOP) are each compared word for word with the reference, while the IDENTIFY words are asserted against the machine's capture with the PIO-only core's documented capability substitutions (docs/probes/IDE.TXT) for the same capacity. The fixed NP2kai divergences are asserted; eight documented divergences (the measured 0x0430/0x074E/0x064C, the 0x0644/0x0646 post-reset default, and the withdrawn multiple-mode words 47/59) print a WAIVED line, EXECUTE DEVICE DIAGNOSTIC's ERROR is asserted against the machine (0x01, docs/probes/IDE.TXT:342) where NP2kai's 0x81 disagrees and so is its interrupt (docs/probes/XAUTO-XE10-IDEK.TXT DIAG, IRR set after BSY clears) where NP2kai's 0x90 raises none, while DEVICE RESET is asserted against the MACHINE (status 0x51 / ERROR 0x04, docs/probes/IDE.TXT:343) where NP2kai's 0x01|0x80 disagrees, and so is the ERROR-register read, which keeps STATUS.ERR on the machine (IDE.TXT:343,349) where NP2kai's ideio_i642 clears it; a command abort and the refusal of a run past the image read the Xe10's STATUS 0x51 (docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M, docs/probes/XAUTO-XE10-IDEK.TXT SETMULT) where NP2kai's cmdabort answers 0x41. READ NATIVE MAX ADDRESS (0xF8) is asserted against the machine too: ABORTED with ERROR 0x04 and STATUS 0x51, Sector Count and Sector Number rewritten to 01/01 and the cylinder and drive/head kept, for both drive/head forms, as the Xe10's HPA-less drive answers (docs/probes/XE10Z-XE10.TXT:217-219) and the ATA spec requires of a device whose IDENTIFY word 82 has bit 10 clear, where NP2kai loads the sector count (FAIL-FIRST: the core answered 0x50 with the count). IDENTIFY PACKET DEVICE (0xA1) to the hard disk is asserted against the machine: ERROR 0x04, STATUS 0x51, SC/SN 01/01 and the cylinder and drive/head kept (docs/probes/XE10Y-XE10-K3M.TXT IDENT cmd=A1), where NP2kai's cmdabort answers 0x41; and IDENTIFY DEVICE reads Sector Count 00 while the page is presented and FF after it (K3M IDENT cmd=EC), where NP2kai leaves it alone.

module tb_pc9821_ata_conform;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1, readonly = 0;
  reg [31:0] capacity = 32'd13600;
  wire block_read, block_write;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0, block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire irq;
  wire [7:0] dbg_state;
  wire [31:0] dbg_cmd;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata dut (

      .clk(clk),
      .rst_n(rst_n),
      .io_rd(io_rd),
      .io_wr(io_wr),
      .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg),
      .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted),
      .readonly(readonly),
      .capacity(capacity),
      .block_read(block_read),
      .block_write(block_write),
      .block_lba(block_lba),
      .block_done(block_done),
      .block_error(block_error),
      .block_buf_we(block_buf_we),
      .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr),
      .block_rd_data(block_rd_data),
      .irq(irq),
      .dbg_state(dbg_state),
      .dbg_cmd(dbg_cmd)
  );

  integer errors = 0, cases = 0, n, waivers = 0, read_errors = 0;
  reg [7:0] value, lo, hi;
  reg [15:0] word_value;

  // ==== STIMULUS ====
  task automatic check(input [8*40-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%04x np2kai=0x%04x", name, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%04x", name, got);
    end
  endtask

  task automatic check_machine(input [8*40-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%04x machine=0x%04x", name, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%04x", name, got);
    end
  endtask

  // A waived case prints the bytes and counts a waiver: a measured-probe override, an unmeasured reference split,
  // or a split the core answers with qemu.
  task automatic waive(input [8*40-1:0] name, input [15:0] got, input [15:0] np2);
    begin
      cases = cases + 1;
      waivers = waivers + 1;
      $display("WAIVED   %0s: rtl=0x%04x np2kai=0x%04x (documented)", name, got, np2);
    end
  endtask

  task automatic write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr;
      io_din  = data;
      io_wr   = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task automatic read_byte(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr;
      io_rd   = 1;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  task automatic read_word(output [15:0] data);
    reg [7:0] l, h;
    begin
      read_byte(16'h0640, l);
      read_byte(16'h0641, h);
      data = {h, l};
    end
  endtask

  task automatic write_word(input [15:0] data);
    begin
      write_byte(16'h0640, data[7:0]);
      write_byte(16'h0641, data[15:8]);
    end
  endtask

  task automatic wait_drq_alt;
    begin
      n = 0;
      read_byte(16'h074C, value);
      while (!value[3] && n < 8000) begin
        read_byte(16'h074C, value);
        n = n + 1;
      end
    end
  endtask

  task automatic wait_idle_alt;
    begin
      n = 0;
      read_byte(16'h074C, value);
      while (value[7] && n < 8000) begin
        read_byte(16'h074C, value);
        n = n + 1;
      end
    end
  endtask

  task automatic srst;
    begin
      write_byte(16'h074C, 8'h04);
      write_byte(16'h074C, 8'h00);
    end
  endtask

  function [15:0] sector_word_for(input [31:0] lba, input [7:0] index);
    sector_word_for = {lba[7:0] ^ {index[6:0], 1'b1}, lba[7:0] ^ {index[6:0], 1'b0}};
  endfunction

  reg block_active = 0;
  reg [7:0] block_index = 0;
  reg drain_active = 0;
  integer write_errors = 0;
  integer oor_reads = 0, oor_writes = 0;

  always @(negedge clk) begin
    block_buf_we = 0;
    block_done   = 0;
    block_error  = 0;
    if (!block_active && block_read) begin
      if (block_lba >= capacity) oor_reads = oor_reads + 1;
      block_active = 1;
      block_index  = 0;
    end else if (block_active) begin
      block_buf_we   = 1;
      block_buf_addr = block_index;
      block_buf_data = sector_word_for(block_lba, block_index);
      if (block_index == 8'd255) begin
        block_active = 0;
        block_done   = 1;
      end else block_index = block_index + 8'd1;
    end

    if (!drain_active && block_write) begin
      if (block_lba >= capacity) oor_writes = oor_writes + 1;
      drain_active  = 1;
      block_rd_addr = 0;
    end else if (drain_active) begin
      if (block_rd_data !== sector_word_for(block_lba, block_rd_addr))
        write_errors = write_errors + 1;
      if (block_rd_addr == 8'd255) begin
        drain_active = 0;
        block_done   = 1;
      end else block_rd_addr = block_rd_addr + 8'd1;
    end
  end

  reg [15:0] idw[0:255];

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (200) @(posedge clk);
    write_byte(16'h0432, 8'h00);

    // NP2kai devinit (cbus/ideio.c) leaves drv->device = IDETYPE_NONE when its sxsi is
    // not READY, getidedrv() then returns NULL, and every task-file handler returns
    // 0xff (ideio_i64e, ideio_i646).
    mounted = 0;
    repeat (8) @(posedge clk);
    read_byte(16'h064E, value); check("noimage_status", value, 8'hFF);
    read_byte(16'h0646, value); check("noimage_sector_number", value, 8'hFF);
    mounted = 1;
    repeat (8) @(posedge clk);

    // NP2kai ideio_i430 returns bit 0 set for a connected layout and bit 6 ONLY when
    // model has one master, so the reference answers 0x01. qemu agrees (0x01).
    read_byte(16'h0430, value); waive("reg_430_connection_report", value, 8'h01);
    // NP2kai ideio_i430 for 0x0432 returns the stored bank byte & 0x7f; qemu
    // pc98_ide_chsel_read adds 0x40 (slave-capable). This core matches NP2kai here.
    read_byte(16'h0432, value); check("reg_432_bank_readback", value, 8'h00);
    // NP2kai ideio_i435 is a constant 0.
    read_byte(16'h0435, value); check("reg_435", value, 8'h00);

    // Power-on task file. NP2kai devinit sets status = DRDY|DSC and error = AMNF; it does
    // NOT load dr/sc/sn, which are only set by a reset or a task-file write. qemu's
    // ide_reset sets status = READY|SEEK and error = 0 but select = 0xa0.
    read_byte(16'h064E, value); check("reg_64e_reset_status", value, 8'h50);
    read_byte(16'h074C, value); check("reg_74c_alt_status", value, 8'h50);
    read_byte(16'h0644, value); waive("reg_644_reset_count", value, 8'h00);
    read_byte(16'h0646, value); waive("reg_646_reset_sector", value, 8'h00);
    read_byte(16'h0648, value); check("reg_648_reset_cyl_lo", value, 8'h00);
    read_byte(16'h064A, value); check("reg_64a_reset_cyl_hi", value, 8'h00);
    read_byte(16'h064C, value); waive("reg_64c_reset_drivehead", value, 8'h00);

    // NP2kai ideio_i74e returns 0xc0 | (~hd & 0xf) << 2 | (drivesel == 0 ? 2 : 1), so a
    // head of 0 reads 0xFE. qemu pc98_ide_drive_addr_read is the same formula.
    read_byte(16'h074E, value); waive("reg_74e_drive_addr_head0", value, 8'hFE);
    write_byte(16'h064C, 8'hA5);
    read_byte(16'h074E, value); waive("reg_74e_drive_addr_head5", value, 8'hEA);
    write_byte(16'h064C, 8'hA0);

    // NP2kai ideio_r16 returns 0 when a drive is present but DRQ is clear; qemu
    // ide_data_readw returns 0 under the same condition. The Xe10 reads 0x0641 = 0xFF in
    // that state (docs/probes/IDE.TXT:21 `0641=FF`, BSY and DRQ clear), which outranks both;
    read_byte(16'h0640, lo);
    read_byte(16'h0641, hi);
    check_machine("reg_data_drq_clear", {hi, lo}, 16'hFF00);

    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, value); check("id_cmd_status", value, 8'h58);
    check("id_cmd_irq", irq, 16'd1);
    for (n = 0; n < 256; n = n + 1) read_word(idw[n]);

    // The oracle is the machine's own capture (docs/probes/IDE.TXT) applied to
    // this bench's capacity (13600 sectors, 8 heads x 17 sectors), with the
    // factory-default 16-head/63-sector words 1/3/4/6 computed the same way.
    check("id_word_0_device_type", idw[0], 16'h044A);
    check("id_word_1_cylinders", idw[1], 16'd13);
    check("id_word_3_heads", idw[3], 16'd16);
    check("id_word_4_bytes_per_track", idw[4], 16'h7E00);
    check("id_word_5_bytes_per_sector", idw[5], 16'h0200);
    check("id_word_6_sectors_per_track", idw[6], 16'd63);
    check("id_word_22_ecc_bytes", idw[22], 16'd4);
    check("id_word_27_model_string", idw[27], 16'h5155);
    // purpose: it buffers one sector at a time and the Xe10 ROM's READ
    waive("id_word_47_multiple_count", idw[47], 16'h8080);
    check("id_word_49_lba_capable", idw[49], 16'h0200);
    check("id_word_51_pio_timing", idw[51], 16'h0200);
    check("id_word_53_validity", idw[53], 16'h0003);
    check("id_word_54_current_cylinders", idw[54], 16'd100);
    check("id_word_55_current_heads", idw[55], 16'd8);
    check("id_word_56_current_sectors", idw[56], 16'd17);
    check("id_word_57_capacity_low", idw[57], 16'd13600);
    waive("id_word_59_multiple_mode", idw[59], 16'h0180);
    check("id_word_60_lba_capacity_low", idw[60], 16'd13600);
    check("id_word_64_pio_modes", idw[64], 16'h0003);
    check("id_word_80_ata_levels", idw[80], 16'h0000);
    // NOP only: DEVICE RESET (bit 9) clear as the machine's 0x7003 (docs/probes/IDE.TXT:72), which aborts 0x08 (:343).
    check("id_word_82_features", idw[82], 16'h4000);
    check("id_word_93_hw_config", idw[93], 16'h4000);

    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h05);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'h20);
    wait_drq_alt;
    check("read_drq_status", value, 8'h58);
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd5, n[7:0])) begin
        $display("MISMATCH read_data_word_%0d: rtl=0x%04x np2kai=0x%04x",
                 n, word_value, sector_word_for(32'd5, n[7:0]));
        read_errors = read_errors + 1;
      end
    end
    check("read_data_words", read_errors[15:0], 16'd0);
    read_byte(16'h074C, value); check("read_complete_status", value, 8'h50);
    // NP2kai ideio_r16 calls incsec() after the last word, so the task-file sector number
    // register advances past the sector just read; this core does the same.
    read_byte(16'h0646, value); check("read_advances_sector_number", value, 8'h06);
    read_byte(16'h0644, value); check("read_sector_count_after", value, 8'h00);

    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h20);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    wait_drq_alt;
    check("write_drq_status", value, 8'h58);
    for (n = 0; n < 256; n = n + 1) write_word(sector_word_for(32'h20, n[7:0]));
    wait_idle_alt;
    check("write_complete_status", value, 8'h50);
    check("write_data_pattern", write_errors, 0);
    read_byte(16'h0646, value); check("write_advances_sector_number", value, 8'h21);
    read_byte(16'h0644, value); check("write_sector_count_after", value, 8'h00);

    // NP2kai cmdabort sets status = DRDY|ERR (DSC CLEAR) and error = ABRT, then setintr; the Xe10's
    // aborts read 0x51 (docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M, docs/probes/XAUTO-XE10-IDEK.TXT SETMULT).
    // qemu ide_abort_command is the same 0x41. 0xDE (MEDIA LOCK) aborts on a hard disk in
    write_byte(16'h074C, 8'h04);
    write_byte(16'h074C, 8'h00);
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'hDE);
    read_byte(16'h074C, value); check_machine("abort_status", value, 8'h51);
    check("abort_irq", irq, 16'd1);
    read_byte(16'h0642, value); check("abort_error_abrt", value, 8'h04);
    // The MACHINE keeps STATUS.ERR across an ERROR read (docs/probes/IDE.TXT:343,349: 0x51
    // after the 0x0642 read and a 0x064C write), where NP2kai ideio_i642 clears it (0x40).
    read_byte(16'h074C, value); check_machine("error_read_keeps_status_err", value, 8'h51);

    // ---- 9. READ VERIFY (0x40) ----
    // NP2kai accepts it: `drv->status &= ~IDESTAT_BSY; setintr(drv);` with no error. qemu
    // routes it to cmd_verify (success, SET_DSC). This core completes it the same way.
    write_byte(16'h074C, 8'h04);
    write_byte(16'h074C, 8'h00);
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'hE1);
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'h40);
    read_byte(16'h074C, value); check("read_verify_status", value, 8'h50);
    read_byte(16'h0642, value); check("read_verify_error", value, 8'h00);

    // NP2kai ideio_o74c on SRST assert sets status = 0 and error = 0 for both drives and
    // does not set BSY. The machine's status during a held SRST is unmeasured. (qemu's
    // ide_ctrl_write calls ide_bus_reset, which leaves READY|SEEK and error 0.)
    write_byte(16'h074C, 8'h04);
    read_byte(16'h074C, value); check("srst_assert_status", value, 8'h00);
    write_byte(16'h074C, 8'h00);
    read_byte(16'h074C, value); check("srst_deassert_status", value, 8'h50);
    read_byte(16'h0642, value); check("srst_deassert_error", value, 8'h01);
    read_byte(16'h0644, value); check("srst_deassert_count", value, 8'h01);
    read_byte(16'h0646, value); check("srst_deassert_sector", value, 8'h01);
    // NP2kai drvreset() reloads hd = 0 but leaves dr untouched, so 0x064C reads the last
    // high nibble the guest wrote.
    write_byte(16'h064C, 8'hA7);
    srst;
    read_byte(16'h064C, value); check("srst_clears_head_select", value, 8'hA0);

    // ---- 11. power/diagnostic commands ----
    // NP2kai ideio_o64e case 0x00 is an empty `break`: it changes neither status nor error
    // and raises no interrupt. qemu has no WIN_NOP entry and aborts. This core completes it.
    srst;
    read_byte(16'h064E, value);
    check("nop_no_pending_irq", irq, 16'd0);
    write_byte(16'h064E, 8'h00);
    check("nop_irq", irq, 16'd0);
    read_byte(16'h0642, value); check("nop_error_unchanged", value, 8'h01);

    // The machine, not NP2kai: the probe polls 0x064E for !BSY and then reads 0x0642 -- status 0x51, ERROR 0x04
    // (docs/probes/IDE.TXT:343, tools/hwprobe/ideprobe/ideprobe.s:1111 (`/* DEVICE RESET */`)).
    srst;
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'h08);
    read_byte(16'h074C, value); check_machine("device_reset_status", value, 8'h51);
    read_byte(16'h0642, value); check_machine("device_reset_error", value, 8'h04);

    // NP2kai EXECUTE DEVICE DIAGNOSTIC (0x90) sets the same error signature and returns
    // without setintr; the machine answers "after 0x90 status = 50 ;
    // after 0x90 ERROR(0642) = 01" (docs/probes/IDE.TXT:342), outranking NP2kai's 0x81.
    srst;
    read_byte(16'h064E, value);
    write_byte(16'h064E, 8'h90);
    read_byte(16'h074C, value); check("diagnostic_status", value, 8'h50);
    check_machine("diagnostic_irq", {15'b0, irq}, 16'd1);
    read_byte(16'h0642, value); check_machine("diagnostic_error", value, 8'h01);

    srst;
    read_byte(16'h064E, value);
    oor_reads = 0;
    write_byte(16'h0644, 8'h02);
    write_byte(16'h0646, 8'h1F);
    write_byte(16'h0648, 8'h35);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    repeat (600) @(negedge clk);
    read_byte(16'h074C, value); check_machine("eoi_read_count2_status", value, 8'h51);
    read_byte(16'h0642, value); check("eoi_read_count2_error", value, 8'h04);
    check("eoi_read_count2_no_oor", oor_reads, 0);

    srst;
    read_byte(16'h064E, value);
    oor_reads = 0;
    write_byte(16'h0644, 8'h00);
    write_byte(16'h0646, 8'h1F);
    write_byte(16'h0648, 8'h35);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'hC4);
    repeat (600) @(negedge clk);
    read_byte(16'h074C, value); check_machine("eoi_read_count256_status", value, 8'h51);
    check("eoi_read_count256_no_oor", oor_reads, 0);

    srst;
    read_byte(16'h064E, value);
    oor_writes = 0;
    write_byte(16'h0644, 8'h02);
    write_byte(16'h0646, 8'h1F);
    write_byte(16'h0648, 8'h35);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    read_byte(16'h074C, value); check_machine("eoi_write_count2_status", value, 8'h51);
    read_byte(16'h0642, value); check("eoi_write_count2_error", value, 8'h04);
    check("eoi_write_count2_no_oor", oor_writes, 0);

    srst;
    read_byte(16'h064E, value);
    oor_writes = 0;
    write_byte(16'h0644, 8'h00);
    write_byte(16'h0646, 8'h1F);
    write_byte(16'h0648, 8'h35);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'hC5);
    read_byte(16'h074C, value); check_machine("eoi_write_count256_status", value, 8'h51);
    check("eoi_write_count256_no_oor", oor_writes, 0);

    // ABORTED for both drive/head forms: the Xe10's drive answers F8 with ERROR 0x04 and
    // STATUS 0x51 for dh=E0 and dh=A0 and Sector Count / Sector Number 01/01, Cylinder
    // Low/High and drive/head as they were (docs/probes/XE10Z-XE10.TXT:218-219 `NMX F8 dh=E0
    // tmo=00 st0=50 err=04 sc_sn_cl_ch_dh= 01 01 09 00 E0  st=51`).
    // command. NP2kai instead loads the sector count (ideio.c:1162-1173). A distinct value is
    srst;
    read_byte(16'h064E, value);
    write_byte(16'h0644, 8'h5A);
    write_byte(16'h0646, 8'hAA);
    write_byte(16'h0648, 8'hBB);
    write_byte(16'h064A, 8'hCC);
    write_byte(16'h064C, 8'hA5);
    write_byte(16'h064E, 8'hF8);
    read_byte(16'h074C, value); check_machine("native_max_status", value, 8'h51);
    read_byte(16'h0642, value); check_machine("native_max_error", value, 8'h04);
    read_byte(16'h0646, value); check_machine("native_max_sector_number", value, 8'h01);
    read_byte(16'h0648, value); check_machine("native_max_cylinder_low", value, 8'hBB);
    read_byte(16'h064A, value); check_machine("native_max_cylinder_high", value, 8'hCC);
    read_byte(16'h064C, value); check_machine("native_max_drive_head", value, 8'hA5);
    read_byte(16'h0644, value); check_machine("native_max_sector_count", value, 8'h01);
    write_byte(16'h0644, 8'h5A);
    write_byte(16'h0646, 8'hAA);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'hF8);
    read_byte(16'h074C, value); check_machine("native_max_a0_status", value, 8'h51);
    read_byte(16'h0642, value); check_machine("native_max_a0_error", value, 8'h04);
    read_byte(16'h064C, value); check_machine("native_max_a0_drive_head", value, 8'hA0);
    read_byte(16'h0644, value); check_machine("native_max_a0_sector_count", value, 8'h01);
    read_byte(16'h0646, value); check_machine("native_max_a0_sector_number", value, 8'h01);
    write_byte(16'h0644, 8'h5A);
    write_byte(16'h0646, 8'hAA);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'hF8);
    read_byte(16'h074C, value); check_machine("native_max_lba_status", value, 8'h51);
    read_byte(16'h0642, value); check_machine("native_max_lba_error", value, 8'h04);
    read_byte(16'h064C, value); check_machine("native_max_lba_drive_head", value, 8'hE0);
    read_byte(16'h0646, value); check_machine("native_max_lba_sector_number", value, 8'h01);
    read_byte(16'h0644, value); check_machine("native_max_lba_sector_count", value, 8'h01);

    // The Xe10's drive aborts it with ERROR 0x04 and STATUS 0x51 and rewrites Sector Count and
    // Sector Number to 01/01, Cylinder Low/High and drive/head kept, from a preload of
    // 5A/A5/3C/C3/A0 (docs/probes/XE10Y-XE10-K3M.TXT:43 `tf1=04.01.01.3C.C3.A0.51`).
    // NP2kai's cmdabort gives 0x41 with the task file untouched.
    srst;
    read_byte(16'h064E, value);
    write_byte(16'h0644, 8'h5A);
    write_byte(16'h0646, 8'hA5);
    write_byte(16'h0648, 8'h3C);
    write_byte(16'h064A, 8'hC3);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'hA1);
    read_byte(16'h074C, value); check_machine("ident_packet_hdd_status", value, 8'h51);
    read_byte(16'h0642, value); check_machine("ident_packet_hdd_error", value, 8'h04);
    read_byte(16'h0644, value); check_machine("ident_packet_hdd_sector_count", value, 8'h01);
    read_byte(16'h0646, value); check_machine("ident_packet_hdd_sector_number", value, 8'h01);
    read_byte(16'h0648, value); check_machine("ident_packet_hdd_cylinder_low", value, 8'h3C);
    read_byte(16'h064A, value); check_machine("ident_packet_hdd_cylinder_high", value, 8'hC3);
    read_byte(16'h064C, value); check_machine("ident_packet_hdd_drive_head", value, 8'hA0);
    read_byte(16'h064E, value); check_machine("ident_packet_hdd_status_064e", value, 8'h51);

    // The Xe10's drive reads SC 00 while the page is presented and FF once it has been taken,
    // Sector Number and the cylinder untouched (docs/probes/XE10Y-XE10-K3M.TXT:42
    // `tf2=00.FF.A5.3C.C3.A0.50.00.50`). NP2kai leaves the count alone (ideio_r16 counts down
    // for the sector reads only).
    srst;
    read_byte(16'h064E, value);
    write_byte(16'h0644, 8'h5A);
    write_byte(16'h0646, 8'hA5);
    write_byte(16'h0648, 8'h3C);
    write_byte(16'h064A, 8'hC3);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, value); check_machine("identify_drq_status", value, 8'h58);
    read_byte(16'h0644, value); check_machine("identify_drq_sector_count", value, 8'h00);
    read_byte(16'h0646, value); check_machine("identify_drq_sector_number", value, 8'hA5);
    for (n = 0; n < 256; n = n + 1) begin
      read_byte(16'h0640, lo);
      read_byte(16'h0641, hi);
    end
    read_byte(16'h074C, value); check_machine("identify_done_status", value, 8'h50);
    read_byte(16'h0644, value); check_machine("identify_done_sector_count", value, 8'hFF);
    read_byte(16'h0646, value); check_machine("identify_done_sector_number", value, 8'hA5);
    read_byte(16'h0648, value); check_machine("identify_done_cylinder_low", value, 8'h3C);
    read_byte(16'h064A, value); check_machine("identify_done_cylinder_high", value, 8'hC3);

    // P1-RTL-25: 0x91 IDP immediately followed by 0xEC IDENTIFY must wait for geometry divider + u_cur_cap.
    write_byte(16'h0644, 8'h10); // 16 sectors/track
    write_byte(16'h064C, 8'hA3); // 4 heads (head_max=3) -> stride = 64
    write_byte(16'h064E, 8'h91);
    write_byte(16'h064E, 8'hEC);
    begin : wait_ident_geo
      integer gw;
      gw = 0;
      read_byte(16'h074C, value);
      while (value[7] && gw < 200) begin
        read_byte(16'h074C, value);
        gw = gw + 1;
      end
      check_machine("idp_ident_drq_status", value, 8'h58);
      for (n = 0; n < 256; n = n + 1) begin
        read_byte(16'h0640, lo);
        read_byte(16'h0641, hi);
        // 13600 / 64 = 212 (0x00D4) cyls, 4 heads, 16 spt -> cur_cap = 212*64 = 13568 = 0x00003500
        if (n == 54) check_machine("idp_ident_w54_cyls_lo", lo, 8'hD4);
        if (n == 54) check_machine("idp_ident_w54_cyls_hi", hi, 8'h00);
        if (n == 55) check_machine("idp_ident_w55_heads",   lo, 8'h04);
        if (n == 56) check_machine("idp_ident_w56_spt",     lo, 8'h10);
        if (n == 57) check_machine("idp_ident_w57_cap_lo",  lo, 8'h00);
        if (n == 57) check_machine("idp_ident_w57_cap_hi",  hi, 8'h35);
        if (n == 58) check_machine("idp_ident_w58_cap_lo",  lo, 8'h00);
        if (n == 58) check_machine("idp_ident_w58_cap_hi",  hi, 8'h00);
      end
    end

    // P1-RTL-28: SRST release with Device 1 selected (drive_head=0xF0) must clear drive_head[4:0] to Device 0.
    write_byte(16'h064C, 8'hF0);
    write_byte(16'h074C, 8'h04); // SRST=1
    write_byte(16'h074C, 8'h00); // SRST=0
    read_byte(16'h064C, value); check_machine("srst_clears_dev1_bit", value, 8'hE0);
    read_byte(16'h074C, value); check_machine("srst_dev0_ready",      value, 8'h50);

    // ==== VERDICT ====
    $display("NOTE ata_conform: %0d cases, %0d mismatched, %0d waived",
             cases, errors, waivers);
    if (errors == 0) begin
      $display("TB_PC9821_ATA_CONFORM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_CONFORM: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_ATA_CONFORM: TIMEOUT");
  end

endmodule
