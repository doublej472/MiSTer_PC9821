// OSD list positions decoded to core settings; position 0 is the default (a card with no config passes 0).

`default_nettype none

module pc9821_osd #(
  parameter CD_AUDIO_EN = 1'b0
) (
  input  wire [2:0] osd_ram_size,
  input  wire       osd_gdc_clock,
  input  wire       osd_text_lines,
  input  wire       osd_msw_keep,
  input  wire [1:0] osd_floppy_mode,
  input  wire       osd_kbd_layout,
  input  wire [2:0] osd_snd86_level,
  input  wire [2:0] osd_beep_level,
  input  wire [2:0] osd_cd_volume,
  input  wire       osd_sound_board,
  input  wire [2:0] osd_mt32_level,
  output reg  [2:0] ram_size_code,
  // Port 0x31 bit 7 CLEAR = 5 MHz GDC clock.
  output wire       gdc_clock_5m,
  // Port 0x31 bit 3 SET = 20 text lines.
  output wire       text_lines_20,
  output wire       msw_keep,
  output wire [1:0] floppy_mode,
  output wire       kbd_layout_jis,
  output wire [4:0] snd86_level_code,
  output wire [4:0] beep_level_code,
  output wire [4:0] cd_volume_code,
  output wire [4:0] mt32_level_code,
  // Position 1 fits the Speak Board instead of the PC-9801-86.
  output wire       sound_spb
);

  always @* begin
    case (osd_ram_size)
      3'd0:    ram_size_code = 3'd4;
      3'd1:    ram_size_code = 3'd5;
      3'd2:    ram_size_code = 3'd6;
      3'd3:    ram_size_code = 3'd7;
      3'd4:    ram_size_code = 3'd0;
      3'd5:    ram_size_code = 3'd1;
      3'd6:    ram_size_code = 3'd2;
      default: ram_size_code = 3'd3;
    endcase
  end

  assign gdc_clock_5m = osd_gdc_clock;

  // Position 0 matches the measured Xe10 (port 0x31 = 0xF3, docs/probes/MEMSW.TXT; SETUP default BANK3@0x09F0).
  assign text_lines_20 = osd_text_lines;
  assign msw_keep = osd_msw_keep;
  // Floppy mode 1M = SETUP's value 0x861E = 0x76 on the measured Xe10 (docs/probes/PORTS.TXT:258).
  assign floppy_mode = osd_floppy_mode;

  assign kbd_layout_jis = osd_kbd_layout;

  assign sound_spb = osd_sound_board;

  // CD-DA position 3 (-6 dB) is NP2kai's default: davolume 128/255 (cbus/ideio.c:1738-1740, sdl/ini.c:704).
  function automatic [4:0] level_code(input [2:0] pos);
    case (pos)
      3'd0:    level_code = 5'd31;
      3'd1:    level_code = 5'd30;
      3'd2:    level_code = 5'd29;
      3'd3:    level_code = 5'd28;
      3'd4:    level_code = 5'd27;
      3'd5:    level_code = 5'd26;
      3'd6:    level_code = 5'd25;
      default: level_code = 5'd0;
    endcase
  endfunction

  assign snd86_level_code = level_code(osd_snd86_level);
  assign beep_level_code  = level_code(osd_beep_level);
  assign cd_volume_code   = CD_AUDIO_EN ? level_code(osd_cd_volume) : 5'd0;
  assign mt32_level_code  = level_code(osd_mt32_level);

endmodule

`default_nettype wire
