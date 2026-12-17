`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_ROM_WINDOW: the 0xCC000-0xCFFFF option-ROM window serves the fitted sound board's ROM: with the PC-9801-86 the pack's SOUND.ROM region (pack 0xC6800, tools/images/pack_layout.py SOUND_OFFSET), with the Speak Board the pack's Speak Board region (pack 0xCC000, SPEAK_OFFSET), at the window's first and last dwords and inside it (MAME bus/pc98_cbus/speakboard.cpp maps the board's 16 KiB ROM at `0xcc000, 0xcffff`), bounded by the absent area's 0xFF at 0xCBFFC and 0xD0000 with either board, and read-only with either board (a store is dropped and the pack's bytes survive, as for every ROM window: NP2kai cpumem.c:135 memnc_wr8).
module tb_pc9821_spb_rom_window;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg [3:0]  top_bank = 4'd8;
  reg        sound_spb = 1'b0;
  reg        ide_rom_enable = 1;         // 0x053D bit 4: the option-ROM window's gate
  reg        ide_ram_gate = 1;
  reg        bios_ram_gate = 0;
  reg        top_shadow_en = 0;          // reads stay on the pack: the window's ROM layer
  reg  soft_reboot = 1'b0;
  reg  [1:0] ems_state = 2'd0;
  reg  [7:0] win0_sel = 8'h08;
  reg [31:0] pack_base = 32'h0000_0000;
  reg [31:0] guest_ram_bytes = 32'h0100_0000;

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

  reg         gvram_access_page = 0;
  reg         grcg_we = 0;  reg [7:0] grcg_addr = 0, grcg_din = 0;
  reg         egc_enable = 0;  reg [15:0] egc_access = 0, egc_fgbg = 0, egc_ope = 0,
              egc_fg = 0, egc_mask = 0, egc_bg = 0, egc_sft = 0, egc_leng = 0;
  reg         egc_shift_we = 0;
  reg         scan_enable = 0, scan_line_tick = 0, scan_page = 0;
  reg  [14:0] scan_line_base = 0;
  reg  [6:0]  line_rd_addr = 0;
  reg         line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire [13:0] tram_addr;  wire [7:0] tram_din;  wire tram_we;
  wire [4:0]  cg_win_byte_sel;  wire cg_win_rd;  wire [7:0] cg_win_din;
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
      .clk(clk), .reset(reset), .top_bank(top_bank), .sound_spb(sound_spb),
      .ems_state(ems_state), .ide_rom_enable(ide_rom_enable), .d8_bank(2'b00), .ide_ram_gate(ide_ram_gate),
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
      .scan_page(scan_page), .scan_line_base(scan_line_base),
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
      .fmem_addr(fmem_addr), .fmem_din(fmem_din), .fmem_valid(fmem_valid),
      .fmem_write(fmem_write), .fmem_be(fmem_be),
      .fmem_burstcount(fmem_burstcount), .fmem_ready(fmem_ready),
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

  // ==== CHECKS ====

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

  task automatic place_dword(input [26:0] addr, input [31:0] value);
    begin
      send_word(addr, value[15:0]);
      send_word(addr + 27'd2, value[31:16]);
    end
  endtask

  task automatic cpu_read(input [31:0] a, output [31:0] d);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = 32'd0; cpu_be = 4'hF;
      cpu_write = 0; cpu_line_read = 0; cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 400) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_SPB_ROM_WINDOW: no ready for read %08x", a);
      @(negedge clk); cpu_valid = 0;
      g = 0; while (!cpu_resp_valid && g < 400) begin @(negedge clk); g = g + 1; end
      if (!cpu_resp_valid) $fatal(1, "TB_PC9821_SPB_ROM_WINDOW: no response for read %08x", a);
      d = cpu_dout;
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
      if (!cpu_ready) $fatal(1, "TB_PC9821_SPB_ROM_WINDOW: no ready for write %08x", a);
      @(negedge clk); cpu_valid = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  reg [31:0] rd;

  task automatic check_dword(input [31:0] a, input [31:0] want,
                             input [8*48-1:0] name, input [8*80-1:0] cited);
    begin
      cpu_read(a, rd);
      if (rd !== want) begin
        $display("FAIL     %0s: %08x = %08x, want %08x   [%0s]", name, a, rd, want, cited);
        errors = errors + 1;
      end else begin
        $display("ok       %0s: %08x = %08x   [%0s]", name, a, rd, cited);
      end
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    ioctl_index = 16'd0;
    ioctl_download = 1;
    @(negedge clk);
    // Distinct marks: the -86 image at pack 0xC6800, the Speak Board image at pack 0xCC000.
    place_dword(27'h000_C_6800, 32'h8686_0000); place_dword(27'h000_C_7000, 32'h8686_0800);
    place_dword(27'h000_C_A7FC, 32'h8686_3FFC);
    place_dword(27'h000_C_C000, 32'h5B5B_0000); place_dword(27'h000_C_C800, 32'h5B5B_0800);
    place_dword(27'h000_C_FFFC, 32'h5B5B_3FFC);
    send_word(27'h00F_FFFE, 16'hFFFF);
    @(negedge clk);
    ioctl_download = 0;
    while (!rom_ready) @(negedge clk);
    repeat (8) @(negedge clk);

    // ==== the PC-9801-86 ====
    check_dword(32'h000C_C000, 32'h8686_0000, "-86 CC000", "pack SOUND.ROM +0");
    check_dword(32'h000C_C800, 32'h8686_0800, "-86 CC800", "pack SOUND.ROM +0x800");
    check_dword(32'h000C_FFFC, 32'h8686_3FFC, "-86 CFFFC", "pack SOUND.ROM +0x3FFC");
    check_dword(32'h000C_BFFC, 32'hFFFFFFFF, "-86 CBFFC absent", "SHADOW.TXT REGION C0000..D7FFF");
    check_dword(32'h000D_0000, 32'hFFFFFFFF, "-86 D0000 absent", "SHADOW.TXT REGION C0000..D7FFF");
    cpu_write_byte(32'h000C_C000, 8'hA5);
    check_dword(32'h000C_C000, 32'h8686_0000, "-86 CC000 after a store (dropped)", "read-only");
    if (backend.peek(32'h000C_6800) !== 32'h8686_0000 || backend.peek(32'h000C_C000) !== 32'h5B5B_0000) begin
      $display("FAIL     a -86 window store reached the pack");
      errors = errors + 1;
    end

    // ==== the Speak Board ====
    sound_spb = 1'b1;
    check_dword(32'h000C_C000, 32'h5B5B_0000, "SPB CC000", "pack Speak Board ROM +0");
    check_dword(32'h000C_C800, 32'h5B5B_0800, "SPB CC800", "pack Speak Board ROM +0x800");
    check_dword(32'h000C_FFFC, 32'h5B5B_3FFC, "SPB CFFFC", "pack Speak Board ROM +0x3FFC");
    check_dword(32'h000C_BFFC, 32'hFFFFFFFF, "SPB CBFFC absent", "SHADOW.TXT REGION C0000..D7FFF");
    check_dword(32'h000D_0000, 32'hFFFFFFFF, "SPB D0000 absent", "SHADOW.TXT REGION C0000..D7FFF");
    cpu_write_byte(32'h000C_C000, 8'hA5);
    check_dword(32'h000C_C000, 32'h5B5B_0000, "SPB CC000 after a store (dropped)", "read-only");
    if (backend.peek(32'h000C_C000) !== 32'h5B5B_0000 || backend.peek(32'h000C_6800) !== 32'h8686_0000) begin
      $display("FAIL     a Speak Board window store reached the pack");
      errors = errors + 1;
    end
    sound_spb = 1'b0;
    check_dword(32'h000C_C000, 32'h8686_0000, "-86 again CC000", "pack SOUND.ROM +0");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_ROM_WINDOW: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_SPB_ROM_WINDOW: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_SPB_ROM_WINDOW: FAIL (watchdog: the bench did not finish)");
  end

endmodule
