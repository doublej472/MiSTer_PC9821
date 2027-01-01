// Decodes MiSTer `hps_io` `status[127:0]` OSD bit fields into core settings. Position 0 is the
// default for every option field.
//
// Port contract:
// - Clock / reset: purely combinational (no clock, no reset, no internal state).
// - Handshake: continuous combinational decode from `status[127:0]` bit fields to core outputs.
//   `status[0]` (`T[0]`/`R[0]` -> `hps_reset_req`) and `status[103]` (`T[103]` -> `input_kmp_reset`)
//   are 1-cycle HPS action strobes passed through combinationally as pulses (downstream consumers
//   edge-detect / pulse-handle them); all other `status` fields are held option levels where value 0
//   selects the default setting.
// - Latency / mode asymmetry: 0-cycle combinational latency; when `CD_AUDIO_EN == 1'b0`,
//   `cd_volume_code` is forced to `5'd0` (Off); when `CDROM_EN == 1'b0`, `ide_bank1_hdd` is
//   forced to `1'b1` (HDD2).
// - Packing / valid ranges (`status[127:0]` slices match `CONF_STR` in `z486_mister.sv`):
//   - `status[0]`       -> `hps_reset_req`: Reset / Reset and close OSD action.
//   - `status[17:14]`   -> `cpu_speed_sel[3:0]`: CPU speed selector (0 = Full).
//   - `status[23:22]`   -> `aspect_sel[1:0]`: Aspect ratio selector (0 = Original).
//   - `status[32]`      -> `gdc_clock_5m`: 0 = 2.5 MHz, 1 = 5 MHz.
//   - `status[42:40]`   -> `boot_order_sel[2:0]`: Boot order (0 = Auto).
//   - `status[46:45]`   -> `scale_sel[1:0]`: Video scale selector (0 = Normal).
//   - `status[52]`      -> `gfx_line_double`: 200-line mode (0 = Black lines, 1 = Doubled).
//   - `status[63:61]`   -> `ram_size_code[2:0]`: 0..7 -> 4, 5, 6, 7, 0, 1, 2, 3
//     (16M, 32M, 64M, 96M, 1M, 2M, 4M, 8M; position 0 -> code 4 = 16M).
//   - `status[66:64]`   -> `cd_volume_code[4:0]` via `level_code` (gated by `CD_AUDIO_EN`).
//   - `status[67]`      -> `ide_bank1_hdd`: 0 = CD-ROM, 1 = HDD2 (forced 1 when `CDROM_EN == 0`).
//   - `status[68]`      -> `text_lines_20`: 0 = 25 lines, 1 = 20 lines.
//   - `status[69]`      -> `msw_keep`: 0 = initialise, 1 = keep.
//   - `status[72:71]`   -> `floppy_mode[1:0]`: 0 = Auto 1M, 1 = 1M, 2 = Auto 640K, 3 = 640K.
//   - `status[75:73]`   -> `snd86_level_code[4:0]` via `level_code`.
//   - `status[78:76]`   -> `beep_level_code[4:0]` via `level_code`.
//   - `status[79]`      -> `io_timing_xe10`: CPU I/O timing (0 = Fast, 1 = Xe10).
//   - `status[81:80]`   -> `video_sel[1:0]`: Analog video mode (0 = Native 24kHz).
//   - `status[83:82]`   -> `video_scanlines[1:0]`: VGA 49kHz scanlines (0 = None).
//   - `status[84]`      -> `sound_spb`: 0 = PC-9801-86, 1 = Speak Board.
//   - `status[85]`      -> `mt32_off`: MT32-Pi disable (0 = On, 1 = Off).
//   - `status[88:86]`   -> `mt32_level_code[4:0]` via `level_code`.
//   - `status[89]`      -> `mt32_fluidsynth`: MT32-Pi synth (0 = Munt, 1 = FluidSynth).
//   - `status[91:90]`   -> `mt32_rom[1:0]`: MT32-Pi Munt ROM (0..2 offered in `CONF_STR`; unoffered
//     `2'd3` passes through to the Pi, which reports Unknown mode).
//   - `status[94:92]`   -> `mt32_soundfont[2:0]`: MT32-Pi FluidSynth SoundFont.
//   - `status[96:95]`   -> `mt32_info[1:0]`: MT32-Pi info / LCD overlay mode.
//   - `status[98:97]`   -> `out_level[1:0]`: Output level (0 = 0 dB, 1 = -6 dB, 2 = -12 dB;
//     unoffered `2'd3` passes through and is mapped to -12 dB downstream in `pc9821_audio_volume`).
//   - `status[102:100]` -> `input_ctrl_mode[2:0]`: Controller remap mode (0 = Joypad).
//   - `status[103]`     -> `input_kmp_reset`: 1-cycle keymap reset action strobe (`T[103]`).
//   - `status[105:104]` -> `video_df[1:0]`: 15kHz vertical deflicker (0 = Off).
//   - `status[109:106]` -> `video_hoff[3:0]`: 15kHz horizontal offset (0 = centred).
//   - `status[113:110]` -> `video_voff[3:0]`: 15kHz vertical offset (0 = centred).
//   - `status[115:114]` -> `input_mouse_speed[1:0]`: Controller Mouse mode cursor speed
//     (0 = Normal, 1 = Slow, 2 = Fast; unoffered `2'd3` falls through to Normal downstream).
//   - `level_code`: 0..6 -> 5'd31..5'd25 (0 dB down to -12 dB in 2 dB steps), 7 -> 5'd0 (Off).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_osd #(
    parameter bit CDROM_EN    = 1'b1,
    parameter bit CD_AUDIO_EN = 1'b0
) (
    /* verilator lint_off UNUSEDSIGNAL */  // unused/reserved MiSTer status[] bits
    input  wire [127:0] status,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire         hps_reset_req,
    output wire  [3:0]  cpu_speed_sel,
    output wire  [1:0]  aspect_sel,
    // Port 0x31 bit 7 CLEAR = 5 MHz GDC clock.
    output wire         gdc_clock_5m,
    output wire  [2:0]  boot_order_sel,
    output wire  [1:0]  scale_sel,
    output wire         gfx_line_double,
    output reg   [2:0]  ram_size_code,
    output wire  [4:0]  cd_volume_code,
    output wire         ide_bank1_hdd,
    // Port 0x31 bit 3 SET = 20 text lines.
    output wire         text_lines_20,
    output wire         msw_keep,
    output wire  [1:0]  floppy_mode,
    output wire  [4:0]  snd86_level_code,
    output wire  [4:0]  beep_level_code,
    output wire         io_timing_xe10,
    output wire  [1:0]  video_sel,
    output wire  [1:0]  video_scanlines,
    // Position 1 fits the Speak Board instead of the PC-9801-86.
    output wire         sound_spb,
    output wire         mt32_off,
    output wire  [4:0]  mt32_level_code,
    output wire         mt32_fluidsynth,
    output wire  [1:0]  mt32_rom,
    output wire  [2:0]  mt32_soundfont,
    output wire  [1:0]  mt32_info,
    output wire  [1:0]  out_level,
    output wire  [2:0]  input_ctrl_mode,
    output wire  [1:0]  input_mouse_speed,
    output wire         input_kmp_reset,
    output wire  [1:0]  video_df,
    output wire  [3:0]  video_hoff,
    output wire  [3:0]  video_voff
);

  always @* begin
    case (status[63:61])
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

  // Position 3 (-6 dB) is NP2kai's default, davolume 128/255 (cbus/ideio.c:1739 `np2cfg.davolume`, sdl/ini.c:704
  // `OEMTEXT("DAVOLUME")`).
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

  assign hps_reset_req    = status[0];
  assign cpu_speed_sel    = status[17:14];
  assign aspect_sel       = status[23:22];
  assign gdc_clock_5m     = status[32];
  assign boot_order_sel   = status[42:40];
  assign scale_sel        = status[46:45];
  assign gfx_line_double  = status[52];
  assign cd_volume_code   = CD_AUDIO_EN ? level_code(status[66:64]) : 5'd0;
  assign ide_bank1_hdd    = CDROM_EN ? status[67] : 1'b1;
  // Position 0 is the Xe10's setting (docs/probes/MEMSW.TXT: port 0x31 = 0xF3).
  assign text_lines_20    = status[68];
  assign msw_keep         = status[69];
  // 1M is SETUP's 0x861E = 0x76 on the Xe10 (docs/probes/PORTS.TXT:258).
  assign floppy_mode      = status[72:71];
  assign snd86_level_code = level_code(status[75:73]);
  assign beep_level_code  = level_code(status[78:76]);
  assign io_timing_xe10   = status[79];
  assign video_sel        = status[81:80];
  assign video_scanlines  = status[83:82];
  assign sound_spb        = status[84];
  assign mt32_off         = status[85];
  assign mt32_level_code  = level_code(status[88:86]);
  assign mt32_fluidsynth  = status[89];
  assign mt32_rom         = status[91:90];
  assign mt32_soundfont   = status[94:92];
  assign mt32_info        = status[96:95];
  assign out_level        = status[98:97];
  assign input_ctrl_mode   = status[102:100];
  assign input_mouse_speed = status[115:114];
  assign input_kmp_reset   = status[103];
  assign video_df         = status[105:104];
  assign video_hoff       = status[109:106];
  assign video_voff       = status[113:110];

endmodule

`default_nettype wire
