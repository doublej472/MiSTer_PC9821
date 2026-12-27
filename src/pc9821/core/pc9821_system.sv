// The PC-9821 machine without MiSTer: the CPU, the I/O bus, memory, video, sound, storage and the debug records.
`default_nettype none

`include "z486_pc98_preset.svh"

module pc9821_system (
    input         clk_sys,
    input         reset,
    input         hps_apply_reset,
    input  [55:0] rtc,
    input         rtc_upd,        // hps_io RTC[64]: toggles when the host writes rtc
    output        software_reset,

    input   [1:0] joystick_dis,
    input  [13:0] joystick_dig_1,
    input  [13:0] joystick_dig_2,
    input  [13:0] joystick_dig_3,
    input  [13:0] joystick_dig_4,
    input  [15:0] joystick_ana_1,
    input  [15:0] joystick_ana_2,
    input  [15:0] joystick_ana_3,
    input  [15:0] joystick_ana_4,
    input   [1:0] joystick_mode,
    input   [1:0] joystick_timed,

    input   [1:0] sdram_size,
    input         ext_mem_busy,
    output [31:0] ext_mem0_addr,
    output [31:0] ext_mem0_din,
    output [31:0] ext_mem0_din_hi,
    output        ext_mem0_gath,
    output [440:0] ext_mem0_gath_extra,
    input  [31:0] ext_mem0_dout,
    input         ext_mem0_resp_valid,
    output  [3:0] ext_mem0_be,
    output  [7:0] ext_mem0_burstcount,
    input         ext_mem0_ready,
    output        ext_mem0_valid,
    output        ext_mem0_write,
    output [31:0] ext_mem1_addr,
    output [31:0] ext_mem1_din,
    input  [31:0] ext_mem1_dout,
    input         ext_mem1_resp_valid,
    output  [3:0] ext_mem1_be,
    output  [7:0] ext_mem1_burstcount,
    input         ext_mem1_ready,
    output        ext_mem1_valid,
    output        ext_mem1_write,

    output [31:0] ext_mem2_addr,
    output [31:0] ext_mem2_din,
    input  [31:0] ext_mem2_dout,
    input         ext_mem2_resp_valid,
    output  [3:0] ext_mem2_be,
    output  [7:0] ext_mem2_burstcount,
    input         ext_mem2_ready,
    output        ext_mem2_valid,
    output        ext_mem2_write,
    output [31:0] ext_mem3_addr,
    output [31:0] ext_mem3_din,
    input  [31:0] ext_mem3_dout,
    input         ext_mem3_resp_valid,
    output  [3:0] ext_mem3_be,
    output  [7:0] ext_mem3_burstcount,
    input         ext_mem3_ready,
    output        ext_mem3_valid,
    output        ext_mem3_write,

    input         ioctl_download,
    input  [15:0] ioctl_index,
    input         ioctl_wr,
    input  [26:0] ioctl_addr,
    input  [15:0] ioctl_dout,
    output        ioctl_wait,
    output        pack_load_hold,
    input         img_mounted,
    input         img_readonly,
    input  [63:0] img_size,
    output [31:0] img_lba,
    output  [5:0] img_blk_cnt,
    output        img_rd,
    output        img_wr,
    input         img_ack,
    input  [12:0] img_buff_addr,
    input  [15:0] img_buff_din,
    output [15:0] img_buff_dout,
    input         img_buff_wr,
    input         fdd_mounted,
    input  [63:0] fdd_size,
    output [31:0] fdd_lba,
    output  [5:0] fdd_blk_cnt,
    output        fdd_rd,
    output        fdd_wr,
    input         fdd_ack,
    output [15:0] fdd_buff_din,
    input         fdd1_mounted,
    input  [63:0] fdd1_size,
    output [31:0] fdd1_lba,
    output  [5:0] fdd1_blk_cnt,
    output        fdd1_rd,
    output        fdd1_wr,
    input         fdd1_ack,
    output [15:0] fdd1_buff_din,
    input         hdd1_mounted,
    input  [63:0] hdd1_size,
    output [31:0] hdd1_lba,
    output  [5:0] hdd1_blk_cnt,
    output        hdd1_rd,
    output        hdd1_wr,
    input         hdd1_ack,
    output [15:0] hdd1_buff_din,
    input   [1:0] hdd_quiet,
    input         cd_mounted,
    input  [63:0] cd_size,
    output [31:0] cd_lba,
    output  [5:0] cd_blk_cnt,
    output        cd_rd,
    input         cd_ack,
    input         cdda_req,
    input         cdda_req4,
    input         cdda_played,
    output        cdda_flush,
    output        cdda_wr,
    output [31:0] cdda_data,

    input         ps2_kbclk_in,
    input         ps2_kbdat_in,
    input  [10:0] ps2_key,
    input  [24:0] ps2_mouse,
    input  [15:0] ps2_mouse_ext,
    output        ps2_kbclk_out,
    output        ps2_kbdat_out,

    output [2:0]  kbd_led_status,

    output  [7:0] dbg_uart_byte,
    output        dbg_uart_we,
    output        trace_trig,
    output        cpu_dbg_gate_read,
    output [31:0] cpu_dbg_gate_addr,
    output  [2:0] cpu_dbg_pf_code,
    output [31:0] cpu_dbg_pf_addr,
    output [31:0] cpu_dbg_eflags,
    output        cpu_dbg_page_fault,
    output [31:0] cpu_dbg_walk_pde,
    output [31:0] cpu_dbg_walk_pte,
    output [31:0] cpu_dbg_cr3,
    output [15:0] cpu_dbg_SP,
    output        cpu_dbg_issue,
    output [31:0] cpu_dbg_issue_eip,
    /* verilator lint_off UNUSEDSIGNAL */
    input         dbg_uart_accept,
    /* verilator lint_on UNUSEDSIGNAL */
    output        mpu_uart_tx,
    /* verilator lint_off UNUSEDSIGNAL */
    input         mpu_present,
    /* verilator lint_on UNUSEDSIGNAL */
    output        sdph_step_req,
    output        sdph_step_up,
    /* verilator lint_off UNUSEDSIGNAL */
    input         sdph_step_ack,
    input         sdph_fault,
    /* verilator lint_on UNUSEDSIGNAL */

    input   [2:0] ram_size,
    input   [2:0] ram_size_max,
    input   [2:0] input_ctrl_mode,
    input         input_kmp_reset,
    output        input_info_req,
    output  [4:0] input_info_code,
    // Port 0x31 bit 7; BIOS.ROM@0xFD93C copies it to work-area 0x54D bit 5.
    input         gdc_clock_5m,
    input         text_lines_20,
    input         msw_keep,
    input  [1:0]  floppy_mode,
    input         ide_bank1_hdd,
    /* verilator lint_off UNUSEDSIGNAL */
    input   [4:0] cd_volume_code,
    /* verilator lint_on UNUSEDSIGNAL */
    input   [2:0] cfg_fdd_mode,
    input   [3:0] cpu_speed_sel,
    input         io_timing_xe10,
    // 0 = PC-9801-86, 1 = Speak Board, taken at reset
    input         sound_board_spb,
    // 1: a 200-line mode's odd line shows the graphics of the line above it instead of none.
    input         gfx_line_double,
    output wire        video_ce,
    output wire        video_31k,
    // A 200-line picture: graphics shown on the even lines only (MODE FF1 bit 4, undoc98 io_disp.txt 0068h 08h/09h).
    output wire        video_200,
    output wire        video_frame_end,
    output wire        video_blank_n,
    output wire        video_hsync,
    output wire        video_vsync,
    output wire [7:0]  video_r,
    output wire [7:0]  video_g,
    output wire [7:0]  video_b,

    // Not clamped: the DAC saturates (NP2kai _saturation_s16). FM + ADPCM is clamped before it
    // (ymfm_opn.cpp:1410-1414).
    output [19:0] sample_86_l,
    output [19:0] sample_86_r,

    output        speaker_out,
    output        beep_on,

    output  [4:0] vol_voice_l,
    output  [4:0] vol_voice_r,
    output  [4:0] vol_cd_l,
    output  [4:0] vol_cd_r,
    output  [4:0] vol_line_l,
    output  [4:0] vol_line_r,
    output  [1:0] vol_spk,
    // NP2kai io/dipsw.c:44-57, sound/beepg.c.
    output  [1:0] beep_vol,
    output  [4:0] vol_en,

    output reg [2:0]  debug_boot_stage,
    output reg    debug_sd_error,
    output        debug_bios_loaded,
    output        debug_first_instruction,
    output        led_disk,
    output        led_fdd,
    output reg [7:0]  debug_post_code,
    output reg        debug_post_write,

    output            cpu_pe,
    output            cpu_vm,
    output     [15:0] cpu_cs,
    output     [31:0] cpu_eip,
    output     [31:0] cpu_cs_base

);

  parameter SYS_CLOCK_HZ = 0;
  parameter DCACHE_SET_BITS = 6;
  parameter ICACHE_SET_BITS = 6;
  parameter ENABLE_X87 = 1'b0;
  parameter PERF_LOG_EN = 1'b0;
  parameter MPU_EN = 1'b0;
  parameter SDRAM_PHASE_DYN = 1'b0;
  parameter GAMEPORT_118 = 1'b0;
  parameter DBG_STATUS_PORT = 1'b0;
  parameter CDROM_EN = 1'b0;
  parameter CDROM_AUDIO_EN = 1'b0;
  parameter CDROM_LOG_EN = 1'b0;
  parameter integer GDC_WRITE_PACE_NS = 0;
  parameter integer GDC_FIG_PACE_NS = 0;
  parameter DBG_GDC_EN = 1'b0;
  parameter DBG_FDC_EN = 1'b0;
  parameter DBG_CPU_EN = 1'b0;
  parameter DBG_SAMPLE_MS = 10;
  parameter DBG_SNOOP_EN = 1'b0;
  parameter [31:0] DBG_SNOOP_LO = 32'h0;
  parameter [31:0] DBG_SNOOP_HI = 32'h0;
  parameter DBG_TRIG_KIND = 0;
  parameter [31:0] DBG_TRIG_ADDR = 32'h0;
  parameter [15:0] DBG_TRIG_CS = 16'h0;
  parameter [31:0] DBG_TRIG2_LO = 32'h0;
  parameter [31:0] DBG_TRIG2_HI = 32'h0;
  parameter DBG_ARM_S = 0;
  parameter DBG_POST = 32;
  parameter DBG_LAST_MS = 0;
  parameter DBG_TRACE_AW = 9;
  parameter GATHER_K = 4;

  wire [31:2] z_addr;
  wire [3:0] z_be;
  wire [7:0] z_burstcount;
  wire z_line_read, z_valid, z_write, z_io, z_inta;
  wire [31:0] z_dout;
  reg [31:0] z_din;
  reg z_ready, z_resp_valid;
  wire zc_valid, zc_inta, zc_ready, zc_resp_valid;
  wire [31:0] zc_din;
  wire z_intr;
  localparam int R_GATE   = 0;
  localparam int R_IOBUS  = 1;
  localparam int R_GLUE   = 2;
  /* verilator lint_off UNUSEDPARAM */
  localparam int R_SDPH   = 3;
  localparam int R_MPU    = 4;
  /* verilator lint_on UNUSEDPARAM */
  localparam int R_CAL    = 5;
  localparam int R_RHY    = 6;
  localparam int R_OPNA   = 7;
  localparam int R_GAME   = 8;
  localparam int R_PCM    = 9;
  localparam int R_INT5   = 10;
  localparam int R_INTR   = 11;
  localparam int R_KBD    = 12;
  localparam int R_ATA    = 13;
  localparam int R_ATAPI  = 14;
  localparam int R_HDDI   = 15;
  localparam int R_LED    = 16;
  localparam int R_BSH    = 17;
  localparam int R_FDD    = 18;
  localparam int R_EGCG   = 19;
  localparam int R_CRTC   = 20;
  localparam int R_GDC2   = 21;
  localparam int R_CG     = 22;
  localparam int R_DOT    = 23;
  localparam int R_GVLINE = 24;
  localparam int R_DBG    = 25;
  localparam int R_N      = 26;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [R_N-1:0] rst_q;
  /* verilator lint_on UNUSEDSIGNAL */
  pc9821_reset_tree #(.N(R_N)) u_reset_tree (.clk(clk_sys), .reset(reset), .q(rst_q));
  wire rst_glue = rst_q[R_GLUE];
  /* verilator lint_off UNUSEDSIGNAL */
  wire rst_dbg  = rst_q[R_DBG];
  /* verilator lint_on UNUSEDSIGNAL */

  reg  [7:0] inta_count;
  reg        z_inta_d;

  always @(posedge clk_sys) begin
    if (rst_glue) begin
      z_inta_d  <= 1'b0;
      inta_count <= 8'd0;
    end else begin
      z_inta_d <= z_inta;
      if (z_inta && !z_inta_d && inta_count != 8'hFF) inta_count <= inta_count + 8'd1;
    end
  end
  wire [31:0] inta_din;
  wire inta_ready;
  wire triple_fault_reset;

  wire mem_cpu_ready, mem_cpu_resp_valid;
  wire rom_ready, load_error, cpu_run_ld, cpu_run;

  // The sound board is hardware: the OSD's choice is taken only in reset.
  reg board_spb;
  always @(posedge clk_sys)
    if (rst_glue || !cpu_run) board_spb <= sound_board_spb;
  wire [31:0] mem_cpu_dout;
  wire cpu_mem_valid = z_valid && !z_io && !z_inta;

  wire [31:0] io_cpu_dout;
  wire io_cpu_ready, io_cpu_resp_valid;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din, device_io_dout, gdc_io_dout;
  wire gdc_vsync_irq, gdc_disp, gdc_de;
  wire gdc_egc_gate;
  wire gdc_egc_gate_nx;
  wire crt31k;
  // NP2kai gdc_i9a0.
  wire [10:0] gdc_ff2_state;
  // The EGC registers need only the mode bit (NP2kai io/egc.c:24); a GVRAM store also needs GRCG bit 7
  // (i386c/cpumem.c:482-498).
  wire mem_grcg_expand;
  wire mem_grcg_expand_nx;
  wire gdc_egc_mem_gate;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
               egc_sft, egc_leng;
  wire        egc_shift_we;
  // Port 0x64 arms one VSYNC interrupt (NP2kai gdc_o64).
  wire gdc_cs;
  wire gdc_vsync_arm = device_io_wr && gdc_cs && (device_io_addr == 16'h0064);
  wire [3:0] top_bank;
  wire [1:0] ems_state;
  wire sound_extend;
  wire beep_mute;
  wire fdc_irq;
  wire fdc_irq10;
  // IRQ13 (NP2kai io/mouseif.c:131-140).
  wire mouse_irq;
  wire ide_rom_enable, ide_ram_gate, a20_enable, cpu_reset_req;
  wire [1:0] d8_bank;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire bios_ram_gate;
  wire top_shadow_en;
  wire soft_reboot;
  wire sys16m_en;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;

  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] artic_hi;
  wire [7:0] io_post_code;
  wire io_post_write;
  wire [3:0] io_dbg_gate;
  wire cache_flush_req;
  wire cache_flush_busy;
  wire cache_flush_done;

  wire dma_snoop_valid = dma_mem_req && dma_mem_we && dma_mem_ready;
  wire [31:0] dma_snoop_addr;

  wire dma_snoop_busy;
  wire dma_write_hold   = dma_mem_we && dma_snoop_busy;
  wire dma_mem_req_pres = dma_mem_req && !dma_write_hold;
  wire dma_mem_ack      = dma_mem_ready && !dma_write_hold;
  wire [7:0] io_itf_stage;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  /* verilator lint_on UNUSEDSIGNAL */

  function automatic [31:0] size_code_bytes(input [2:0] code);
    case (code)
      3'd0:    size_code_bytes = 32'h0010_0000;
      3'd1:    size_code_bytes = 32'h0020_0000;
      3'd2:    size_code_bytes = 32'h0040_0000;
      3'd3:    size_code_bytes = 32'h0080_0000;
      3'd4:    size_code_bytes = 32'h0100_0000;
      3'd5:    size_code_bytes = 32'h0200_0000;
      3'd6:    size_code_bytes = 32'h0400_0000;
      3'd7:    size_code_bytes = 32'h0600_0000;
      default: size_code_bytes = 32'h0600_0000;
    endcase
  endfunction
  /* verilator lint_off PROCASSINIT */
  reg [2:0] ram_size_sel = 3'd5;
  reg [2:0] pack_size_sel = 3'd5;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (rst_glue || !rom_ready) ram_size_sel <= ram_size;
  end
  always @(posedge clk_sys) begin
    if (!rom_ready) pack_size_sel <= ram_size_max;
  end
  wire [31:0] guest_ram_bytes = size_code_bytes(ram_size_sel);
  wire [31:0] pack_base       = size_code_bytes(pack_size_sel);

  wire [6:0] cfg_ram_mib = guest_ram_bytes[26:20];

  wire [7:0] io_debug_status = {
      ram_size_sel, load_error, ext_mem_busy, cpu_run,
      ioctl_download, rom_ready
  };

  wire cpu_reset_n;
  pc9821_cpu_reset_gate cpu_reset_gate (
      .clk(clk_sys), .reset(rst_q[R_GATE]),
      .cpu_run(cpu_run), .hps_apply_reset(hps_apply_reset),
      .cpu_reset_req(cpu_reset_req), .mem_busy(ext_mem_busy),
      .cpu_reset_n(cpu_reset_n)
  );

  always @* begin
    z_din = mem_cpu_dout;
    z_ready = mem_cpu_ready;
    z_resp_valid = mem_cpu_resp_valid;
    if (z_io) begin
      z_din = io_cpu_dout;
      z_ready = io_cpu_ready;
      z_resp_valid = io_cpu_resp_valid;
    end else if (zc_inta) begin
      z_din = inta_din;
      z_ready = inta_ready;
      z_resp_valid = inta_ready;
    end
  end

  wire cal_irq, cal_cdat;
  wire ide_unit0_present;
  wire ide_unit2_present;
  wire device_rd_wait;
  wire device_rd_hold;
  wire device_wr_wait;
  wire sdip_seed_pulse;
  wire [23:0] setup_cfg;

  pc9821_iobus #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ),
                 .MPU_EN(MPU_EN), .SDRAM_PHASE_DYN(SDRAM_PHASE_DYN),
                 .GAMEPORT_118(GAMEPORT_118), .DBG_STATUS_PORT(DBG_STATUS_PORT)) iobus (
                     .ide_unit0_present(ide_unit0_present), .ide_unit2_present(ide_unit2_present),
                     .clk(clk_sys), .reset(rst_q[R_IOBUS] || !cpu_run),
                     .io_timing_xe10(io_timing_xe10),
                     .gdc_clock_5m(gdc_clock_5m),
                     // The ITF's memory switch initialisation would reset a chosen 0xA3FF2 value (BANK4@0x5B9A).
                     .msw_hold(msw_keep || ((cfg_fdd_mode != 3'd0) && (cfg_fdd_mode != 3'd7))),
                     .text_lines_20(text_lines_20),
                     .floppy_mode(floppy_mode),
                     .cpu_addr({z_addr, 2'b00}), .cpu_din(z_dout), .cpu_be(z_be),
                     .cpu_valid(z_valid && z_io && !z_inta), .cpu_write(z_write),
                     .cpu_dout(io_cpu_dout), .cpu_ready(io_cpu_ready),
                     .cpu_resp_valid(io_cpu_resp_valid), .debug_status(io_debug_status),
                     .device_io_wr(device_io_wr), .device_io_rd(device_io_rd),
                     .device_io_addr(device_io_addr), .device_io_din(device_io_din),
                     .device_io_dout(device_io_dout), .device_rd_wait(device_rd_wait),
                     .device_rd_hold(device_rd_hold), .device_wr_wait(device_wr_wait),
                     .pic_master_cs(pic_master_cs), .pic_slave_cs(pic_slave_cs), .pit_cs(pit_cs),
                     .interrupt_cs(interrupt_cs), .cal_cs(cal_cs), .kbd_cs(kbd_cs),
                     .ata_cs(ata_cs), .opna_cs(opna_cs), .pcm_cs(pcm_cs), .gameport_cs(gameport_cs),
                     .mpu_cs(mpu_cs), .sdph_cs(sdph_cs), .gdc_cs(gdc_cs),
                     .cal_cdat(cal_cdat),
                     .cfg_ram_mib(cfg_ram_mib),
                     .sdip_seed_pulse(sdip_seed_pulse),
                     .setup_cfg(setup_cfg),
                     .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(d8_bank),
                     .ide_ram_gate(ide_ram_gate),
                     .ems_state(ems_state),
                     .sound_extend(sound_extend),
                     .sound_spb(board_spb),
                     .beep_mute(beep_mute),
                     .beep_vol(beep_vol),
                     .fdc_irq(fdc_irq),
                     .fdc_irq10(fdc_irq10),
                     .fdd_present({2'b00, fdd_media_present}),
                     .fdd_wp({2'b00, fdd_media_wp}),
                     .fdd_chg({2'b00, fdd_media_chg}), .fdd_frame_tick(gdc_vsync_edge),
                     .fdd_req(fdd_req), .fdd_req_hdr(fdd_req_hdr), .fdd_unit(fdd_unit),
                     .fdd_c(fdd_c), .fdd_h(fdd_h), .fdd_tc(fdd_tc), .fdd_hd(fdd_hd), .fdd_mf(fdd_mf), .fdd_2hd(fdd_2hd), .fdd_rpm(fdd_rpm), .fdd_r(fdd_r), .fdd_n(fdd_n), .fdd_idx(fdd_idx),
                     .fdd_ready(fdd_ready), .fdd_rdy(fdd_rdy), .fdd_hdrv(fdd_hdrv), .fdd_err(fdd_err),
                     .fdd_dout(fdd_dout), .fdd_hr(fdd_hr), .fdd_hn(fdd_hn), .fdd_hs(fdd_hs),
                     .fdd_sdel(fdd_sdel), .fdd_scrc(fdd_scrc), .fdd_sierr(fdd_sierr),
                     .fdd_ord(fdd_ord), .fdd_del(fdd_del), .fdd_hc(fdd_hc), .fdd_hh(fdd_hh), .fdd_swc(fdd_swc),
                     .fdd_adv(fdd_adv), .fdd_req_wr(fdd_req_wr), .fdd_din(fdd_din), .fdd_abort(fdd_abort),
                     .dma_mem_addr(dma_mem_addr), .dma_mem_addr_nx(dma_mem_addr_nx), .dma_mem_load(dma_mem_load), .dma_mem_load_we(dma_mem_load_we), .dma_mem_din(dma_mem_din), .dma_mem_be(dma_mem_be),
                     .dma_mem_req(dma_mem_req), .dma_mem_we(dma_mem_we),
                     .dma_mem_ready(dma_mem_ack), .dma_mem_dout(dma_mem_dout),
                     .dma_mem_resp_valid(dma_mem_resp_valid),
                     .mouse_irq(mouse_irq), .ps2_mouse(remapped_mouse),
                     .bios_ram_gate(bios_ram_gate),
                     .top_shadow_en(top_shadow_en),
                     .soft_reboot(soft_reboot),
                     .win0_sel(win0_sel),
                     .win0_sel_moved(win0_sel_moved),
                     .sys16m_en(sys16m_en),
                     .a20_enable(a20_enable), .cpu_reset_req(cpu_reset_req),
                     .triple_fault_reset(triple_fault_reset),
                     .unmapped_writes(unmapped_writes), .unmapped_reads(unmapped_reads),
                     .last_unmapped_port(last_unmapped_port), .post_code(io_post_code),
                     .dbg_artic_hi(artic_hi),
                     .dbg_last_io_addr(dbg_last_io_addr), .dbg_last_io_data(dbg_last_io_data),
                     .dbg_last_io_rd(dbg_last_io_rd), .dbg_last_io_wr(dbg_last_io_wr),
                     .dbg_last_io_stb(dbg_last_io_stb),
                     .dbg_fdc_state(dbg_fdc_state), .dbg_fdc_cmd(dbg_fdc_cmd),
                     .dbg_fdc_result(dbg_fdc_result), .dbg_fdc_chrn(dbg_fdc_chrn),
                     .post_write(io_post_write),
                     .cache_flush_req(cache_flush_req), .cache_flush_busy(cache_flush_busy),
                     .cache_flush_done(cache_flush_done), .crt31k(crt31k), .dbg_gate(io_dbg_gate),
                     .dbg_itf_stage(io_itf_stage),
                     .egc_gate(gdc_egc_gate),
                     .gdc_ff2_state(gdc_ff2_state),
                     .egc_access(egc_access), .egc_fgbg(egc_fgbg), .egc_ope(egc_ope),
                     .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
                     .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we)
                 );

  wire win0_unmapped = win0_sel_moved;

  wire cpu_ce_next, cpu_ce, cpu_clk;
  pc9821_cpu_throttle #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_cpu_throttle (
      .clk(clk_sys), .reset_n(cpu_reset_n), .speed_sel(cpu_speed_sel), .cpu_ce(cpu_ce_next)
  );
  pc9821_cpu_clk u_cpu_clk (.clk(clk_sys), .ce_next(cpu_ce_next), .ce(cpu_ce), .gclk(cpu_clk));
  wire zc_flush_req, zc_flush_busy, zc_flush_done, zc_triple_fault;
  wire zc_snoop_valid;
  wire [31:0] zc_snoop_addr;
  wire [2:0] zc_dbg_pulse;
  wire  [4:0] zc_hw_dbg_sel;
  wire [31:0] zc_hw_dbg_data, zc_hw_dbg_issue_eip;
  wire        zc_hw_dbg_issue_valid, zc_hw_dbg_event_valid, zc_hw_dbg_exc_valid;
  wire  [7:0] zc_hw_dbg_event_vector, zc_hw_dbg_exc_vector;
  pc9821_cpu_bus_bridge u_cpu_bridge (
      .clk(clk_sys), .reset_n(cpu_reset_n), .cpu_ce(cpu_ce),
      .c_valid(zc_valid), .c_inta(zc_inta), .p_valid(z_valid), .p_inta(z_inta),
      .p_ready(z_ready), .c_ready(zc_ready),
      .p_resp_valid(z_resp_valid), .p_din(z_din), .c_resp_valid(zc_resp_valid), .c_din(zc_din),
      .p_flush_req(cache_flush_req), .c_flush_req(zc_flush_req),
      .c_flush_busy(zc_flush_busy), .p_flush_busy(cache_flush_busy),
      .c_flush_done(zc_flush_done), .p_flush_done(cache_flush_done),
      .p_snoop_valid(dma_snoop_valid), .p_snoop_addr(dma_snoop_addr),
      .c_snoop_valid(zc_snoop_valid), .c_snoop_addr(zc_snoop_addr),
      .p_snoop_busy(dma_snoop_busy),
      .c_triple_fault(zc_triple_fault), .p_triple_fault(triple_fault_reset),
      .c_dbg_pulse(zc_dbg_pulse),
      .p_dbg_pulse({cpu_dbg_page_fault, cpu_dbg_gate_read, cpu_dbg_issue})
  );

  /* verilator lint_off PINMISSING */
  z486 #(
      .PROTECT_UMA_ROM(0),
      .DCACHE_SET_BITS(DCACHE_SET_BITS),
      .ICACHE_SET_BITS(ICACHE_SET_BITS),
      .ENABLE_X87(ENABLE_X87),
      .ENABLE_DEVICE_MMIO(0),
      // Only bit 20 is masked (docs/probes/A20MAP-XE10.TXT, BIT20-ONLY); NP2kai and QEMU wrap at 1 MiB.
      `Z486_PC98_MAP_PARAMS,
      .RAM_BOUND_ENABLE(1),
      .ENABLE_HW_DEBUG(1)
  ) cpu (
      .clk(cpu_clk), .reset_n(cpu_reset_n),
      .device_mmio_enable(1'b0), .device_mmio_base(32'h0),
      .ram_cache_top(guest_ram_bytes), .win0_unmapped(win0_unmapped),
      .addr(z_addr), .be(z_be), .burstcount(z_burstcount),
      .line_read(z_line_read), .din(zc_din), .line_din(128'd0),
      .dout(z_dout), .valid(zc_valid), .ready(zc_ready), .write(z_write),
      .io(z_io), .resp_valid(zc_resp_valid), .line_resp_valid(1'b0),
      .intr(z_intr), .nmi(1'b0), .inta(zc_inta),
      .snoop_addr(zc_snoop_addr), .snoop_valid(zc_snoop_valid),
      .cache_flush(zc_flush_req), .cache_flush_busy(zc_flush_busy),
      .cache_flush_done(zc_flush_done),
      .a20_enable(a20_enable),
      .single_step(1'b0),
      .fast_off_req(1'b0), .cache_off_req(1'b0), .x87_off_req(1'b0),
      .dbg_CS(cpu_cs), .dbg_EIP(cpu_eip), .dbg_CS_base(cpu_cs_base),
      /* verilator lint_off PINCONNECTEMPTY */
      .dbg_pe(cpu_pe), .dbg_vm(cpu_vm), .dbg_x87_state(),
      .x87_ferr(), .hw_dbg_data(zc_hw_dbg_data), .hw_dbg_issue_valid(zc_hw_dbg_issue_valid),
      .hw_dbg_issue_eip(zc_hw_dbg_issue_eip),
      .hw_dbg_issue_cs(), .hw_dbg_uip(), .hw_dbg_event_valid(zc_hw_dbg_event_valid),
      .hw_dbg_event_vector(zc_hw_dbg_event_vector),
      .hw_dbg_exc_valid(zc_hw_dbg_exc_valid), .hw_dbg_exc_vector(zc_hw_dbg_exc_vector),
      .hw_dbg_halted(), .hw_dbg_fetch_valid(), .hw_dbg_fetch_eip(),
      /* verilator lint_on PINCONNECTEMPTY */
      .x87_ignne(1'b0), .hw_dbg_sel(zc_hw_dbg_sel),
      .triple_fault_reset(zc_triple_fault)
  );
  pc9821_cpu_dbg_adapter u_cpu_dbg (
      .clk(cpu_clk), .reset_n(cpu_reset_n),
      .hw_dbg_sel(zc_hw_dbg_sel), .hw_dbg_data(zc_hw_dbg_data),
      .hw_dbg_issue_valid(zc_hw_dbg_issue_valid), .hw_dbg_issue_eip(zc_hw_dbg_issue_eip),
      .hw_dbg_event_valid(zc_hw_dbg_event_valid), .hw_dbg_event_vector(zc_hw_dbg_event_vector),
      .hw_dbg_exc_valid(zc_hw_dbg_exc_valid), .hw_dbg_exc_vector(zc_hw_dbg_exc_vector),
      .issue(zc_dbg_pulse[0]), .issue_eip(cpu_dbg_issue_eip),
      .page_fault(zc_dbg_pulse[2]), .ud_gate(zc_dbg_pulse[1]),
      .eflags(cpu_dbg_eflags), .sp(cpu_dbg_SP),
      .pf_code(cpu_dbg_pf_code), .pf_addr(cpu_dbg_pf_addr)
  );
  // The z486 hw_dbg port has no gate address, page walker or CR3.
  assign cpu_dbg_gate_addr = 32'd0;
  assign cpu_dbg_walk_pde = 32'd0; assign cpu_dbg_walk_pte = 32'd0; assign cpu_dbg_cr3 = 32'd0;
  /* verilator lint_on PINMISSING */

  wire [13:0] tram_addr;
  wire [7:0] tram_din, tram_dout;
  wire tram_we;
  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  wire [7:0] cg_win_dout, cg_win_din;
  wire cg_win_we;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire font_we;
  wire cg_rd_hold, cg_win_byte_hold;
  wire [18:0] font_req_addr;
  wire font_req, font_word_valid;
  wire [31:0] font_word_data;

  wire [31:0]  sub_mem_addr, sub_mem_din, sub_mem_din_hi, sub_mem_dout;
  wire [3:0]   sub_mem_be;
  wire [7:0]   sub_mem_burstcount;
  wire         sub_mem_valid, sub_mem_write;
  wire         sub_mem_gath;
  wire [440:0] sub_mem_gath_extra;
  wire         sub_mem_ready, sub_mem_resp_valid;

  wire grcg_port_we = device_io_wr && (device_io_addr == 16'h007C ||
                                       device_io_addr == 16'h007E);

  wire [15:0] gdc_gfx_line_addr;
  wire        gdc_gfx_walk_page;
  wire pixel_ce;
  wire [9:0] crtc_o_htot_m1;
  reg [9:0] gvram_h_count;
  reg       gvram_h_last;
  wire      gvram_at_last = (gvram_h_count == crtc_o_htot_m1);
  always @(posedge clk_sys) begin
    if (rst_q[R_GVLINE] || !cpu_run) begin
      gvram_h_count <= 10'd0;
      gvram_h_last  <= 1'b0;
    end else begin
      gvram_h_last <= gvram_at_last;
      if (pixel_ce) gvram_h_count <= gvram_at_last ? 10'd0 : gvram_h_count + 10'd1;
    end
  end
  wire gvram_scan_line_tick = gvram_at_last & ~gvram_h_last;
  wire [6:0]  gvram_line_rd_addr;
  wire        gvram_line_rd_sel;
  wire [31:0] gvram_line_data;
  wire        gvram_line_sel, gvram_line_ready;

  /* verilator lint_off UNUSEDSIGNAL */
  wire [127:0] gfx_stats;
  wire gdc_access_page;
  wire         gvram_walk_start, gvram_walk_cycle;
  wire         gvram_egc_txn, gvram_egc_unit, gvram_grcg_store;
  wire         gvram_gr_owned, gvram_eg_owned, gvram_pw_owned;
  wire         gvram_access_page, gvram_scan_page_q;
  /* verilator lint_on UNUSEDSIGNAL */
  wire         gdc_mem_valid, gdc_mem_ready, gdc_mem_write;
  wire         gdc_mem_route_egc, gdc_mem_route_grcg, gdc_mem_page;
  wire  [1:0]  gdc_mem_plane;
  wire [14:0]  gdc_mem_offset;
  wire [31:0]  gdc_mem_din, gdc_mem_rdata;
  wire  [3:0]  gdc_mem_be;
  wire         gdc_mem_resp;
  wire         gdc_pegc_256, gdc_pegc_256e;
  wire        gdc_gfx_grph_on;
  wire  [7:0]  peg_packed_idx;
  wire         peg_line_sel, peg_line_ready;

  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .GATHER_K(GATHER_K)) memory (
      .clk(clk_sys), .reset(reset), .hps_apply_reset(hps_apply_reset), .top_bank(top_bank),
      .sound_spb(board_spb),
      .ems_state(ems_state),
      .ide_rom_enable(ide_rom_enable),
      .d8_bank(d8_bank),
      .ide_ram_gate(ide_ram_gate),
      .bios_ram_gate(bios_ram_gate),
      .top_shadow_en(top_shadow_en),
      .soft_reboot(soft_reboot),
      .win0_sel(win0_sel),
      .win0_sel_moved(win0_sel_moved),
      .sys16m_en(sys16m_en),
      .pegc_256(gdc_pegc_256), .pegc_256e(gdc_pegc_256e), .scan_dot(gdc_pix_dot[2:0]),
      .mode2_16color(gdc_ff2_state[3]),
      .scan_dot_ce(pixel_ce), .scan_dot_act(gdc_pix_h_active),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .dma_addr(dma_mem_addr), .dma_addr_nx(dma_mem_addr_nx), .dma_load(dma_mem_load), .dma_load_write(dma_mem_load_we), .dma_din(dma_mem_din), .dma_be(dma_mem_be),
      .dma_valid(dma_mem_req_pres), .dma_write(dma_mem_we),
      .dma_ready(dma_mem_ready), .dma_dout(dma_mem_dout),
      .dma_resp_valid(dma_mem_resp_valid), .dma_snoop_addr(dma_snoop_addr),
      .gvram_access_page(gdc_access_page),
      .grcg_we(grcg_port_we), .grcg_addr(device_io_addr[7:0]),
      .grcg_din(device_io_din), .grcg_expand(mem_grcg_expand),
      .grcg_expand_nx(mem_grcg_expand_nx),
      .egc_enable(gdc_egc_mem_gate),
      .egc_access(egc_access), .egc_fgbg(egc_fgbg), .egc_ope(egc_ope),
      .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
      .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
      .gdc_mem_valid(gdc_mem_valid), .gdc_mem_ready(gdc_mem_ready),
      .gdc_mem_write(gdc_mem_write),
      .gdc_mem_route_egc(gdc_mem_route_egc),
      .gdc_mem_route_grcg(gdc_mem_route_grcg),
      .gdc_mem_page(gdc_mem_page), .gdc_mem_plane(gdc_mem_plane),
      .gdc_mem_offset(gdc_mem_offset), .gdc_mem_din(gdc_mem_din),
      .gdc_mem_be(gdc_mem_be),
      .gdc_mem_resp(gdc_mem_resp), .gdc_mem_rdata(gdc_mem_rdata),
      // Graphics is fetched on DISP alone (NP2kai gdc.mode1 & 0x80).
      .scan_enable(gdc_disp),
      .gvram_timing_xe10(io_timing_xe10),
      .gvram_gfx_scan_on(gdc_gfx_grph_on),
      .gvram_crt31k(crt31k),
      .scan_line_tick(gvram_scan_line_tick),
      .scan_page(gdc_gfx_line_addr[15]),
      .scan_line_base(gdc_gfx_line_addr[14:0]),
      .scan_walk_page(gdc_gfx_walk_page),
      .gfx_odd_line(gdc_gfx_odd_line), .gfx_line_double(gfx_line_double),
      .line_rd_addr(gvram_line_rd_addr), .line_rd_sel(gvram_line_rd_sel),
      .line_data(gvram_line_data), .line_sel(gvram_line_sel),
      .line_ready(gvram_line_ready),
      .peg_packed_idx(peg_packed_idx), .peg_line_sel(peg_line_sel),
      .peg_line_ready(peg_line_ready),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
      .ioctl_wait(rom_ioctl_wait), .rom_ready(rom_ready), .load_error(load_error),
      .cpu_run(cpu_run_ld), .pack_load_hold(pack_load_hold),
      .font_addr(font_addr), .font_data(font_data),
      .font_we(font_we),
      .cpu_addr({z_addr, 2'b00}), .cpu_din(z_dout),
      .cpu_dout(mem_cpu_dout),
      .cpu_be(z_be), .cpu_burstcount(z_burstcount), .cpu_line_read(z_line_read),
      .cpu_valid(cpu_mem_valid), .cpu_write(z_write), .cpu_ready(mem_cpu_ready),
      .cpu_resp_valid(mem_cpu_resp_valid),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we),
      .tram_dout(tram_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .fmem_addr(ext_mem1_addr), .fmem_din(ext_mem1_din),
      .fmem_valid(ext_mem1_valid), .fmem_write(ext_mem1_write),
      .fmem_be(ext_mem1_be), .fmem_burstcount(ext_mem1_burstcount),
      .fmem_ready(ext_mem1_ready), .fmem_dout(ext_mem1_dout),
      .fmem_resp_valid(ext_mem1_resp_valid),
      .pmem_addr(ext_mem3_addr), .pmem_din(ext_mem3_din),
      .pmem_valid(ext_mem3_valid), .pmem_write(ext_mem3_write),
      .pmem_be(ext_mem3_be), .pmem_burstcount(ext_mem3_burstcount),
      .pmem_ready(ext_mem3_ready), .pmem_dout(ext_mem3_dout),
      .pmem_resp_valid(ext_mem3_resp_valid),
      .mem_addr(sub_mem_addr), .mem_din(sub_mem_din), .mem_din_hi(sub_mem_din_hi),
      .mem_gath(sub_mem_gath), .mem_gath_extra(sub_mem_gath_extra),
      .sdram_size(sdram_size),
      .mem_dout(sub_mem_dout),
      .mem_be(sub_mem_be),
      .mem_burstcount(sub_mem_burstcount),
      .mem_valid(sub_mem_valid), .mem_write(sub_mem_write),
      .mem_ready(sub_mem_ready), .mem_resp_valid(sub_mem_resp_valid),
      .dbg_gfx_stats(gfx_stats),
      .dbg_walk_start(gvram_walk_start), .dbg_walk_cycle(gvram_walk_cycle),
      .dbg_egc_txn(gvram_egc_txn), .dbg_egc_unit(gvram_egc_unit),
      .dbg_grcg_store(gvram_grcg_store),
      .dbg_gr_owned(gvram_gr_owned), .dbg_eg_owned(gvram_eg_owned),
      .dbg_pw_owned(gvram_pw_owned),
      .dbg_access_page(gvram_access_page), .dbg_scan_page_q(gvram_scan_page_q)
  );

  assign ext_mem0_addr       = sub_mem_addr;
  assign ext_mem0_din        = sub_mem_din;
  assign ext_mem0_din_hi     = sub_mem_din_hi;
  assign ext_mem0_gath       = sub_mem_gath;
  assign ext_mem0_gath_extra = sub_mem_gath_extra;
  assign ext_mem0_be         = sub_mem_be;
  assign ext_mem0_burstcount = sub_mem_burstcount;
  assign ext_mem0_valid      = sub_mem_valid;
  assign ext_mem0_write      = sub_mem_write;
  assign sub_mem_dout            = ext_mem0_dout;
  assign sub_mem_resp_valid      = ext_mem0_resp_valid;
  assign sub_mem_ready           = ext_mem0_ready;

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs;
  wire [7:0] cal_io_dout, cal_mode_dout, cal_tick_dout;
  wire opna_rd_wait, opna_irq, pcm86_irq;
  assign device_rd_wait = gdc_cs || opna_rd_wait;
  wire opna_wr_wait, pcm86_wr_wait;
  assign device_wr_wait = (opna_cs && opna_wr_wait) || pcm86_wr_wait;
  wire opna_rd_hold;
  wire cg_port_rd    = gdc_cs && (device_io_addr[7:0] == 8'hA9);
  assign device_rd_hold = (cg_port_rd && cg_rd_hold) ||
                          (opna_cs && opna_rd_hold);
  wire [7:0] cd_io_dout;
  wire       cd_io_own, cd_irq;
  wire [7:0] cd_log_byte;
  wire       cd_log_we;
  wire       cd_log_accept;
  wire [7:0] interrupt_io_dout, kbd_io_dout, ata_io_dout, opna_io_dout, pcm86_io_dout,
             gameport_io_dout, mpu_io_dout, sdph_io_dout;
  wire signed [19:0] opna_snd_l, opna_snd_r;
  wire signed [15:0] pcm86_snd_l, pcm86_snd_r;
  wire        [3:0]  pcm86_snd_att, pcm86_snd_att_opna;
  wire        [14:0] pcm86_snd_phase;
  wire        rhythm_we;
  wire [11:0] rhythm_waddr;
  wire [15:0] rhythm_wdata;
  /* verilator lint_off UNUSEDSIGNAL */
  wire pit_out0, kbd_irq, ata_irq;
  /* verilator lint_on UNUSEDSIGNAL */
  wire pit_out1;
  /* verilator lint_off UNUSEDSIGNAL */
  wire pit_out2;
  /* verilator lint_on UNUSEDSIGNAL */
  assign cal_io_dout = (device_io_addr == 16'h0022) ? cal_mode_dout :
                       (device_io_addr == 16'h0128) ? cal_tick_dout : 8'hFF;
  // 0x0433 bit 1 is bank 1's INTRQ (qemu-pc98 hw/ide/pc98-ide.c:203 `ret = s->irq_levels & 0x03;`).
  wire [7:0] ide_433_cd = {6'd0, cd_irq && (device_io_addr == 16'h0433), 1'b0};
  assign device_io_dout = ({8{interrupt_cs}} & interrupt_io_dout) | ({8{kbd_cs}} & kbd_io_dout) |
                          ({8{ata_cs}} & (cd_io_own ? cd_io_dout : (ata_io_dout | ide_433_cd))) |
                          ({8{cal_cs}} & cal_io_dout) | ({8{opna_cs}} & opna_io_dout) |
                          ({8{pcm_cs}} & pcm86_io_dout) | ({8{gameport_cs}} & gameport_io_dout) |
                          ({8{mpu_cs}} & mpu_io_dout) | ({8{sdph_cs}} & sdph_io_dout) |
                          ({8{gdc_cs}} & gdc_io_dout);

  generate
    if (SDRAM_PHASE_DYN) begin : g_sdph
      pc9821_sdram_phase_ctl #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_sdph (
          .clk(clk_sys), .reset(rst_q[R_SDPH]),
          .cs(sdph_cs), .addr(device_io_addr), .wr(device_io_wr),
          .din(device_io_din), .dout(sdph_io_dout),
          .step_req(sdph_step_req), .step_up(sdph_step_up),
          .step_ack_async(sdph_step_ack), .fault_async(sdph_fault)
      );
    end else begin : g_no_sdph
      assign sdph_io_dout  = 8'hFF;
      assign sdph_step_req = 1'b0;
      assign sdph_step_up  = 1'b0;
    end
  endgenerate

  // IRQ6 (NP2kai cbus/mpu98ii.c:98, pccore.c:893).
  wire mpu_irq;
  wire mpu_uart_tx_int;
  generate
    if (MPU_EN) begin : g_mpu
      reg  mpu_present_r;
      always @(posedge clk_sys) mpu_present_r <= mpu_present;
      wire [7:0] mpu_card_dout;
      pc9821_mpu #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_mpu (
          .clk(clk_sys), .reset(rst_q[R_MPU] || !cpu_run || !mpu_present_r),
          .cs(mpu_cs), .addr(device_io_addr),
          .wr(device_io_wr), .rd(device_io_rd),
          .din(device_io_din), .dout(mpu_card_dout),
          .uart_tx(mpu_uart_tx_int), .irq(mpu_irq)
      );
      assign mpu_io_dout = mpu_present_r ? mpu_card_dout : 8'hFF;
    end else begin : g_no_mpu
      assign mpu_io_dout    = 8'hFF;
      assign mpu_uart_tx_int = 1'b1;
      assign mpu_irq        = 1'b0;
    end
  endgenerate

  // The uPD4990A is battery-backed, so a reset never reloads it: the host's time is taken only before the guest first
  // runs.
  wire cal_rst = rst_q[R_CAL] || !cpu_run;
  /* verilator lint_off PROCASSINIT */
  reg  rtc_upd_q = 1'b0;
  reg  rtc_set   = 1'b0;
  reg  rtc_guest = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire rtc_load = ((rtc_upd ^ rtc_upd_q) && !rtc_guest) || (!cal_rst && !rtc_set);
  always @(posedge clk_sys) begin
    rtc_upd_q <= rtc_upd;
    if (rtc_load) rtc_set <= 1'b1;
    if (!cal_rst) rtc_guest <= 1'b1;
  end

  pc9821_calendar #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) calendar (
      .clk(clk_sys), .rst_n(!cal_rst),
      .rtc_bcd(rtc), .rtc_load(rtc_load),
      .cmd_we (device_io_wr && cal_cs && (device_io_addr == 16'h0020)),
      .cmd_din(device_io_din),
      .mode_we (device_io_wr && cal_cs && (device_io_addr == 16'h0022)),
      .mode_din(device_io_din),
      .mode_dout(cal_mode_dout),
      .tick_we (device_io_wr && cal_cs && (device_io_addr == 16'h0128)),
      .tick_din(device_io_din),
      .tick_rd (device_io_rd && cal_cs && (device_io_addr == 16'h0128)),
      .tick_dout(cal_tick_dout),
      .cdat(cal_cdat),
      .irq(cal_irq));

  pc9821_rhythm_loader rhythm_loader (
      .clk(clk_sys), .reset(rst_q[R_RHY]),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
      .ioctl_dout(ioctl_dout),
      .we(rhythm_we), .waddr(rhythm_waddr), .wdata(rhythm_wdata)
  );

  wire [5:0] gameport_switch_lines;

  wire [17:0] spb_ram_addr;
  wire        spb_ram_oe, spb_ram_wr, spb_ram_rdy, spb_ram_wr_room;
  wire  [7:0] spb_ram_wdata, spb_ram_rdata;
  wire [15:0] spb_ram_s_cur, spb_ram_s_nxt;
  wire        spb_ram_ready_next, spb_ram_ready_start;

  // A reboot resets the YM2608: after OPNAX /G and a reboot, /OPNIRQ's samples equal a fresh boot's
  // (docs/probes/KIT13-XE10-OPNIRQ.TXT, docs/probes/XAUTO2-XE10-OPNIRQ1.TXT).
  wire opna_cen;
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) sound (
      .clk(clk_sys), .reset(rst_q[R_OPNA] || !cpu_run || soft_reboot), .cen_out(opna_cen),
      .io_addr(device_io_addr),
      .io_wr(device_io_wr && opna_cs),
      .io_rd(device_io_rd && opna_cs),
      .io_din(device_io_din),
      .io_dout(opna_io_dout),
      .io_rd_wait(opna_rd_wait),
      .io_rd_hold(opna_rd_hold),
      .io_wr_wait(opna_wr_wait),
      // The Speak Board's extended bank is open from reset (NP2kai cbus/boardspb.c boardspb_reset).
      .extend(sound_extend || board_spb),
      .spb(board_spb),
      .ram_addr(spb_ram_addr), .ram_oe(spb_ram_oe), .ram_wr(spb_ram_wr),
      .ram_wdata(spb_ram_wdata), .ram_rdata(spb_ram_rdata), .ram_rdy(spb_ram_rdy),
      .ram_wr_room(spb_ram_wr_room),
      .ram_s_cur(spb_ram_s_cur), .ram_s_nxt(spb_ram_s_nxt),
      .ram_ready_next(spb_ram_ready_next), .ram_ready_start(spb_ram_ready_start),
      .joystick(gameport_switch_lines),
      .snd_l(opna_snd_l), .snd_r(opna_snd_r),
      .irq(opna_irq),
      .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr),
      .rhythm_wdata(rhythm_wdata)
  );

  wire        rom_ioctl_wait, kmp_ioctl_wait;
  assign ioctl_wait = rom_ioctl_wait || kmp_ioctl_wait;

  wire        kbd_lut_clear, kbd_lut_we, kbd_lut_restore;
  wire        kbd_chord_cfg_we, kbd_layer_set_we, kbd_layer_set_val;
  wire  [9:0] kbd_chord_mod;
  wire  [8:0] kbd_chord_key;
  wire        kbd_aux_layer_tog, kbd_aux_layer_hold;
  wire        kbd_layer_active, kbd_layer_toast_stb, kbd_layer_toast_val;
  wire        shift_toast_mode, kmp_toast_stb, kmp_toast_reset;
  wire  [9:0] kbd_lut_waddr;
  wire  [7:0] kbd_lut_wdata;
  wire        kbd_aux_valid, kbd_aux_pressed, kbd_aux_ready;
  wire  [6:0] kbd_aux_code;
  wire        kbd_virt_valid, kbd_virt_pressed;
  wire  [6:0] kbd_virt_code;
  wire [13:0] remapped_joy_dig_1, remapped_joy_dig_2;
  wire [15:0] remapped_joy_ana_1, remapped_joy_ana_2;
  wire [24:0] remapped_mouse;

  assign input_info_req  = kmp_toast_stb || kbd_layer_toast_stb;
  assign input_info_code = kmp_toast_stb ? (kmp_toast_reset ? 5'd18 : 5'd17) :
                           shift_toast_mode ? (kbd_layer_toast_val ? 5'd15 : 5'd16) :
                                              (kbd_layer_toast_val ? 5'd13 : 5'd14);

  pc9821_input_remap #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) input_remap (
      .clk               (clk_sys),
      .reset             (rst_q[R_KBD] || !cpu_run),
      .ctrl_mode         (input_ctrl_mode),
      .kmp_reset_req     (input_kmp_reset),
      .ioctl_download    (ioctl_download),
      .ioctl_index       (ioctl_index),
      .ioctl_wr          (ioctl_wr),
      .ioctl_addr        (ioctl_addr),
      .ioctl_dout        (ioctl_dout),
      .ioctl_wait        (kmp_ioctl_wait),
      .joy1_dig_in       (joystick_dig_1),
      .joy2_dig_in       (joystick_dig_2),
      .joy3_dig_in       (joystick_dig_3),
      .joy4_dig_in       (joystick_dig_4),
      .joy1_ana_in       (joystick_ana_1),
      .joy2_ana_in       (joystick_ana_2),
      .joy3_ana_in       (joystick_ana_3),
      .joy4_ana_in       (joystick_ana_4),
      .ps2_mouse_in      (ps2_mouse),
      .ps2_mouse_ext_in  (ps2_mouse_ext),
      .kbd_virt_valid    (kbd_virt_valid),
      .kbd_virt_pressed  (kbd_virt_pressed),
      .kbd_virt_code     (kbd_virt_code),
      .kbd_layer_active  (kbd_layer_active),
      .kbd_lut_clear     (kbd_lut_clear),
      .kbd_lut_we        (kbd_lut_we),
      .kbd_lut_waddr     (kbd_lut_waddr),
      .kbd_lut_wdata     (kbd_lut_wdata),
      .kbd_lut_restore   (kbd_lut_restore),
      .kbd_chord_cfg_we  (kbd_chord_cfg_we),
      .kbd_chord_mod     (kbd_chord_mod),
      .kbd_chord_key     (kbd_chord_key),
      .kbd_layer_set_we  (kbd_layer_set_we),
      .kbd_layer_set_val (kbd_layer_set_val),
      .kbd_aux_layer_tog (kbd_aux_layer_tog),
      .kbd_aux_layer_hold(kbd_aux_layer_hold),
      .kbd_aux_valid     (kbd_aux_valid),
      .kbd_aux_pressed   (kbd_aux_pressed),
      .kbd_aux_code      (kbd_aux_code),
      .kbd_aux_ready     (kbd_aux_ready),
      .joy1_dig_out      (remapped_joy_dig_1),
      .joy2_dig_out      (remapped_joy_dig_2),
      .joy1_ana_out      (remapped_joy_ana_1),
      .joy2_ana_out      (remapped_joy_ana_2),
      .ps2_mouse_out     (remapped_mouse),
      .shift_toast_mode  (shift_toast_mode),
      .kmp_toast_stb     (kmp_toast_stb),
      .kmp_toast_reset   (kmp_toast_reset)
  );

  pc9821_gameport #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) gameport (
      .clk(clk_sys), .reset(rst_q[R_GAME] || !cpu_run),
      .io_wr(device_io_wr && gameport_cs),
      .io_rd(device_io_rd && gameport_cs),
      .io_dout(gameport_io_dout),
      .dis(joystick_dis), .mode(joystick_mode), .timed(joystick_timed),
      .dig_1(remapped_joy_dig_1), .dig_2(remapped_joy_dig_2),
      .ana_1(remapped_joy_ana_1), .ana_2(remapped_joy_ana_2),
      .switch_lines(gameport_switch_lines)
  );

  // 256 KiB above the pack: the -86's 32 KiB PCM buffer, or the Speak Board's ADPCM-B RAM (MAME speakboard.cpp
  // `0x000000, 0x03ffff`).
  localparam [31:0] SND_BUF_OFFSET = 32'h0010_0000;

  // One port: the board that is not fitted is held in reset.
  wire        pcm_sd_valid, pcm_sd_write, spb_sd_valid, spb_sd_write;
  wire [31:0] pcm_sd_addr, pcm_sd_din, spb_sd_addr, spb_sd_din;
  wire  [3:0] pcm_sd_be, spb_sd_be;
  wire  [7:0] pcm_sd_burstcount, spb_sd_burstcount;
  assign ext_mem2_valid      = board_spb ? spb_sd_valid      : pcm_sd_valid;
  assign ext_mem2_write      = board_spb ? spb_sd_write      : pcm_sd_write;
  assign ext_mem2_addr       = board_spb ? spb_sd_addr       : pcm_sd_addr;
  assign ext_mem2_din        = board_spb ? spb_sd_din        : pcm_sd_din;
  assign ext_mem2_be         = board_spb ? spb_sd_be         : pcm_sd_be;
  assign ext_mem2_burstcount = board_spb ? spb_sd_burstcount : pcm_sd_burstcount;

  pc9821_adpcmb_ram spb_ram (
      .clk(clk_sys), .reset(rst_q[R_OPNA] || !cpu_run || !board_spb),
      .buf_base(pack_base + SND_BUF_OFFSET),
      .ram_addr(spb_ram_addr), .ram_oe(spb_ram_oe), .ram_wr(spb_ram_wr),
      .ram_wdata(spb_ram_wdata), .ram_din(spb_ram_rdata), .ram_rdy(spb_ram_rdy),
      .wr_room(spb_ram_wr_room),
      .s_cur(spb_ram_s_cur), .s_nxt(spb_ram_s_nxt),
      .ready_next(spb_ram_ready_next), .ready_start(spb_ram_ready_start),
      .sdram_valid(spb_sd_valid), .sdram_ready(ext_mem2_ready && board_spb),
      .sdram_write(spb_sd_write), .sdram_addr(spb_sd_addr),
      .sdram_din(spb_sd_din), .sdram_dout(ext_mem2_dout),
      .sdram_resp_valid(ext_mem2_resp_valid && board_spb), .sdram_be(spb_sd_be),
      .sdram_burstcount(spb_sd_burstcount)
  );

  // A reboot resets the -86's PCM too (docs/probes/XAUD-XE10-decode.txt FRESH2 `PAF db=-90.258`;
  // PCMVOL-steps-XE10.txt AF -89.941).
  pc9821_pcm86 #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) pcm86 (
      .clk(clk_sys), .reset(rst_q[R_PCM] || !cpu_run || board_spb || soft_reboot),
      .io_addr(device_io_addr),
      .io_wr(device_io_wr && pcm_cs),
      .io_rd(device_io_rd && pcm_cs),
      .io_din(device_io_din),
      .io_dout(pcm86_io_dout),
      /* verilator lint_off PINCONNECTEMPTY */
      .io_rd_wait(),
      /* verilator lint_on PINCONNECTEMPTY */
      .io_wr_wait(pcm86_wr_wait),
      .snd_l(pcm86_snd_l), .snd_r(pcm86_snd_r), .snd_att(pcm86_snd_att),
      .snd_att_opna(pcm86_snd_att_opna), .snd_phase(pcm86_snd_phase),
      .irq(pcm86_irq),
      /* verilator lint_off PINCONNECTEMPTY */
      .dbg_count(),
      /* verilator lint_on PINCONNECTEMPTY */
      .buf_base(pack_base + SND_BUF_OFFSET),
      .sdram_valid(pcm_sd_valid), .sdram_ready(ext_mem2_ready && !board_spb),
      .sdram_write(pcm_sd_write), .sdram_addr(pcm_sd_addr),
      .sdram_din(pcm_sd_din), .sdram_dout(ext_mem2_dout),
      .sdram_resp_valid(ext_mem2_resp_valid && !board_spb), .sdram_be(pcm_sd_be),
      .sdram_burstcount(pcm_sd_burstcount)
  );
  // INT5 = IRQ12, the factory setting. PMD reads it back from PSG register 0x0E bits 7:6.
  wire int5_irq;
  pc9821_irq_share int5_share (
      .clk(clk_sys), .reset(rst_q[R_INT5] || !cpu_run),
      .irq_a(opna_irq), .irq_b(pcm86_irq),
      .irq(int5_irq)
  );

  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] kbd_dbg_events, kbd_dbg_delivered, kbd_dbg_rd_data, kbd_dbg_wr_ctrl;
  wire       kbd_dbg_rts, kbd_dbg_rx_en;
  wire [7:0] kbd_dbg_last_del, kbd_dbg_ctrl0, kbd_dbg_ctrl1;
  wire [7:0] irq_dbg_imr, irq_dbg_irr, irq_dbg_isr;
  wire [7:0] irq_dbg_s_imr, irq_dbg_s_isr;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_interrupts #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) interrupts (
      .clk(clk_sys), .reset_n(!(rst_q[R_INTR] || !cpu_run)), .cpu_reset_n(cpu_reset_n),
      .io_wr(device_io_wr), .io_rd(device_io_rd),
      .io_addr(device_io_addr), .io_din(device_io_din),
      .master_cs(pic_master_cs), .slave_cs(pic_slave_cs), .pit_cs(pit_cs),
      .io_dout(interrupt_io_dout), .keyboard_irq(kbd_irq),
      .dbg_imr(irq_dbg_imr), .dbg_irr(irq_dbg_irr), .dbg_isr(irq_dbg_isr),
      .dbg_s_imr(irq_dbg_s_imr), .dbg_s_isr(irq_dbg_s_isr),
      .vsync_irq(gdc_vsync_irq), .master_aux_irq({mpu_irq, 3'b000}),
      // NP2kai io/mouseif.c:135, qemu-pc98 hw/i386/pc98.c:422-423.
      .slave_irq({cal_irq, 1'b0, mouse_irq, int5_irq, fdc_irq,
                  fdc_irq10, ata_irq | cd_irq, 1'b0}),
      .cpu_intr(z_intr), .cpu_inta(zc_inta), .cpu_inta_din(inta_din),
      .cpu_inta_ready(inta_ready), .pit_out0(pit_out0), .pit_out1(pit_out1),
      .pit_out2(pit_out2)
  );

  pc9821_kbd #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) keyboard (
      .clk(clk_sys), .rst_n(!(rst_q[R_KBD] || !cpu_run)), .cs(kbd_cs),
      .a0(device_io_addr[1]), .wr(device_io_wr), .rd(device_io_rd),
      .din(device_io_din), .dout(kbd_io_dout), .irq(kbd_irq),
      .ps2_key(ps2_key),
      .chord_cfg_we(kbd_chord_cfg_we),
      .chord_mod_in(kbd_chord_mod), .chord_key_in(kbd_chord_key),
      .layer_set_we(kbd_layer_set_we), .layer_set_val(kbd_layer_set_val),
      .aux_layer_tog(kbd_aux_layer_tog), .aux_layer_hold(kbd_aux_layer_hold),
      .lut_clear(kbd_lut_clear),
      .lut_we(kbd_lut_we), .lut_waddr(kbd_lut_waddr), .lut_wdata(kbd_lut_wdata),
      .lut_restore(kbd_lut_restore),
      .aux_valid(kbd_aux_valid), .aux_pressed(kbd_aux_pressed), .aux_code(kbd_aux_code),
      .aux_ready(kbd_aux_ready),
      .virt_valid(kbd_virt_valid), .virt_pressed(kbd_virt_pressed), .virt_code(kbd_virt_code),
      .layer_active_out(kbd_layer_active),
      .layer_toast_stb(kbd_layer_toast_stb), .layer_toast_val(kbd_layer_toast_val),
      .led_status(kbd_led_status),
      .dbg_events(kbd_dbg_events), .dbg_delivered(kbd_dbg_delivered),
      .dbg_rd_data(kbd_dbg_rd_data), .dbg_wr_ctrl(kbd_dbg_wr_ctrl),
      .dbg_rts(kbd_dbg_rts), .dbg_rx_en(kbd_dbg_rx_en),
      .dbg_last_del(kbd_dbg_last_del), .dbg_ctrl0(kbd_dbg_ctrl0),
      .dbg_ctrl1(kbd_dbg_ctrl1)
  );

  wire hdd_mounted, hdd_readonly;
  /* verilator lint_off UNUSEDSIGNAL */
  wire hdd_busy;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [31:0] hdd_capacity;
  wire ata_block_read, ata_block_write, ata_block_done, ata_block_error;
  wire [31:0] ata_block_lba;
  wire ata_buf_we;
  wire [7:0] ata_buf_addr;
  wire [15:0] ata_buf_data;
  wire [7:0] ata_buf_rd_addr;
  wire [15:0] ata_buf_rd_data;
  wire [31:0] hdd_sd_lba;
  wire [5:0] hdd_sd_blk_cnt;
  wire hdd_sd_rd, hdd_sd_wr;
  wire        hdd_a_req_read, hdd_a_req_write;
  wire [31:0] hdd_a_req_lba;
  wire        hdd_a_req_window;
  wire        hdd_a_req_done, hdd_a_req_error;
  wire        hdd_a_buf_we;
  wire [ 7:0] hdd_a_buf_addr;
  wire [15:0] hdd_a_buf_data;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] hdd_hps_cycles;
  wire [7:0] ata_dbg_state;
  wire [31:0] ata_dbg_cmd;
  wire [31:0] ata_dbg_lba;
  wire [15:0] ata_dbg_sec;
  /* verilator lint_on UNUSEDSIGNAL */

  // Hard disk at unit 0, CD at unit 2, NP2kai's default. docs/dev/pc9821-port-status.md, "IDE layout".
  /* verilator lint_off PROCASSINIT */
  reg ide_bank1_hdd_eff = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) if (rst_glue || !cpu_run) ide_bank1_hdd_eff <= ide_bank1_hdd;
  wire hdd2_mounted, hdd2_readonly;
  wire [31:0] hdd2_capacity;
  wire ata_block_unit, hdd_a_req_unit;
  wire ata_mounted1 = ide_bank1_hdd_eff && hdd2_mounted;
  assign ide_unit0_present = hdd_mounted;
  assign ide_unit2_present = ide_bank1_hdd_eff ? hdd2_mounted : CDROM_EN;

  // A soft reboot resets the IDE drives (NP2kai pccore.c ideio_basereset): the IDE ROM wants ERROR = 0x01 (BANK3
  // D800:0D7B).
  wire ata_rst_n   = !(rst_q[R_ATA]   || !cpu_run || soft_reboot);
  /* verilator lint_off UNUSEDSIGNAL */
  wire atapi_rst_n = !(rst_q[R_ATAPI] || !cpu_run || soft_reboot);
  /* verilator lint_on UNUSEDSIGNAL */
  wire ata_xfer, cd_xfer;

  pc9821_ata ata (
      .clk(clk_sys), .rst_n(ata_rst_n),
      .io_rd(device_io_rd && ata_cs), .io_wr(device_io_wr && ata_cs),
      .io_addr(device_io_addr), .io_din(device_io_din), .io_dout(ata_io_dout),
      .mounted(hdd_mounted), .readonly(hdd_readonly), .capacity(hdd_capacity),
      .mounted1(ata_mounted1), .readonly1(hdd2_readonly), .capacity1(hdd2_capacity),
      .block_read(ata_block_read), .block_write(ata_block_write),
      .block_lba(ata_block_lba), .block_unit(ata_block_unit),
      .block_done(ata_block_done), .block_error(ata_block_error),
      .block_buf_we(ata_buf_we), .block_buf_addr(ata_buf_addr),
      .block_buf_data(ata_buf_data),
      .block_rd_addr(ata_buf_rd_addr), .block_rd_data(ata_buf_rd_data),
      .irq(ata_irq),
      .xfer(ata_xfer),
      .dbg_state(ata_dbg_state),
      .dbg_cmd(ata_dbg_cmd),
      .dbg_lba(ata_dbg_lba),
      .dbg_sec(ata_dbg_sec)
  );

  pc9821_hdd_image hdd_image (
      .clk(clk_sys), .rst_n(!rst_q[R_HDDI]), .ata_reset(!ata_rst_n), .quiet(hdd_quiet),
      .img_mounted(img_mounted), .img_mounted1(hdd1_mounted), .img_readonly(img_readonly),
      .img_size(hdd1_mounted ? hdd1_size : img_size),
      .mounted(hdd_mounted), .readonly(hdd_readonly), .capacity(hdd_capacity),
      .mounted1(hdd2_mounted), .readonly1(hdd2_readonly), .capacity1(hdd2_capacity),
      .req_read(ata_block_read), .req_write(ata_block_write), .req_lba(ata_block_lba),
      .req_unit(ata_block_unit),
      .req_done(ata_block_done), .req_error(ata_block_error), .busy(hdd_busy),
      .buf_we(ata_buf_we), .buf_addr(ata_buf_addr), .buf_data(ata_buf_data),
      .a_req_read(hdd_a_req_read), .a_req_write(hdd_a_req_write), .a_req_lba(hdd_a_req_lba),
      .a_req_window(hdd_a_req_window), .a_req_unit(hdd_a_req_unit),
      .a_req_done(hdd_a_req_done), .a_req_error(hdd_a_req_error),
      .a_buf_we(hdd_a_buf_we), .a_buf_addr(hdd_a_buf_addr), .a_buf_data(hdd_a_buf_data)
  );

  wire        disk_buff_wr, cd_buff_wr;
  wire [12:0] disk_buff_addr, cd_buff_addr;
  wire [15:0] disk_buff_dout, cd_buff_dout;
  pc9821_hps_slot_demux hps_demux (
      .sd_buff_wr(img_buff_wr), .sd_buff_addr(img_buff_addr), .sd_buff_dout(img_buff_din),
      .disk_ack(img_ack | fdd_ack | fdd1_ack | hdd1_ack), .cd_ack(cd_ack),
      .disk_buff_wr(disk_buff_wr), .disk_buff_addr(disk_buff_addr), .disk_buff_dout(disk_buff_dout),
      .cd_buff_wr(cd_buff_wr), .cd_buff_addr(cd_buff_addr), .cd_buff_dout(cd_buff_dout)
  );
  generate if (CDROM_EN) begin : g_cdrom
    pc9821_atapi #(.AUDIO_EN(CDROM_AUDIO_EN), .LOG_EN(CDROM_LOG_EN && !PERF_LOG_EN),
                   .SYS_CLOCK_HZ(SYS_CLOCK_HZ)) atapi (
                       .clk(clk_sys), .rst_n(atapi_rst_n),
                       .io_rd(device_io_rd && ata_cs),
                       .io_wr(device_io_wr && ata_cs && !ide_bank1_hdd_eff),
                       .io_addr(device_io_addr), .io_din(device_io_din), .io_dout(cd_io_dout),
                       .io_own(cd_io_own), .irq(cd_irq), .xfer(cd_xfer),
                       .img_mounted(cd_mounted), .img_size(cd_size),
                       .sd_lba(cd_lba), .sd_blk_cnt(cd_blk_cnt), .sd_rd(cd_rd), .sd_ack(cd_ack),
                       .sd_buff_wr(cd_buff_wr), .sd_buff_addr(cd_buff_addr), .sd_buff_dout(cd_buff_dout),
                       .cdda_req(cdda_req), .cdda_req4(cdda_req4), .cdda_played(cdda_played),
                       .cdda_flush(cdda_flush), .cdda_wr(cdda_wr), .cdda_data(cdda_data),
                       .log_byte(cd_log_byte), .log_we(cd_log_we), .log_accept(cd_log_accept)
                   );
  end else begin : g_no_cdrom
    assign cd_log_byte = 8'h00;
    assign cd_log_we   = 1'b0;
    assign cd_io_dout = 8'hFF;
    assign cd_io_own  = 1'b0;
    assign cd_irq     = 1'b0;
    assign cd_xfer    = 1'b0;
    assign cd_lba     = 32'd0;
    assign cd_blk_cnt = 6'd0;
    assign cd_rd      = 1'b0;
    assign cdda_wr    = 1'b0;
    assign cdda_flush = 1'b0;
    assign cdda_data  = 32'd0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire cd_unused = cd_mounted | (|cd_size) | cd_ack | cdda_req | cdda_req4 | cdda_played | cd_buff_wr | (|cd_buff_addr) | (|cd_buff_dout);
  /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

  pc9821_disk_led #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .HOLD_MS(50)) disk_led (
      .clk(clk_sys), .reset(rst_q[R_LED]),
      .ata_xfer(ata_xfer), .cd_xfer(cd_xfer),
      .fdc_x_st(dbg_fdc_state[2:0]),
      .led_disk(led_disk), .led_fdd(led_fdd)
  );

  pc9821_block_share block_share (
      .clk(clk_sys), .rst_n(!rst_q[R_BSH]),

      .a_img_mounted(img_mounted), .a_img_readonly(img_readonly), .a_img_size(img_size),
      /* verilator lint_off PINCONNECTEMPTY */
      .a_mounted(), .a_readonly(), .a_capacity(),
      /* verilator lint_on PINCONNECTEMPTY */
      .a_req_read(hdd_a_req_read), .a_req_write(hdd_a_req_write), .a_req_lba(hdd_a_req_lba),
      .a_req_window(hdd_a_req_window), .a_req_unit(hdd_a_req_unit),
      .a_req_done(hdd_a_req_done), .a_req_error(hdd_a_req_error),
      /* verilator lint_off PINCONNECTEMPTY */
      .a_busy(),
      /* verilator lint_on PINCONNECTEMPTY */
      .a_buf_we(hdd_a_buf_we), .a_buf_addr(hdd_a_buf_addr), .a_buf_data(hdd_a_buf_data),
      .a_buf_rd_addr(ata_buf_rd_addr), .a_buf_rd_data(ata_buf_rd_data),
      .a_sd_lba(hdd_sd_lba), .a_sd_blk_cnt(hdd_sd_blk_cnt),
      .a_sd_rd(hdd_sd_rd), .a_sd_wr(hdd_sd_wr),
      .a_sd_ack(img_ack), .a_sd_buff_din(img_buff_dout),

      .d_img_mounted(hdd1_mounted), .d_img_readonly(img_readonly), .d_img_size(hdd1_size),
      .d_sd_lba(hdd1_lba), .d_sd_blk_cnt(hdd1_blk_cnt), .d_sd_rd(hdd1_rd), .d_sd_wr(hdd1_wr),
      .d_sd_ack(hdd1_ack), .d_sd_buff_din(hdd1_buff_din),

      .b_img_mounted(fdd_mounted), .b_img_readonly(img_readonly), .b_img_size(fdd_size),
      .b_req_read(fdd_blk_rd), .b_req_write(fdd_blk_wr),
      .b_req_lba(fdd_blk_lba), .b_req_slot(fdd_blk_slot),
      .b_req_done(fdd_blk_done), .b_req_error(fdd_blk_error), .b_busy(fdd_blk_busy),
      .b_buf_we(fdd_blk_fill_we), .b_buf_addr(fdd_blk_fill_addr),
      .b_buf_data(fdd_blk_fill_data),
      .b_buf_rd_addr(fdd_blk_rd_addr), .b_buf_rd_data(fdd_blk_rd_data),
      .b_sd_lba(fdd_lba), .b_sd_blk_cnt(fdd_blk_cnt),
      .b_sd_rd(fdd_rd), .b_sd_wr(fdd_wr),
      .b_sd_ack(fdd_ack), .b_sd_buff_din(fdd_buff_din),

      .c_img_mounted(fdd1_mounted), .c_img_readonly(img_readonly), .c_img_size(fdd1_size),
      .c_sd_lba(fdd1_lba), .c_sd_blk_cnt(fdd1_blk_cnt),
      .c_sd_rd(fdd1_rd), .c_sd_wr(fdd1_wr),
      .c_sd_ack(fdd1_ack), .c_sd_buff_din(fdd1_buff_din),

      .sd_buff_wr(disk_buff_wr), .sd_buff_addr(disk_buff_addr),
      .sd_buff_dout(disk_buff_dout),

      .dbg_hps_cycles(hdd_hps_cycles)
  );
  assign img_lba = hdd_sd_lba;
  assign img_blk_cnt = hdd_sd_blk_cnt;
  assign img_rd = hdd_sd_rd;
  assign img_wr = hdd_sd_wr;

  wire [1:0]  fdd_media_present;
  wire [1:0]  fdd_media_wp;
  wire [1:0]  fdd_media_chg;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire        fdd_req_wr;
  wire [7:0]  fdd_din;
  wire        fdd_abort;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready, fdd_rdy, fdd_hdrv, fdd_err;
  wire [7:0]  fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel, fdd_scrc;
  wire [1:0]  fdd_sierr;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc, fdd_hh;
  wire [1:0]  fdd_swc;

  wire        fdd_blk_rd, fdd_blk_busy, fdd_blk_done, fdd_blk_slot;
  wire        fdd_blk_error;
  wire [15:0] fdd_blk_lba;
  wire        fdd_blk_fill_we;
  wire [ 7:0] fdd_blk_fill_addr;
  wire [15:0] fdd_blk_fill_data;
  wire        fdd_blk_wr;
  wire [ 7:0] fdd_blk_rd_addr;
  wire [15:0] fdd_blk_rd_data;

  pc9821_fdd_media fdd_media (
      .clk(clk_sys), .reset(rst_q[R_FDD] || !cpu_run),
      .img_mounted(fdd_mounted), .img_size(fdd_size),
      .img1_mounted(fdd1_mounted), .img1_size(fdd1_size),
      .img_readonly(img_readonly),
      .blk_req_rd(fdd_blk_rd), .blk_req_lba(fdd_blk_lba), .blk_slot(fdd_blk_slot),
      .blk_done(fdd_blk_done), .blk_err(fdd_blk_error), .blk_busy(fdd_blk_busy),
      .blk_fill_we(fdd_blk_fill_we), .blk_fill_addr(fdd_blk_fill_addr),
      .blk_fill_data(fdd_blk_fill_data),
      .blk_req_wr(fdd_blk_wr), .blk_rd_addr(fdd_blk_rd_addr), .blk_rd_data(fdd_blk_rd_data),
      .present(fdd_media_present), .writeprotect(fdd_media_wp), .chg(fdd_media_chg),
      .req(fdd_req), .req_hdr(fdd_req_hdr), .req_wr(fdd_req_wr), .unit(fdd_unit),
      .req_c(fdd_c), .req_h(fdd_h), .req_tc(fdd_tc), .req_hd(fdd_hd), .req_mf(fdd_mf), .req_2hd(fdd_2hd), .req_rpm(fdd_rpm), .req_r(fdd_r), .req_n(fdd_n), .req_idx(fdd_idx),
      .ready(fdd_ready), .rdy(fdd_rdy), .hdrv(fdd_hdrv), .err(fdd_err),
      .dout(fdd_dout), .adv(fdd_adv), .din(fdd_din), .abort(fdd_abort),
      .hdr_r(fdd_hr), .hdr_n(fdd_hn), .hdr_sects(fdd_hs),
      .sec_del(fdd_sdel), .sec_crc(fdd_scrc), .sec_ierr(fdd_sierr), .sec_wc(fdd_swc),
      .req_ord(fdd_ord), .req_del(fdd_del), .hdr_c(fdd_hc), .hdr_h(fdd_hh)
  );

  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we, dma_mem_ready, dma_mem_resp_valid;
  wire [31:0] dma_mem_dout;

  wire rst_n_sys_egcg = !(rst_q[R_EGCG] || !cpu_run);
  wire cpu_run_crtc;
  wire rst_n_sys_crtc = !(rst_q[R_CRTC] || !cpu_run_crtc);
  wire rst_n_sys_gdc2 = !(rst_q[R_GDC2] || !cpu_run);
  wire rst_n_sys_cg   = !(rst_q[R_CG]   || !cpu_run);
  /* verilator lint_off UNUSEDSIGNAL */
  wire rst_n_sys_dbg  = !(rst_q[R_DBG]  || !cpu_run);
  /* verilator lint_on UNUSEDSIGNAL */
  wire cpu_run_reseed, dot_reseed;
  wire crtc_o_frame_end;
  pc9821_raster_reseed u_raster_reseed (
      .clk(clk_sys), .reset(reset), .rst_q(rst_q[R_DOT]), .cpu_run_ld(cpu_run_ld),
      .frame_end(crtc_o_frame_end), .cpu_run(cpu_run), .cpu_run_crtc(cpu_run_crtc),
      .reseed_cnt(cpu_run_reseed), .reseed_dot(dot_reseed)
  );
  wire rst_n_vid = !cpu_run_reseed;

  pc9821_egc_mem_gate u_egc_mem_gate (
      .clk(clk_sys), .reset(!rst_n_sys_egcg),
      .egc_gate(gdc_egc_gate), .egc_gate_nx(gdc_egc_gate_nx),
      .grcg_expand(mem_grcg_expand), .grcg_expand_nx(mem_grcg_expand_nx),
      .gate(gdc_egc_mem_gate)
  );

  wire        gdc_text_opaque, gdc_text_cell;
  wire [11:0] gdc_text_colour;
  wire [9:0]  gdc_pix_dot;
  wire        gdc_pix_h_active, gdc_pix_v_active;
  // MODE FF1 bit 4: text only on the odd line (NP2kai vram/makegrph.c:155).
  wire        gdc_gfx_odd_line;
  wire        gdc_gfx_200, gdc_gfx_disp;
  wire        gdc_mode16;
  wire [31:0] gdc_dig;
  wire        gdc_pal_wr_en;
  wire [3:0]  gdc_pal_wr_idx;
  wire [1:0]  gdc_pal_wr_chan;
  wire [3:0]  gdc_pal_wr_data;
  wire        gdc_pal256_wr_en;
  wire [7:0]  gdc_pal256_wr_idx, gdc_pal256_wr_data;
  wire [1:0]  gdc_pal256_wr_chan;
  wire [23:0] gdc_pal256_rd_q;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] gdc_dbg_sad;
  wire  [7:0] gdc_dbg_pitch;
  wire        gdc_dbg_col40, gdc_dbg_disp;
  wire [15:0] gdc_dbg_wk_skips;
  // At vline 407, where MAME's uPD7220 raises it.
  wire        gdc_vsync_edge;
  /* verilator lint_on UNUSEDSIGNAL */

  wire [10:0] crtc_ank_rd_addr;
  wire        crtc_o_v_font8, crtc_o_font8;
  wire [15:0] cg_ank_word;
  wire [1:0]  crtc_jc_rd_bank;
  wire [6:0]  crtc_jc_rd_cell;
  wire [1:0]  crtc_jc_rd_word;
  wire [31:0] cg_jc_rd_q;
  wire [12:0] crtc_cg_ram_vid_addr;
  wire [7:0]  cg_cg_ram_vid_q;
  wire        cg_wk_tr_read;
  wire [13:0] cg_wk_tr_addr;
  wire [7:0]  crtc_tram_vid_q;
  wire [7:0]  crtc_o_v_pitch;
  wire        crtc_o_v_col40;
  wire [15:0] crtc_o_v_sad;
  wire        crtc_o_wk_go;
  wire [9:0]  crtc_o_wk_k;
  wire [1:0]  crtc_o_wk_bank;
  wire [9:0]  crtc_o_vline;
  wire [9:0]  crtc_o_vtotal;
  wire [5:0]  crtc_o_vbp;
  wire [9:0]  crtc_o_hdot;
  wire        crtc_o_cfg_snap, crtc_o_cfg_pending, crtc_o_display_page;
  wire        crtc_o_stat_blank, crtc_o_stat_vsync;
  wire [7:0]  crtc_io_dout, cg_io_dout, gdc2_io_dout;

  pc9821_crtc u_crtc (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys_crtc), .rst_n_vid(rst_n_vid), .pixel_ce(pixel_ce),
      // NP2kai MAX(grphymax, textymax).
      .gfx_win_on(gdc_gfx_grph_on),
      .crt31k(crt31k),
      .io_wr(device_io_wr && gdc_cs), .io_rd(device_io_rd && gdc_cs),
      .io_addr(device_io_addr[7:0]),
      .io_din(device_io_din), .io_dout(crtc_io_dout),
      .cfg_fdd_mode(cfg_fdd_mode),
      .tram_cpu_addr(tram_addr), .tram_cpu_din(tram_din),
      .tram_cpu_we(tram_we), .tram_cpu_dout(tram_dout),
      .wk_tr_read(cg_wk_tr_read), .wk_tr_addr(cg_wk_tr_addr),
      .o_tram_vid_q(crtc_tram_vid_q),
      .ank_rd_addr(crtc_ank_rd_addr), .ank_word(cg_ank_word),
      .jc_rd_bank(crtc_jc_rd_bank), .jc_rd_cell(crtc_jc_rd_cell),
      .jc_rd_word(crtc_jc_rd_word), .jc_rd_q(cg_jc_rd_q),
      .cg_ram_vid_addr(crtc_cg_ram_vid_addr), .cg_ram_vid_q(cg_cg_ram_vid_q),
      .o_v_pitch(crtc_o_v_pitch), .o_v_col40(crtc_o_v_col40),
      .o_v_font8(crtc_o_v_font8), .o_font8(crtc_o_font8),
      /* verilator lint_off PINCONNECTEMPTY */
      .o_v_sad(crtc_o_v_sad), .o_v_row0_stale(), .o_wk_go(crtc_o_wk_go), .o_htotal(),
      /* verilator lint_on PINCONNECTEMPTY */
      .o_wk_k(crtc_o_wk_k), .o_wk_bank(crtc_o_wk_bank),
      .o_vline(crtc_o_vline), .o_hdot(crtc_o_hdot),
      .o_htot_m1(crtc_o_htot_m1), .o_vtotal(crtc_o_vtotal), .o_vbp(crtc_o_vbp),
      .o_frame_end(crtc_o_frame_end), .o_cfg_snap(crtc_o_cfg_snap),
      .o_cfg_pending(crtc_o_cfg_pending),
      .o_display_page(crtc_o_display_page), .o_stat_blank(crtc_o_stat_blank),
      .o_stat_vsync(crtc_o_stat_vsync),
      /* verilator lint_off PINCONNECTEMPTY */
      .vsync_active(), .vsync_edge(gdc_vsync_edge),
      /* verilator lint_on PINCONNECTEMPTY */
      .vsync_irq_arm(gdc_vsync_arm), .vsync_irq(gdc_vsync_irq),
      .disp_on(gdc_disp), .gfx_access_page(gdc_access_page),
      .gfx_egc_gate(gdc_egc_gate),
      .gfx_egc_gate_nx(gdc_egc_gate_nx),
      .gdc_ff2_state(gdc_ff2_state),
      .dbg_sad(gdc_dbg_sad), .dbg_pitch(gdc_dbg_pitch),
      .dbg_col40(gdc_dbg_col40), .dbg_disp(gdc_dbg_disp),
      .text_opaque(gdc_text_opaque), .text_cell(gdc_text_cell),
      .text_colour(gdc_text_colour),
      .pix_dot(gdc_pix_dot), .pix_h_active(gdc_pix_h_active),
      .pix_v_active(gdc_pix_v_active),
      .gfx_odd_line(gdc_gfx_odd_line), .gfx_200(gdc_gfx_200),
      .gfx_mode16(gdc_mode16), .gfx_dig(gdc_dig),
      .pal_wr_en(gdc_pal_wr_en), .pal_wr_idx(gdc_pal_wr_idx),
      .pal_wr_chan(gdc_pal_wr_chan), .pal_wr_data(gdc_pal_wr_data),
      .pal256_wr_en(gdc_pal256_wr_en), .pal256_wr_idx(gdc_pal256_wr_idx),
      .pal256_wr_chan(gdc_pal256_wr_chan), .pal256_wr_data(gdc_pal256_wr_data),
      .pal256_rd_q(gdc_pal256_rd_q),
      .gfx_pegc_256(gdc_pegc_256), .gfx_pegc_256e(gdc_pegc_256e),
      .hs_out(video_hsync), .vs_out(video_vsync), .de_out(gdc_de)
  );

  pc9821_gdc2 #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ),
      .WRITE_PACE_NS(GDC_WRITE_PACE_NS),
      .FIG_PACE_NS(GDC_FIG_PACE_NS)
  ) u_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys_gdc2), .pixel_ce(pixel_ce),
      .io_wr(device_io_wr && gdc_cs), .io_rd(device_io_rd && gdc_cs),
      .io_addr(device_io_addr[7:0]),
      .io_din(device_io_din), .io_dout(gdc2_io_dout),
      .frame_end(crtc_o_frame_end), .cfg_snap(crtc_o_cfg_snap),
      .cfg_pending(crtc_o_cfg_pending),
      .vline(crtc_o_vline), .vtotal(crtc_o_vtotal), .m_vbp(crtc_o_vbp),
      .display_page(crtc_o_display_page),
      .stat_blank(crtc_o_stat_blank), .stat_vsync(crtc_o_stat_vsync),
      // NP2kai io/gdc_pset.c:117-137; the GRCG's per unit (docs/probes/XAUTO2-XE10-GDCRUN.TXT:272-275).
      .egc_mem_gate(gdc_egc_mem_gate), .grcg_cg_gate(mem_grcg_expand),
      .access_page(gdc_access_page),
      .mem_valid(gdc_mem_valid), .mem_ready(gdc_mem_ready),
      .mem_write(gdc_mem_write),
      .mem_route_egc(gdc_mem_route_egc),
      .mem_route_grcg(gdc_mem_route_grcg),
      .mem_page(gdc_mem_page), .mem_plane(gdc_mem_plane),
      .mem_offset(gdc_mem_offset), .mem_din(gdc_mem_din),
      .mem_be(gdc_mem_be),
      .mem_resp(gdc_mem_resp), .mem_rdata(gdc_mem_rdata),
      .gfx_line_addr(gdc_gfx_line_addr), .gfx_walk_page(gdc_gfx_walk_page),
      /* verilator lint_off PINCONNECTEMPTY */
      .gfx_disp(gdc_gfx_disp), .gfx_win_off(),
      /* verilator lint_on PINCONNECTEMPTY */
      .gfx_grph_on(gdc_gfx_grph_on), .pegc_256(gdc_pegc_256),
      // NP2kai vram/makegrex.c:288.
      .gdc_5m(gdc_ff2_state[7] && gdc_ff2_state[8])
  );

  pc9821_cg u_cg (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys_cg), .pixel_ce(pixel_ce),
      .io_wr(device_io_wr && gdc_cs), .io_rd(device_io_rd && gdc_cs),
      .io_addr(device_io_addr[7:0]), .io_din(device_io_din), .io_dout(cg_io_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .cg_rd_hold(cg_rd_hold),
      .font_ld_addr(font_addr), .font_ld_data(font_data), .font_ld_we(font_we),
      .cg_record_restore(sdip_seed_pulse),
      .setup_cfg(setup_cfg),
      .cfg_ram_mib(cfg_ram_mib), .cfg_seed_en(1'b1),
      .cfg_seed_reload(cpu_reset_req),
      .ank_rd_addr(crtc_ank_rd_addr), .ank_word(cg_ank_word),
      .v_font8(crtc_o_v_font8), .font8(crtc_o_font8),
      .jc_rd_bank(crtc_jc_rd_bank), .jc_rd_cell(crtc_jc_rd_cell),
      .jc_rd_word(crtc_jc_rd_word), .jc_rd_q(cg_jc_rd_q),
      .cg_ram_vid_addr(crtc_cg_ram_vid_addr), .cg_ram_vid_q(cg_cg_ram_vid_q),
      .tram_vid_q(crtc_tram_vid_q),
      .v_pitch(crtc_o_v_pitch), .v_col40(crtc_o_v_col40),
      .v_sad(crtc_o_v_sad),
      .wk_go(crtc_o_wk_go), .wk_k(crtc_o_wk_k), .wk_bank_in(crtc_o_wk_bank),
      .hdot(crtc_o_hdot),
      .wk_tr_read(cg_wk_tr_read), .wk_tr_addr(cg_wk_tr_addr),
      .dbg_wk_skips(gdc_dbg_wk_skips)
  );

  assign gdc_io_dout =
      ((device_io_addr[7:0] == 8'hA0) || (device_io_addr[7:0] == 8'hA2)) ? gdc2_io_dout :
      ((device_io_addr[7:0] == 8'hA1) || (device_io_addr[7:0] == 8'hA3) ||
       (device_io_addr[7:0] == 8'hA5) || (device_io_addr[7:0] == 8'hA9)) ? cg_io_dout :
      crtc_io_dout;

  // NP2kai's p_2 rule.
  localparam [1:0] COMP_RULE = 2'b00;

  pc9821_video_mixer video_mixer (
      .clk(clk_sys),
      .dot_x(gdc_pix_dot),
      .h_active(gdc_pix_h_active), .v_active(gdc_pix_v_active),
      .gfx_odd_line(gdc_gfx_odd_line), .line_double(gfx_line_double),
      .text_opaque(gdc_text_opaque), .text_cell(gdc_text_cell),
      .text_colour(gdc_text_colour),
      .line_data(gvram_line_data),
      .line_ready(gdc_pegc_256 ? peg_line_ready : gvram_line_ready),
      .line_sel(gdc_pegc_256 ? peg_line_sel : gvram_line_sel),
      .line_rd_addr(gvram_line_rd_addr), .line_rd_sel(gvram_line_rd_sel),
      .pal_mode16(gdc_mode16), .pal_dig(gdc_dig),
      .pal_wr_en(gdc_pal_wr_en), .pal_wr_idx(gdc_pal_wr_idx),
      .pal_wr_chan(gdc_pal_wr_chan), .pal_wr_data(gdc_pal_wr_data),
      .pegc_256(gdc_pegc_256),
      .fold_bypass(gdc_pegc_256), .packed_idx(peg_packed_idx),
      .pal256_wr_en(gdc_pal256_wr_en), .pal256_wr_idx(gdc_pal256_wr_idx),
      .pal256_wr_chan(gdc_pal256_wr_chan), .pal256_wr_data(gdc_pal256_wr_data),
      .pal256_rd_q(gdc_pal256_rd_q),
      // NP2kai dispsync_renewalvertical, makegrphex.
      .comp_rule(COMP_RULE), .grph_disp(gdc_gfx_grph_on),
      .r_out(video_r), .g_out(video_g), .b_out(video_b)
  );
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dot_ce (
      .clk(clk_sys), .reset(dot_reseed), .c31(crt31k), .ce(pixel_ce)
  );
  assign video_ce = pixel_ce;
  assign video_31k = crt31k;
  assign video_200 = gdc_gfx_200 && gdc_gfx_disp && !gdc_pegc_256;
  assign video_frame_end = crtc_o_frame_end;
  assign video_blank_n = gdc_de;

  assign ps2_kbclk_out = 1'b1;
  assign ps2_kbdat_out = 1'b1;
  generate
    if (PERF_LOG_EN) begin : g_telemetry
      assign cd_log_accept = dbg_uart_accept;

      localparam [31:0] WDG_STALL = 32'(SYS_CLOCK_HZ) / 32'd5;
      localparam [31:0] WDG_PERIOD = 32'(SYS_CLOCK_HZ) * 32'd2;
      wire [7:0]  wdg_char;
      wire [7:0]  prf_char;
      wire [7:0]  gfx_char;
      wire [7:0]  wdg_path;
      wire        wdg_start;
      wire  [8:0] wdg_idx;
      wire  [8:0] prf_idx;
      wire  [6:0] gfx_idx;
      wire        dbg_report_active;
      pc9821_wdg_trigger #(
          .WDG_STALL (WDG_STALL),
          .WDG_PERIOD(WDG_PERIOD)
      ) u_wdg_trigger (
          .clk(clk_sys), .reset(rst_dbg), .cpu_run(cpu_run),
          .hold(dbg_report_active), .z_valid(z_valid), .z_ready(z_ready),
          .path(wdg_path), .start(wdg_start)
      );
      reg [7:0] hdd_req_cnt, hdd_err_cnt;
      reg mounted_at_run;
      reg [7:0] vid_frame_cnt, vid_lit_cnt;
      reg       vid_lit_seen;

      pc9821_watchdog_msg u_wdg_msg (
          .clk(clk_sys), .snap(wdg_start),
          .idx(wdg_idx), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .io_debug_status(io_debug_status),
          .triple_fault_reset(triple_fault_reset), .hdd_mounted(hdd_mounted),
          .hdd_capacity(hdd_capacity), .gdc_disp(gdc_disp), .vid_frame_cnt(vid_frame_cnt),
          .hdd_req_cnt(hdd_req_cnt), .hdd_err_cnt(hdd_err_cnt), .hdd_busy(hdd_busy),
          .hdd_hps_cycles(hdd_hps_cycles),
          .vid_lit_seen(vid_lit_seen), .vid_lit_cnt(vid_lit_cnt), .ata_dbg_state(ata_dbg_state),
          .ata_dbg_cmd(ata_dbg_cmd), .io_dbg_gate(io_dbg_gate), .mounted_at_run(mounted_at_run),
          .gdc_dbg_sad(gdc_dbg_sad), .gdc_dbg_pitch(gdc_dbg_pitch), .gdc_dbg_col40(gdc_dbg_col40),
          .gdc_dbg_disp(gdc_dbg_disp), .kbd_dbg_events(kbd_dbg_events),
          .kbd_dbg_delivered(kbd_dbg_delivered), .kbd_dbg_rd_data(kbd_dbg_rd_data),
          .kbd_dbg_wr_ctrl(kbd_dbg_wr_ctrl), .kbd_dbg_rts(kbd_dbg_rts),
          .kbd_dbg_rx_en(kbd_dbg_rx_en), .kbd_irq(kbd_irq), .kbd_dbg_last_del(kbd_dbg_last_del),
          .kbd_dbg_ctrl0(kbd_dbg_ctrl0), .kbd_dbg_ctrl1(kbd_dbg_ctrl1), .irq_dbg_imr(irq_dbg_imr),
          /* verilator lint_off WIDTHTRUNC */
          .irq_dbg_irr(irq_dbg_irr), .irq_dbg_isr(irq_dbg_isr), .inta_din(inta_din),
          /* verilator lint_on WIDTHTRUNC */
          .cpu_irq_state({cpu_dbg_eflags[9], 5'd0, z_intr, 1'b0}), .inta_count(inta_count),
          .artic_hi(artic_hi), .io_itf_stage(io_itf_stage),
          .last_io_addr(dbg_last_io_addr), .last_io_data(dbg_last_io_data),
          .last_io_rd(dbg_last_io_rd), .last_io_wr(dbg_last_io_wr),
          .ata_dbg_lba(ata_dbg_lba), .ata_dbg_sec(ata_dbg_sec),
          .fdc_dbg_state(dbg_fdc_state), .fdc_dbg_cmd(dbg_fdc_cmd),
          .fdc_dbg_result(dbg_fdc_result), .fdc_dbg_chrn(dbg_fdc_chrn),
          .ch(wdg_char)
      );

      reg cpu_run_d;
      always @(posedge clk_sys) begin
        if (rst_dbg) begin
          mounted_at_run <= 1'b0;
          cpu_run_d     <= 1'b0;
        end else begin
          cpu_run_d <= cpu_run;
          if (cpu_run && !cpu_run_d) mounted_at_run <= hdd_mounted;
        end
      end
      always @(posedge clk_sys) begin
        if (rst_dbg) begin
          hdd_req_cnt  <= 8'd0;
          hdd_err_cnt  <= 8'd0;
        end else begin
          if (ata_block_read) hdd_req_cnt <= hdd_req_cnt + 8'd1;
          if (ata_block_error) hdd_err_cnt <= hdd_err_cnt + 8'd1;
        end
      end

      reg [7:0] vid_frame_cnt_v;
      reg       vid_vs_d_v;
      reg [7:0] vid_lit_cnt_v;
      reg       vid_lit_seen_v;
      always @(posedge clk_sys) begin
        if (!rst_n_sys_dbg) begin
          vid_frame_cnt_v <= 8'd0;
          vid_vs_d_v      <= 1'b0;
          vid_lit_cnt_v   <= 8'd0;
          vid_lit_seen_v  <= 1'b0;
        end else if (pixel_ce) begin
          vid_vs_d_v <= video_vsync;
          if (video_vsync && !vid_vs_d_v) vid_frame_cnt_v <= vid_frame_cnt_v + 8'd1;
          if (video_r != 8'h00 || video_g != 8'h00 || video_b != 8'h00) begin
            vid_lit_cnt_v  <= vid_lit_cnt_v + 8'd1;
            vid_lit_seen_v <= 1'b1;
          end
        end
      end

      reg [7:0] vid_frame_cnt_s1, vid_lit_cnt_s1;
      reg       vid_lit_seen_s1;
      always @(posedge clk_sys) begin
        if (rst_dbg) begin
          vid_frame_cnt_s1 <= 8'd0;
          vid_frame_cnt    <= 8'd0;
          vid_lit_cnt_s1   <= 8'd0;
          vid_lit_cnt      <= 8'd0;
          vid_lit_seen_s1  <= 1'b0;
          vid_lit_seen     <= 1'b0;
        end else begin
          vid_frame_cnt_s1 <= vid_frame_cnt_v;
          vid_frame_cnt    <= vid_frame_cnt_s1;
          vid_lit_cnt_s1   <= vid_lit_cnt_v;
          vid_lit_cnt      <= vid_lit_cnt_s1;
          vid_lit_seen_s1  <= vid_lit_seen_v;
          vid_lit_seen     <= vid_lit_seen_s1;
        end
      end
      pc9821_perf_msg u_perf_msg (
          .clk(clk_sys), .reset(rst_dbg),
          .cpu_req(z_valid), .cpu_ack(z_ready),
          .sd_valid(ext_mem0_valid), .sd_ready(ext_mem0_ready), .sd_write(ext_mem0_write),
          .sd1_valid(ext_mem1_valid), .sd1_ready(ext_mem1_ready),
          .sd2_valid(ext_mem2_valid), .sd2_ready(ext_mem2_ready),
          .sd3_valid(ext_mem3_valid), .sd3_ready(ext_mem3_ready),
          .dbg_walk_start(gvram_walk_start), .dbg_walk_cycle(gvram_walk_cycle),
          .dbg_egc_txn(gvram_egc_txn), .dbg_egc_unit(gvram_egc_unit),
          .dbg_grcg_store(gvram_grcg_store),
          .dbg_gr_owned(gvram_gr_owned), .dbg_eg_owned(gvram_eg_owned),
          .dbg_pw_owned(gvram_pw_owned),
          .v_active(gdc_pix_v_active), .vsync_edge(gdc_vsync_edge),
          .dbg_access_page(gvram_access_page), .dbg_scan_page_q(gvram_scan_page_q),
          .dbg_pf_code(cpu_dbg_pf_code), .dbg_pf_addr(cpu_dbg_pf_addr),
          .snap(wdg_start),
          .idx(prf_idx), .ch(prf_char)
      );
      wire gfx_vsync_pulse = pixel_ce && video_vsync && !vid_vs_d_v;
      wire gfx_irq_pulse   = z_inta && !z_inta_d;
      pc9821_gfx_msg u_gfx_msg (
          .clk(clk_sys), .reset(rst_dbg),
          .gvram_gr(gfx_stats[127:96]), .gvram_gt(gfx_stats[95:64]),
          .gvram_eg(gfx_stats[63:32]),  .gvram_pw(gfx_stats[31:0]),
          .cpu_req(z_valid), .cpu_ack(z_ready), .cpu_io(z_io),
          .vsync(gfx_vsync_pulse), .irq(gfx_irq_pulse),
          .wk_skips(gdc_dbg_wk_skips),
          .snap(wdg_start),
          .idx(gfx_idx), .ch(gfx_char)
      );

      pc9821_trace_trig #(.QUIET(32'(SYS_CLOCK_HZ))) u_trace_trig (
          .clk(clk_sys), .reset(rst_dbg),
          .grcg_store(gvram_grcg_store), .pw_owned(gvram_pw_owned),
          .display_page(crtc_o_display_page), .access_page(gdc_access_page),
          .trig(trace_trig)
      );
      pc9821_dbg_record u_dbg_record (
          .clk_sys(clk_sys), .reset(rst_dbg),
          .dbg_uart_accept(dbg_uart_accept),
          .wdg_start(wdg_start), .wdg_path(wdg_path), .wdg_char(wdg_char),
          .prf_char(prf_char), .gfx_char(gfx_char),
          .dbg_byte(dbg_uart_byte), .dbg_we(dbg_uart_we), .report_active(dbg_report_active),
          .wdg_idx(wdg_idx), .prf_idx(prf_idx), .gfx_idx(gfx_idx)
      );
    end else begin : g_no_telemetry
      localparam DBG_CPU_ANY = DBG_CPU_EN || DBG_SNOOP_EN || (DBG_TRIG_KIND != 0);
      localparam DBG_ANY = CDROM_LOG_EN || DBG_GDC_EN || DBG_FDC_EN || DBG_CPU_ANY;
      if (DBG_ANY) begin : g_dbg
        wire [7:0] gdc_log_byte, cpu_log_byte, fdc_log_byte;
        wire       gdc_log_we, cpu_log_we, gdc_log_accept, cpu_log_accept;
        wire       fdc_log_we, fdc_log_accept;
        if (DBG_GDC_EN) begin : g_gdc_log
          pc9821_gdc_log #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_gdc_log (
              .clk(clk_sys), .rst_n(!rst_dbg),
              .io_wr(device_io_wr), .io_addr(device_io_addr), .io_din(device_io_din),
              .vline(crtc_o_vline),
              .tram_we(tram_we), .tram_addr(tram_addr), .tram_din(tram_din),
              .log_byte(gdc_log_byte), .log_we(gdc_log_we), .log_accept(gdc_log_accept)
          );
        end else begin : g_no_gdc_log
          assign gdc_log_byte = 8'h00;
          assign gdc_log_we   = 1'b0;
        end
        if (DBG_FDC_EN) begin : g_fdc_log
          pc9821_fdc_log #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_fdc_log (
              .clk(clk_sys), .rst_n(!rst_dbg),
              .io_stb(dbg_last_io_stb), .io_wr(dbg_last_io_wr), .io_addr(dbg_last_io_addr),
              .io_data(dbg_last_io_data),
              .fdc_irq(fdc_irq | fdc_irq10), .fdc_state(dbg_fdc_state),
              .log_byte(fdc_log_byte), .log_we(fdc_log_we), .log_accept(fdc_log_accept)
          );
        end else begin : g_no_fdc_log
          assign fdc_log_byte = 8'h00;
          assign fdc_log_we   = 1'b0;
        end
        if (DBG_CPU_ANY) begin : g_cpu_log
          reg gdc_vsync_irq_d = 1'b0;
          always @(posedge clk_sys) gdc_vsync_irq_d <= gdc_vsync_irq;
          wire gdc_vsync_irq_rise = gdc_vsync_irq & ~gdc_vsync_irq_d;
          pc9821_dbg_cpu #(
              .SYS_CLOCK_HZ(SYS_CLOCK_HZ), .SAMPLER_EN(DBG_CPU_EN ? 1 : 0), .SAMPLE_MS(DBG_SAMPLE_MS),
              .SNOOP_EN(DBG_SNOOP_EN ? 1 : 0), .SNOOP_LO(DBG_SNOOP_LO), .SNOOP_HI(DBG_SNOOP_HI),
              .TRIG_KIND(DBG_TRIG_KIND), .TRIG_ADDR(DBG_TRIG_ADDR), .TRIG_CS(DBG_TRIG_CS),
              .TRIG2_LO(DBG_TRIG2_LO), .TRIG2_HI(DBG_TRIG2_HI), .ARM_S(DBG_ARM_S), .POST(DBG_POST),
              .LAST_MS(DBG_LAST_MS), .TRACE_AW(DBG_TRACE_AW)
          ) u_dbg_cpu (
              .clk(clk_sys), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm),
              .cpu_if(cpu_dbg_eflags[9]), .cpu_intr(z_intr), .cpu_sp(cpu_dbg_SP),
              .cpu_flags(cpu_dbg_eflags[15:0]),
              .inta_ready(inta_ready), .inta_vec(inta_din[7:0]), .vsync_irq(gdc_vsync_irq_rise),
              .io_wr(device_io_wr), .io_rd(device_io_rd), .io_addr(device_io_addr),
              .imr(irq_dbg_imr), .irr(irq_dbg_irr), .isr(irq_dbg_isr),
              .s_imr(irq_dbg_s_imr), .s_isr(irq_dbg_s_isr),
              .ata_block_read(ata_block_read),
              .ud_gate(cpu_dbg_gate_read),
              .issue(cpu_dbg_issue), .issue_eip(cpu_dbg_issue_eip),
              .lio_stb(dbg_last_io_stb), .lio_wr(dbg_last_io_wr), .lio_addr(dbg_last_io_addr),
              .lio_data(dbg_last_io_data),
              .m_valid(cpu_mem_valid), .m_ready(mem_cpu_ready), .m_write(z_write), .m_addr({z_addr, 2'b00}),
              .m_be(z_be), .m_burst(z_burstcount), .m_line(z_line_read), .m_wdata(z_dout),
              .m_resp_valid(mem_cpu_resp_valid), .m_rdata(mem_cpu_dout),
              .log_byte(cpu_log_byte), .log_we(cpu_log_we), .log_accept(cpu_log_accept)
          );
        end else begin : g_no_cpu_log
          assign cpu_log_byte = 8'h00;
          assign cpu_log_we   = 1'b0;
        end
        wire [3:0] mux_acc;
        pc9821_dbg_mux #(.N(4)) u_dbg_mux (
            .clk(clk_sys),
            .in_byte({fdc_log_byte, cpu_log_byte, gdc_log_byte, cd_log_byte}),
            .in_we({fdc_log_we, cpu_log_we, gdc_log_we, cd_log_we}), .in_accept(mux_acc),
            .out_byte(dbg_uart_byte), .out_we(dbg_uart_we), .out_accept(dbg_uart_accept)
        );
        assign cd_log_accept  = mux_acc[0];
        assign gdc_log_accept = mux_acc[1];
        assign cpu_log_accept = mux_acc[2];
        assign fdc_log_accept = mux_acc[3];
      end else begin : g_no_dbg
        assign dbg_uart_byte = cd_log_byte;
        assign dbg_uart_we   = cd_log_we;
        assign cd_log_accept = dbg_uart_accept;
      end
      assign trace_trig    = 1'b0;
    end
  endgenerate
  assign mpu_uart_tx = mpu_uart_tx_int;
  assign software_reset = triple_fault_reset;

  wire signed [17:0] pcm86_dac_a_l, pcm86_dac_a_r, pcm86_dac_b_l, pcm86_dac_b_r;
  pc9821_pcm86_dac u_pcm86_dac (
      .clk(clk_sys), .x_l(pcm86_snd_l), .x_r(pcm86_snd_r), .phase(pcm86_snd_phase[14:12]),
      .a_l(pcm86_dac_a_l), .a_r(pcm86_dac_a_r), .b_l(pcm86_dac_b_l), .b_r(pcm86_dac_b_r)
  );
  pc9821_snd86_analog u_snd86_analog (
      .clk(clk_sys), .cen(opna_cen),
      .pcm_a_l(pcm86_dac_a_l), .pcm_a_r(pcm86_dac_a_r), .pcm_b_l(pcm86_dac_b_l), .pcm_b_r(pcm86_dac_b_r),
      .pcm_phase(pcm86_snd_phase[11:0]),
      .opna_l(opna_snd_l), .opna_r(opna_snd_r), .opna_att(pcm86_snd_att_opna), .pcm_att(pcm86_snd_att),
      .out_l(sample_86_l), .out_r(sample_86_r)
  );
  // The beeper: PIT channel 1 through port C bit 3, clear = audible (NP2kai sound/beepc.c:170).
  assign speaker_out = ~beep_mute & pit_out1;
  assign beep_on     = ~beep_mute;
  assign vol_voice_l = 5'd31;
  assign vol_voice_r = 5'd31;
  generate
    if (CDROM_AUDIO_EN) begin : g_vol_cd
      assign vol_cd_l = cd_volume_code;
      assign vol_cd_r = cd_volume_code;
    end else begin : g_no_vol_cd
      assign vol_cd_l = 5'd0;
      assign vol_cd_r = 5'd0;
    end
  endgenerate
  assign vol_line_l = 5'd0;
  assign vol_line_r = 5'd0;
  // 0 dB (ao486_MiSTer rtl/soc/sound/sound.v:320 `PC Speaker volume control at 4 levels from -18dB to 0dB`).
  assign vol_spk = 2'd3;
  // The output mixer switches all on (ao486_MiSTer rtl/soc/sound/sound.v:321 `<= 5'b11111;`).
  assign vol_en = 5'b11111;

  always @* begin
    debug_boot_stage = rom_ready ? 3'd2 : (load_error ? 3'd7 : 3'd1);
    debug_sd_error = load_error;
    debug_post_code = io_post_code;
    debug_post_write = io_post_write;
  end
  assign debug_bios_loaded = rom_ready;
  assign debug_first_instruction = cpu_run && z_valid;

  wire _unused_ok = &{1'b0, unmapped_writes, unmapped_reads, last_unmapped_port,
                      ps2_kbclk_in, ps2_kbdat_in};

endmodule

`default_nettype wire
