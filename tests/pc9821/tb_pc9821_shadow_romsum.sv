`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SHADOW_ROMSUM: an OSD reset no longer fails the ITF's own ROM sum. The window at 0xF8000-0xFFFFF has TWO layers -- the selected pack bank and a writable shadow in the SDRAM reserve above the pack -- and the gated STORE the ITF makes at 0xF8E90 goes to the shadow, never the pack, so the pack the sum reads stays pristine. The READ serves the shadow only while the shadow is enabled (0x043F's 0x8 nibble, reset-cleared) AND has been written since reset, so a boot that has not stored yet reads the pack. And a SOFT REBOOT - the 0x534 soft reset, with RAM and the shadow's stored 0x04 intact and no platform reset - clears the dirty flag through pc9821_iobus's soft_reboot strobe, as QEMU's armed-0x534 machine reset restores the stored byte (pc98_mem_reset: `s->f8e90_value = s->f8e90_reset`), so the re-POST's second sum pass reads the pack's 0x00 and a new store is read back; FAIL-FIRST, because the dirty flag survived the reboot and the pass read the stale 0x04 - ROM SUM ERROR after a software reboot.
// ITF ROM sum: BANK4@0x276 prints ROM SUM ERROR; shadow enable BANK4@0x1D0, second pass jump BANK4@0x262.

module tb_pc9821_shadow_romsum;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg [3:0]  top_bank = 4'd9;
  reg        bios_ram_gate = 0;
  // ITF installs 0x043F with out 0x43F,0x80 (BANK4@0x1D0/0x19CE).
  reg        top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg  [1:0] ems_state = 2'd0;
  reg [7:0]  win0_sel = 8'h08;
  reg [31:0] pack_base = 32'h0000_0000;
  reg [31:0] guest_ram_bytes = 32'h0100_0000;
  localparam [31:0] FW_SHADOW_BASE = 32'h0010_0000 + {5'd0, sdram_pkg::SDRAM_SHADOW_ABOVE_PACK};

  reg         ioctl_download = 0, ioctl_wr = 0;
  reg  [15:0] ioctl_index = 0;
  reg  [26:0] ioctl_addr = 0;
  reg  [15:0] ioctl_dout = 0;
  wire        ioctl_wait, rom_ready, load_error, cpu_run;

  reg  [31:0] cpu_addr = 0, cpu_din = 0;
  reg  [3:0]  cpu_be = 4'hF;
  reg  [7:0]  cpu_burstcount = 8'd1;
  reg         cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  reg         ide_rom_enable = 0, gvram_access_page = 0;
  reg         grcg_we = 0;  reg [7:0] grcg_addr = 0, grcg_din = 0;
  reg         egc_enable = 0;  reg [15:0] egc_access = 0, egc_fgbg = 0, egc_ope = 0,
              egc_fg = 0, egc_mask = 0, egc_bg = 0, egc_sft = 0, egc_leng = 0;
  reg         egc_shift_we = 0;
  reg         scan_enable = 0, scan_line_tick = 0, scan_page = 0;
  reg         scan_walk_page = 0;
  reg  [14:0] scan_line_base = 0;
  reg  [6:0]  line_rd_addr = 0;
  reg         line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire [13:0] tram_addr;  wire [7:0] tram_din;  wire tram_we;
  wire [5:0]  cg_win_byte_sel;  wire cg_win_rd;  wire [7:0] cg_win_din;
  wire [17:0] font_addr;  wire [15:0] font_data;  wire font_we;
  reg  [18:0] font_req_addr = 0;  reg font_req = 0;
  wire        font_word_valid;  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;  wire fmem_valid, fmem_write;
  wire  [3:0] fmem_be;  wire [7:0] fmem_burstcount;
  reg         fmem_ready = 0, fmem_resp_valid = 0;
  reg  [31:0] fmem_dout = 0;

  wire [31:0] mem_addr, mem_din, mem_din_hi, mem_dout;
  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [3:0] mem_be;
  wire  [7:0] mem_burstcount;
  wire        mem_valid, mem_write;
  wire        mem_ready, mem_resp_valid;
  wire        mem_busy;
  wire [31:0] mem_accepts, mem_beats;

  // ==== DUT ====
  reg        mode2_16color = 1'b0;
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (
      .mode2_16color(mode2_16color),
      .scan_dot_ce(1'b0), .scan_dot_act(1'b1),
      .clk(clk), .reset(reset), .cpu_reset_n(1'b1), .cpu_mem_busy(), .top_bank(top_bank),
      .ems_state(ems_state), .ide_rom_enable(ide_rom_enable), .d8_bank(2'b00), .ide_ram_gate(1'b1),
      .bios_ram_gate(bios_ram_gate), .top_shadow_en(top_shadow_en), .soft_reboot(soft_reboot),
      .win0_sel(win0_sel), .win0_sel_moved(win0_sel != 8'h08), .sys16m_en(1'b0),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .gvram_access_page(gvram_access_page),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .egc_enable(egc_enable), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
      .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
      .ioctl_wait(ioctl_wait), .rom_ready(rom_ready), .load_error(load_error),
      .cpu_run(cpu_run),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_walk_page(scan_walk_page),
      .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .font_addr(font_addr), .font_data(font_data), .font_we(font_we),
      .cpu_addr(cpu_addr), .cpu_din(cpu_din), .cpu_dout(cpu_dout),
      .cpu_be(cpu_be),
      .cpu_burstcount(cpu_burstcount), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write), .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid), .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we),
      .tram_dout(8'h00),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(8'h00), .cg_win_din(cg_win_din), .cg_win_we(),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .fmem_addr(fmem_addr), .fmem_valid(fmem_valid),
      .fmem_burst(fmem_burstcount), .fmem_ready(fmem_ready),
      .fmem_dout(fmem_dout), .fmem_resp_valid(fmem_resp_valid),
      .mem_addr(mem_addr), .mem_din(mem_din), .mem_din_hi(mem_din_hi), .mem_gath(mem_gath), .mem_gath_extra(mem_gath_extra), .sdram_size(2'd2),
      .mem_dout(mem_dout),
      .mem_be(mem_be),
      .mem_burstcount(mem_burstcount), .mem_valid(mem_valid), .mem_write(mem_write), .mem_ready(mem_ready),
      .mem_resp_valid(mem_resp_valid)
  );

  sdram_backend_model #(
      .ACCEPT_TO_RESP(5), .WRITE_BUSY(3), .LINE_RESP(0), .WORDS_LOG2(20)
  ) backend (
      .clk(clk), .reset(reset), .valid(mem_valid), .ready(mem_ready),
      .write(mem_write), .addr(mem_addr), .din(mem_din), .din_hi(mem_din_hi), .be(mem_be), .gath(mem_gath), .gath_extra(mem_gath_extra),
      .burstcount(mem_burstcount), .dout(mem_dout), .resp_valid(mem_resp_valid),
      .busy(mem_busy), .accepts(mem_accepts), .beats(mem_beats)
  );

  integer errors = 0;

  // ==== STIMULUS ====
  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk);
      ioctl_wr = 0;
    end
  endtask

  task automatic cpu_read(input [31:0] a, output [31:0] d);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = 32'd0; cpu_be = 4'hF;
      cpu_write = 0; cpu_line_read = 0; cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 400) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_SHADOW_ROMSUM: no ready for read %08x", a);
      g = 0; while (!cpu_resp_valid && g < 400) begin @(negedge clk); g = g + 1; end
      if (!cpu_resp_valid) $fatal(1, "TB_PC9821_SHADOW_ROMSUM: no response for read %08x", a);
      d = cpu_dout;
      @(negedge clk); cpu_valid = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  task automatic cpu_write_byte(input [31:0] a, input [7:0] v);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = {24'd0, v}; cpu_be = 4'h1;
      cpu_write = 1; cpu_line_read = 0; cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 400) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_SHADOW_ROMSUM: no ready for write %08x", a);
      @(negedge clk); cpu_valid = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  integer even_sum, odd_sum;
  task automatic sum_window(input [31:0] base, input integer bytes);
    integer i;  reg [31:0] w;  reg [7:0] b;
    begin
      even_sum = 0; odd_sum = 0;
      for (i = 0; i < bytes; i = i + 1) begin
        w = backend.peek(base + i);
        b = w[8*i[1:0] +: 8];
        if (i[0]) odd_sum = odd_sum + b; else even_sum = even_sum + b;
      end
    end
  endtask

  reg [31:0] rd;

  task automatic check_pack_top_pristine(input integer phase);
    begin
      sum_window(32'h0002_0000, 32'h8000);
      $display("  %0d top window sum (pack) even=%02x odd=%02x (the ITF requires 00/00)",
               phase, even_sum, odd_sum);
      if (even_sum != 0 || odd_sum != 0) begin
        $display("FAIL phase %0d: the pack's BIOS-top bank is not a zero-byte-sum ROM", phase);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    ioctl_index = 16'd0;
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'd0, 16'h1234);
    send_word(27'h000_2_0E90, 16'h5A5A);
    send_word(27'h00F_FFFE, 16'hFFFF);
    ioctl_download = 0;
    repeat (12) @(posedge clk);
    if (!rom_ready || load_error)
      $fatal(1, "TB_PC9821_SHADOW_ROMSUM: pack did not publish ready (ready=%b err=%b)",
             rom_ready, load_error);
    if (backend.peek(FW_SHADOW_BASE + 32'h0000_0E90)[15:0] !== 16'h5A5A) begin
      $display("FAIL the loader did not tee pack[0x20E90] into the shadow (got %04x)",
               backend.peek(FW_SHADOW_BASE + 32'h0000_0E90)[15:0]);
      errors = errors + 1;
    end else begin
      $display("TEE   pack[0x20E90]=5A5A also staged at shadow[0x0E90]=5A5A");
    end
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h000_2_0E90, 16'h0000);
    send_word(27'h00F_FFFE, 16'hFFFF);
    ioctl_download = 0;
    repeat (12) @(posedge clk);

    top_shadow_en = 0;
    check_pack_top_pristine(1);
    cpu_read(32'h000F_8E90, rd);
    $display("  COLD 0xF8E90 read (shadow disabled) = %02x", rd[7:0]);
    if (rd[7:0] !== 8'h00) begin
      $display("FAIL the fresh top window is not 0x00 at 0xE90, got %02x", rd[7:0]);
      errors = errors + 1;
    end

    // Pass 2 runs with the gate set: BANK4@0x25B out 0x53D,0x02 precedes the jmp at 0x262.
    top_shadow_en = 1;
    bios_ram_gate = 1;
    check_pack_top_pristine(2);
    cpu_read(32'h000F_8E90, rd);
    $display("  COLD 0xF8E90 read (shadow enabled, not yet written) = %02x", rd[7:0]);
    if (rd[7:0] !== 8'h00) begin
      $display("FAIL shadow-enabled pre-store read is 0x%02x, want the pack's 0x00", rd[7:0]);
      errors = errors + 1;
    end

    bios_ram_gate = 1;
    cpu_write_byte(32'h000F_8E90, 8'h04);
    cpu_read(32'h000F_8E90, rd);
    if (rd[7:0] !== 8'h04) begin
      $display("FAIL runtime store: 0xF8E90 read back %02x, expected 04", rd[7:0]);
      errors = errors + 1;
    end else
      $display("STORE 0xF8E90 <- 04; the option ROM reads it back (shadow enabled + written)");

    if (backend.peek(32'h0002_0E90)[7:0] !== 8'h00) begin
      $display("FAIL the store reached the pack: pack[0x20E90]=%02x, want 00",
               backend.peek(32'h0002_0E90)[7:0]);
      errors = errors + 1;
    end
    // NP2kai discards a store into the lower-BIOS window: cpumem.c:135 memnc_wr8.
    cpu_write_byte(32'h000E_8000, 8'hA5);
    win0_sel = 8'h0E;
    cpu_write_byte(32'h0008_8000, 8'h5A);
    win0_sel = 8'h08;
    if (backend.peek(32'h0001_0000)[7:0] !== 8'h00) begin
      $display("FAIL a guest store reached the pack's lower BIOS: pack[0x10000]=%02x, want 00",
               backend.peek(32'h0001_0000)[7:0]);
      errors = errors + 1;
    end
    sum_window(32'h0001_0000, 32'h8000);
    if (even_sum != 0 || odd_sum != 0) begin
      $display("FAIL bios_lower: a store perturbed the E8000 window (even=%02x odd=%02x)",
               even_sum, odd_sum);
      errors = errors + 1;
    end

    bios_ram_gate = 0;
    top_shadow_en = 0;
    reset = 1;
    repeat (4) @(posedge clk);
    reset = 0;
    repeat (12) @(posedge clk);
    if (!rom_ready)
      $fatal(1, "TB_PC9821_SHADOW_ROMSUM: the loader did not keep rom_ready across the warm reset");

    check_pack_top_pristine(3);
    sum_window(32'h0001_0000, 32'h8000);
    if (even_sum != 0 || odd_sum != 0) begin
      $display("FAIL post-reset bios_lower sum even=%02x odd=%02x (a ROM-window store survived the reset)",
               even_sum, odd_sum);
      errors = errors + 1;
    end

    top_shadow_en = 1;
    bios_ram_gate = 1;                     // BANK4@0x25B, before the second pass (above)
    if (backend.peek(FW_SHADOW_BASE + 32'h0000_0E90)[7:0] !== 8'h04) begin
      $display("FAIL the shadow lost the stored byte across the reset: shadow[0x0E90]=%02x",
               backend.peek(FW_SHADOW_BASE + 32'h0000_0E90)[7:0]);
      errors = errors + 1;
    end
    cpu_read(32'h000F_8E90, rd);
    $display("  WARM 0xF8E90 read (shadow enabled, stale 04 present) = %02x", rd[7:0]);
    if (rd[7:0] !== 8'h00) begin
      $display("FAIL the warm boot's second pass read the shadow's stale 0x%02x, want the pack's 0x00",
               rd[7:0]);
      errors = errors + 1;
    end
    check_pack_top_pristine(4);

    bios_ram_gate = 1;
    cpu_write_byte(32'h000F_8E90, 8'h04);
    cpu_read(32'h000F_8E90, rd);
    $display("  WARM option-ROM read after the new store = %02x", rd[7:0]);
    if (rd[7:0] !== 8'h04) begin
      $display("FAIL the warm boot's option-ROM read is 0x%02x, want the stored 0x04", rd[7:0]);
      errors = errors + 1;
    end

    // Soft reboot: 0x534 toggle at BANK7@0xFD81F; QEMU pc98_mem_reset restores `s->f8e90_value = s->f8e90_reset`.
    bios_ram_gate = 0;
    top_shadow_en = 0;
    @(negedge clk);
    soft_reboot = 1'b1;
    @(negedge clk);
    soft_reboot = 1'b0;
    repeat (4) @(negedge clk);
    check_pack_top_pristine(5);
    top_shadow_en = 1;
    bios_ram_gate = 1;                     // and its own 0x053D = 0x02 (BANK4@0x25B)
    cpu_read(32'h000F_8E90, rd);
    $display("  REBOOT 0xF8E90 read (shadow enabled, stale 04 present) = %02x", rd[7:0]);
    if (rd[7:0] !== 8'h00) begin
      $display("FAIL the soft reboot's second pass read the shadow's stale 0x%02x, want the pack's 0x00",
               rd[7:0]);
      errors = errors + 1;
    end
    bios_ram_gate = 1;
    cpu_write_byte(32'h000F_8E90, 8'h04);
    cpu_read(32'h000F_8E90, rd);
    if (rd[7:0] !== 8'h04) begin
      $display("FAIL after the soft reboot the option-ROM read is 0x%02x, want the stored 0x04", rd[7:0]);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SHADOW_ROMSUM: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_SHADOW_ROMSUM: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_SHADOW_ROMSUM: FAIL (watchdog: the bench did not finish)");
  end

endmodule
