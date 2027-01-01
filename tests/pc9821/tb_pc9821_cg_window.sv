`timescale 1ns/1ps

// Sources: qemu-pc98/hw/display/pc98-vga.c cgwindow_set_addr/readb/writeb (:2913-3074) and
// NP2kai/mem/memtram.c (:13-101). Sources: qemu cgwindow_pattern_write/read (:2995-3026) and NP2kai
// cgrom_oa9/ia9 (:176-232) write/read the same font[] the window addresses. * Only a code whose low byte
// is 0x56/0x57 is writable, and for it the odd (high) offsets are the real storage while the even (low)
// offsets land on the reference's dummy page (qemu cgwindow_writeb gate, NP2kai memtram_wr8:98-102). * The
// window exists only at 0xA4000-0xA4FFF in the first MiB: an access just outside it is NOT the window's.

`default_nettype none

// ==== WHAT THIS PROVES ====
// The memory-mapped CG window at 0xA4000: a 32-byte repeating view of the glyph the CG registers select, the user CG RAM write/read path (and that only a user-CG code takes a store: window and port 0xA9 stores under a JIS, an ANK and a ver0.78 code leave the byte and the user-CG store unchanged), the code registers packing as A1 high / A3 low, the decode boundary at 0xA5000, a ready-then-response phase, and the ITF configuration record present on a fresh power-up store (the marker at window offsets 0x11/0x13 and the ten bytes the ITF sums, read before anything writes them). The configuration cells are re-seeded by the seed reload and by the platform reset: 0x811, written by the guest, reads C1 again and 0x81D FF, while the plain cell 0x820 keeps the guest's byte. It does NOT cover the ROM glyph classes: the ANK page is answered from the pack slice by tb_pc9821_cg_read_path. The even/low page is ASSERTED at the dummy byte the machine itself measures, 0x8F (docs/probes/VRAM.TXT, exactly this class; NP2kai has one dummy page shared by every class, io/cgrom.c:18): a store there vanishes and a read answers 0x8F.

module tb_pc9821_cg_window;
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
  reg        egc_enable = 1'b0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h00FF;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;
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
  wire [7:0] cg_win_dout;
  wire [7:0] cg_win_din;
  wire cg_win_we;
  reg [18:0] font_req_addr = 0;
  reg font_req = 0;
  reg font_word_valid = 0;
  reg [31:0] font_word_data = 32'd0;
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

  integer backend_writes = 0;
  reg [31:0] backend_last_addr = 0;
  integer window_hits = 0;
  integer window_captures = 0;
  always @(posedge clk_sys) begin
    if (mem_valid && mem_ready) begin
      backend_last_addr <= mem_addr;
      if (mem_write) backend_writes <= backend_writes + 1;
    end
    if (cg_win_rd && mem_valid) window_hits <= window_hits + 1;
    if (cg_win_rd || cg_win_we) window_captures <= window_captures + 1;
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
      .egc_enable(egc_enable), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask),
      .egc_bg(egc_bg), .egc_sft(egc_sft), .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we),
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

  reg io_wr = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_access_page_t;
  wire vsync_active, disp_on, vsync_irq;
  reg vsync_irq_arm = 0;
  wire [15:0] dbg_sad;
  wire [7:0] dbg_pitch;
  wire dbg_col40, dbg_disp;
  wire v_hs, v_vs, v_de;

  pc9821_gdc_text_dut dut_gdc (
      .clk_sys(clk_sys), .rst_n_sys(!reset),
      .boot_order_sel(3'd0),
      .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(1'b0), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .tram_cpu_addr(tram_addr), .tram_cpu_din(tram_din),
      .tram_cpu_we(tram_we), .tram_cpu_dout(tram_dout),
      .font_ld_addr(font_addr), .font_ld_data(font_data), .font_ld_we(font_we),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .cg_record_restore(1'b0),
      .cfg_seed_en(1'b1), .cfg_ram_mib(7'd32), .cfg_seed_reload(cfg_seed_reload),
      .vsync_active(vsync_active), .vsync_irq_arm(vsync_irq_arm),
      .vsync_irq(vsync_irq), .disp_on(disp_on), .gfx_access_page(gfx_access_page_t),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40),
      .dbg_disp(dbg_disp),
      .hs_out(v_hs), .vs_out(v_vs), .de_out(v_de)
  );

  integer errors = 0;

  always @(posedge clk_sys)
    if (cpu_ready && (cpu_resp_valid || cpu_line_word_valid))
      $fatal(1, "ready and response in the same cycle");

  reg [7:0] rval;
  reg       cfg_seed_reload = 1'b0;
  reg [31:0] backend_addr_before;
  integer   sum_stride1, sum_stride2, sum_powerup;
  // Double-sourced: BANK4@0x4924 with its count byte at 0x4923, and QEMU's pc98bios/memsw.inc replayed from
  // a real Xa7C9W.
  localparam [7:0] RECORD_BYTES [0:9] = '{8'hc1, 8'h8c, 8'h81, 8'hcd, 8'hff,
                                          8'h00, 8'h00, 8'haa, 8'h55, 8'h67};
  // The record a fresh power-up store holds: the factory table above with the one item the owner's Xe10 as
  // found differs in, Sound "not used" (docs/dev/bios-setup.md "The Xe10 as found"; its 0x881E reads 0x7C in
  // docs/probes/XE10CFG-XE10-CFG0.TXT).
  localparam [7:0] POWERUP_RECORD [0:9] = '{8'hc1, 8'h0c, 8'h81, 8'hcf, 8'hff,
                                            8'h00, 8'h00, 8'haa, 8'h55, 8'he5};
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

  task automatic mem_write_byte(input [31:0] addr, input [7:0] data);
    integer lane;
    begin
      lane = addr[1:0];
      @(negedge clk_sys);
      cpu_addr = addr; cpu_din = {24'd0, data} << (lane * 8);
      cpu_be = 4'b0001 << lane; cpu_valid = 1; cpu_write = 1;
      cpu_line_read = 0;
      while (!cpu_ready) @(negedge clk_sys);
      @(negedge clk_sys); cpu_valid = 0; cpu_write = 0; cpu_be = 4'hF;
      repeat (4) @(negedge clk_sys);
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

  task automatic select_code(input [7:0] hi, input [7:0] lo, input [7:0] a5);
    begin
      write_io(8'hA1, hi);
      write_io(8'hA3, lo);
      write_io(8'hA5, a5);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (3) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;

    ioctl_download = 1;
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk_sys);
    ioctl_download = 0;
    repeat (3) @(posedge clk_sys);
    if (!cpu_run) begin
      fail("cpu_run never asserted after the pack download");
    end

    // Contract: BANK4@0xFC677-0xFC681 reads es:0x11/0x13 and compares 0xAA55; BANK4@0xFC699-0xFC6B5 sums es:[3],[5]..[0x15] to zero (table BANK4@0x4924, count 0x4923).
    select_code(8'h20, 8'h56, 8'h08);
    mem_read_byte(32'h000A_4011, rval);
    if (rval !== 8'hAA)
      fail("power-up record: marker high byte at window offset 0x11");
    mem_read_byte(32'h000A_4013, rval);
    if (rval !== 8'h55)
      fail("power-up record: marker low byte at window offset 0x13");
    sum_powerup = 0;
    for (integer k = 0; k < 10; k = k + 1) begin
      mem_read_byte(32'h000A_4000 + 3 + k * 2, rval);
      if (rval !== POWERUP_RECORD[k])
        fail("power-up record byte at the ITF's own window offset");
      sum_powerup = sum_powerup + rval;
    end
    if (sum_powerup[7:0] !== 8'h00)
      fail("power-up record sum is not zero mod 256 (the ITF's own test)");
    if (sum_powerup !== 16'h0500)
      fail("power-up record sum is not 0x500");

    select_code(8'h10, 8'h56, 8'h03);
    mem_write_byte(32'h000A_4007, 8'h5A);
    read_io(8'hA9, rval);
    if (rval !== 8'h5A)
      fail("window write did not appear at port 0xA9");

    write_io(8'hA9, 8'h3C);
    mem_read_byte(32'h000A_4007, rval);
    if (rval !== 8'h3C)
      fail("0xA9 write did not appear in the window at offset 0x07");
    mem_read_byte(32'h000A_4027, rval);
    if (rval !== 8'h3C) fail("window 32-byte repeat (0x07 vs 0x27)");
    mem_read_byte(32'h000A_4047, rval);
    if (rval !== 8'h3C) fail("window 32-byte repeat (0x07 vs 0x47)");
    mem_read_byte(32'h000A_4FE7, rval);
    if (rval !== 8'h3C) fail("window 32-byte repeat across the whole 4 KiB");

    mem_write_byte(32'h000A_4006, 8'h77);
    mem_read_byte(32'h000A_4006, rval);
    // ASSERTED: the machine measured 0x8F here in exactly this class (docs/probes/VRAM.TXT: even writes
    // dropped, even reads 0x8F) and NP2kai has ONE dummy page shared by every class (io/cgrom.c:18,43-48).
    if (rval !== 8'h8F)
      fail("the even/low page is not the machine's dummy 0x8F: a store there must vanish");

    mem_read_byte(32'h000A_4007, rval);
    if (rval !== 8'h3C) fail("even-offset write clobbered the odd-offset byte");

    // Only user-CG codes are writable: qemu cgwindow_writeb, NP2kai memtram_wr8:98-102, cgrom_oa9.
    begin : ro_codes
      reg [7:0] hi_c [0:2];
      reg [7:0] lo_c [0:2];
      reg [7:0] before_w, before_p, after_w, after_p;
      hi_c[0] = 8'h10; lo_c[0] = 8'h10;
      hi_c[1] = 8'h00; lo_c[1] = 8'h41;
      hi_c[2] = 8'h10; lo_c[2] = 8'h0A;
      for (integer q = 0; q < 3; q = q + 1) begin
        select_code(hi_c[q], lo_c[q], 8'h03);
        mem_read_byte(32'h000A_4007, before_w);
        read_io(8'hA9, before_p);
        if ((^before_w === 1'bx) || (^before_p === 1'bx))
          fail("read-only code: the selected byte reads X, so the store check below would be vacuous");
        mem_write_byte(32'h000A_4007, ~before_w);
        write_io(8'hA9, ~before_p);
        mem_read_byte(32'h000A_4007, after_w);
        read_io(8'hA9, after_p);
        $display("NOTE cg_window: code %02x%02x row 3: window %02x -> %02x, port %02x -> %02x after the stores",
                 hi_c[q], lo_c[q], before_w, after_w, before_p, after_p);
        if (after_w !== before_w) fail("a window store under a non-user-CG code changed the selected byte");
        if (after_p !== before_p) fail("a port 0xA9 store under a non-user-CG code changed the selected byte");
      end
      select_code(8'h10, 8'h56, 8'h03);
      mem_read_byte(32'h000A_4007, rval);
      if (rval !== 8'h3C) fail("a store under a read-only code landed in the user-CG store");
    end

    // ITF: record `c1 8c 81 cd ff 00 00 aa 55 67` (BANK4@0x4924, count 0x4923; QEMU pc98bios/memsw.inc from a real Xa7C9W) at odd offsets 3..0x15; sum loop BANK4@0xFC699-0xFC6B3 (`47 47` at 0xFC69F).
    select_code(8'h20, 8'h56, 8'h08);
    for (integer k = 0; k < 10; k = k + 1)
      mem_write_byte(32'h000A_4000 + 3 + k * 2, RECORD_BYTES[k]);
    for (integer k = 0; k < 10; k = k + 1) begin
      mem_read_byte(32'h000A_4000 + 3 + k * 2, rval);
      if (rval !== RECORD_BYTES[k])
        fail("configuration record byte did not read back at the ITF's offset");
    end
    mem_read_byte(32'h000A_4011, rval);
    if (rval !== 8'hAA) fail("marker high byte is not at window offset 0x11");
    mem_read_byte(32'h000A_4013, rval);
    if (rval !== 8'h55) fail("marker low byte is not at window offset 0x13");
    sum_stride1 = 0;
    for (integer k = 1; k <= 10; k = k + 1) begin
      mem_read_byte(32'h000A_4000 + k, rval);
      sum_stride1 = sum_stride1 + rval;
    end
    sum_stride2 = 0;
    for (integer k = 0; k < 10; k = k + 1) begin
      mem_read_byte(32'h000A_4000 + 3 + k * 2, rval);
      sum_stride2 = sum_stride2 + rval;
    end
    $display("CGW record sum: consecutive-offsets=%02x the-ITF's-odd-offsets=%02x (00 is the pass condition)",
             sum_stride1[7:0], sum_stride2[7:0]);
    if (sum_stride2[7:0] !== 8'h00)
      fail("the ten record bytes written through the window do not sum to zero");

    // The configuration cells are seeded again at every reset until the guest writes them (docs/dev/bios-setup.md):
    // the record cell 0x811 the guest wrote, and 0x81D it did not. 0x820, the next code's first row, is plain RAM.
    select_code(8'h20, 8'h57, 8'h20);
    mem_write_byte(32'h000A_4001, 8'h6D);
    for (integer pass = 0; pass < 2; pass = pass + 1) begin
      select_code(8'h20, 8'h56, 8'h08);
      mem_write_byte(32'h000A_4003, 8'hAB);
      mem_read_byte(32'h000A_4003, rval);
      if (rval !== 8'hAB) fail("a record write did not read back before the re-seed");
      if (pass == 0) begin                     // the seed reload alone
        @(negedge clk_sys); cfg_seed_reload = 1;
        @(negedge clk_sys); cfg_seed_reload = 0;
      end else begin                           // the platform reset
        reset = 1;
        repeat (4) @(posedge clk_sys);
        reset = 0;
        repeat (4) @(posedge clk_sys);
        if (!cpu_run) fail("the platform reset lost the pack: cpu_run low after a warm reset");
      end
      select_code(8'h20, 8'h56, 8'h08);
      mem_read_byte(32'h000A_4003, rval);
      if (rval !== RECORD_BYTES[0]) fail("store 0x811 does not read the seed C1 after the re-seed");
      mem_read_byte(32'h000A_401B, rval);
      if (rval !== 8'hFF) fail("store 0x81D does not read the seed FF after the re-seed");
      select_code(8'h20, 8'h57, 8'h20);
      mem_read_byte(32'h000A_4001, rval);
      if (rval !== 8'h6D) fail("store 0x820 lost the guest's byte to the re-seed");
    end

    select_code(8'h10, 8'h56, 8'h23);
    mem_read_byte(32'h000A_4007, rval);
    if (rval === 8'h3C) fail("left/right halves of the window alias");
    write_io(8'hA9, 8'h11);
    mem_read_byte(32'h000A_4007, rval);
    if (rval !== 8'h11) fail("left-half 0xA9 write missing from the window");
    select_code(8'h10, 8'h56, 8'h03);
    mem_read_byte(32'h000A_4007, rval);
    if (rval !== 8'h3C) fail("right half lost its byte after a half switch");

    select_code(8'h11, 8'h56, 8'h03);
    mem_read_byte(32'h000A_4007, rval);
    if (rval === 8'h3C) fail("window pages alias (page 0x11 sees page 0x10)");
    select_code(8'h10, 8'h56, 8'h03);

    // The decode stops at 0xA4FFF in both directions: the window must not capture an access just past its top,
    // and just past its top the MACHINE has an ABSENT region, not ordinary memory - it reads 0xFF and discards
    // stores (docs/probes/VRAM.TXT:141-142, `A600wrote= 00 FF 55 AA` / `got= FF FF FF FF`, reproduced in
    // VRAM2.TXT:153-154, with the neighbouring A000/A200 TRAM and A800/B000/B800 plane rows round-tripping in
    // the same capture).
    window_captures = 0;
    backend_writes = 0;
    backend_addr_before = backend_last_addr;
    mem_write_byte(32'h000A_5000, 8'h99);
    if (backend_writes != 0)
      fail("0xA5000 store reached the ordinary backend: the machine discards it");
    if (backend_last_addr !== backend_addr_before)
      fail("0xA5000 store was translated onto the ordinary backend");
    if (window_captures != 0) fail("0xA5000 store was captured by the CG window");
    mem_read_byte(32'h000A_5000, rval);
    if (rval !== 8'hFF)
      fail("0xA5000 did not answer the machine's all-ones absent value");
    if (backend_last_addr !== backend_addr_before)
      fail("0xA5000 read reached the ordinary backend");
    if (window_captures != 0) fail("0xA5000 read was captured by the CG window");
    mem_read_byte(32'h000A_4007, rval);
    if (rval !== 8'h3C) fail("window byte changed by an out-of-window store");

    window_hits = 0;
    backend_addr_before = backend_last_addr;
    mem_read_byte(32'h000A_4FFF, rval);
    if (window_hits != 0) fail("window-boundary read leaked to the backend");
    if (backend_last_addr !== backend_addr_before)
      fail("window-boundary read reached the ordinary backend");

    // One-byte codes 0x0056/0x0057 ignore port 0xA9 and 0xA4000 window writes and never overwrite
    // two-byte user gaiji 0x8056/0x8057 (docs/probes/LNX-XE10-CG_A9_1B.TXT:1168-1252).
    begin : cg_a9_1b
      // Seed 0x8056 (row 0x0F=0xA5, 0x2F=0x3C) and 0x8057 (row 0x0F=0xC3, 0x2F=0x69).
      select_code(8'h80, 8'h56, 8'h0F); write_io(8'hA9, 8'hA5);
      read_io(8'hA9, rval); if (rval !== 8'hA5) fail("CG_A9_1B: seed 8056/0F");
      write_io(8'hA5, 8'h2F); write_io(8'hA9, 8'h3C);
      read_io(8'hA9, rval); if (rval !== 8'h3C) fail("CG_A9_1B: seed 8056/2F");

      select_code(8'h80, 8'h57, 8'h0F); write_io(8'hA9, 8'hC3);
      read_io(8'hA9, rval); if (rval !== 8'hC3) fail("CG_A9_1B: seed 8057/0F");
      write_io(8'hA5, 8'h2F); write_io(8'hA9, 8'h69);
      read_io(8'hA9, rval); if (rval !== 8'h69) fail("CG_A9_1B: seed 8057/2F");

      // PORT_1B_0056: OUT 0xA9 under 1-byte 0x0056 must leave 0x8056 unchanged (:1205 `O 0xa5`, :1208 `O 0x3c`).
      select_code(8'h00, 8'h56, 8'h0F); write_io(8'hA9, 8'h5A);
      write_io(8'hA5, 8'h2F);           write_io(8'hA9, 8'h7E);
      select_code(8'h80, 8'h56, 8'h0F); read_io(8'hA9, rval);
      if (rval !== 8'hA5) fail("CG_A9_1B: 1-byte 0056 OUT 0xA9 clobbered 8056/0F");
      write_io(8'hA5, 8'h2F);           read_io(8'hA9, rval);
      if (rval !== 8'h3C) fail("CG_A9_1B: 1-byte 0056 OUT 0xA9 clobbered 8056/2F");

      // PORT_1B_0057: OUT 0xA9 under 1-byte 0x0057 must leave 0x8057 unchanged (:1229 `O 0xc3`, :1232 `O 0x69`).
      select_code(8'h00, 8'h57, 8'h0F); write_io(8'hA9, 8'h11);
      write_io(8'hA5, 8'h2F);           write_io(8'hA9, 8'h22);
      select_code(8'h80, 8'h57, 8'h0F); read_io(8'hA9, rval);
      if (rval !== 8'hC3) fail("CG_A9_1B: 1-byte 0057 OUT 0xA9 clobbered 8057/0F");
      write_io(8'hA5, 8'h2F);           read_io(8'hA9, rval);
      if (rval !== 8'h69) fail("CG_A9_1B: 1-byte 0057 OUT 0xA9 clobbered 8057/2F");

      // WIN_1B_0056: window writes 0xA401F/0xA403F under 0x0056 read FF at 0xA401E (:1241) and leave 0x8056 (:1249, :1252).
      select_code(8'h00, 8'h56, 8'h0F);
      mem_write_byte(32'h000A_401F, 8'hE1);
      mem_write_byte(32'h000A_403F, 8'hD2);
      mem_read_byte(32'h000A_401E, rval);
      if (rval !== 8'hFF) fail("CG_A9_1B: 1-byte 0056 low window byte 0xA401E != FF");
      select_code(8'h80, 8'h56, 8'h0F); read_io(8'hA9, rval);
      if (rval !== 8'hA5) fail("CG_A9_1B: 1-byte 0056 window write clobbered 8056/0F");
      write_io(8'hA5, 8'h2F);           read_io(8'hA9, rval);
      if (rval !== 8'h3C) fail("CG_A9_1B: 1-byte 0056 window write clobbered 8056/2F");
    end
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_CG_WINDOW: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_CG_WINDOW: FAIL (%0d errors)", errors);
  end

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_CG_WINDOW: TIMEOUT");
  end

endmodule

`default_nettype wire
