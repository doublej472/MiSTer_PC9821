`timescale 1ns / 1ps
`default_nettype none

// MiSTer top-level wrapper (`emu`) for the PC-9821 (NEC Xe10) core.
//
// Top-level contract:
//   1. Clock domains, reset hierarchy, and parameters:
//      - `CLK_50M` (50 MHz board oscillator): main PLL (`pll`) and video PLL (`vpll`) reference,
//        dynamic SDRAM phase-shift driver (`pc9821_sdram_dps`), and video PLL reconfiguration
//        (`pll_cfg_hdmi` / `pc9821_vpll_ctl`).
//      - `clk_sys` (`CLOCK_RATE_HZ`, set by `build_profile.py`, default 90 MHz): core peripherals
//        (`pc9821_system`), `hps_io`, `sdram_backend`, and `sdram` controller. Inside
//        `pc9821_system`, `pc9821_cpu_clk` derives a gated `cpu_clk` domain from `clk_sys` for
//        `z486` and `pc9821_cpu_dbg_adapter` (bridged to `clk_sys` by `pc9821_cpu_bus_bridge`).
//      - `CLK_AUDIO` (24.576 MHz MiSTer audio clock): CD-DA fractional-N divider (`cdda`), audio
//        interpolator (`pc9821_audio_interp`), stereo mixer (`pc9821_audio_mix`), and final 16-bit
//        saturating output (`pc9821_audio_out`).
//      - `clk_vid` (dynamic reconfigurable video PLL per `pc9821_vclk_pkg.sv`: ~42.105 MHz in
//        24 kHz, ~50.336 MHz in 31 kHz, ~49.342 MHz in 15 kHz): `pc9821_video_out`,
//        `pc9821_video_cleaner`, MT32-Pi OSD overlay (`pc9821_mt32pi_link`), `gamma_fast`,
//        `pc9821_hdmi_ce`, `pc9821_aspect`, and `video_freak`.
//      - Cold clock-loss reset `clk_lost_r` (3-stage async-assert on `!pll_locked`, sync-deassert
//        on `clk_sys`): triggers `sdram`'s 200 us power-up initialization only when PLL lock is
//        lost.
//      - Frame-aligned warm reset `reset_sync_r` (3-stage async-assert on `RESET | ~pll_locked`,
//        re-asserted synchronously on `pc9821_reset_align`'s `reset_go` for `buttons[1] |
//        hps_reset_req | disk_change_reset`): drives `pc9821_reset_tree` (`rst_top`),
//        `pc9821_system`, audio, and MT32-Pi resets while preserving SDRAM contents.
//      - Decoupled disk-reset synchronizer `disk_rst_sync_r` (2-stage async-assert on
//        `RESET | ~pll_locked` only, independent of `reset_go`): resets `pc9821_disk_change_reset`
//        so disk-swap quiet/taken state survives frame-aligned platform resets.
//      - Parameters: fixed parameterless MiSTer framework port boundary (`sys/emu_ports.vh`);
//        build-time `localparam` configuration (`CLOCK_RATE_HZ`, `CDROM_EN`, `GATHER_K`,
//        `VIDEO_DBL_EN`, `VIDEO_TV_EN`, etc.) is managed by `build_profile.py`.
//   2. Port-group handshake semantics:
//      - `HPS_BUS[45:0]` (`clk_sys`): MiSTer `hps_io` bidirectional protocol providing OSD
//        `status[127:0]`, BIOS/keymap `ioctl_*` downloads (`ioctl_wait` held-level backpressure),
//        virtual block-device `img_mounted[4:0]` 1-cycle mount/eject pulses and `sd_rd`/`sd_wr`/
//        `sd_ack` handshakes (slots 0=HDD, 1=FDD1, 2=FDD2, 3=HDD2, 4=CD-ROM when `CDROM_EN=1`),
//        `sdram_sz`, keyboard/mouse/joystick packets, and `info_req` OSD toasts.
//      - Video (`CLK_VIDEO`, `CE_PIXEL`, `VGA_*`, `VIDEO_ARX`/`VIDEO_ARY`, `HDMI_WIDTH`/
//        `HDMI_HEIGHT`, `OSD_STATUS`): `CLK_VIDEO` drives `clk_vid`; `CE_PIXEL` is a 1-cycle pixel
//        enable pulse (`pc9821_hdmi_ce`); `VGA_R/G/B/HS/VS/DE/F1/SL` are synchronous to `clk_vid`
//        and qualified by `CE_PIXEL`; `VIDEO_ARX`/`VIDEO_ARY` update per frame on `hdmi_vs`.
//      - Audio (`CLK_AUDIO`, `AUDIO_L`/`AUDIO_R`, `AUDIO_S`, `AUDIO_MIX`): continuous signed 16-bit
//        stereo PCM updated in `CLK_AUDIO` by `pc9821_audio_interp` -> `pc9821_audio_mix` ->
//        `pc9821_audio_out` (`pc9821_system` feeds `CLK_AUDIO` via `pc9821_sample_cdc` and
//        `synchronizer`).
//      - SDRAM (`SDRAM_*`): synchronous to `clk_sys` (`SDRAM_CLK` forwarded phase-shifted clock),
//        driven by `sdram_backend`/`sdram` with `SDRAM_CKE=1` and tri-state `SDRAM_DQ`.
//      - Serial / MT32-Pi / LEDs (`UART_*`, `USER_IN`/`USER_OUT`, `LED_*`): `UART_TXD` muxes debug
//        UART (`uart_mode==0`), MIDI (`uart_mode==3`), or video monitor (`VIDEO_MON_EN=1`);
//        `USER_OUT[6:0]` is open-drain owned exclusively by `u_mt32pi`; `LED_*` are held levels.
//      - Framework tie-offs (`sys/emu_ports.vh`): `VGA_SCALER=0`, `VGA_DISABLE=0`, `HDMI_FREEZE=0`,
//        `HDMI_BLACKOUT=0`, `HDMI_BOB_DEINT=0`, `FB_EN=0` (under `MISTER_FB`), `AUDIO_S=1`,
//        `AUDIO_MIX=0`, `BUTTONS=0`, `ADC_BUS`/`SD_*` high-Z, `DDRAM_*` idle (`DDRAM_CLK=clk_sys`,
//        `DDRAM_RD=0`, `DDRAM_WE=0`), `UART_RTS=0`, and `UART_DTR=0`.
//   3. Response / read latency and mode asymmetry:
//      - `pc9821_reset_align` aligns `reset_req` to `core_frame_end` (up to `CLOCK_RATE_HZ / 20` =
//        50 ms timeout) before pulsing `reset_go`; `reset_sync_r` holds 3 `clk_sys` cycles and
//        `u_reset_tree` adds 1 `clk_sys` stage. Warm reset drains SDRAM accesses in flight and
//        preserves contents; cold `!pll_locked` runs `sdram`'s 200 us power-up init.
//      - Video crosses `clk_sys` -> `clk_vid` inside `pc9821_video_out` (with `vid_rst` held during
//        `vpll_ctl` reconfiguration across 24/31/15 kHz modes), followed by fixed registered stages
//        in `pc9821_video_cleaner`, `u_mt32pi` OSD overlay, and `gamma_fast`; `VGA_SL` is active
//        only when `VIDEO_DBL_EN && dbl_active`.
//      - Audio crosses `clk_sys` -> `CLK_AUDIO` via `pc9821_sample_cdc` (2-FF toggle handshake) and
//        `cdda`'s internal CDC, then flows through `pc9821_audio_interp`, `pc9821_audio_mix`, and
//        `pc9821_audio_out` (unclamped wide internal sum, single final 16-bit saturation).
//   4. Bit/byte packing, valid ranges, and alignment:
//      - `VGA_R/G/B[7:0]`: unsigned 8-bit RGB; `VGA_SL[1:0]`: scanlines (0=None, 1=25%, 2=50%,
//        3=75%); `VIDEO_ARX/ARY[12:0]`: 13-bit aspect ratio (`ar_vid` 0=Original, 1=Full, 2/3=ARC1/2).
//      - `AUDIO_L/R[15:0]`: signed 16-bit two's-complement stereo (`AUDIO_S=1`, `AUDIO_MIX=2'd0`).
//      - `SDRAM_A[12:0]`, `SDRAM_BA[1:0]`, `SDRAM_DQ[15:0]`, `SDRAM_DQML/H`: x16 SDRAM pins;
//        `sdram_sz[1:0]` selects 32/64/128 MB (`1/2/3`, `0` defaults to 32 MB), capping guest RAM
//        to 16M/32M/96M respectively (`configured_ram_size` codes 0..7 = 1M..96M).
//      - `LED_POWER = {1'b1, core_bios_loaded}`, `LED_DISK = {1'b1, core_led_disk}`,
//        `LED_USER = core_led_fdd` (bit 1 high claims core LED ownership).
//      - `status[127:0]` (decoded in `pc9821_osd`) and `status_menumask = {10'd0,
//        (input_ctrl_mode == 3'd3), video_tv_on, video_tv_il_on, ~video_tv_on, video_dbl_on,
//        mt32_present}` follow `CONF_STR` (`h0..h5`).

// MiSTer needs the top-level module to be named `emu`.
/* verilator lint_off DECLFILENAME */
// The framework's fixed pin-out: sys/emu_ports.vh.
/* verilator lint_off UNUSEDSIGNAL */
module emu
(
    input         CLK_50M,
    input         RESET,
    /* verilator lint_off UNOPTFLAT */
    /* verilator lint_off SYNCASYNCNET */
    inout  [45:0] HPS_BUS,
    /* verilator lint_on SYNCASYNCNET */
    /* verilator lint_on UNOPTFLAT */

    output        CLK_VIDEO,
    output        CE_PIXEL,
    output [12:0] VIDEO_ARX,
    output [12:0] VIDEO_ARY,

    output  [7:0] VGA_R,
    output  [7:0] VGA_G,
    output  [7:0] VGA_B,
    output        VGA_HS,
    output        VGA_VS,
    output        VGA_DE,
    output        VGA_F1,
    output  [1:0] VGA_SL,
    output        VGA_SCALER,
    output        VGA_DISABLE,

    input  [11:0] HDMI_WIDTH,
    input  [11:0] HDMI_HEIGHT,
    output        HDMI_FREEZE,
    output        HDMI_BLACKOUT,
    output        HDMI_BOB_DEINT,

    input   [5:0] LFB_FMT,
    input  [31:0] LFB_BASE,
    input  [11:0] LFB_WIDTH,
    input  [11:0] LFB_HEIGHT,
    input  [13:0] LFB_STRIDE,

`ifdef MISTER_FB
    output        FB_EN,
    output  [4:0] FB_FORMAT,
    output [11:0] FB_WIDTH,
    output [11:0] FB_HEIGHT,
    output [31:0] FB_BASE,
    output [13:0] FB_STRIDE,
    input         FB_VBL,
    input         FB_LL,
    output        FB_FORCE_BLANK,
`ifdef MISTER_FB_PALETTE
    output        FB_PAL_CLK,
    output  [7:0] FB_PAL_ADDR,
    output [23:0] FB_PAL_DOUT,
    input  [23:0] FB_PAL_DIN,
    output        FB_PAL_WR,
`endif
`endif

    output        LED_USER,
    output  [1:0] LED_POWER,
    output  [1:0] LED_DISK,
    output  [1:0] BUTTONS,

    input         CLK_AUDIO,
    output [15:0] AUDIO_L,
    output [15:0] AUDIO_R,
    output        AUDIO_S,
    output  [1:0] AUDIO_MIX,

    inout   [3:0] ADC_BUS,

    output        SD_SCK,
    output        SD_MOSI,
    input         SD_MISO,
    output        SD_CS,
    input         SD_CD,

    output        DDRAM_CLK,
    input         DDRAM_BUSY,
    output  [7:0] DDRAM_BURSTCNT,
    output [28:0] DDRAM_ADDR,
    input  [63:0] DDRAM_DOUT,
    input         DDRAM_DOUT_READY,
    output        DDRAM_RD,
    output [63:0] DDRAM_DIN,
    output  [7:0] DDRAM_BE,
    output        DDRAM_WE,

    output        SDRAM_CLK,
    output        SDRAM_CKE,
    output [12:0] SDRAM_A,
    output  [1:0] SDRAM_BA,
    inout  [15:0] SDRAM_DQ,
    output        SDRAM_DQML,
    output        SDRAM_DQMH,
    output        SDRAM_nCS,
    output        SDRAM_nCAS,
    output        SDRAM_nRAS,
    output        SDRAM_nWE,

    input         UART_CTS,
    output        UART_RTS,
    input         UART_RXD,
    output        UART_TXD,
    output        UART_DTR,
    input         UART_DSR,

    input   [6:0] USER_IN,
    output  [6:0] USER_OUT,

    input         OSD_STATUS
);
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_on DECLFILENAME */

  localparam CLOCK_RATE_HZ = 90_000_000;
  localparam integer CLK_AUDIO_RATE = 24_576_000;

  localparam TRACE_EN = 1'b0;
  localparam PERF_LOG_EN = 1'b0;
  localparam MPU_EN = 1'b1;
  localparam SDRAM_CLK_DDIO = 1'b0;
  localparam SDRAM_PHASE_DYN = 1'b0;
  localparam integer SDRAM_DBG_CL = 0;
  localparam integer SDRAM_DBG_TRCD_TRP = 0;
  localparam integer GDC_WRITE_PACE_NS = 0;
  localparam integer GDC_FIG_PACE_NS = 0;
  localparam SDRAM_DQ_DDIO = 1'b1;
  localparam SDRAM_OUT_DDIO = 1'b1;
  localparam CDROM_EN = 1'b1;
  localparam CDROM_AUDIO_EN = 1'b1;
  localparam CDROM_LOG_EN = 1'b0;
  localparam DBG_GDC_EN = 1'b0;
  localparam DBG_FDC_EN = 1'b0;
  localparam DBG_CPU_EN = 1'b0;
  localparam DBG_SAMPLE_MS = 10;
  localparam DBG_SNOOP_EN = 1'b0;
  localparam [31:0] DBG_SNOOP_LO = 32'h00000000;
  localparam [31:0] DBG_SNOOP_HI = 32'h00000000;
  localparam DBG_TRIG_KIND = 0;
  localparam [31:0] DBG_TRIG_ADDR = 32'h00000000;
  localparam [15:0] DBG_TRIG_CS = 16'h0000;
  localparam [31:0] DBG_TRIG2_LO = 32'h00000000;
  localparam [31:0] DBG_TRIG2_HI = 32'h00000000;
  localparam DBG_ARM_S = 0;
  localparam DBG_POST = 32;
  localparam DBG_LAST_MS = 0;
  localparam DBG_TRACE_AW = 9;
  localparam DBG_UART_EN = CDROM_LOG_EN || DBG_GDC_EN || DBG_FDC_EN || DBG_CPU_EN || DBG_SNOOP_EN || (DBG_TRIG_KIND != 0);
  localparam VIDEO_DBL_EN = 1'b1;
  localparam VIDEO_TV_EN = 1'b1;
  localparam CONF_STR_VIDEO = "O[81:80],Analog video,Native 24kHz,Doubled 49kHz,15kHz,15kHz (240p);h1O[83:82],VGA 49kHz scanlines,None,25%,50%,75%;h3O[105:104],15kHz deflicker,Off,Low,High;h4O[109:106],15kHz H-offset,0,+2,+4,+6,+8,+10,+12,+14,+16,-12,-10,-8,-6,-4,-2;h4O[113:110],15kHz V-offset,0,+1,+2,+3,+4,+5,+6,+7,-8,-7,-6,-5,-4,-3,-2,-1;h2O[52],200-line mode,Black lines,Doubled;-;";
  localparam CONF_STR_CD = "S3,IMGHDIVHD,Mount HDD2;S4,ISOPCDBIN,Mount CD-ROM;";
  localparam CONF_STR_BANK1 = "-;O[67],IDE bank 1,CD-ROM,HDD2;";
  localparam CONF_STR_CD_VOL = "P2O[66:64],CD audio,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;-;";
  localparam HPS_VDNUM = 5;
  localparam GATHER_K = 4;
  // The core name and the UART/MIDI pages (Main_MiSTer user_io.cpp:754-820; Main_MiSTer lines here are at commit
  // 13f1de9).
  localparam CONF_STR_HEADER = "PC9821;UART115200(Turbo 115200),MIDI;";
  localparam DCACHE_SET_BITS = 6;
  localparam ICACHE_SET_BITS = 6;
  localparam ENABLE_X87 = 1'b0;
  localparam CDDA_EN = CDROM_AUDIO_EN;

  // info_req code n shows the n-th `I` string (ao486_MiSTer ao486.sv):
  // TOAST_MT32_MIN..TOAST_MT32_MAX (1..12) MT32-pi, TOAST_INPUT_MIN..TOAST_INPUT_MAX (13..18) input remapper toasts.
  localparam CONF_STR_INFO = "I,MT32-pi: SoundFont #0,MT32-pi: SoundFont #1,MT32-pi: SoundFont #2,MT32-pi: SoundFont #3,MT32-pi: SoundFont #4,MT32-pi: SoundFont #5,MT32-pi: SoundFont #6,MT32-pi: SoundFont #7,MT32-pi: MT-32 v1,MT32-pi: MT-32 v2,MT32-pi: CM-32L,MT32-pi: Unknown mode,Numpad: On,Numpad: Off,Shift layer: On,Shift layer: Off,Keymap loaded,Keymap reset;";

  localparam CONF_STR = {
      CONF_STR_HEADER,
      "-;",
      // F0's digit is the ioctl_index (Main_MiSTer menu.cpp:2425); an MGL file finds it by type and index
      // (menu.cpp:2030).
      "F0,ROMBIN,Load BIOS ROM;",
      "-;",
      // An MGL finds a slot by its S{n} digit, and only among entries visible on the current page (Main_MiSTer
      // menu.cpp:1987, :2462).
      "S0,IMGHDIVHD,Mount HDD;",
      CONF_STR_CD,
      // Main_MiSTer takes at most four 3-character patterns (menu.cpp `static char fs_pFileExt[13]`); `?` matches any
      // character (file_io.cpp ScanDirectory). ?D? also lists .hdi and .hdd.
      "S1,D?8?8D?D?XDF,Mount FDD1;",
      "S2,D?8?8D?D?XDF,Mount FDD2;",
      CONF_STR_BANK1,
      // MiSTer passes 0 for every field when a core has no stored config, so position 0 is the default.
      "O[63:61],RAM Size,16M,32M,64M,96M,1M,2M,4M,8M;",
      "O[17:14],CPU Speed,Full,33 MHz,25 MHz,16 MHz,12 MHz,8 MHz,6 MHz,4 MHz,3 MHz,2 MHz,1.5 MHz,1 MHz,0.75 MHz,0.5 MHz;",
      // Xe10: `in al,dx` 802 ns at 0x02, 651 ns at 0xA0 (docs/probes/IO.TXT); a GVRAM store 299.5 ns
      // (RWIPE-XE10.TXT).
      "O[79],CPU IO port timing,Fast,Xe10;",
      "O[102:100],Controller,Joypad,Keypad,Arrows,Mouse,Remapped;",
      "h5O[115:114],Mouse speed,Normal,Slow,Fast;",
      "F1,KMP,Load Keymap;",
      "T[103],Reset keymap;",
      "-;",
      // A page title holds at most 111 condensed pixels (Main_MiSTer osd.cpp OsdSetTitle).
      "P1,DIP Switch;",
      "P1-,Takes effect at next reset;",
      "P1-;",
      // Port 0x31 bit 7, set = 2.5 MHz as on the Xe10 (0xF3); the BIOS reads it at POST (BIOS.ROM@0xFD93C).
      "P1O[32],GDC Clock,2.5 MHz,5 MHz;",
      // What SETUP stores where: docs/dev/bios-setup.md. Port 0x31 bit 3; POST reads it at BANK7@0x5952-0x5968.
      "P1O[68],Text lines,25,20;",
      // Port 0x31 bit 4 and 0x871E bit 5; the ITF rewrites the switches at POST (BANK4@0x5B9A-0x5BD7).
      "P1O[69],Memory switch,Initialise,Keep;",
      // Mode bytes F7/76/75/F4: docs/probes/XE10CFG-XE10-CFGF3/CFG0/CFGF1/CFGF0.TXT, FDMODE-XE10-FDMF1/FDMF0.TXT. A
      // fixed mode leaves the other interface unset (BANK7@0x7CAE; FDMODE-XE10.TXT `SENSE DA=70 AH=40 CF=1`).
      "P1O[72:71],Floppy mode,Auto (1M),1M,Auto (640K),640K;",
      // The boot device in 0xA3FF2[7:4] (BANK7@0x7F7B-0x7FBA; NP2kai bios1b.c:883-926: 0x20 640 KB FDD, 0x40 1.2 MB
      // FDD, 0x60 MO, 0xa0 SASI 1, 0xb0 SASI 2, 0xc0 SCSI). The IDE ROM boots 0x0A, 0x0B and 0x06, ATAPI
      // (BANK3@0x07E5-0x0841); nothing answers 0x0C.
      "P1O[42:40],Boot order,Auto,640K,1M,MO,SASI1,SASI2,SCSI;",
      // MidiLink's software synths are added after the core's output (sys/audio_out.sv aud_mix_top).
      "P2,Audio;",
      // Taken at reset by pc9821_system.
      "P2O[84],Sound board,PC-9801-86,Speak Board;",
      "P2-,Takes effect at next reset;",
      "P2-;",
      "P2O[98:97],Output level,0 dB,-6 dB,-12 dB;",
      "P2O[75:73],Board level,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;",
      "P2O[78:76],Beeper,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;",
      CONF_STR_CD_VOL,
      // As ao486_MiSTer ao486.sv. `h0` hides an entry while menu-mask bit 0 is clear (Main_MiSTer menu.cpp:1960).
      "h0P2O[85],MT32-pi,On,Off;",
      "h0P2O[88:86],MT32-pi level,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;",
      "h0P2O[89],MT32-pi synth,Munt,FluidSynth;",
      "h0P2O[91:90],MT32-pi ROM,MT-32 v1,MT-32 v2,CM-32L;",
      "h0P2O[94:92],MT32-pi SoundFont,0,1,2,3,4,5,6,7;",
      "h0P2O[96:95],MT32-pi info,No,Yes,LCD on,LCD auto;",
      "h0P2-;",
      // The +32 offset applies only to the form without brackets.
      "O[23:22],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
      "O[46:45],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
      // Analog video, VGA 49kHz scanlines (h1) and 200-line mode (h2, undoc98 io_disp.txt 0068h): conditional entries
      // follow Analog video so toggling it does not shift the OSD cursor.
      CONF_STR_VIDEO,
      "T[0],Reset;",
      "R[0],Reset and close OSD;",
      // Ten standard gamepad buttons on bits 4-13 (`J`, not `J1`, keeps the keyboard out of joystick mode).
      "J,A,B,X,Y,L,R,Select,Start,L2,R2;",
      "jn,A,B,X,Y,L,R,Select,Start,L2,R2;",
      "jp,A,B,X,Y,L,R,Select,Start,L2,R2;",
      CONF_STR_INFO,
      "V,v"
  };

  wire        clk_sys;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        clk_sdram_pin;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        pll_locked;
  wire        hps_reset_req;
  wire        reset_async = RESET | ~pll_locked;
  wire        reset_req = buttons[1] | hps_reset_req | disk_change_reset;
  /* verilator lint_off PROCASSINIT */
  reg  [2:0]  reset_sync_r = 3'b111;
  reg  [1:0]  disk_rst_sync_r = 2'b11;
  /* verilator lint_on PROCASSINIT */

  // [24] toggles per packet, [23:16] Y, [15:8] X, [2:0] {middle, right, left}.
  /* verilator lint_off UNUSEDSIGNAL */
  wire [127:0] status;
  /* verilator lint_off SIMILARNAME */
  wire  [1:0] buttons;
  /* verilator lint_on SIMILARNAME */
  wire [10:0] ps2_key;
  wire [24:0] ps2_mouse;
  wire [15:0] ps2_mouse_ext;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_off UNUSEDSIGNAL */
  wire        ps2_mouse_clk_out;
  wire        ps2_mouse_data_out;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        ps2_mouse_clk_in  = 1'b1;
  wire        ps2_mouse_data_in = 1'b1;

  wire        core_ce_pixel;
  wire        core_frame_end;
  wire        core_31k;
  wire        core_200;
  wire        vid_vmode;
  wire        clk_vid;
  localparam integer VIDEO_CLK_HZ = 50_336_075;
  wire        vid_ce;
  wire  [7:0] vid_r, vid_g, vid_b;
  wire        vid_hs, vid_vs, vid_de;
  wire  [7:0] clean_r, clean_g, clean_b;
  wire        clean_hs, clean_vs, clean_de;
  wire  [7:0] gamma_r, gamma_g, gamma_b;
  wire        gamma_hs, gamma_vs, gamma_de;
  wire [23:0] mt32_rgb;
  wire  [7:0] core_r;
  wire  [7:0] core_g;
  wire  [7:0] core_b;
  wire        core_hs;
  wire        core_vs;
  wire        core_de;
  wire [15:0] core_audio_l;
  wire [15:0] core_audio_r;
  wire        core_bios_loaded;
  wire        core_led_disk;
  wire        core_led_fdd;
  /* verilator lint_off UNUSEDSIGNAL */ // used when DBG_FIFO_EN == 1
  wire  [7:0] core_dbg_uart_byte;
  wire        core_trace_trig;
  wire        core_dbg_uart_we;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] cpu_cs;
  wire [31:0] cpu_eip;
  wire [31:0] trace_ctx_addr;
  wire        trace_ctx_valid, trace_ctx_ready, trace_ctx_write, trace_ctx_resp_valid;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_off UNUSEDSIGNAL */ // used when TRACE_EN == 1 (DBG_FIFO_EN == 1)
  wire  [7:0] trace_byte;
  wire        trace_we;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [19:0] sample_86_l;
  wire [19:0] sample_86_r;
  wire        speaker_out;
  wire        speaker_out_audio;
  wire        beep_on;
  wire        beep_on_audio;
  wire  [1:0] beep_vol;
  wire  [4:0] vol_voice_l;
  wire  [4:0] vol_voice_r;
  wire  [4:0] vol_cd_l;
  wire  [4:0] vol_cd_r;
  wire  [1:0] vol_spk;
  wire  [1:0] vol_en_cd;
  wire [35:0] ext_bus;
  // Bit 20 is gamma_fast's clock: sys/hps_io.sv:281 `assign     gamma_bus[20:0] = {clk_sys,`
  /* verilator lint_off SYNCASYNCNET */
  wire [21:0] gamma_bus;
  /* verilator lint_on SYNCASYNCNET */
  wire [12:0] arx;
  wire [12:0] ary;
  wire        mt32_present;
  wire        mt32_mpu_present;
  wire        mt32_uart_tx;
  wire  [4:0] mt32_vol_code;
  wire [15:0] mt32_l;
  wire [15:0] mt32_r;
  wire        mt32_stb;
  wire [15:0] status_menumask;
  wire [127:0] status_in = 128'd0;
  wire        status_set = 1'b0;
  wire        mt32_info_req;
  wire  [3:0] mt32_info;
  wire        input_info_req;
  wire  [4:0] input_info_code;
  wire        info_req;
  wire  [7:0] info;
  wire [2:0]  ps2_kbd_led_status;
  wire [2:0]  ps2_kbd_led_use = 3'b111;
  wire        video_rotated = 1'b0;

  wire  [3:0] cpu_speed_sel;
  wire  [1:0] aspect_sel;
  wire        gdc_clock_5m;
  wire  [2:0] boot_order_sel;
  wire  [1:0] scale_sel;
  wire        gfx_line_double;
  wire  [2:0] selected_ram_size;
  wire  [4:0] cd_volume_code;
  wire        ide_bank1_hdd;
  wire        text_lines_20;
  wire        msw_keep;
  wire  [1:0] floppy_mode;
  wire  [4:0] snd86_level_code;
  wire  [4:0] beep_level_code;
  wire        io_timing_xe10;
  wire  [1:0] video_sel;
  wire  [1:0] video_scanlines;
  wire        sound_spb;
  wire        mt32_off;
  wire  [4:0] mt32_level_code;
  wire        mt32_fluidsynth;
  wire  [1:0] mt32_rom;
  wire  [2:0] mt32_soundfont;
  wire  [1:0] osd_mt32_info;
  wire  [1:0] out_level;
  wire  [2:0] input_ctrl_mode;
  wire  [1:0] input_mouse_speed;
  wire        input_kmp_reset;
  wire  [1:0] osd_video_df;
  wire  [3:0] osd_video_hoff;
  wire  [3:0] osd_video_voff;
  pc9821_osd #(.CDROM_EN(CDROM_EN), .CD_AUDIO_EN(CDROM_AUDIO_EN)) u_osd (
      .status          (status),
      .hps_reset_req   (hps_reset_req),
      .cpu_speed_sel   (cpu_speed_sel),
      .aspect_sel      (aspect_sel),
      .gdc_clock_5m    (gdc_clock_5m),
      .boot_order_sel  (boot_order_sel),
      .scale_sel       (scale_sel),
      .gfx_line_double (gfx_line_double),
      .ram_size_code   (selected_ram_size),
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
      .mt32_info       (osd_mt32_info),
      .out_level       (out_level),
      .input_ctrl_mode  (input_ctrl_mode),
      .input_mouse_speed(input_mouse_speed),
      .input_kmp_reset  (input_kmp_reset),
      .video_df        (osd_video_df),
      .video_hoff      (osd_video_hoff),
      .video_voff      (osd_video_voff)
  );
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] joystick_0;
  wire [31:0] joystick_1;
  wire [31:0] joystick_2;
  wire [31:0] joystick_3;
  wire [31:0] joystick_4;
  wire [31:0] joystick_5;
  wire [15:0] joystick_l_analog_0;
  wire [15:0] joystick_l_analog_1;
  wire [15:0] joystick_l_analog_2;
  wire [15:0] joystick_l_analog_3;
  wire [15:0] joystick_l_analog_4;
  wire [15:0] joystick_l_analog_5;
  wire [15:0] joystick_r_analog_0;
  wire [15:0] joystick_r_analog_1;
  wire [15:0] joystick_r_analog_2;
  wire [15:0] joystick_r_analog_3;
  wire [15:0] joystick_r_analog_4;
  wire [15:0] joystick_r_analog_5;
  wire [7:0]  joystick_lt_analog_0;
  wire [7:0]  joystick_lt_analog_1;
  wire [7:0]  joystick_lt_analog_2;
  wire [7:0]  joystick_lt_analog_3;
  wire [7:0]  joystick_lt_analog_4;
  wire [7:0]  joystick_lt_analog_5;
  wire [7:0]  joystick_rt_analog_0;
  wire [7:0]  joystick_rt_analog_1;
  wire [7:0]  joystick_rt_analog_2;
  wire [7:0]  joystick_rt_analog_3;
  wire [7:0]  joystick_rt_analog_4;
  wire [7:0]  joystick_rt_analog_5;
  wire [7:0]  paddle_0;
  wire [7:0]  paddle_1;
  wire [7:0]  paddle_2;
  wire [7:0]  paddle_3;
  wire [7:0]  paddle_4;
  wire [7:0]  paddle_5;
  wire [8:0]  spinner_0;
  wire [8:0]  spinner_1;
  wire [8:0]  spinner_2;
  wire [8:0]  spinner_3;
  wire [8:0]  spinner_4;
  wire [8:0]  spinner_5;
  /* verilator lint_on UNUSEDSIGNAL */

  wire [1:0]  joystick_dis   = 2'b00;
  wire [13:0] joystick_dig_1 = joystick_0[13:0];
  wire [13:0] joystick_dig_2 = joystick_1[13:0];
  wire [13:0] joystick_dig_3 = joystick_2[13:0];
  wire [13:0] joystick_dig_4 = joystick_3[13:0];
  wire [15:0] joystick_ana_1 = joystick_l_analog_0;
  wire [15:0] joystick_ana_2 = joystick_l_analog_1;
  wire [15:0] joystick_ana_3 = joystick_l_analog_2;
  wire [15:0] joystick_ana_4 = joystick_l_analog_3;
  wire [1:0]  joystick_mode  = 2'd0;
  wire [1:0]  joystick_timed = 2'd0;

  /* verilator lint_off UNUSEDSIGNAL */
  wire        forced_scandoubler;
  wire        direct_video;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        ioctl_download;
  wire [15:0] ioctl_index;
  wire        ioctl_wr;
  wire [26:0] ioctl_addr;
  wire [15:0] ioctl_dout;
  wire        ioctl_wait;
  wire        pack_load_hold;
  wire [HPS_VDNUM-1:0] hps_img_mounted;
  wire        hps_img_readonly;
  wire [63:0] hps_img_size;
  wire [HPS_VDNUM-1:0] img_mounted;
  wire        img_readonly;
  wire [63:0] img_size;
  pc9821_mount_eject #(.N(HPS_VDNUM)) mount_eject (
      .clk         (clk_sys),
      .hps_mounted (hps_img_mounted),
      .hps_size    (hps_img_size),
      .hps_readonly(hps_img_readonly),
      // Main_MiSTer unmounts a slot itself; its menu keeps the name whatever the core does (user_io.cpp
      // get_image_name).
      .eject_req   ({HPS_VDNUM{1'b0}}),
      .img_mounted (img_mounted),
      .img_size    (img_size),
      .img_readonly(img_readonly)
  );
  wire        disk_change_reset;
  wire  [1:0] hdd_quiet;
  wire        reset_go, reset_waiting;
  pc9821_disk_change_reset disk_change_reset_gate (
      .clk         (clk_sys),
      .reset       (disk_rst_sync_r[1]),
      .img_mounted (img_mounted[1:0]),
      .pack_loaded (core_bios_loaded),
      .hdd1_mounted(img_mounted[3]),
      .ide_bank1_hdd(ide_bank1_hdd),
      .reset_go    (reset_go),
      .reset_out   (reset_sync_r[2]),
      .reset_req   (disk_change_reset),
      .hdd_quiet   (hdd_quiet)
  );
  wire [31:0] sd_lba [HPS_VDNUM];
  wire [5:0]  sd_blk_cnt [HPS_VDNUM];
  wire [HPS_VDNUM-1:0] sd_rd, sd_wr, sd_ack;
  wire [12:0] sd_buff_addr;
  wire [15:0] sd_buff_dout;
  wire [15:0] sd_buff_din [HPS_VDNUM];
  wire        cd_mounted, cd_ack, cd_rd;
  wire [31:0] cd_lba;
  wire [5:0]  cd_blk_cnt;
  generate if (HPS_VDNUM > 4) begin : cd_slot
    assign cd_mounted     = img_mounted[4];
    assign cd_ack         = sd_ack[4];
    assign sd_lba[4]      = cd_lba;
    assign sd_blk_cnt[4]  = cd_blk_cnt;
    assign sd_rd[4]       = cd_rd;
    assign sd_wr[4]       = 1'b0;
    assign sd_buff_din[4] = 16'd0;
  end else begin : no_cd_slot
    assign cd_mounted = 1'b0;
    assign cd_ack     = 1'b0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire cd_req_unused = cd_rd | (|cd_lba) | (|cd_blk_cnt);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate
  wire        sd_buff_wr;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        ioctl_upload;
  wire        ioctl_rd;
  wire [31:0] ioctl_file_ext;
  wire [15:0] sdram_sz;
  /* verilator lint_on UNUSEDSIGNAL */
  // sdram_sz[1:0] reports detected SDRAM size (1=32MB, 2=64MB, 3=128MB, 0=fallback 32MB).
  // pc9821_osd remaps CONF_STR's O[63:61] menu order (16M,32M,64M,96M,1M,2M,4M,8M) into
  // monotonic guest RAM codes 0..7 = 1M,2M,4M,8M,16M,32M,64M,96M. Cap guest RAM below
  // physical SDRAM capacity to leave room for ROMs/VRAM/buffers: 32MB->4 (16M), 64MB->5 (32M),
  // 128MB->7 (96M).
  wire [1:0] detected_ram_size = |sdram_sz[1:0] ? sdram_sz[1:0] : 2'd1;
  wire [2:0] ram_size_max = detected_ram_size == 2'd1 ? 3'd4 :
                            detected_ram_size == 2'd2 ? 3'd5 : 3'd7;
  wire [2:0] configured_ram_size = (selected_ram_size > ram_size_max)
                                  ? ram_size_max : selected_ram_size;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [64:0] rtc;
  wire [32:0] timestamp;
  wire [7:0]  uart_mode;
  // Mode 3 is MIDI (Main_MiSTer user_io.cpp SetUARTMode, menu.cpp config_uart_msg[]).
  wire uart_midi_mode = (uart_mode == 8'd3);
  wire [31:0] uart_speed;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        debug_uart_tx;
  wire        mpu_uart_tx;
  localparam DBG_FIFO_EN = TRACE_EN || PERF_LOG_EN || DBG_UART_EN;
  wire        debug_uart_wdg_accept;
  /* verilator lint_off UNUSEDSIGNAL */ // used when TRACE_EN == 1
  wire        debug_uart_trace_ready;
  /* verilator lint_on UNUSEDSIGNAL */

  assign gamma_bus = 'z;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        sdph_step_req, sdph_step_up, sdph_phase_done;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        sdph_step_ack, sdph_fault;
  wire        sdph_phase_en, sdph_updn;
  wire  [4:0] sdph_cntsel;
  pll pll
  (
      .refclk     (CLK_50M),
      .rst        (1'b0),
      .outclk_0   (clk_sys),
      .outclk_1   (clk_sdram_pin),
      .locked     (pll_locked),
      .phase_en   (sdph_phase_en),
      .scanclk    (CLK_50M),
      .updn       (sdph_updn),
      .cntsel     (sdph_cntsel),
      .phase_done (sdph_phase_done)
  );
  generate if (SDRAM_PHASE_DYN) begin : g_sdph_dps
    pc9821_sdram_dps sdph_dps (
        .clk(CLK_50M), .step_req_async(sdph_step_req), .step_up_async(sdph_step_up),
        .phase_done_async(sdph_phase_done), .phase_en(sdph_phase_en), .updn(sdph_updn),
        .cntsel(sdph_cntsel), .step_ack(sdph_step_ack), .fault(sdph_fault)
    );
  end else begin : g_no_sdph_dps
    assign sdph_phase_en = 1'b0;
    assign sdph_updn     = 1'b0;
    assign sdph_cntsel   = 5'd0;
    assign sdph_step_ack = 1'b0;
    assign sdph_fault    = 1'b0;
  end endgenerate

  pc9821_reset_align #(.TIMEOUT(CLOCK_RATE_HZ / 20)) reset_align (
      .clk(clk_sys), .req(reset_req), .wrap(core_frame_end), .active(reset_sync_r[1]),
      .go(reset_go), .waiting(reset_waiting)
  );
  // Platform 3-stage async-assert, sync-deassert reset synchronizer (also re-asserted synchronously
  // on frame-aligned reset_go). Drives core, audio, and mt32pi resets.
  always @(posedge clk_sys or posedge reset_async) begin
    if (reset_async)
      reset_sync_r <= 3'b111;
    else if (reset_go)
      reset_sync_r <= 3'b111;
    else
      reset_sync_r <= {reset_sync_r[1:0], 1'b0};
  end
  // Dedicated 2-stage async-assert, sync-deassert reset synchronizer for disk_change_reset_gate
  // (independent of reset_go so disk-change quiet/taken state survives platform reset_go).
  always @(posedge clk_sys or posedge reset_async) begin
    if (reset_async)
      disk_rst_sync_r <= 2'b11;
    else
      disk_rst_sync_r <= {disk_rst_sync_r[0], 1'b0};
  end

  localparam int T_SDRAM = 0;
  localparam int T_TRACE = 1;
  localparam int T_UART  = 2;
  localparam int T_N     = 3;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [T_N-1:0] rst_top;
  /* verilator lint_on UNUSEDSIGNAL */
  // RESET and the platform's own resets leave the PLL running; the SDRAM needs its power-up sequence only when the
  // clock was lost.
  /* verilator lint_off PROCASSINIT */
  reg  [2:0]  clk_lost_r = 3'b111;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys or negedge pll_locked) begin
    if (!pll_locked)
      clk_lost_r <= 3'b111;
    else
      clk_lost_r <= {clk_lost_r[1:0], 1'b0};
  end

  pc9821_reset_tree #(.N(T_N)) u_reset_tree (.clk(clk_sys), .reset(reset_sync_r[2]), .q(rst_top));

  pc9821_info_arb u_info_arb (
      .clk            (clk_sys),
      .reset          (rst_top[T_UART]),
      .input_info_req (input_info_req),
      .input_info_code(input_info_code),
      .mt32_info_req  (mt32_info_req),
      .mt32_info      (mt32_info),
      .info_req       (info_req),
      .info           (info)
  );

  hps_io #(
      .CONF_STR(CONF_STR),
      .CONF_STR_BRAM(1),
      .VDNUM(HPS_VDNUM),
      .PS2DIV(0),
      .PS2WE(1),
      .WIDE(1)
  ) hps_io
  (
      .clk_sys           (clk_sys),
      .HPS_BUS           (HPS_BUS),
      .joystick_0        (joystick_0),
      .joystick_1        (joystick_1),
      .joystick_2        (joystick_2),
      .joystick_3        (joystick_3),
      .joystick_4        (joystick_4),
      .joystick_5        (joystick_5),
      .joystick_l_analog_0(joystick_l_analog_0),
      .joystick_l_analog_1(joystick_l_analog_1),
      .joystick_l_analog_2(joystick_l_analog_2),
      .joystick_l_analog_3(joystick_l_analog_3),
      .joystick_l_analog_4(joystick_l_analog_4),
      .joystick_l_analog_5(joystick_l_analog_5),
      .joystick_r_analog_0(joystick_r_analog_0),
      .joystick_r_analog_1(joystick_r_analog_1),
      .joystick_r_analog_2(joystick_r_analog_2),
      .joystick_r_analog_3(joystick_r_analog_3),
      .joystick_r_analog_4(joystick_r_analog_4),
      .joystick_r_analog_5(joystick_r_analog_5),
      .joystick_lt_analog_0(joystick_lt_analog_0),
      .joystick_lt_analog_1(joystick_lt_analog_1),
      .joystick_lt_analog_2(joystick_lt_analog_2),
      .joystick_lt_analog_3(joystick_lt_analog_3),
      .joystick_lt_analog_4(joystick_lt_analog_4),
      .joystick_lt_analog_5(joystick_lt_analog_5),
      .joystick_rt_analog_0(joystick_rt_analog_0),
      .joystick_rt_analog_1(joystick_rt_analog_1),
      .joystick_rt_analog_2(joystick_rt_analog_2),
      .joystick_rt_analog_3(joystick_rt_analog_3),
      .joystick_rt_analog_4(joystick_rt_analog_4),
      .joystick_rt_analog_5(joystick_rt_analog_5),
      .joystick_0_rumble (16'd0),
      .joystick_1_rumble (16'd0),
      .joystick_2_rumble (16'd0),
      .joystick_3_rumble (16'd0),
      .joystick_4_rumble (16'd0),
      .joystick_5_rumble (16'd0),
      .joystick_0_ffb    (56'd0),
      .joystick_1_ffb    (56'd0),
      .joystick_2_ffb    (56'd0),
      .joystick_3_ffb    (56'd0),
      .joystick_4_ffb    (56'd0),
      .joystick_5_ffb    (56'd0),
      .paddle_0          (paddle_0),
      .paddle_1          (paddle_1),
      .paddle_2          (paddle_2),
      .paddle_3          (paddle_3),
      .paddle_4          (paddle_4),
      .paddle_5          (paddle_5),
      .spinner_0         (spinner_0),
      .spinner_1         (spinner_1),
      .spinner_2         (spinner_2),
      .spinner_3         (spinner_3),
      .spinner_4         (spinner_4),
      .spinner_5         (spinner_5),
      .status            (status),
      .buttons           (buttons),
      .ps2_key           (ps2_key),
      /* verilator lint_off PINCONNECTEMPTY */
      .ps2_kbd_clk_out   (),
      .ps2_kbd_data_out  (),
      /* verilator lint_on PINCONNECTEMPTY */
      .ps2_kbd_clk_in    (1'b1),
      .ps2_kbd_data_in   (1'b1),
      .ps2_kbd_led_status(ps2_kbd_led_status),
      .ps2_kbd_led_use   (ps2_kbd_led_use),
      .ps2_mouse_clk_out (ps2_mouse_clk_out),
      .ps2_mouse_data_out(ps2_mouse_data_out),
      .ps2_mouse_clk_in  (ps2_mouse_clk_in),
      .ps2_mouse_data_in (ps2_mouse_data_in),
      .ps2_mouse         (ps2_mouse),
      .ps2_mouse_ext     (ps2_mouse_ext),
      .forced_scandoubler(forced_scandoubler),
      .direct_video      (direct_video),
      .video_rotated     (video_rotated),
      // A toggle: sys/hps_io.sv:1014 `old_vmode != new_vmode`
      .new_vmode         (vid_vmode),
      .gamma_bus         (gamma_bus),
      .status_in         (status_in),
      .status_set        (status_set),
      .status_menumask   (status_menumask),
      .info_req          (info_req),
      .info              (info),
      .img_mounted       (hps_img_mounted),
      .img_readonly      (hps_img_readonly),
      .img_size          (hps_img_size),
      .sd_lba            (sd_lba),
      .sd_blk_cnt        (sd_blk_cnt),
      .sd_rd             (sd_rd),
      .sd_wr             (sd_wr),
      .sd_ack            (sd_ack),
      .sd_buff_addr      (sd_buff_addr),
      .sd_buff_dout      (sd_buff_dout),
      .sd_buff_din       (sd_buff_din),
      .sd_buff_wr        (sd_buff_wr),
      .ioctl_download    (ioctl_download),
      .ioctl_index       (ioctl_index),
      .ioctl_wr          (ioctl_wr),
      .ioctl_addr        (ioctl_addr),
      .ioctl_dout        (ioctl_dout),
      .ioctl_upload      (ioctl_upload),
      .ioctl_upload_req  (1'b0),
      .ioctl_upload_index(8'd0),
      .ioctl_din         (16'd0),
      .ioctl_rd          (ioctl_rd),
      .ioctl_file_ext    (ioctl_file_ext),
      .ioctl_wait        (ioctl_wait),
      .sdram_sz          (sdram_sz),
      .RTC               (rtc),
      .TIMESTAMP         (timestamp),
      .uart_mode         (uart_mode),
      .uart_speed        (uart_speed),
      .EXT_BUS           (ext_bus)
  );

  /* verilator lint_off UNUSEDSIGNAL */
  wire        cdda_req;
  wire        cdda_req4;
  wire        cdda_played;
  wire        cdda_flush;
  wire        cdda_wr;
  wire [31:0] cdda_dout;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [15:0] cdda_l;
  wire [15:0] cdda_r;
  wire        cdda_ce;
  wire        cdda_tog;
  wire [15:0] cdda_cnt;

  // With EXT_BUS[32] low hps_io answers itself (Main_MiSTer serves ao486's hps_ext commands only to x86 core names).
  assign ext_bus[15:0] = 16'd0;
  assign ext_bus[32]   = 1'b0;

  wire guest_mem_busy;
  wire [26:0] guest_mem0_addr;
  wire [31:0] guest_mem0_din;
  wire [31:0] guest_mem0_din_hi;
  wire        guest_mem0_gath;
  wire [sdram_pkg::GATH_EXTRA_W-1:0] guest_mem0_gath_extra;
  wire [31:0] guest_mem0_dout;
  wire        guest_mem0_resp_valid;
  wire  [3:0] guest_mem0_be;
  wire  [3:0] guest_mem0_burst;
  wire        guest_mem0_ready;
  wire        guest_mem0_valid;
  wire        guest_mem0_write;

  wire [26:0] guest_mem1_addr;
  wire [31:0] guest_mem1_dout;
  wire        guest_mem1_resp_valid;
  wire  [3:0] guest_mem1_burst;
  wire        guest_mem1_ready;
  wire        guest_mem1_valid;

  wire [26:0] guest_mem2_addr;
  wire [31:0] guest_mem2_din;
  wire [31:0] guest_mem2_dout;
  wire        guest_mem2_resp_valid;
  wire  [3:0] guest_mem2_be;
  wire        guest_mem2_ready;
  wire        guest_mem2_valid;
  wire        guest_mem2_write;

  wire [26:0] guest_mem3_addr;
  wire [31:0] guest_mem3_dout;
  wire        guest_mem3_resp_valid;
  wire  [3:0] guest_mem3_burst;
  wire        guest_mem3_ready;
  wire        guest_mem3_valid;

  assign trace_ctx_addr       = {5'd0, guest_mem0_addr};
  assign trace_ctx_valid      = guest_mem0_valid;
  assign trace_ctx_write      = guest_mem0_write;
  assign trace_ctx_ready      = guest_mem0_ready;
  assign trace_ctx_resp_valid = guest_mem0_resp_valid;

  sdram_backend #(
      .SYS_CLOCK_HZ(CLOCK_RATE_HZ),
      .ADQM(1'b1),
      .GATHER_K(GATHER_K),
      .DQ_IN_DDIO(SDRAM_DQ_DDIO),
      .OUT_DDIO(SDRAM_OUT_DDIO),
      .DBG_CL(SDRAM_DBG_CL),
      .DBG_TRCD_TRP(SDRAM_DBG_TRCD_TRP),
      .FAST_GRADE(1'b0)
  ) de10_guest_memory (
      .clk(clk_sys),
      .reset(clk_lost_r[2]),
      .warm_reset(rst_top[T_SDRAM] && !pack_load_hold),
      .refresh_allowed(1'b1),
      .sdram_size(sdram_sz[1:0]),
      .busy(guest_mem_busy),
      .mem0_valid(guest_mem0_valid),
      .mem0_ready(guest_mem0_ready),
      .mem0_write(guest_mem0_write),
      .mem0_addr(guest_mem0_addr),
      .mem0_din(guest_mem0_din),
      .mem0_din_hi(guest_mem0_din_hi),
      .mem0_gath(guest_mem0_gath),
      .mem0_gath_extra(guest_mem0_gath_extra),
      .mem0_dout(guest_mem0_dout),
      .mem0_resp_valid(guest_mem0_resp_valid),
      .mem0_be(guest_mem0_be),
      .mem0_burst(guest_mem0_burst),
      .mem1_valid(guest_mem1_valid),
      .mem1_ready(guest_mem1_ready),
      .mem1_addr(guest_mem1_addr),
      .mem1_dout(guest_mem1_dout),
      .mem1_resp_valid(guest_mem1_resp_valid),
      .mem1_burst(guest_mem1_burst),
      .mem2_valid(guest_mem2_valid),
      .mem2_ready(guest_mem2_ready),
      .mem2_write(guest_mem2_write),
      .mem2_addr(guest_mem2_addr),
      .mem2_din(guest_mem2_din),
      .mem2_dout(guest_mem2_dout),
      .mem2_resp_valid(guest_mem2_resp_valid),
      .mem2_be(guest_mem2_be),
      .mem3_valid(guest_mem3_valid),
      .mem3_ready(guest_mem3_ready),
      .mem3_addr(guest_mem3_addr),
      .mem3_dout(guest_mem3_dout),
      .mem3_resp_valid(guest_mem3_resp_valid),
      .mem3_burst(guest_mem3_burst),
      .sdram_dq(SDRAM_DQ),
      .sdram_a(SDRAM_A),
      .sdram_ba(SDRAM_BA),
      .sdram_dqm({SDRAM_DQMH, SDRAM_DQML}),
      .sdram_nwe(SDRAM_nWE),
      .sdram_nras(SDRAM_nRAS),
      .sdram_ncas(SDRAM_nCAS),
      .sdram_ncs(SDRAM_nCS),
      .sdram_cke(SDRAM_CKE)
  );

  pc9821_system #(
      .SYS_CLOCK_HZ(CLOCK_RATE_HZ),
      .GATHER_K(GATHER_K),
      .DCACHE_SET_BITS(DCACHE_SET_BITS),
      .ICACHE_SET_BITS(ICACHE_SET_BITS),
      .ENABLE_X87(ENABLE_X87),
      .PERF_LOG_EN(PERF_LOG_EN),
      .MPU_EN(MPU_EN),
      .SDRAM_PHASE_DYN(SDRAM_PHASE_DYN),
      .CDROM_EN(CDROM_EN),
      .CDROM_AUDIO_EN(CDROM_AUDIO_EN),
      .CDROM_LOG_EN(CDROM_LOG_EN),
      .GDC_WRITE_PACE_NS(GDC_WRITE_PACE_NS),
      .GDC_FIG_PACE_NS(GDC_FIG_PACE_NS),
      .DBG_GDC_EN(DBG_GDC_EN),
      .DBG_FDC_EN(DBG_FDC_EN),
      .DBG_CPU_EN(DBG_CPU_EN),
      .DBG_SAMPLE_MS(DBG_SAMPLE_MS),
      .DBG_SNOOP_EN(DBG_SNOOP_EN),
      .DBG_SNOOP_LO(DBG_SNOOP_LO),
      .DBG_SNOOP_HI(DBG_SNOOP_HI),
      .DBG_TRIG_KIND(DBG_TRIG_KIND),
      .DBG_TRIG_ADDR(DBG_TRIG_ADDR),
      .DBG_TRIG_CS(DBG_TRIG_CS),
      .DBG_TRIG2_LO(DBG_TRIG2_LO),
      .DBG_TRIG2_HI(DBG_TRIG2_HI),
      .DBG_ARM_S(DBG_ARM_S),
      .DBG_POST(DBG_POST),
      .DBG_LAST_MS(DBG_LAST_MS),
      .DBG_TRACE_AW(DBG_TRACE_AW)
  /* verilator lint_off PINMISSING */
  /* verilator lint_off PINCONNECTEMPTY */
  ) core (
      .clk_sys             (clk_sys),
      .reset               (reset_sync_r[2]),
      .hps_apply_reset     (hps_reset_req | reset_waiting),
      .rtc                 (rtc[55:0]),
      .rtc_upd             (rtc[64]),
      .joystick_dis        (joystick_dis),
      .joystick_dig_1      (joystick_dig_1),
      .joystick_dig_2      (joystick_dig_2),
      .joystick_dig_3      (joystick_dig_3),
      .joystick_dig_4      (joystick_dig_4),
      .joystick_ana_1      (joystick_ana_1),
      .joystick_ana_2      (joystick_ana_2),
      .joystick_ana_3      (joystick_ana_3),
      .joystick_ana_4      (joystick_ana_4),
      .joystick_mode       (joystick_mode),
      .joystick_timed      (joystick_timed),

      .ext_mem_busy        (guest_mem_busy),
      .sdram_size          (sdram_sz[1:0]),
      .ext_mem0_addr       (guest_mem0_addr),
      .ext_mem0_din        (guest_mem0_din),
      .ext_mem0_din_hi     (guest_mem0_din_hi),
      .ext_mem0_gath       (guest_mem0_gath),
      .ext_mem0_gath_extra (guest_mem0_gath_extra),
      .ext_mem0_dout       (guest_mem0_dout),
      .ext_mem0_resp_valid (guest_mem0_resp_valid),
      .ext_mem0_be         (guest_mem0_be),
      .ext_mem0_burst      (guest_mem0_burst),
      .ext_mem0_ready      (guest_mem0_ready),
      .ext_mem0_valid      (guest_mem0_valid),
      .ext_mem0_write      (guest_mem0_write),
      .ext_mem1_addr       (guest_mem1_addr),
      .ext_mem1_dout       (guest_mem1_dout),
      .ext_mem1_resp_valid (guest_mem1_resp_valid),
      .ext_mem1_burst      (guest_mem1_burst),
      .ext_mem1_ready      (guest_mem1_ready),
      .ext_mem1_valid      (guest_mem1_valid),
      .ext_mem2_addr       (guest_mem2_addr),
      .ext_mem2_din        (guest_mem2_din),
      .ext_mem2_dout       (guest_mem2_dout),
      .ext_mem2_resp_valid (guest_mem2_resp_valid),
      .ext_mem2_be         (guest_mem2_be),
      .ext_mem2_ready      (guest_mem2_ready),
      .ext_mem2_valid      (guest_mem2_valid),
      .ext_mem2_write      (guest_mem2_write),
      .ext_mem3_addr       (guest_mem3_addr),
      .ext_mem3_dout       (guest_mem3_dout),
      .ext_mem3_resp_valid (guest_mem3_resp_valid),
      .ext_mem3_burst      (guest_mem3_burst),
      .ext_mem3_ready      (guest_mem3_ready),
      .ext_mem3_valid      (guest_mem3_valid),

      .ioctl_download      (ioctl_download),
      .ioctl_index         (ioctl_index),
      .ioctl_wr            (ioctl_wr),
      .ioctl_addr          (ioctl_addr),
      .ioctl_dout          (ioctl_dout),
      .ioctl_wait          (ioctl_wait),
      .pack_load_hold      (pack_load_hold),
      .img_mounted         (img_mounted[0]),
      .fdd_mounted         (img_mounted[1]),
      .fdd_size            (img_size),
      .fdd_lba             (sd_lba[1]),
      .fdd_blk_cnt         (sd_blk_cnt[1]),
      .fdd_rd              (sd_rd[1]),
      .fdd_wr              (sd_wr[1]),
      .fdd_ack             (sd_ack[1]),
      .fdd_buff_din        (sd_buff_din[1]),
      .fdd1_mounted        (img_mounted[2]),
      .fdd1_size           (img_size),
      .fdd1_lba            (sd_lba[2]),
      .fdd1_blk_cnt        (sd_blk_cnt[2]),
      .fdd1_rd             (sd_rd[2]),
      .fdd1_wr             (sd_wr[2]),
      .fdd1_ack            (sd_ack[2]),
      .fdd1_buff_din       (sd_buff_din[2]),
      .hdd1_mounted        (img_mounted[3]),
      .hdd_quiet           (hdd_quiet),
      .hdd1_size           (img_size),
      .hdd1_lba            (sd_lba[3]),
      .hdd1_blk_cnt        (sd_blk_cnt[3]),
      .hdd1_rd             (sd_rd[3]),
      .hdd1_wr             (sd_wr[3]),
      .hdd1_ack            (sd_ack[3]),
      .hdd1_buff_din       (sd_buff_din[3]),
      .cd_mounted          (cd_mounted),
      .cd_size             (img_size),
      .cd_lba              (cd_lba),
      .cd_blk_cnt          (cd_blk_cnt),
      .cd_rd               (cd_rd),
      .cd_ack              (cd_ack),
      .cdda_req            (cdda_req),
      .cdda_req4           (cdda_req4),
      .cdda_played         (cdda_played),
      .cdda_flush          (cdda_flush),
      .cdda_wr             (cdda_wr),
      .cdda_data           (cdda_dout),
      .img_readonly        (img_readonly),
      .img_size            (img_size),
      .img_lba             (sd_lba[0]),
      .img_blk_cnt         (sd_blk_cnt[0]),
      .img_rd              (sd_rd[0]),
      .img_wr              (sd_wr[0]),
      .img_ack             (sd_ack[0]),
      .img_buff_addr       (sd_buff_addr),
      .img_buff_din        (sd_buff_dout),
      .img_buff_dout       (sd_buff_din[0]),
      .img_buff_wr         (sd_buff_wr),

      .ps2_key             (ps2_key),
      .ps2_mouse           (ps2_mouse),
      .ps2_mouse_ext       (ps2_mouse_ext),
      .kbd_led_status      (ps2_kbd_led_status),

      .dbg_uart_byte       (core_dbg_uart_byte),
      .dbg_uart_we         (core_dbg_uart_we),
      .trace_trig          (core_trace_trig),
      .dbg_uart_accept     (debug_uart_wdg_accept),
      .sdph_step_req       (sdph_step_req),
      .sdph_step_up        (sdph_step_up),
      .sdph_step_ack       (sdph_step_ack),
      .sdph_fault          (sdph_fault),
      .mpu_uart_tx         (mpu_uart_tx),
      .mpu_present         (mt32_mpu_present),
      .ram_size            (configured_ram_size),
      .ram_size_max        (ram_size_max),
      .input_ctrl_mode     (input_ctrl_mode),
      .input_mouse_speed   (input_mouse_speed),
      .input_kmp_reset     (input_kmp_reset),
      .input_info_req      (input_info_req),
      .input_info_code     (input_info_code),
      .gdc_clock_5m        (gdc_clock_5m),
      .text_lines_20       (text_lines_20),
      .msw_keep            (msw_keep),
      .floppy_mode         (floppy_mode),
      .ide_bank1_hdd       (ide_bank1_hdd),
      .cd_volume_code      (cd_volume_code),
      .boot_order_sel      (boot_order_sel),
      .cpu_speed_sel       (cpu_speed_sel),
      .io_timing_xe10      (io_timing_xe10),
      .sound_board_spb     (sound_spb),
      .gfx_line_double     (gfx_line_double),

      .video_ce            (core_ce_pixel),
      .video_31k           (core_31k),
      .video_200           (core_200),
      .video_frame_end     (core_frame_end),
      .video_blank_n       (core_de),
      .video_hsync         (core_hs),
      .video_vsync         (core_vs),
      .video_r             (core_r),
      .video_g             (core_g),
      .video_b             (core_b),

      .sample_86_l        (sample_86_l),
      .sample_86_r        (sample_86_r),
      .speaker_out         (speaker_out),
      .beep_on             (beep_on),
      .vol_voice_l         (vol_voice_l),
      .vol_voice_r         (vol_voice_r),
      .vol_cd_l            (vol_cd_l),
      .vol_cd_r            (vol_cd_r),
      .vol_spk             (vol_spk),
      .beep_vol            (beep_vol),
      .vol_en_cd           (vol_en_cd),

      .debug_boot_stage    (),
      .debug_sd_error      (),
      .debug_bios_loaded   (core_bios_loaded),
      .debug_first_instruction(),
      .led_disk            (core_led_disk),
      .led_fdd             (core_led_fdd),
      .debug_post_code     (),
      .debug_post_write    (),

      .cpu_pe              (),
      .cpu_vm              (),
      .cpu_cs              (cpu_cs),
      .cpu_eip             (cpu_eip),
      .cpu_cs_base         ()
  );
  /* verilator lint_on PINCONNECTEMPTY */
  /* verilator lint_on PINMISSING */

  wire [19:0] sample_86_l_audio;
  wire [19:0] sample_86_r_audio;

  pc9821_sample_cdc #(.DATA_WIDTH(20*2)) sample_86_cdc (
      .clk_in   (clk_sys),
      .clk_out  (CLK_AUDIO),
      .data_in  ({sample_86_l, sample_86_r}),
      .data_out ({sample_86_l_audio, sample_86_r_audio})
  );

  synchronizer speaker_out_sync (
      .clk(CLK_AUDIO),
      .in(speaker_out),
      .out(speaker_out_audio)
  );

  synchronizer beep_on_sync (
      .clk(CLK_AUDIO),
      .in(beep_on),
      .out(beep_on_audio)
  );

  generate
    if (CDDA_EN) begin : g_cdda
      /* verilator lint_off PINMISSING */
      cdda #(.CLK_AUDIO_RATE(CLK_AUDIO_RATE)) cdda_inst
      (
          .CLK       (clk_sys),
          .CDDA_REQ  (cdda_req),
          .CDDA_REQ4 (cdda_req4),
          .CDDA_PLAYED(cdda_played),
          .CDDA_FLUSH(cdda_flush),
          .CDDA_WR   (cdda_wr),
          .CDDA_DATA (cdda_dout),
          .VOLUME_L  (4'b1111),
          .VOLUME_R  (4'b1111),
          .CLK_AUDIO (CLK_AUDIO),
          .AUDIO_CE  (cdda_ce),
          .AUDIO_L   (cdda_l),
          .AUDIO_R   (cdda_r),
          .DIV_TOG   (cdda_tog),
          .DIV_CNT   (cdda_cnt)
      );
    /* verilator lint_on PINMISSING */
    end else begin : g_no_cdda
      assign cdda_req    = 1'b0;
      assign cdda_req4   = 1'b0;
      assign cdda_played = 1'b0;
      /* verilator lint_off UNUSEDSIGNAL */
      wire cdda_flush_unused = cdda_flush;
      /* verilator lint_on UNUSEDSIGNAL */
      assign cdda_l   = 16'd0;
      assign cdda_r   = 16'd0;
      assign cdda_ce  = 1'b0;
      assign cdda_tog = 1'b0;
      assign cdda_cnt = 16'd0;
    end
  endgenerate

  wire signed [17:0] cd_y_l, cd_y_r, mt32_y_l, mt32_y_r;
  pc9821_audio_interp #(.CLK_AUDIO_RATE(CLK_AUDIO_RATE)) u_audio_interp (
      .clk    (CLK_AUDIO),
      .cd_ce  (cdda_ce),
      .cd_tog (cdda_tog),
      .cd_cnt (cdda_cnt),
      .cd_l   (cdda_l),
      .cd_r   (cdda_r),
      .mt_stb (mt32_stb),
      .mt_l   (mt32_l),
      .mt_r   (mt32_r),
      .y_cd_l (cd_y_l),
      .y_cd_r (cd_y_r),
      .y_mt_l (mt32_y_l),
      .y_mt_r (mt32_y_r)
  );

  wire [19:0] mix_pre_l;
  wire [19:0] mix_pre_r;
  wire        audio_volume_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys     (clk_sys),
      .clk_audio   (CLK_AUDIO),
      .out_level   (out_level),
      .snd86_level (snd86_level_code),
      .beep_level  (beep_level_code),
      .vol_cd_l    (vol_cd_l),
      .vol_cd_r    (vol_cd_r),
      .vol_mt32    (mt32_vol_code),
      .vol_voice_l (vol_voice_l),
      .vol_voice_r (vol_voice_r),
      .vol_spk     (vol_spk),
      .vol_en_cd   (vol_en_cd),
      .sample_86_l (sample_86_l_audio),
      .sample_86_r (sample_86_r_audio),
      .cdda_l      ({{2{cd_y_l[17]}}, cd_y_l}),
      .cdda_r      ({{2{cd_y_r[17]}}, cd_y_r}),
      .mt32_in_l   ({{2{mt32_y_l[17]}}, mt32_y_l}),
      .mt32_in_r   ({{2{mt32_y_r[17]}}, mt32_y_r}),
      .beep_on     (beep_on_audio),
      .speaker     (speaker_out_audio),
      .beep_vol    (beep_vol),
      .mix_dry_l   (mix_pre_l),
      .mix_dry_r   (mix_pre_r),
      .valid       (audio_volume_valid)
  );

  // sys/audio_out.sv's default IIR reads -0.59 dB at 10 kHz and -7.2 dB at 20 kHz (docs/dev/pc9821-port-status.md,
  // "The -86's output").
  pc9821_audio_out u_audio_out (
      .clk    (CLK_AUDIO),
      .valid  (audio_volume_valid),
      .in_l   (mix_pre_l),
      .in_r   (mix_pre_r),
      .out_l  (core_audio_l),
      .out_r  (core_audio_r)
  );

  generate
    if (TRACE_EN) begin : g_trace
      pc9821_trace #(
          .AW(13),
          .STALL_CYCLES(CLOCK_RATE_HZ / 5),
          .ARM_RECORDS(64)
      ) u_trace (
          .clk(clk_sys), .reset(rst_top[T_TRACE]),
          .cs(cpu_cs), .eip(cpu_eip),
          .ctx_addr(trace_ctx_addr), .ctx_write(trace_ctx_write),
          .ctx_valid(trace_ctx_valid), .ctx_ready(trace_ctx_ready),
          .ctx_resp_valid(trace_ctx_resp_valid),
          .ctx_fmem_valid(guest_mem1_valid),
          .trig(core_trace_trig),
          .out_ready(debug_uart_trace_ready),
          .out_byte(trace_byte), .out_we(trace_we)
      );
    end else begin : g_no_trace
      assign trace_byte = 8'd0;
      assign trace_we   = 1'b0;
    end
  endgenerate

  generate if (DBG_FIFO_EN) begin : g_dbg_uart
    pc9821_debug_uart #(
        .SYS_CLOCK_HZ(CLOCK_RATE_HZ),
        .BAUD_HZ     (115200),
        .FIFO_AW     (9)
    ) u_dbg_uart (
        .clk        (clk_sys),
        .reset      (rst_top[T_UART]),
        .trace_we   (trace_we),
        .trace_byte (trace_byte),
        .trace_ready(debug_uart_trace_ready),
        .wdg_we     (core_dbg_uart_we),
        .wdg_byte   (core_dbg_uart_byte),
        .wdg_accept (debug_uart_wdg_accept),
        .tx         (debug_uart_tx)
    );
  end else begin : g_no_dbg_uart
    assign debug_uart_tx          = 1'b1;
    assign debug_uart_wdg_accept  = 1'b0;
    assign debug_uart_trace_ready = 1'b0;
  end endgenerate

  // CLK_VIDEO must exceed 40 MHz and CE_PIXEL come from it (MkDocs_MiSTer developer/emu.md).
  wire       video_dbl_on, video_tv_on, video_tv_il_on, video_prog_on;
  wire [1:0] video_df;
  wire [3:0] video_hoff, video_voff;
  wire       want_31k_50m, want_15k_50m;
  wire [1:0] vga_sl_vid, scale_vid, ar_vid;
  pc9821_video_cfg_cdc #(
      .DBL_EN(VIDEO_DBL_EN),
      .TV_EN (VIDEO_TV_EN)
  ) u_video_cfg_cdc (
      .clk_sys           (clk_sys),
      .clk_50m           (CLK_50M),
      .clk_vid           (clk_vid),
      .forced_scandoubler(forced_scandoubler),
      .core_200          (core_200),
      .core_31k          (core_31k),
      .video_sel         (video_sel),
      .video_df_in       (osd_video_df),
      .video_hoff_in     (osd_video_hoff),
      .video_voff_in     (osd_video_voff),
      .vga_sl_in         (video_scanlines),
      .scale_in          (scale_sel),
      .ar_in             (aspect_sel),
      .dbl_on_sys        (video_dbl_on),
      .tv_on_sys         (video_tv_on),
      .tv_il_on_sys      (video_tv_il_on),
      .prog_on_sys       (video_prog_on),
      .df_sys            (video_df),
      .hoff_sys          (video_hoff),
      .voff_sys          (video_voff),
      .want_31k_50m      (want_31k_50m),
      .want_15k_50m      (want_15k_50m),
      .vga_sl_vid        (vga_sl_vid),
      .scale_vid         (scale_vid),
      .ar_vid            (ar_vid)
  );
  // Main_MiSTer menu.cpp:1960: `hN` hides an entry while status_menumask[N] is clear.
  assign status_menumask = {10'd0, (input_ctrl_mode == 3'd3), video_tv_on, video_tv_il_on, ~video_tv_on, video_dbl_on, mt32_present};
  wire       vpll_locked;
  wire       vclk_31;
  wire       vclk_15;
  wire       vclk_busy;
  wire       vpll_rst;
  wire [63:0] vpll_to_pll, vpll_from_pll;
  wire        vcfg_waitrequest, vcfg_write;
  wire  [5:0] vcfg_address;
  wire [31:0] vcfg_writedata;
  vpll vpll (
      .refclk(CLK_50M), .rst(vpll_rst), .outclk_0(clk_vid), .locked(vpll_locked),
      .reconfig_to_pll(vpll_to_pll), .reconfig_from_pll(vpll_from_pll)
  );
  pll_cfg_hdmi vpll_cfg (
      .mgmt_clk(CLK_50M), .mgmt_reset(vpll_rst),
      .mgmt_waitrequest(vcfg_waitrequest),
      .mgmt_write(vcfg_write), .mgmt_address(vcfg_address), .mgmt_writedata(vcfg_writedata),
      .reconfig_to_pll(vpll_to_pll), .reconfig_from_pll(vpll_from_pll)
  );
  // CDC: want_31k_50m and want_15k_50m are 2-FF synchronized from clk_sys into CLK_50M by u_video_cfg_cdc.
  pc9821_vpll_ctl vpll_ctl (
      .clk(CLK_50M), .want_31k(want_31k_50m), .want_15k(want_15k_50m), .pll_locked(vpll_locked),
      .mgmt_waitrequest(vcfg_waitrequest), .mgmt_write(vcfg_write),
      .mgmt_address(vcfg_address), .mgmt_writedata(vcfg_writedata),
      .pll_rst(vpll_rst), .vclk_31(vclk_31), .vclk_15(vclk_15), .busy(vclk_busy)
  );

  wire       dbl_active;
  wire       il_active, il_field, scaler_f1;
  wire       vid_fifo_ev;
  // CDC: video_dbl_on/video_prog_on/video_df/video_hoff/video_voff are registered in clk_sys and
  // cross into clk_vid through pc9821_video_out's u_sys_vid_cdc handshake.
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_video_out #(.DBL_EN(VIDEO_DBL_EN), .TV_EN(VIDEO_TV_EN)) video_out (
      .clk_sys(clk_sys), .ce(core_ce_pixel),
      .r_in(core_r), .g_in(core_g), .b_in(core_b), .hs_in(core_hs), .vs_in(core_vs), .de_in(core_de),
      .dbl_on(video_dbl_on), .prog_on(video_prog_on), .deflicker(video_df), .h_off(video_hoff), .v_off(video_voff),
      .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15), .vid_rst(vclk_busy),
      .clk_video(),
      .ce_out(vid_ce), .r_out(vid_r), .g_out(vid_g), .b_out(vid_b), .hs_out(vid_hs), .vs_out(vid_vs), .de_out(vid_de),
      .dbl_active(dbl_active), .il_active(il_active), .il_field(il_field), .scaler_f1(scaler_f1),
      .vmode_31(vid_vmode), .fifo_ev(vid_fifo_ev)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  localparam VIDEO_MON_EN = 1'b0;
  wire       video_mon_tx;
  generate if (VIDEO_MON_EN) begin : g_video_mon
    pc9821_video_mon #(.VCLK_HZ(VIDEO_CLK_HZ), .SYS_CLOCK_HZ(CLOCK_RATE_HZ)) video_mon (
        .clk_vid(clk_vid), .ce(vid_ce), .hs(vid_hs), .vs(vid_vs), .de(vid_de), .fifo_ev(vid_fifo_ev),
        .clk_sys(clk_sys), .tx(video_mon_tx)
    );
  end else begin : g_no_video_mon
    assign video_mon_tx = 1'b1;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_mon = vid_fifo_ev;
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

  pc9821_video_cleaner video_cleaner
  (
      .clk_vid            (clk_vid),
      .ce_pix             (vid_ce),
      .R                  (vid_r),
      .G                  (vid_g),
      .B                  (vid_b),
      .HSync              (vid_hs),
      .VSync              (vid_vs),
      .DE_in              (vid_de),
      .interlace          (il_active),
      .f1                 (il_field),
      .VGA_R              (clean_r),
      .VGA_G              (clean_g),
      .VGA_B              (clean_b),
      .VGA_VS             (clean_vs),
      .VGA_HS             (clean_hs),
      .DE_out             (clean_de)
  );

  /* verilator lint_off PINMISSING */
  // The MT32-pi display enters at RGB_in, as in ao486_MiSTer ao486.sv.
  gamma_fast gamma
  (
      .clk_vid            (clk_vid),
      .ce_pix             (vid_ce),

      .gamma_bus          (gamma_bus),

      .HSync              (clean_hs),
      .VSync              (clean_vs),
      .DE                 (clean_de),
      .HBlank             (1'b0),
      .VBlank             (1'b0),
      .RGB_in             (mt32_rgb),

      .HSync_out          (gamma_hs),
      .VSync_out          (gamma_vs),
      .DE_out             (gamma_de),
      .RGB_out            ({gamma_r, gamma_g, gamma_b})
  );
  /* verilator lint_on PINMISSING */

  // Full screen is 3:0, not 0:0: video_freak passes only x:0 (`!SCALE || (!ary_i && arx_i)`) and sys_top makes 0:0 of
  // it. Original is NEC's monitor shape (pc9821_aspect.sv).
  wire [2:0] ar    = {1'b0, ar_vid};
  wire [2:0] scale = {1'b0, scale_vid};
  wire [11:0] arx_i;
  wire [11:0] ary_i;
  wire hdmi_ce, hdmi_vs;
  pc9821_hdmi_ce hdmi_ce_mask (
      .clk(clk_vid), .ce(vid_ce), .hs(gamma_hs), .vs(gamma_vs), .de(gamma_de),
      .dbl(dbl_active), .il(il_active), .ce_out(hdmi_ce), .vs_frame(hdmi_vs)
  );

  pc9821_aspect aspect (
      .clk(clk_vid), .ce(hdmi_ce), .vs(hdmi_vs), .de(gamma_de),
      .ar(ar), .arx(arx_i), .ary(ary_i)
  );

  video_freak video_freak
  (
      .CLK_VIDEO          (clk_vid),
      .CE_PIXEL           (hdmi_ce),
      .VGA_VS             (hdmi_vs),
      .HDMI_WIDTH         (HDMI_WIDTH),
      .HDMI_HEIGHT        (HDMI_HEIGHT),
      /* verilator lint_off PINCONNECTEMPTY */
      .VGA_DE             (),
      /* verilator lint_on PINCONNECTEMPTY */
      .VIDEO_ARX          (arx),
      .VIDEO_ARY          (ary),
      .VGA_DE_IN          (gamma_de),
      .ARX                (arx_i),
      .ARY                (ary_i),
      .CROP_SIZE          (12'd0),
      .CROP_OFF           (5'd0),
      .SCALE              (scale)
  );

  assign CLK_VIDEO     = clk_vid;
  assign CE_PIXEL      = hdmi_ce;
  assign VIDEO_ARX     = arx;
  assign VIDEO_ARY     = ary;
  assign VGA_R         = gamma_r;
  assign VGA_G         = gamma_g;
  assign VGA_B         = gamma_b;
  assign VGA_HS        = gamma_hs;
  assign VGA_VS        = gamma_vs;
  assign VGA_DE        = gamma_de;
  assign VGA_F1        = scaler_f1;
  assign VGA_SL        = (VIDEO_DBL_EN && dbl_active) ? vga_sl_vid : 2'b00;
  // 0 as in Template_MiSTer.
  assign VGA_SCALER    = 1'b0;
  assign VGA_DISABLE   = 1'b0;
  assign HDMI_FREEZE   = 1'b0;
  assign HDMI_BLACKOUT = 1'b0;
  assign HDMI_BOB_DEINT = 1'b0;
`ifdef MISTER_FB
  assign FB_EN          = 1'b0;
  assign FB_FORMAT      = 5'd0;
  assign FB_WIDTH       = 12'd0;
  assign FB_HEIGHT      = 12'd0;
  assign FB_BASE        = 32'd0;
  assign FB_STRIDE      = 14'd0;
  assign FB_FORCE_BLANK = 1'b0;
`ifdef MISTER_FB_PALETTE
  assign FB_PAL_CLK    = clk_sys;
  assign FB_PAL_ADDR   = 8'd0;
  assign FB_PAL_DOUT   = 24'd0;
  assign FB_PAL_WR     = 1'b0;
`endif
`endif

  // Bit 1 set gives the core the LED alone (sys_top.v `led_disk[1] ? ~led_disk[0] : ...`).
  assign LED_USER      = core_led_fdd;
  assign LED_POWER     = {1'b1, core_bios_loaded};
  assign LED_DISK      = {1'b1, core_led_disk};
  // Simulated I/O-board buttons (MkDocs_MiSTer emu.md).
  assign BUTTONS       = 2'b00;

  // Signed. The framework samples the word safely (sys/audio_out.sv:166-171 `if(cl2 == cl1) cl <= cl2;`), but
  // sys/sys_top.sdc constrains only the pins, so the crossing into CLK_AUDIO is the core's.
  assign AUDIO_L       = core_audio_l;
  assign AUDIO_R       = core_audio_r;
  assign AUDIO_S       = 1'b1;
  // No stereo crossfeed: sys/emu_ports.vh:92 `output  [1:0] AUDIO_MIX,`
  assign AUDIO_MIX     = 2'd0;

  assign ADC_BUS       = 4'bzzzz;

  assign SD_SCK        = 1'bz;
  assign SD_MOSI       = 1'bz;
  assign SD_CS         = 1'bz;

  assign DDRAM_CLK     = clk_sys;
  assign DDRAM_BURSTCNT = 8'd0;
  assign DDRAM_ADDR    = 29'd0;
  assign DDRAM_RD      = 1'b0;
  assign DDRAM_DIN     = 64'd0;
  assign DDRAM_BE      = 8'd0;
  assign DDRAM_WE      = 1'b0;
  generate if (SDRAM_CLK_DDIO) begin : sdram_clk_ddio
    // Inverted clk_sys through a DDIO, as Template_MiSTer sys_top.v drives HDMI_TX_CLK.
    altddio_out
    #(
        .extend_oe_disable("OFF"),
        .intended_device_family("Cyclone V"),
        .invert_output("OFF"),
        .lpm_hint("UNUSED"),
        .lpm_type("altddio_out"),
        .oe_reg("UNREGISTERED"),
        .power_up_high("OFF"),
        .width(1)
    )
        sdram_clk_ddr
    (
        .datain_h(1'b0),
        .datain_l(1'b1),
        .outclock(clk_sys),
        .dataout(SDRAM_CLK),
        .aclr(1'b0),
        .aset(1'b0),
        .oe(1'b1),
        .outclocken(1'b1),
        .sclr(1'b0),
        .sset(1'b0)
    );
  end else begin : sdram_clk_pll
    assign SDRAM_CLK     = clk_sdram_pin;
  end endgenerate

  assign UART_RTS      = 1'b0;
  // Mode 0 is None.
  wire uart_debug_mode = (uart_mode == 8'd0);
  assign UART_TXD      = VIDEO_MON_EN ? video_mon_tx :
                         uart_midi_mode ? mt32_uart_tx :
                         uart_debug_mode ? debug_uart_tx : 1'b1;
  assign UART_DTR      = 1'b0;

  // USER_OUT is open drain, 1 to read the pin: sys/mt32pi.sv:57 `assign USER_OUT[6:2] = '1;`
  /* verilator lint_off PINCONNECTEMPTY */   // use_pi: tb_pc9821_mt32pi_link's observation point
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(CLOCK_RATE_HZ)) u_mt32pi (
      .clk_sys       (clk_sys),
      .clk_audio     (CLK_AUDIO),
      .clk_vid       (clk_vid),
      .vid_ce        (vid_ce),
      .vid_vs        (clean_vs),
      .vid_de        (clean_de),
      .rgb_in        ({clean_r, clean_g, clean_b}),
      .rgb_out       (mt32_rgb),
      .osd_info      (osd_mt32_info),
      .info_req      (mt32_info_req),
      .info          (mt32_info),
      .reset         (reset_sync_r[2]),
      .osd_off       (mt32_off),
      .osd_fluidsynth(mt32_fluidsynth),
      .osd_rom       (mt32_rom),
      .osd_soundfont (mt32_soundfont),
      .mpu_tx        (mpu_uart_tx),
      .uart_midi     (uart_midi_mode),
      .level_code    (mt32_level_code),
      .user_in       (USER_IN),
      .user_out      (USER_OUT),
      .use_pi        (),
      .mpu_present   (mt32_mpu_present),
      .uart_tx       (mt32_uart_tx),
      .present       (mt32_present),
      .vol_code      (mt32_vol_code),
      .pi_l          (mt32_l),
      .pi_r          (mt32_r),
      .pi_stb        (mt32_stb)
  );
/* verilator lint_on PINCONNECTEMPTY */

endmodule

`default_nettype wire
