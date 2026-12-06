`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OSD:
// The OSD's two stored selections, decoded: all eight RAM Size list positions select the guest size their label names, the list rotated so position 0 - what a card with no config file passes - is 16 MB instead of the 1 MB that cannot boot the firmware, with every size in the set still reachable exactly once; Floppy mode passes its list position through unchanged (0 = Auto (1M), the default, to 3 = 640K; pc9821_iobus decodes it). Keyboard position 0 is the US host layout and position 1 JIS. The two SETUP items: Text lines position 0 is 25 lines and position 1 20 (port 0x31 bit 3), Memory switch position 0 Initialise and position 1 Keep, each position 0 the measured Xe10 (0x31 = 0xF3).
//

module tb_pc9821_osd;

  // ==== DUT ====
  reg  [2:0] osd_ram_size = 3'd0;
  reg        osd_text_lines = 1'b0;
  reg        osd_msw_keep = 1'b0;
  wire       text_lines_20, msw_keep;
  reg  [1:0] osd_floppy_mode = 2'd0;
  reg        osd_kbd_layout = 1'b0;
  wire       kbd_layout_jis;
  wire [2:0] ram_size_code;
  wire [1:0] floppy_mode;

  pc9821_osd dut (
    .osd_ram_size (osd_ram_size),
    .osd_text_lines(osd_text_lines),
    .osd_msw_keep (osd_msw_keep),
    .osd_gdc_clock(1'b0),
    .osd_floppy_mode(osd_floppy_mode),
    .floppy_mode  (floppy_mode),
    .ram_size_code(ram_size_code),
    .text_lines_20(text_lines_20),
    .msw_keep     (msw_keep),
    .gdc_clock_5m (),
    
    .osd_kbd_layout(osd_kbd_layout),
    .kbd_layout_jis(kbd_layout_jis),
    .osd_cd_volume(3'd0),
    .osd_mt32_level(3'd0), .mt32_level_code(), .cd_volume_code()
  );

  integer errors = 0;

  function automatic integer code_mib(input [2:0] code);
    case (code)
      3'd0:    code_mib = 1;
      3'd1:    code_mib = 2;
      3'd2:    code_mib = 4;
      3'd3:    code_mib = 8;
      3'd4:    code_mib = 16;
      3'd5:    code_mib = 32;
      3'd6:    code_mib = 64;
      default: code_mib = 96;
    endcase
  endfunction

  // ==== CHECKS ====
  reg [2:0] want_code [0:7];
  integer   want_mib  [0:7];
  reg [2:0] seen      [0:7];
  integer   i, j;
  integer   dup;

  initial begin
    want_code[0] = 3'd4; want_mib[0] = 16;
    want_code[1] = 3'd5; want_mib[1] = 32;
    want_code[2] = 3'd6; want_mib[2] = 64;
    want_code[3] = 3'd7; want_mib[3] = 96;
    want_code[4] = 3'd0; want_mib[4] = 1;
    want_code[5] = 3'd1; want_mib[5] = 2;
    want_code[6] = 3'd2; want_mib[6] = 4;
    want_code[7] = 3'd3; want_mib[7] = 8;

    for (i = 0; i < 8; i = i + 1) begin
      osd_ram_size = i[2:0];
      #1;
      if (ram_size_code !== want_code[i]) begin
        $display("FAIL RAM Size entry %0d selects size code %0d, want %0d (its label says %0d MB)",
                 i, ram_size_code, want_code[i], want_mib[i]);
        errors = errors + 1;
      end
      seen[i] = ram_size_code;
    end

    for (i = 0; i < 8; i = i + 1) begin
      dup = 0;
      for (j = 0; j < 8; j = j + 1)
        if (seen[j] == seen[i]) dup = dup + 1;
      if (dup != 1) begin
        $display("FAIL size code %0d is reachable from %0d list positions, want exactly 1",
                 seen[i], dup);
        errors = errors + 1;
      end
    end

    osd_ram_size = 3'd0;
    #1;
    if (code_mib(ram_size_code) != 16) begin
      $display("FAIL a card with no stored config boots %0d MB, want 16 (this is the default)",
               code_mib(ram_size_code));
      errors = errors + 1;
    end
    if (code_mib(ram_size_code) == 1) begin
      $display("FAIL the default is 1 MB, which cannot boot the Xe10 firmware at all");
      errors = errors + 1;
    end

    // 4. The SETUP items. Position 0 of each is the measured Xe10 and SETUP's factory value
    //    (port 0x31 = 0xF3: bit 3 clear = 25 lines, bit 4 set = initialise, docs/probes/
    //    MEMSW.TXT `0031=F3`).
    osd_text_lines = 1'b0; osd_msw_keep = 1'b0;
    #1;
    if (text_lines_20 !== 1'b0 || msw_keep !== 1'b0) begin
      $display("FAIL SETUP items entry 0 (25 lines, Initialise) decode as %0b%0b",
               text_lines_20, msw_keep);
      errors = errors + 1;
    end
    osd_text_lines = 1'b1;
    #1;
    if (text_lines_20 !== 1'b1 || msw_keep !== 1'b0) begin
      $display("FAIL Text lines entry 1 is 20 lines alone, decode %0b%0b", text_lines_20, msw_keep);
      errors = errors + 1;
    end
    osd_text_lines = 1'b0; osd_msw_keep = 1'b1;
    #1;
    if (text_lines_20 !== 1'b0 || msw_keep !== 1'b1) begin
      $display("FAIL Memory switch entry 1 is Keep alone, decode %0b%0b", text_lines_20, msw_keep);
      errors = errors + 1;
    end
    osd_msw_keep = 1'b0;

    for (integer fm = 0; fm < 4; fm = fm + 1) begin
      osd_floppy_mode = fm[1:0];
      #1;
      if (floppy_mode !== fm[1:0]) begin
        $display("FAIL Floppy mode position %0d reads %0d", fm, floppy_mode);
        errors = errors + 1;
      end
    end

    osd_kbd_layout = 1'b0;
    #1;
    if (kbd_layout_jis !== 1'b0) begin
      $display("FAIL Keyboard entry 0 is US, but kbd_layout_jis=%0b", kbd_layout_jis);
      errors = errors + 1;
    end
    osd_kbd_layout = 1'b1;
    #1;
    if (kbd_layout_jis !== 1'b1) begin
      $display("FAIL Keyboard entry 1 is JIS, but kbd_layout_jis=%0b", kbd_layout_jis);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OSD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OSD: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_OSD: TIMEOUT");
  end

endmodule
