// Compile-time debug telemetry and instrument UART wrapper (`PERF_LOG_EN` watchdog/perf/gfx
// records vs `DBG_*` / `CDROM_LOG_EN` debug logger mux).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk_sys` domain with active-high synchronous `rst_dbg` and active-low
//      `rst_n_sys_dbg` (`!(rst_dbg || !cpu_run)`).
//    - Reset scope: `rst_dbg` resets watchdog/perf/gfx/trace_trig/dbg_record/HDD counters and
//      the `DBG_GDC_EN`/`DBG_FDC_EN`/`DBG_CPU_*` loggers; `rst_n_sys_dbg` resets video frame/lit
//      counters (`vid_frame_cnt_v`, `vid_lit_cnt_v`, `vid_lit_seen_v`, `vid_vs_d_v`); inside
//      `g_cpu_log`, `gdc_vsync_irq_d` is an intentionally resetless 1-bit edge-detect register
//      initialized to `1'b0`.
//    - `SYS_CLOCK_HZ` (default 0, guarded at elaboration) must meet the active child minimum:
//      `>= 5` when `PERF_LOG_EN == 1` (`WDG_STALL = SYS_CLOCK_HZ / 5 > 0`),
//      `>= 100_000` when `!PERF_LOG_EN && DBG_FDC_EN`,
//      `>= 1000` when `!PERF_LOG_EN && (DBG_GDC_EN || DBG_CPU_EN || DBG_SNOOP_EN || DBG_TRIG_KIND != 0)`,
//      `>= 1` otherwise.
//    - Feature parameters (`PERF_LOG_EN`, `CDROM_LOG_EN`, `DBG_GDC_EN`, `DBG_FDC_EN`, `DBG_CPU_EN`,
//      `DBG_SNOOP_EN`, `DBG_TRIG_KIND`, etc.) select which debug instruments elaborate; `CDROM_LOG_EN`
//      selects 4-lane `pc9821_dbg_mux` vs direct CD-log pass-through when `PERF_LOG_EN == 0`
//      (it does not mask `cd_log_we`).
// 2. Handshakes (Observation Taps, CD-ROM Stream & Debug UART Output):
//    - Observation taps (read-only; never affect guest-visible state or bus handshakes):
//      * 1-cycle active-high event pulses: `inta_ready`, `inta_pulse`, `device_io_wr`,
//        `device_io_rd`, `dbg_last_io_stb`, `ata_block_read`, `ata_block_error`,
//        `cpu_dbg_gate_read`, `cpu_dbg_issue`, `mem_cpu_resp_valid`, `pixel_ce`,
//        `gdc_vsync_edge`, `tram_we`, `gvram_walk_start`, `gvram_egc_txn`, `gvram_egc_unit`,
//        `gvram_grcg_store`, `triple_fault_reset`.
//      * Held/live levels (sampled on events or per cycle): `cpu_run`, `z_valid`/`z_ready`/
//        `z_write`/`z_io`/`z_addr`/`z_be`/`z_burstcount`/`z_line_read`/`z_dout`/`z_intr`,
//        `cpu_mem_valid`, `mem_cpu_ready`, `mem_cpu_dout`, `ext_mem*`, `cpu_*`, `irq_dbg_*`,
//        `io_*`, `artic_hi`, `dbg_last_io_*`, `kbd_*`, `hdd_*`, `ata_dbg_*`, `fdc_*`, `dbg_fdc_*`,
//        `video_*`, `gdc_*`, `crtc_*`, `tram_addr`/`tram_din`, `gfx_stats`, `gvram_*_owned`/
//        `gvram_walk_cycle`/`gvram_access_page`/`gvram_scan_page_q`.
//      * Shared I/O strobes (`device_io_wr`, `device_io_rd`) are forwarded unmodified to
//        `pc9821_gdc_log` and `pc9821_dbg_cpu` where they are qualified by address decode.
//    - CD-ROM log stream (`cd_log_byte[7:0]`, `cd_log_we`, `cd_log_accept`): valid/accept byte
//      stream (`cd_log_accept` asserts only while `cd_log_we` is high); muxed via `pc9821_dbg_mux`
//      when `PERF_LOG_EN == 0` and any logger/CDROM_LOG_EN is enabled, passed straight to
//      `dbg_uart_*` (`cd_log_accept = dbg_uart_accept && cd_log_we`) when `PERF_LOG_EN == 0` and
//      all loggers are off, or discarded while draining via `cd_log_accept = dbg_uart_accept &&
//      cd_log_we` when `PERF_LOG_EN == 1`.
//    - Debug UART output (`dbg_uart_byte[7:0]`, `dbg_uart_we`, `dbg_uart_accept`): valid/accept
//      stream where `dbg_uart_we` and `dbg_uart_byte` hold steady until accepted by
//      `dbg_uart_accept == 1`; `trace_trig` is a 1-cycle pulse under `PERF_LOG_EN` (`0` otherwise).
// 3. Latency & Mode Asymmetry:
//    - `dbg_uart_we`/`dbg_uart_byte` forward with 0-cycle combinational latency from the active
//      producer (`u_dbg_record`, `u_dbg_mux`, or `cd_log_*` pass-through).
//    - `PERF_LOG_EN == 1` elaborates `u_wdg_trigger` (`WDG_STALL = SYS_CLOCK_HZ / 5`, `WDG_PERIOD =
//      SYS_CLOCK_HZ * 2`), `u_wdg_msg`, `u_perf_msg`, `u_gfx_msg`, `u_trace_trig` (`QUIET =
//      SYS_CLOCK_HZ`), and `u_dbg_record` (707-byte report); `PERF_LOG_EN == 0` elaborates the
//      selected `DBG_*` loggers and 4-lane `u_dbg_mux`.
// 4. Packing & Valid Ranges:
//    - `gfx_stats[127:0]`: `{gvram_gr[31:0], gvram_gt[31:0], gvram_eg[31:0], gvram_pw[31:0]}`
//      (`[127:96]` GRCG RMW, `[95:64]` GRCG TDW, `[63:32]` EGC, `[31:0]` plain write cycles).
//    - `cpu_irq_state[7:0]` (passed to `u_wdg_msg`): `{cpu_dbg_eflags[9], 5'd0, z_intr, 1'b0}`
//      (bit 7 = EFLAGS.IF, bit 1 = `z_intr`).
//    - `cpu_dbg_eflags[31:0]`: bit 9 feeds `cpu_if`, bits `[15:0]` feed `cpu_flags` in `u_dbg_cpu`.
//    - `z_addr[31:2]` is a 30-bit dword address expanded to 32-bit byte address `{z_addr, 2'b00}`
//      when wired to `u_dbg_cpu.m_addr`.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_dbg_telemetry #(
    parameter integer SYS_CLOCK_HZ  = 0,
    parameter         PERF_LOG_EN   = 1'b0,
    parameter         CDROM_LOG_EN  = 1'b0,
    parameter         DBG_GDC_EN    = 1'b0,
    parameter         DBG_FDC_EN    = 1'b0,
    parameter         DBG_CPU_EN    = 1'b0,
    parameter integer DBG_SAMPLE_MS = 10,
    parameter         DBG_SNOOP_EN  = 1'b0,
    parameter [31:0]  DBG_SNOOP_LO  = 32'h0,
    parameter [31:0]  DBG_SNOOP_HI  = 32'h0,
    parameter integer DBG_TRIG_KIND = 0,
    parameter [31:0]  DBG_TRIG_ADDR = 32'h0,
    parameter [15:0]  DBG_TRIG_CS   = 16'h0,
    parameter [31:0]  DBG_TRIG2_LO  = 32'h0,
    parameter [31:0]  DBG_TRIG2_HI  = 32'h0,
    parameter integer DBG_ARM_S     = 0,
    parameter integer DBG_POST      = 32,
    parameter integer DBG_LAST_MS   = 0,
    parameter integer DBG_TRACE_AW  = 9
) (
    /* verilator lint_off UNUSEDSIGNAL */ // clock and observation taps are consumed only when PERF_LOG_EN or DBG_* enables an instrument
    input  wire         clk_sys,
    input  wire         rst_dbg,
    input  wire         rst_n_sys_dbg,
    input  wire         cpu_run,

    // CPU & bus observation
    input  wire         z_valid,
    input  wire         z_ready,
    input  wire         z_write,
    input  wire         z_io,
    input  wire [31:2]  z_addr,
    input  wire [3:0]   z_be,
    input  wire [7:0]   z_burstcount,
    input  wire         z_line_read,
    input  wire [31:0]  z_dout,
    input  wire         z_intr,
    input  wire         cpu_mem_valid,
    input  wire         mem_cpu_ready,
    input  wire         mem_cpu_resp_valid,
    input  wire [31:0]  mem_cpu_dout,
    input  wire         triple_fault_reset,
    input  wire [15:0]  cpu_cs,
    input  wire [31:0]  cpu_eip,
    input  wire         cpu_pe,
    input  wire         cpu_vm,
    input  wire [31:0]  cpu_dbg_eflags,
    input  wire [15:0]  cpu_dbg_SP,
    input  wire [2:0]   cpu_dbg_pf_code,
    input  wire [31:0]  cpu_dbg_pf_addr,
    input  wire         cpu_dbg_gate_read,
    input  wire         cpu_dbg_issue,
    input  wire [31:0]  cpu_dbg_issue_eip,

    // INTA & PIC observation
    input  wire         inta_ready,
    input  wire [31:0]  inta_din,
    input  wire [7:0]   inta_count,
    input  wire         inta_pulse,
    input  wire [7:0]   irq_dbg_imr,
    input  wire [7:0]   irq_dbg_irr,
    input  wire [7:0]   irq_dbg_isr,
    input  wire [7:0]   irq_dbg_s_imr,
    input  wire [7:0]   irq_dbg_s_isr,

    // SDRAM activity observation
    input  wire         ext_mem0_valid,
    input  wire         ext_mem0_ready,
    input  wire         ext_mem0_write,
    input  wire         ext_mem1_valid,
    input  wire         ext_mem1_ready,
    input  wire         ext_mem2_valid,
    input  wire         ext_mem2_ready,
    input  wire         ext_mem3_valid,
    input  wire         ext_mem3_ready,

    // I/O, keyboard, storage, and FDC observation
    input  wire [7:0]   io_debug_status,
    input  wire [3:0]   io_dbg_gate,
    input  wire [7:0]   io_itf_stage,
    input  wire [15:0]  artic_hi,
    input  wire         device_io_wr,
    input  wire         device_io_rd,
    input  wire [15:0]  device_io_addr,
    input  wire [7:0]   device_io_din,
    input  wire [15:0]  dbg_last_io_addr,
    input  wire [7:0]   dbg_last_io_data,
    input  wire         dbg_last_io_rd,
    input  wire         dbg_last_io_wr,
    input  wire         dbg_last_io_stb,
    input  wire [7:0]   kbd_dbg_events,
    input  wire [7:0]   kbd_dbg_delivered,
    input  wire [7:0]   kbd_dbg_rd_data,
    input  wire [7:0]   kbd_dbg_wr_ctrl,
    input  wire         kbd_dbg_rts,
    input  wire         kbd_dbg_rx_en,
    input  wire         kbd_irq,
    input  wire [7:0]   kbd_dbg_last_del,
    input  wire [7:0]   kbd_dbg_ctrl0,
    input  wire [7:0]   kbd_dbg_ctrl1,
    input  wire         hdd_mounted,
    input  wire [31:0]  hdd_capacity,
    input  wire         hdd_busy,
    input  wire [31:0]  hdd_hps_cycles,
    input  wire         ata_block_read,
    input  wire         ata_block_error,
    input  wire [7:0]   ata_dbg_state,
    input  wire [31:0]  ata_dbg_cmd,
    input  wire [31:0]  ata_dbg_lba,
    input  wire [15:0]  ata_dbg_sec,
    input  wire         fdc_irq,
    input  wire         fdc_irq10,
    input  wire [7:0]   dbg_fdc_state,
    input  wire [7:0]   dbg_fdc_cmd,
    input  wire [31:0]  dbg_fdc_result,
    input  wire [31:0]  dbg_fdc_chrn,

    // Video & GVRAM observation
    input  wire         pixel_ce,
    input  wire         video_vsync,
    input  wire [7:0]   video_r,
    input  wire [7:0]   video_g,
    input  wire [7:0]   video_b,
    input  wire         gdc_disp,
    input  wire         gdc_vsync_irq,
    input  wire         gdc_vsync_edge,
    input  wire         gdc_pix_v_active,
    input  wire         gdc_access_page,
    input  wire         crtc_o_display_page,
    input  wire [9:0]   crtc_o_vline,
    input  wire         tram_we,
    input  wire [13:0]  tram_addr,
    input  wire [7:0]   tram_din,
    input  wire [15:0]  gdc_dbg_sad,
    input  wire [7:0]   gdc_dbg_pitch,
    input  wire         gdc_dbg_col40,
    input  wire         gdc_dbg_disp,
    input  wire [15:0]  gdc_dbg_wk_skips,
    input  wire [127:0] gfx_stats,
    input  wire         gvram_walk_start,
    input  wire         gvram_walk_cycle,
    input  wire         gvram_egc_txn,
    input  wire         gvram_egc_unit,
    input  wire         gvram_grcg_store,
    input  wire         gvram_gr_owned,
    input  wire         gvram_eg_owned,
    input  wire         gvram_pw_owned,
    input  wire         gvram_access_page,
    input  wire         gvram_scan_page_q,
    /* verilator lint_on UNUSEDSIGNAL */

    // CD-ROM log input stream
    input  wire [7:0]   cd_log_byte,
    input  wire         cd_log_we,
    output wire         cd_log_accept,

    // Debug UART & trace trigger outputs
    output wire [7:0]   dbg_uart_byte,
    output wire         dbg_uart_we,
    input  wire         dbg_uart_accept,
    output wire         trace_trig
);

  localparam         DBG_CPU_ANY = DBG_CPU_EN || DBG_SNOOP_EN || (DBG_TRIG_KIND != 0);
  localparam integer SYS_CLOCK_MIN_HZ =
      PERF_LOG_EN                 ? 5 :
      DBG_FDC_EN                  ? 100_000 :
      (DBG_GDC_EN || DBG_CPU_ANY) ? 1000 : 1;

  generate
    if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ) begin : g_bad_sys_clock_hz
      pc9821_dbg_telemetry_requires_valid_sys_clock_hz u_err ();
    end
  endgenerate

  generate
    if (PERF_LOG_EN) begin : g_telemetry
      assign cd_log_accept = dbg_uart_accept && cd_log_we;

      localparam [31:0] WDG_STALL  = 32'(SYS_CLOCK_HZ) / 32'd5;
      localparam [31:0] WDG_PERIOD = 32'(SYS_CLOCK_HZ) * 32'd2;
      wire [7:0]  wdg_char;
      wire [7:0]  prf_char;
      wire [7:0]  gfx_char;
      wire [7:0]  wdg_path;
      wire        wdg_start;
      wire [pc9821_dbg_pkg::WDG_IW-1:0] wdg_idx;
      wire [pc9821_dbg_pkg::PRF_IW-1:0] prf_idx;
      wire [pc9821_dbg_pkg::GFX_IW-1:0] gfx_idx;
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
      reg       mounted_at_run;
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
          .irq_dbg_irr(irq_dbg_irr), .irq_dbg_isr(irq_dbg_isr), .inta_din(inta_din[7:0]),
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
          cpu_run_d      <= 1'b0;
        end else begin
          cpu_run_d <= cpu_run;
          if (cpu_run && !cpu_run_d) mounted_at_run <= hdd_mounted;
        end
      end

      always @(posedge clk_sys) begin
        if (rst_dbg) begin
          hdd_req_cnt <= 8'd0;
          hdd_err_cnt <= 8'd0;
        end else begin
          if (ata_block_read)  hdd_req_cnt <= hdd_req_cnt + 8'd1;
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

      always @* begin
        vid_frame_cnt = vid_frame_cnt_v;
        vid_lit_cnt   = vid_lit_cnt_v;
        vid_lit_seen  = vid_lit_seen_v;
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
      pc9821_gfx_msg u_gfx_msg (
          .clk(clk_sys), .reset(rst_dbg),
          .gvram_gr(gfx_stats[127:96]), .gvram_gt(gfx_stats[95:64]),
          .gvram_eg(gfx_stats[63:32]),  .gvram_pw(gfx_stats[31:0]),
          .cpu_req(z_valid), .cpu_ack(z_ready), .cpu_io(z_io),
          .vsync(gfx_vsync_pulse), .irq(inta_pulse),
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
      localparam DBG_ANY     = CDROM_LOG_EN || DBG_GDC_EN || DBG_FDC_EN || DBG_CPU_ANY;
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
          /* verilator lint_off PROCASSINIT */ // single-bit edge detector seed
          reg gdc_vsync_irq_d = 1'b0;
          /* verilator lint_on PROCASSINIT */
          always @(posedge clk_sys) gdc_vsync_irq_d <= gdc_vsync_irq;
          wire gdc_vsync_irq_rise = gdc_vsync_irq & ~gdc_vsync_irq_d;

          pc9821_dbg_cpu #(
              .SYS_CLOCK_HZ(SYS_CLOCK_HZ), .SAMPLER_EN(DBG_CPU_EN ? 1 : 0), .SAMPLE_MS(DBG_SAMPLE_MS),
              .SNOOP_EN(DBG_SNOOP_EN ? 1 : 0), .SNOOP_LO(DBG_SNOOP_LO), .SNOOP_HI(DBG_SNOOP_HI),
              .TRIG_KIND(DBG_TRIG_KIND), .TRIG_ADDR(DBG_TRIG_ADDR), .TRIG_CS(DBG_TRIG_CS),
              .TRIG2_LO(DBG_TRIG2_LO), .TRIG2_HI(DBG_TRIG2_HI), .ARM_S(DBG_ARM_S), .POST(DBG_POST),
              .LAST_MS(DBG_LAST_MS), .TRACE_AW(DBG_TRACE_AW)
          ) u_dbg_cpu (
              .clk(clk_sys), .reset(rst_dbg), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm),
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
        assign cd_log_accept = dbg_uart_accept && cd_log_we;
      end
      assign trace_trig = 1'b0;
    end
  endgenerate

endmodule

`default_nettype wire
