`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The character generator's read path: the four code classes NP2kai's cgrom_ia9 decides, driven through port 0xA9 and through the memory-mapped 0xA4000 window, with every byte the classes return coming from the machine's own FONT.ROM rows loaded into the read path's two sources here -- the ANK class from the pack's 8x16 slice, the JIS classes from the pack's FONT.ROM copy at pack_base + 0x80000 -- so the assertion is the dump's bytes (FONT.ROM[0x800+0x41*16], FONT.ROM[0x7C20], FONT.ROM[0xCC20]) and not a model of them. It does NOT drive the scanout (a text-plane cell holding a two-byte code still draws nothing) and it does not test the pack layout itself: it supplies the font region through the SDRAM's second port exactly as a real pack would. Plus the 20 configuration cells - the 14 software-DIP record bytes at CG store 0x810..0x81D and the six CPU/size cells - are a STATIC READ-ONLY VIEW of the OSD settings with a WRITE-THROUGH READ ECHO: a guest store through port 0xA9 or the 0xA4000 window commits NOTHING to the stored configuration, but the read echoes the byte the guest just wrote until the ITF's out 0xF0 re-POST (cfg_seed_reload) clears the echo, because the machine's own battery-backed record cells survive the ITF's stage-1A KANJI CG-RAM wipe (the Xa7C9W runtime capture holds the record intact at code 0x2056 rows 0..0xD, qemu-pc98 roms/pc98bios/memsw.inc) and the EMM386 fix's read fallback is structural. The record IMAGE is the ITF's factory table BANK4@0x4924 with row 4 bit 1 SET (SETUP's Sound item stored 1 = "not used", the owner's Xe10 as found: docs/dev/bios-setup.md "The Xe10 as found", 0x881E 0x7C in docs/probes/XE10CFG-XE10-CFG0.TXT; the ITF's sound POST reads that bit at BANK4@0x2967), so row 4 is 0xCF where the factory table carries 0xCD, and its SUM-CHECK byte is COMPUTED as row 0x81A = -(sum of rows 0x811..0x819) mod 256, so the ITF's marker/sum check (BANK4@0xFC677-0xFC6B5) passes: at this bench's OSD configuration (GDC 2.5 MHz, 1M) 0xE5, the dump's own 0x67 less the two row 4 adds and plus the 0x80 that row 2 drops at 2.5 MHz (row 2 bit 7 is SETUP's GDC clock, stored inverted: 0x0C where the factory 5 MHz row is 0x8C). FAIL-FIRST: on the static-no-echo design the guest's write read back as the seed (the KANJI CG RAM ERROR defect). A two-byte code with 0xA3 = 00 or 80 reads 00 at port 0xA9, both halves, with a font that is not blank where its JIS address would wrap (docs/probes/LNX-XE10-CGJIS.TXT C2180, C7E00) - FAIL-FIRST, the port read that font.
// Plus the read-back splits: port 0xA9's ver0.78 test is the FULL low byte (io/cgrom.c:197), so low byte
// 0x89-0x8B takes the JIS branch with the half offset when two-byte (io/cgrom.c:208-217) or the ANK table
// when one-byte (:219-227); one-byte 0x09-0x0B reads its ANK glyph with NO fetch and no read stall, the
// window's odd bytes, as the Xe10 does (docs/probes/XE10CG3-XE10-CG-USERCG.TXT:729,873,921 `CGX 0009 P20=0461
// P00=0461 ... W20O=0461`, CRC 0461/45E2/6F68 over the pack's FONT.ROM[0x890]/[0x8A0]/[0x8B0]; NP2kai
// reads a ZeroMemory'd slot, font/font.c:145-151); and the window's unused page is the dummy 0x8F
// (docs/probes/VRAM.TXT, the user-CG class; NP2kai has one dummy page shared by all of them,
// io/cgrom.c:18,43-48) except for a one-byte code and a row 0x09 code, whose even pages read 0xFF on the
// Xe10 (docs/probes/KIT1-XE10-CG0-USERCG.TXT CGX 0001; docs/probes/KIT2-XE10-CG2-USERCG.TXT CGX 2109).
// Plus a one-byte code's window repeats every 64 bytes, the half with address bit 5 set reading FF at even
// and 00 at odd bytes, for both 0xA5 bit 5 settings (docs/probes/KIT13-XE10-CG4A.TXT CGRAW 0041; FAIL-FIRST:
// the core repeated the glyph every 32 bytes); and a two-byte code with row byte 00 reads 00 through the port
// and the window (docs/probes/KIT13-XE10-CG4A.TXT CGX 2100).

// NP2kai ver0.78 class: rec98/th01/hardware/grppsafx.cpp:24-64; cgrom_ia9 io/cgrom.c:193-226, cgwindowset :17-58.
// NP2kai's `(code & 0x7f7f) << 4` indexes its own font array, not FONT.ROM, so the addressing here differs.

`default_nettype none

module tb_pc9821_cg_read_path;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;

  reg [3:0] top_bank = 4'd8;
  reg ide_rom_enable = 0;
  reg bios_ram_gate = 0;
  reg [7:0] win0_sel = 8'h08;
  reg  sys16m_en = 1'b1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg gvram_access_page = 0;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait, rom_ready, load_error, cpu_run;
  wire [10:0] font_addr;
  wire [15:0] font_data;
  wire font_we;

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  reg [3:0] cpu_be = 4'hF;
  reg [7:0] cpu_burstcount = 1;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire [13:0] tram_addr;
  wire [7:0] tram_din, tram_dout;
  wire tram_we;

  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  wire [7:0] cg_win_dout, cg_win_din;
  wire cg_win_we;

  wire [18:0] font_req_addr;
  wire font_req, font_word_valid;
  wire [31:0] font_word_data;
  // The one-byte 0x09-0x0B class is the ANK table: it fetches and stalls nothing.
  wire cg_rd_hold;
  reg  font_req_seen = 1'b0;
  always @(posedge clk_sys) if (font_req) font_req_seen <= 1'b1;
  wire [31:0] fmem_addr, fmem_din;
  wire fmem_valid, fmem_write;
  wire [3:0] fmem_be;
  wire [7:0] fmem_burstcount;
  reg fmem_ready = 1, fmem_resp_valid = 0;
  reg [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din, mem_din_hi;
  reg [31:0] mem_dout = 32'hDEAD_BEEF;
  reg [127:0] mem_line_dout = 128'h0123_4567_89AB_CDEF_FEDC_BA98_7654_3210;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_line_read, mem_valid, mem_write;
  reg mem_ready = 1, mem_resp_valid = 0, mem_line_resp_valid = 0;

  localparam [31:0] FONT_PACK_OFFSET = 32'h0008_0000;
  localparam [127:0] ANK_A = 128'h000000081422414141417f4141410000;
  // FONT.ROM[0x890 .. +16): ANK entry for one-byte 0x89-0x8B (io/cgrom.c:219-227).
  localparam [127:0] ANK_89 = 128'h4444447c444444001f04040404040400;
  // FONT.ROM[0x890], [0x8A0], [0x8B0]: the ANK slots of one-byte 0x09, 0x0A, 0x0B (the pack's 8x16 window
  // is FONT.ROM[0x800:0x1800], tools/images/pack_layout.py); their CRC-16/CCITT-FALSE is the Xe10's port and
  // window CRC (docs/probes/XE10CG3-XE10-CG-USERCG.TXT:729 `CGX 0009 P20=0461`, :873 `CGX 000A P20=45E2`,
  // :921 `CGX 000B P20=6F68`).
  localparam [383:0] ANK_09_0B = {128'h4444447c444444001f04040404040400,
                                  128'h4040404040407c001f10101e10101000,
                                  128'h4444447c44444400111b1b1515111100};
  localparam [47:0]  ANK_09_0B_CRC = 48'h0461_45E2_6F68;
  localparam [255:0] JIS_A =
      256'h00181824242424243c42424242420000_00000000000000000000000000000000;
  localparam [255:0] KANJI =
      256'h003f0202023f22222222223f0202027f_00fe202020fe2222222222fe202020ff;
  // Half selector: NP2kai io/cgrom.c:208-217; the bytes are test data (the real row 0x2B right halves are zero).
  localparam [255:0] JIS_HALF =
      256'h909192939495969798999A9B9C9D9E9F_606162636465666768696A6B6C6D6E6F;

  function automatic [7:0] b128(input [127:0] v, input integer i);
    b128 = v[(15 - i) * 8 +: 8];
  endfunction
  function automatic [7:0] b256(input [255:0] v, input integer i);
    b256 = v[(31 - i) * 8 +: 8];
  endfunction

  function automatic [7:0] font_byte(input [18:0] off);
    begin
      if (off >= 19'h0C10 && off < 19'h0C20)
        font_byte = b128(ANK_A, off - 19'h0C10);
      else if (off >= 19'h0890 && off < 19'h08A0)
        font_byte = b128(ANK_89, off - 19'h0890);
      else if (off >= 19'h7C20 && off < 19'h7C40)
        font_byte = b256(JIS_A, off - 19'h7C20);
      else if (off >= 19'h9420 && off < 19'h9440)
        font_byte = b256(JIS_HALF, off - 19'h9420);
      else if (off >= 19'hCC20 && off < 19'hCC40)
        font_byte = b256(KANJI, off - 19'hCC20);
      else
        font_byte = off[7:0] ^ 8'h5A;
    end
  endfunction

  wire [31:0] fmem_font = fmem_addr - (pack_base + FONT_PACK_OFFSET);
  wire [18:0] fmem_off  = fmem_font[18:0];

  reg        fmem_stream = 1'b0;
  reg  [7:0] fmem_left   = 8'd0;
  reg [18:0] fmem_off_q  = 19'd0;
  always @(posedge clk_sys) begin
    fmem_resp_valid <= 1'b0;
    if (fmem_stream) begin
      fmem_dout       <= {font_byte(fmem_off_q + 3), font_byte(fmem_off_q + 2),
                          font_byte(fmem_off_q + 1), font_byte(fmem_off_q)};
      fmem_resp_valid <= 1'b1;
      fmem_off_q      <= fmem_off_q + 19'd4;
      fmem_left       <= fmem_left - 8'd1;
      if (fmem_left == 8'd1) fmem_stream <= 1'b0;
    end else if (fmem_valid && fmem_ready) begin
      fmem_dout       <= {font_byte(fmem_off + 3), font_byte(fmem_off + 2),
                          font_byte(fmem_off + 1), font_byte(fmem_off)};
      fmem_resp_valid <= 1'b1;
      fmem_off_q      <= fmem_off + 19'd4;
      fmem_left       <= fmem_burstcount - 8'd1;
      if (fmem_burstcount > 8'd1) fmem_stream <= 1'b1;
    end
  end

  // ==== DUT ====
  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  reg        scan_enable = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;
  reg        mode2_16color = 1'b0;

  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(50_000_000)) dut_mem (
      .mode2_16color(mode2_16color),
      .scan_dot_ce(1'b0), .scan_dot_act(1'b1),
      .clk(clk_sys), .reset(reset), .cpu_reset_n(1'b1), .cpu_mem_busy(),
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(2'b00), .ide_ram_gate(1'b1),
      .bios_ram_gate(bios_ram_gate),
      .win0_sel(win0_sel), .win0_sel_moved(win0_sel != 8'h08),
    .sys16m_en(sys16m_en),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .gvram_access_page(gvram_access_page),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
      .ioctl_wait(ioctl_wait), .rom_ready(rom_ready), .load_error(load_error),
      .cpu_run(cpu_run),
      .font_addr(font_addr), .font_data(font_data), .font_we(font_we),
      .cpu_addr(cpu_addr), .cpu_din(cpu_din), .cpu_dout(cpu_dout),
      .cpu_be(cpu_be),
      .cpu_burstcount(cpu_burstcount), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write), .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we),
      .tram_dout(tram_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .fmem_addr(fmem_addr),
      .fmem_valid(fmem_valid), .fmem_burst(fmem_burstcount),
      .fmem_ready(fmem_ready), .fmem_dout(fmem_dout),
      .fmem_resp_valid(fmem_resp_valid),
      .mem_addr(mem_addr), .mem_din(mem_din), .mem_din_hi(mem_din_hi),
      .mem_dout(mem_dout),
      .mem_be(mem_be),
      .mem_burstcount(mem_burstcount),
      .mem_valid(mem_valid), .mem_write(mem_write), .mem_ready(mem_ready),
      .mem_resp_valid(mem_resp_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_walk_page(scan_walk_page),
      .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready)
  );

  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_access_page_t;
  wire vsync_active, disp_on, vsync_irq;
  reg vsync_irq_arm = 0;
  wire [15:0] dbg_sad;
  wire [7:0] dbg_pitch;
  wire dbg_col40, dbg_disp;
  wire v_hs, v_vs, v_de;

  reg [6:0] cfg_ram_mib = 7'd32;
  reg       cfg_seed_en = 1'b1;
  reg       cfg_seed_reload = 1'b0;

  pc9821_gdc_text_dut dut_gdc (
      .clk_sys(clk_sys), .rst_n_sys(!reset),
      .boot_order_sel(3'd0),
      .pixel_ce(1'b1), .cfg_ram_mib(cfg_ram_mib), .cfg_seed_en(cfg_seed_en),
      .cfg_seed_reload(cfg_seed_reload),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .tram_cpu_addr(tram_addr), .tram_cpu_din(tram_din),
      .tram_cpu_we(tram_we), .tram_cpu_dout(tram_dout),
      .font_ld_addr(font_addr), .font_ld_data(font_data), .font_ld_we(font_we),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .cg_rd_hold(cg_rd_hold),
      .cg_record_restore(1'b0),
      .vsync_active(vsync_active), .vsync_irq_arm(vsync_irq_arm),
      .vsync_irq(vsync_irq), .disp_on(disp_on), .gfx_access_page(gfx_access_page_t),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40),
      .dbg_disp(dbg_disp),
      .hs_out(v_hs), .vs_out(v_vs), .de_out(v_de)
  );

  integer errors = 0;
  integer i, r;
  reg [7:0] value;
  reg [7:0] port_value;
  reg [7:0] want;

  // From the ITF factory table BANK4@0x4924 (C1 8C 81 CD FF 00 00 AA 55 67) with Sound "not used" as in the owner's Xe10:
  // docs/dev/bios-setup.md "The Xe10 as found", 0x881E 0x7C in docs/probes/XE10CFG-XE10-CFG0.TXT (0xDC with Sound used, XE10CFG-XE10-CFGSND.TXT).
  // Row 4 bit 1 = not used, read by the sound POST at BANK4@0x2967: row 4 = 0xCF, sum byte 0x65.
  localparam [7:0] RECORD_BYTES [0:13] = '{8'h04, 8'hC1, 8'h0C, 8'h81, 8'hCF, 8'hFF,
                                           8'h00, 8'h00, 8'hAA, 8'h55, 8'hE5, 8'h86,
                                           8'h8A, 8'hFF};

  // ==== STIMULUS ====

  task automatic fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk_sys);
      @(negedge clk_sys);
      ioctl_addr = addr; ioctl_dout = data; ioctl_wr = 1;
      @(negedge clk_sys); ioctl_wr = 0;
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask

  task automatic read_io(input [7:0] portnum, output [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum;
      #1 data = io_dout;
      @(negedge clk_sys);
    end
  endtask

  task automatic mem_read_byte(input [31:0] addr, output [7:0] data);
    integer lane;
    begin
      lane = addr[1:0];
      @(negedge clk_sys);
      cpu_addr = addr; cpu_be = 4'hF; cpu_valid = 1; cpu_write = 0;
      cpu_line_read = 0;
      while (!cpu_ready) @(negedge clk_sys);
      while (!cpu_resp_valid && !cpu_line_word_valid) @(negedge clk_sys);
      #1 data = cpu_dout[lane*8 +: 8];
      @(negedge clk_sys); cpu_valid = 0;
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic mem_write_byte(input [31:0] addr, input [7:0] data);
    integer lane;
    begin
      lane = addr[1:0];
      @(negedge clk_sys);
      cpu_addr = addr; cpu_be = 4'h01 << lane; cpu_valid = 1; cpu_write = 1;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_line_read = 0;
      while (!cpu_ready) @(negedge clk_sys);
      @(negedge clk_sys); cpu_valid = 0; cpu_write = 0;
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic select_glyph(input [7:0] hi, input [7:0] lo);
    begin
      write_io(8'hA1, hi);
      write_io(8'hA3, lo);
      repeat (4) @(negedge clk_sys);
      while (font_req) @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  // ==== CHECKS ====

  task automatic read_cell(input [7:0] hi, input [7:0] lo, input [7:0] a5, output [7:0] data);
    begin
      write_io(8'hA1, hi);
      write_io(8'hA3, lo);
      write_io(8'hA5, a5);
      read_io(8'hA9, data);
    end
  endtask

  task automatic check_config_image;
    begin
      read_cell(8'h12, 8'h56, 8'h07, value);
      if (value !== 8'h01) fail("the mode cell 0x497 is not the firmware's own marker 0x01");
      read_cell(8'h72, 8'h57, 8'h27, value);
      if (value !== 8'h28) fail("the image-present cell 0x1CA7 is not the firmware's 0x28");
      read_cell(8'h71, 8'h57, 8'h27, value);
      if (value !== 8'hF0) fail("the size cell 0x1C67 does not encode a 32 MiB machine");
      read_cell(8'h71, 8'h57, 8'h2D, value);
      if (value !== 8'h78) fail("the size cell 0x1C6D is not the escape marker 0x78");
      read_cell(8'h71, 8'h57, 8'h2E, value);
      if (value !== 8'h10) fail("the escape low byte is not 32-16 = 16 MiB");
      read_cell(8'h71, 8'h57, 8'h2F, value);
      if (value !== 8'h00) fail("the escape high byte is not 0");
      read_cell(8'h20, 8'h56, 8'h00, value);
      if (value !== 8'h04) fail("the configuration seed overwrote the DIP record at 0x810");
    end
  endtask

  task automatic read_record(input [3:0] row, output [7:0] data);
    read_cell(8'h20, 8'h56, row, data);
  endtask

  task automatic write_record(input [3:0] row, input [7:0] data);
    begin
      write_io(8'hA1, 8'h20);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, row);
      write_io(8'hA9, data);
    end
  endtask

  initial begin
    repeat (3) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;

    // Code 0x89 entry: ANK class for one-byte 0x89-0x8B (io/cgrom.c:219-227).
    ioctl_download = 1;
    for (i = 0; i < 8; i = i + 1)
      send_word(27'h0003_0410 + i[26:0] * 2,
                {b128(ANK_A, i*2 + 1), b128(ANK_A, i*2)});
    for (i = 0; i < 8; i = i + 1)
      send_word(27'h0003_0890 + i[26:0] * 2,
                {b128(ANK_89, i*2 + 1), b128(ANK_89, i*2)});
    for (i = 0; i < 24; i = i + 1)
      send_word(27'h0003_0090 + i[26:0] * 2,
                {ANK_09_0B[383 - (i*2 + 1)*8 -: 8], ANK_09_0B[383 - (i*2)*8 -: 8]});
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk_sys);
    ioctl_download = 0;
    repeat (3) @(posedge clk_sys);
    if (!cpu_run) fail("cpu_run never asserted after the pack download");

    check_config_image;

    select_glyph(8'h71, 8'h57);
    write_io(8'hA5, 8'h27);
    write_io(8'hA9, 8'hFF);
    read_io(8'hA9, value);
    if (value !== 8'hFF) fail("the seed shadowed the guest's own write to cell 0x1C67");
    read_cell(8'h72, 8'h57, 8'h27, value);
    if (value !== 8'h28) fail("the write to 0x1C67 also moved the unwritten cell 0x1CA7");
    cfg_seed_reload = 1'b1;
    @(negedge clk_sys);
    cfg_seed_reload = 1'b0;
    @(negedge clk_sys);
    read_cell(8'h71, 8'h57, 8'h27, value);
    if (value !== 8'hF0) fail("cfg_seed_reload did not re-establish the seed at 0x1C67");
    read_cell(8'h71, 8'h57, 8'h2D, value);
    if (value !== 8'h78) fail("cfg_seed_reload disturbed the size cell 0x1C6D");

    // ITF stage-1A KANJI CG-RAM test wipes cells 0x810..0x81D; the re-POST's drive probe BANK4@0x1BB6 reads 0x815.
    for (r = 0; r < 14; r = r + 1) write_record(r[3:0], 8'h00);
    read_record(4'd5, value);
    if (value !== 8'h00) fail("the KANJI wipe write to record byte 5 (0x815) was not readable back");
    cfg_seed_reload = 1'b1;
    @(negedge clk_sys);
    cfg_seed_reload = 1'b0;
    @(negedge clk_sys);
    read_record(4'd5, value);
    if (value !== 8'hFF) fail("cfg_seed_reload did not re-answer record byte 5 (0x815) with 0xFF");
    for (r = 0; r < 14; r = r + 1) begin
      read_record(r[3:0], value);
      if (value !== RECORD_BYTES[r]) begin
        $display("FAIL: cfg_seed_reload re-answered record cell %0d as %02x, seeded %02x",
                 r, value, RECORD_BYTES[r]);
        errors = errors + 1;
      end
    end
    mem_write_byte(32'h000A_4001, 8'hFF);
    mem_read_byte(32'h000A_4001, value);
    if (value !== 8'hFF) fail("the window wipe of record row 0 was not echoed (write-through)");
    cfg_seed_reload = 1'b1;
    @(negedge clk_sys);
    cfg_seed_reload = 1'b0;
    @(negedge clk_sys);
    mem_read_byte(32'h000A_4001, value);
    if (value !== 8'h04) fail("cfg_seed_reload did not re-answer record row 0 with its image 0x04");

    select_glyph(8'h00, 8'h41);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      want = b128(ANK_A, r);
      if (value !== want) begin
        $display("FAIL: ANK code 0x0041 row %0d read %02x, FONT.ROM[0x800+0x41*16+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
    end
    write_io(8'hA5, 8'h10);
    read_io(8'hA9, value);
    if (value !== 8'h00)
      fail("ANK read with 0xA5 bit 4 set was not blank");

    select_glyph(8'h41, 8'h09);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      want = b256(JIS_A, r);
      if (value !== want) begin
        $display("FAIL: ver0.78 code 0x4109 row %0d read %02x, FONT.ROM[0x7C20+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
    end
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value !== 8'h00)
      fail("ver0.78 with the half set did not read back 0");

    select_glyph(8'h21, 8'h10);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      want = b256(KANJI, r);
      if (value !== want) begin
        $display("FAIL: kanji code 0x2110 left row %0d read %02x, FONT.ROM[0xCC20+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      want = b256(KANJI, 16 + r);
      if (value !== want) begin
        $display("FAIL: kanji code 0x2110 right row %0d read %02x, FONT.ROM[0xCC20+%0d] is %02x",
                 r, value, 16 + r, want);
        errors = errors + 1;
      end
    end

    select_glyph(8'h10, 8'h56);
    write_io(8'hA5, 8'h03);
    write_io(8'hA9, 8'h5A);
    read_io(8'hA9, value);
    if (value !== 8'h5A) fail("user CG write/read through port 0xA9");
    select_glyph(8'h00, 8'h56);
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value === 8'h5A) fail("a one-byte code 0x0056 read back user CG data");

    select_glyph(8'h00, 8'h41);
    for (r = 0; r < 16; r = r + 1) begin
      mem_read_byte(32'h000A_4000 + (r * 2 + 1), value);
      want = b128(ANK_A, r);
      if (value !== want) begin
        $display("FAIL: window ANK row %0d read %02x, the glyph byte is %02x",
                 r, value, want);
        errors = errors + 1;
      end
      // The even page of a ONE-BYTE code reads 0xFF on the Xe10, not the user-CG class's 0x8F
      // (docs/probes/KIT1-XE10-CG0-USERCG.TXT:533 `CGX 0001 P20=A97D P00=A97D W20E=6A4B`, CRC 6A4B = 16 x 0xFF).
      mem_read_byte(32'h000A_4000 + (r * 2), value);
      if (value !== 8'hFF)
        fail("window ANK low page is not the machine's 0xFF (KIT1-XE10-CG0-USERCG.TXT CGX 0001)");
    end
    // A one-byte code's window repeats every 64 bytes: where address bit 5 is set, even bytes read FF and odd
    // bytes 00, the glyph again at bit 5 clear (docs/probes/KIT13-XE10-CG4A.TXT:1456 `block 01: even FF, odd 00`,
    // the same in CG4B.TXT and for code 0042; the core read the glyph there, core/KIT13-CORE-9511e55a0-s3-CG4A.TXT:1456).
    for (i = 0; i < 4; i = i + 1) begin : ank_win64
      reg [11:0] blk;
      blk = (i == 0) ? 12'h020 : (i == 1) ? 12'h060 : (i == 2) ? 12'hFE0 : 12'h040;
      for (r = 0; r < 16; r = r + 1) begin
        want = blk[5] ? 8'h00 : b128(ANK_A, r);
        mem_read_byte(32'h000A_4000 + blk + (r * 2 + 1), value);
        if (value !== want) begin
          $display("FAIL: window ANK 0x0041 offset %03x read %02x, the Xe10 reads %02x (KIT13-XE10-CG4A.TXT:1456)",
                   blk + (r * 2 + 1), value, want);
          errors = errors + 1;
        end
        mem_read_byte(32'h000A_4000 + blk + (r * 2), value);
        if (value !== 8'hFF) begin
          $display("FAIL: window ANK 0x0041 offset %03x read %02x, the Xe10 reads FF (KIT13-XE10-CG4A.TXT:1456)",
                   blk + (r * 2), value);
          errors = errors + 1;
        end
      end
    end
    write_io(8'hA5, 8'h20);
    mem_read_byte(32'h000A_4027, value);
    if (value !== 8'h00) fail("window ANK 0x0041 +027 with 0xA5 bit 5 set is not 00 (KIT13-XE10-CG4A.TXT:1457)");
    mem_read_byte(32'h000A_4007, value);
    if (value !== b128(ANK_A, 3))
      fail("window ANK 0x0041 +007 with 0xA5 bit 5 set is not the glyph row (KIT13-XE10-CG4A.TXT:1457)");

    // A two-byte code with row byte 00 reads 16 zero bytes through the port, both halves, and the window, both
    // pages (docs/probes/KIT13-XE10-CG4A.TXT:1436 `CGX 2100 P20=6A0A P00=6A0A W20E=6A0A W20O=6A0A`, CG4B.TXT
    // alike; 6A0A is 16 x 0x00).
    // The font here is not blank where a column-0 code's JIS address wraps (row 0x55 at 0x40C00): the zeros do not
    // depend on the dump. 0x2180 and 0x7E00 read the same (docs/probes/LNX-XE10-CGJIS.TXT cases C2180, C7E00).
    select_glyph(8'h21, 8'h80);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x2180 port read with 0xA5 bit 5 set is not 00 (LNX-XE10-CGJIS.TXT C2180)");
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x2180 port read with 0xA5 bit 5 clear is not 00 (LNX-XE10-CGJIS.TXT C2180)");
    end
    select_glyph(8'h7E, 8'h00);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x7E00 port read with 0xA5 bit 5 set is not 00 (LNX-XE10-CGJIS.TXT C7E00)");
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x7E00 port read with 0xA5 bit 5 clear is not 00 (LNX-XE10-CGJIS.TXT C7E00)");
    end
    select_glyph(8'h21, 8'h00);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x2100 port read with 0xA5 bit 5 set is not 00 (KIT13-XE10-CG4A.TXT:1436)");
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      if (value !== 8'h00) fail("code 0x2100 port read with 0xA5 bit 5 clear is not 00 (KIT13-XE10-CG4A.TXT:1436)");
      mem_read_byte(32'h000A_4000 + (r * 2), value);
      if (value !== 8'h00) fail("code 0x2100 window even byte is not 00 (KIT13-XE10-CG4A.TXT:1436)");
      mem_read_byte(32'h000A_4000 + (r * 2 + 1), value);
      if (value !== 8'h00) fail("code 0x2100 window odd byte is not 00 (KIT13-XE10-CG4A.TXT:1436)");
    end

    // The half select must be driven here (0xA5 bit 5 SET -> the left half, cgrom.c:199). Row 0x09's even page
    // reads 0xFF on the Xe10 in every column kit 2 walked, 0xA1 = 0x01..0x2F, both halves
    // (docs/probes/KIT2-XE10-CG2-USERCG.TXT:758 `CGX 2109 P20=2195 P00=6A0A W20E=6A4B`); this code's column
    // 0x41 is past the walked ones and takes the row's answer.
    select_glyph(8'h41, 8'h09);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[4:0]);
      mem_read_byte(32'h000A_4000 + (r * 2 + 1), value);
      want = b256(JIS_A, r);
      if (value !== want) begin
        $display("FAIL: window ver0.78 row %0d read %02x, FONT.ROM[0x7C20+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
      mem_read_byte(32'h000A_4000 + (r * 2), value);
      if (value !== 8'hFF)
        fail("window ver0.78 row 0x09 low page is not the machine's 0xFF (KIT2-XE10-CG2-USERCG.TXT CGX xx09 W20E=6A4B)");
    end

    select_glyph(8'h21, 8'h10);
    for (r = 0; r < 16; r = r + 1) begin
      mem_read_byte(32'h000A_4000 + (r * 2), value);
      want = b256(KANJI, r);
      if (value !== want) begin
        $display("FAIL: window kanji left row %0d read %02x, FONT.ROM[0xCC20+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
      mem_read_byte(32'h000A_4000 + (r * 2 + 1), value);
      want = b256(KANJI, 16 + r);
      if (value !== want) begin
        $display("FAIL: window kanji right row %0d read %02x, FONT.ROM[0xCC20+%0d] is %02x",
                 r, value, 16 + r, want);
        errors = errors + 1;
      end
    end

    select_glyph(8'h41, 8'h09);
    write_io(8'hA5, 8'h20 | 8'h05);
    read_io(8'hA9, port_value);
    want = b256(JIS_A, 5);
    mem_read_byte(32'h000A_4000 + 11, value);
    if (port_value !== want)
      fail("port 0xA9 does not read the glyph byte");
    if (value !== port_value)
      fail("the window and port 0xA9 disagree about the same glyph byte");

    // 6. the port-0xA9 ver0.78 class mask is the FULL low byte: NP2kai's cgrom_ia9 tests `type = cr->code &
    // 0x00ff` (io/cgrom.c:197), so low byte 0x89-0x8B is NOT ver0.78 there and a two-byte code falls to the
    // JIS branch WITH the half offset (:208-217): the half clear reads the masked code's slot LEFT 16 bytes,
    // the half set its RIGHT 16.
    select_glyph(8'h41, 8'h8B);
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, 8'h20 | r[7:0]);
      read_io(8'hA9, value);
      want = b256(JIS_HALF, r);
      if (value !== want) begin
        $display("FAIL: code 0x418B left row %0d read %02x, the slot's left byte is %02x",
                 r, value, want);
        errors = errors + 1;
      end
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      want = b256(JIS_HALF, 16 + r);
      if (value !== want) begin
        $display("FAIL: code 0x418B right row %0d read %02x, the slot's right byte is %02x",
                 r, value, want);
        errors = errors + 1;
      end
    end
    // ... while a REAL ver0.78 code (low byte 0x0B) keeps the fall-through: the half set reads 0 and the half
    // clear reads the slot's LEFT half (io/cgrom.c:198-205) - the class ZUN's games actually draw with.
    select_glyph(8'h41, 8'h0B);
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value !== 8'h00)
      fail("ver0.78 code 0x410B with the half set read non-zero");
    write_io(8'hA5, 8'h23);
    read_io(8'hA9, value);
    want = b256(JIS_HALF, 3);
    if (value !== want)
      fail("ver0.78 code 0x410B with the half clear did not read the slot's left half");

    // One-byte 0x09-0x0B: the ANK class on the port as in the window (docs/probes/XE10CG3-XE10-CG-USERCG.TXT:729,873,921
    // `P20=P00=W20O=W00O`), with no fetch and no stall; NP2kai's zeroed slot (font/font.c:145-151) is refuted.
    for (i = 0; i < 3; i = i + 1) begin : ver078_ank
      reg [15:0] crc_l, crc_r;
      reg [7:0]  wb;
      integer    k;
      font_req_seen = 1'b0;
      write_io(8'hA1, 8'h00);
      write_io(8'hA3, 8'h09 + i[7:0]);
      if (cg_rd_hold !== 1'b0)
        fail("one-byte 0x09-0x0B stalled port 0xA9: the ANK table answers immediately");
      repeat (40) @(negedge clk_sys);
      if (font_req_seen)
        fail("one-byte 0x09-0x0B fetched a font block: it is the ANK class");
      crc_l = 16'hFFFF; crc_r = 16'hFFFF;
      for (r = 0; r < 16; r = r + 1) begin
        want = ANK_09_0B[383 - (i*16 + r)*8 -: 8];
        write_io(8'hA5, 8'h20 | r[7:0]);
        read_io(8'hA9, value);
        if (value !== want) begin
          $display("FAIL: one-byte 0x%02x row %0d (0xA5 bit 5 set) read %02x, the Xe10 reads the ANK byte %02x",
                   8'h09 + i, r, value, want);
          errors = errors + 1;
        end
        crc_l = crc_l ^ {value, 8'h00};
        for (k = 0; k < 8; k = k + 1) crc_l = crc_l[15] ? ((crc_l << 1) ^ 16'h1021) : (crc_l << 1);
        write_io(8'hA5, r[7:0]);
        read_io(8'hA9, value);
        if (value !== want) begin
          $display("FAIL: one-byte 0x%02x row %0d (0xA5 bit 5 clear) read %02x, the Xe10 reads the ANK byte %02x",
                   8'h09 + i, r, value, want);
          errors = errors + 1;
        end
        crc_r = crc_r ^ {value, 8'h00};
        for (k = 0; k < 8; k = k + 1) crc_r = crc_r[15] ? ((crc_r << 1) ^ 16'h1021) : (crc_r << 1);
        mem_read_byte(32'h000A_4000 + (r * 2 + 1), wb);
        if (wb !== value) begin
          $display("FAIL: one-byte 0x%02x row %0d: port 0xA9 read %02x, the window's odd byte %02x (the Xe10's P00 = W00O)",
                   8'h09 + i, r, value, wb);
          errors = errors + 1;
        end
      end
      if (crc_l !== ANK_09_0B_CRC[47 - i*16 -: 16] || crc_r !== ANK_09_0B_CRC[47 - i*16 -: 16]) begin
        $display("FAIL: one-byte 0x%02x port CRC P20=%04x P00=%04x, the Xe10 reads %04x (XE10CG3-XE10-CG-USERCG.TXT CGX 00%02x)",
                 8'h09 + i, crc_l, crc_r, ANK_09_0B_CRC[47 - i*16 -: 16], 8'h09 + i);
        errors = errors + 1;
      end
    end

    // 8. one-byte 0x89-0x8B is the ANK class on the port: past the unmasked ver0.78 test they take the one-
    // byte branch, which reads the ANK table at 0x80000 + code<<4 (io/cgrom.c:219-227) - the machine's own
    // FONT.ROM[0x890] bytes for code 0x89 - gated blank by 0xA5 bit 4.
    font_req_seen = 1'b0;
    write_io(8'hA1, 8'h00);
    write_io(8'hA3, 8'h89);
    if (cg_rd_hold !== 1'b0)
      fail("one-byte 0x89 stalled port 0xA9: the ANK table answers immediately");
    repeat (40) @(negedge clk_sys);
    if (font_req_seen)
      fail("one-byte 0x89 fetched a font block: it is the ANK class");
    if (cg_rd_hold !== 1'b0)
      fail("one-byte 0x89 stalled port 0xA9: the ANK table answers immediately");
    for (r = 0; r < 16; r = r + 1) begin
      write_io(8'hA5, r[7:0]);
      read_io(8'hA9, value);
      want = b128(ANK_89, r);
      if (value !== want) begin
        $display("FAIL: one-byte 0x89 row %0d read %02x, FONT.ROM[0x890+%0d] is %02x",
                 r, value, r, want);
        errors = errors + 1;
      end
    end
    write_io(8'hA5, 8'h10);
    read_io(8'hA9, value);
    if (value !== 8'h00)
      fail("ANK read for code 0x89 with 0xA5 bit 4 set was not blank");

    // 0d. the record IMAGE is the ITF's factory table (BANK4@0x4924) with the SUM-CHECK BYTE COMPUTED: row A
    // = -(sum of rows 1..9) mod 256, so the ITF's marker/sum check (BANK4@0xFC677-0xFC6B5) passes - the dump's
    // own 0x67 less the 2 that row 4's Sound "not used" bit adds (docs/dev/bios-setup.md "The Xe10 as found").
    begin
      integer sum, rr;
      sum = 0;
      for (rr = 1; rr <= 10; rr = rr + 1) begin
        read_record(rr[3:0], value);
        sum = sum + value;
      end
      if (sum[7:0] !== 8'h00) begin
        $display("FAIL: the Xe10 record's ten bytes sum to %04x, want 0 mod 256 (BANK4@0xFC689)", sum);
        errors = errors + 1;
      end
      read_record(4'd4, value);
      if (value !== 8'hCF)
        fail("the Xe10 record's row 4 is not 0xCF (factory 0xCD + Sound not used, as found)");
      read_record(4'd10, value);
      if (value !== 8'hE5)
        fail("the Xe10 record's computed sum byte is not 0xE5 (BANK4@0x4924's 0x67 - 2 + 0x80)");
      read_record(4'd8, value);
      if (value !== 8'hAA) fail("the record's marker high byte moved off 0xAA");

      read_record(4'd3, value);
      if (value !== 8'h81) fail("the record's row 3 is not 0x81 (BANK4@0x4924)");
      read_record(4'd12, value);
      if (value !== 8'h8A) fail("the record's row 0xC is not 0x8A");
    end

    // 0e. OUT 0xA9 with 1-byte 'V' (0x0056) must NOT corrupt user-gaiji 0x8056 (M20).
    write_io(8'hA1, 8'h80);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h00);
    write_io(8'hA9, 8'hA5);
    write_io(8'hA1, 8'h00);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h00);
    write_io(8'hA9, 8'h5A);
    write_io(8'hA1, 8'h80);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h00);
    read_io(8'hA9, value);
    if (value !== 8'hA5) begin
      $display("FAIL: 1-byte OUT 0xA9 to 0x0056 corrupted user-gaiji 0x8056: read %02x, want A5", value);
      errors = errors + 1;
    end

  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_CG_READ_PATH: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CG_READ_PATH: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_CG_READ_PATH: TIMEOUT");
  end

endmodule

`default_nettype wire
