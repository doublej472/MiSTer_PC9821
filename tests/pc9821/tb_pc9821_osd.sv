`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OSD:
// The OSD's stored selections, decoded from `status[127:0]`: all eight RAM Size list positions select the guest size their label names, the list rotated so position 0 - what a card with no config file passes - is 16 MB instead of the 1 MB that cannot boot the firmware, with every size in the set still reachable exactly once; Floppy mode passes its list position through unchanged (0 = Auto (1M), the default, to 3 = 640K; pc9821_iobus decodes it). The two SETUP items: Text lines position 0 is 25 lines and position 1 20 (port 0x31 bit 3), Memory switch position 0 Initialise and position 1 Keep, each position 0 the measured Xe10 (0x31 = 0xF3). Every centralized status[] field (reset, CPU speed, aspect, GDC clock, boot order, scale, 200-line mode, IDE bank 1 with CDROM_EN gating, I/O timing, analog video, scanlines, sound board, MT32-Pi controls, output level, input controller/keymap reset, and 15 kHz deflicker/H/V offsets) decodes its exact CONF_STR bit slice without cross-talk.
//

module tb_pc9821_osd;

  // ==== DUT ====
  reg  [127:0] status = 128'd0;
  wire         hps_reset_req;
  wire  [3:0]  cpu_speed_sel;
  wire  [1:0]  aspect_sel;
  wire         gdc_clock_5m;
  wire  [2:0]  boot_order_sel;
  wire  [1:0]  scale_sel;
  wire         gfx_line_double;
  wire  [2:0]  ram_size_code;
  wire  [4:0]  cd_volume_code;
  wire         ide_bank1_hdd;
  wire         ide_bank1_hdd_nocd;
  wire         text_lines_20;
  wire         msw_keep;
  wire  [1:0]  floppy_mode;
  wire  [4:0]  snd86_level_code;
  wire  [4:0]  beep_level_code;
  wire         io_timing_xe10;
  wire  [1:0]  video_sel;
  wire  [1:0]  video_scanlines;
  wire         sound_spb;
  wire         mt32_off;
  wire  [4:0]  mt32_level_code;
  wire         mt32_fluidsynth;
  wire  [1:0]  mt32_rom;
  wire  [2:0]  mt32_soundfont;
  wire  [1:0]  mt32_info;
  wire  [1:0]  out_level;
  wire  [2:0]  input_ctrl_mode;
  wire  [1:0]  input_mouse_speed;
  wire         input_kmp_reset;
  wire  [1:0]  video_df;
  wire  [3:0]  video_hoff;
  wire  [3:0]  video_voff;

  pc9821_osd #(.CDROM_EN(1'b1), .CD_AUDIO_EN(1'b0)) dut (
    .status          (status),
    .hps_reset_req   (hps_reset_req),
    .cpu_speed_sel   (cpu_speed_sel),
    .aspect_sel      (aspect_sel),
    .gdc_clock_5m    (gdc_clock_5m),
    .boot_order_sel  (boot_order_sel),
    .scale_sel       (scale_sel),
    .gfx_line_double (gfx_line_double),
    .ram_size_code   (ram_size_code),
    .cd_volume_code  (cd_volume_code),
    .ide_bank1_hdd   (ide_bank1_hdd),
    .text_lines_20   (text_lines_20),
    .msw_keep        (msw_keep),
    .floppy_mode     (floppy_mode),
    .snd86_level_code(snd86_level_code),
    .beep_level_code (beep_level_code),
    .io_timing_xe10  (io_timing_xe10),
    .video_sel       (video_sel),
    .video_scanlines (video_scanlines),
    .sound_spb       (sound_spb),
    .mt32_off        (mt32_off),
    .mt32_level_code (mt32_level_code),
    .mt32_fluidsynth (mt32_fluidsynth),
    .mt32_rom        (mt32_rom),
    .mt32_soundfont  (mt32_soundfont),
    .mt32_info       (mt32_info),
    .out_level       (out_level),
    .input_ctrl_mode (input_ctrl_mode),
    .input_mouse_speed(input_mouse_speed),
    .input_kmp_reset (input_kmp_reset),
    .video_df        (video_df),
    .video_hoff      (video_hoff),
    .video_voff      (video_voff)
  );

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_osd #(.CDROM_EN(1'b0), .CD_AUDIO_EN(1'b0)) dut_nocd (
    .status          (status),
    .ide_bank1_hdd   (ide_bank1_hdd_nocd)
  );
  /* verilator lint_on PINCONNECTEMPTY */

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
      status[63:61] = i[2:0];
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

    status[63:61] = 3'd0;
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
    status[68] = 1'b0; status[69] = 1'b0;
    #1;
    if (text_lines_20 !== 1'b0 || msw_keep !== 1'b0) begin
      $display("FAIL SETUP items entry 0 (25 lines, Initialise) decode as %0b%0b",
               text_lines_20, msw_keep);
      errors = errors + 1;
    end
    status[68] = 1'b1;
    #1;
    if (text_lines_20 !== 1'b1 || msw_keep !== 1'b0) begin
      $display("FAIL Text lines entry 1 is 20 lines alone, decode %0b%0b", text_lines_20, msw_keep);
      errors = errors + 1;
    end
    status[68] = 1'b0; status[69] = 1'b1;
    #1;
    if (text_lines_20 !== 1'b0 || msw_keep !== 1'b1) begin
      $display("FAIL Memory switch entry 1 is Keep alone, decode %0b%0b", text_lines_20, msw_keep);
      errors = errors + 1;
    end
    status[69] = 1'b0;

    for (integer fm = 0; fm < 4; fm = fm + 1) begin
      status[72:71] = fm[1:0];
      #1;
      if (floppy_mode !== fm[1:0]) begin
        $display("FAIL Floppy mode position %0d reads %0d", fm, floppy_mode);
        errors = errors + 1;
      end
    end
    status[72:71] = 2'd0;

    // 5. All centralized status[] bit-slice outputs and CDROM_EN gating.
    status = 128'd0;
    #1;
    if (hps_reset_req !== 1'b0 || cpu_speed_sel !== 4'd0 || aspect_sel !== 2'd0 ||
        gdc_clock_5m !== 1'b0 || boot_order_sel !== 3'd0 || scale_sel !== 2'd0 ||
        gfx_line_double !== 1'b0 || ide_bank1_hdd !== 1'b0 || ide_bank1_hdd_nocd !== 1'b1 ||
        io_timing_xe10 !== 1'b0 || video_sel !== 2'd0 || video_scanlines !== 2'd0 ||
        sound_spb !== 1'b0 || mt32_off !== 1'b0 || mt32_fluidsynth !== 1'b0 ||
        mt32_rom !== 2'd0 || mt32_soundfont !== 3'd0 || mt32_info !== 2'd0 ||
        out_level !== 2'd0 || input_ctrl_mode !== 3'd0 || input_mouse_speed !== 2'd0 ||
        input_kmp_reset !== 1'b0 ||
        video_df !== 2'd0 || video_hoff !== 4'd0 || video_voff !== 4'd0 ||
        cd_volume_code !== 5'd0 || snd86_level_code !== 5'd31 ||
        beep_level_code !== 5'd31 || mt32_level_code !== 5'd31) begin
      $display("FAIL zero status[] did not produce default decoded outputs");
      errors = errors + 1;
    end

    status[0]       = 1'b1;
    status[17:14]   = 4'hA;
    status[23:22]   = 2'd2;
    status[32]      = 1'b1;
    status[42:40]   = 3'd5;
    status[46:45]   = 2'd3;
    status[52]      = 1'b1;
    status[67]      = 1'b1;
    status[79]      = 1'b1;
    status[81:80]   = 2'd3;
    status[83:82]   = 2'd2;
    status[84]      = 1'b1;
    status[85]      = 1'b1;
    status[89]      = 1'b1;
    status[91:90]   = 2'd2;
    status[94:92]   = 3'd6;
    status[96:95]   = 2'd3;
    status[98:97]   = 2'd2;
    status[102:100] = 3'd4;
    status[103]     = 1'b1;
    status[105:104] = 2'd2;
    status[109:106] = 4'hC;
    status[113:110] = 4'h9;
    status[115:114] = 2'd2;
    #1;
    if (hps_reset_req !== 1'b1 || cpu_speed_sel !== 4'hA || aspect_sel !== 2'd2 ||
        gdc_clock_5m !== 1'b1 || boot_order_sel !== 3'd5 || scale_sel !== 2'd3 ||
        gfx_line_double !== 1'b1 || ide_bank1_hdd !== 1'b1 || ide_bank1_hdd_nocd !== 1'b1 ||
        io_timing_xe10 !== 1'b1 || video_sel !== 2'd3 || video_scanlines !== 2'd2 ||
        sound_spb !== 1'b1 || mt32_off !== 1'b1 || mt32_fluidsynth !== 1'b1 ||
        mt32_rom !== 2'd2 || mt32_soundfont !== 3'd6 || mt32_info !== 2'd3 ||
        out_level !== 2'd2 || input_ctrl_mode !== 3'd4 || input_mouse_speed !== 2'd2 ||
        input_kmp_reset !== 1'b1 ||
        video_df !== 2'd2 || video_hoff !== 4'hC || video_voff !== 4'h9) begin
      $display("FAIL centralized status[] slice mismatch");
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
