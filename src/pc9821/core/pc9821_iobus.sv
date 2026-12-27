
`default_nettype none

// The PC-98 I/O port decoder: routes each byte access to its device, and holds the system ports that have no device
// of their own. BANKn@ and BIOS.ROM@ cite offsets in the machine's firmware banks.
module pc9821_iobus #(
    // The ITF writes both banks and verifies them before it draws anything (BANK4 0x44E/0x47A/0x7E9).
    parameter SDIP_WRITES_ENABLED = 1,
    parameter [31:0] SYS_CLOCK_HZ = 32'd0,
    parameter MPU_EN = 1'b0,
    parameter SDRAM_PHASE_DYN = 1'b0,
    parameter GAMEPORT_118 = 1'b0,
    // 1: 0x0EE0 reads the platform status byte. 0: open bus, as the machine (docs/probes/PORTS.TXT `0EE0=FF`).
    parameter DBG_STATUS_PORT = 1'b0
) (
    input wire clk,
    input wire reset,

    // Port 0xF0 bits 5/6, active low. From them the ITF builds the IDE drive bitmap (BANK4@0x19DF-0x19F2), the D8000
    // IDE-ROM gate (BANK4@0x0207) and the 0x457 work byte (BANK4@0x1B6C-0x1B8F; NP2kai bios.c:322).
    input wire       ide_unit0_present,
    input wire       ide_unit2_present,

    // Port 0x31 bit 7. The BIOS copies it to work area 0x54D bit 5 (BIOS.ROM@0xFD93C-0xFD945) and derives bit 2 from
    // that (BIOS.ROM@0xF65AF-0xF65DF), the bit games read (rec98/th01/hardware/scrollup.cpp:22-27;
    // th03/op_01.cpp:836-847).
    input wire gdc_clock_5m,
    // Port 0x31 bit 4, "Memory Switch Init" (MAME pc9801.cpp DSW2 SW2:5): 0 = keep the memory switches, 1 = load the
    // defaults. NP2kai defaults to 0 (pccore.c:135 `{0x3e, 0xe3, 0x7b}`); the measured Xe10 reads 0xF3, so 1.
    input wire msw_hold,
    // Port 0x31 bit 3. POST passes it to INT 18h AH=0Ah, AL bit 0 = 20 lines (BANK7@0x5952-0x5968; NP2kai bios/bios.c
    // bios_screeninit).
    input wire text_lines_20,
    input wire [1:0] floppy_mode,

    // 1: the machine's measured access times (docs/probes/XE10T-XE10.TXT /IO), less the CPU's own share
    // (IO_XE10_CPU_CYC)
    input wire io_timing_xe10,

    input wire triple_fault_reset,

    input  wire [31:0] cpu_addr,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    input  wire        cpu_valid,
    input  wire        cpu_write,
    output wire [31:0] cpu_dout,
    output reg         cpu_ready,
    output reg         cpu_resp_valid,

    input wire [7:0] debug_status,
    input wire        cal_cdat,

    input  wire [6:0] cfg_ram_mib,

    output wire       sdip_seed_pulse,
    output wire [23:0] setup_cfg,

    output wire        device_io_wr,
    output wire        device_io_rd,
    output wire [15:0] device_io_addr,
    output wire  [7:0] device_io_din,
    input  wire  [7:0] device_io_dout,
    output wire        pic_master_cs,
    output wire        pic_slave_cs,
    output wire        pit_cs,
    output wire        interrupt_cs,
    output wire        cal_cs,
    output wire        kbd_cs,
    output wire        ata_cs,
    output wire        opna_cs,
    output wire        pcm_cs,
    output wire        gameport_cs,
    output wire        mpu_cs,
    output wire        sdph_cs,
    output wire        gdc_cs,
    input wire        device_rd_wait,
    input wire        device_rd_hold,
    input wire        device_wr_wait,

    output reg [3:0] top_bank,
    // 0 = VRAM (0x20: what the mode-set stub and the ITF write, BANK7@0xD2A, BANK4@0xF834D), 1 = the 64 KiB page
    // (0x22: tested by the ITF at BANK4@0xF82C7-0xF8317), 2 = unmapped (any other 0x2x, but only from the page:
    // docs/probes/DMAROUTE-XE10.TXT cases E1/E2).
    output reg [1:0] ems_state,
    // 0xA460 bit 0: opens the 0x18C/0x18E bank (NP2kai cbus/pcm86io.c fmboard_extenable; cbus/board86.c).
    output reg sound_extend,
    // 1: 0xA460 is not decoded (NP2kai cbus/boardspb.c attaches no handler).
    input wire sound_spb,
    // 1 = silent: NP2kai sound/beepc.c ANDs the PIT output with this bit, and the ITF clears it to beep (BANK4@0x37F,
    // set again at BANK4@0x3CB).
    output wire       beep_mute,
    // 0x871E bits 3:2, linear, 0 = mute (NP2kai io/dipsw.c:44-57 and :97-103, sound/beepg.c).
    output wire [1:0] beep_vol,
    output wire       fdc_irq,
    // 2DD interrupts go to IRQ10, 2HD to IRQ11 (NP2kai fdc_intwait, io/fdc.c:43-56).
    output wire       fdc_irq10,
    input  wire [3:0] fdd_present,
    input  wire [3:0] fdd_wp,
    input  wire [3:0] fdd_chg,
    input  wire       fdd_frame_tick,
    output wire       fdd_req,
    output wire       fdd_req_hdr,
    output wire [1:0] fdd_unit,
    output wire [7:0] fdd_c,
    output wire [7:0] fdd_h,
    output wire [7:0] fdd_tc,
    output wire       fdd_hd,
    output wire       fdd_mf,
    output wire       fdd_2hd,
    output wire       fdd_rpm,
    output wire [7:0] fdd_r,
    output wire [7:0] fdd_n,
    output wire [7:0] fdd_idx,
    output wire       fdd_req_wr,
    output wire [7:0] fdd_din,
    output wire       fdd_abort,
    input  wire       fdd_ready,
    input  wire       fdd_rdy,
    input  wire       fdd_hdrv,
    input  wire       fdd_err,
    input  wire [7:0] fdd_dout,
    input  wire [7:0] fdd_hr,
    input  wire [7:0] fdd_hn,
    input  wire [7:0] fdd_hs,
    input  wire       fdd_sdel,
    input  wire       fdd_scrc,
    input  wire [1:0] fdd_sierr,
    output wire       fdd_ord,
    output wire       fdd_del,
    input  wire [7:0] fdd_hc,
    input  wire [7:0] fdd_hh,
    input  wire [1:0] fdd_swc,
    output wire       fdd_adv,
    output wire [31:0] dma_mem_addr,
    output wire [31:0] dma_mem_addr_nx,
    output wire        dma_mem_load,
    output wire        dma_mem_load_we,
    output wire [31:0] dma_mem_din,
    output wire [3:0]  dma_mem_be,
    output wire        dma_mem_req,
    output wire        dma_mem_we,
    input  wire        dma_mem_ready,
    input  wire [31:0] dma_mem_dout,
    input  wire        dma_mem_resp_valid,
    output wire       mouse_irq,
    input  wire [24:0] ps2_mouse,
    // 0x08 = identity, 0x0E = 0xE0000-0xFFFFF, 0x0C = 0xC0000-0xDFFFF (BANK4@0x01D3/0x0201/0x0265).
    output reg [7:0] win0_sel,
    output reg       win0_sel_moved,
    // Set at the DOS prompt on the Xe10 too (docs/probes/KIT2-XE10-RISKY-43B.TXT:3 `ASFOUND 043B=FB`).
    output wire sys16m_en,
    output wire ide_rom_enable,
    // 0x063C bits 1-0: 1 and 3 select BIOS banks at 0xD8000, 0 and 2 the IDE ROM (docs/probes/D8BANK-XE10.TXT).
    output wire [1:0] d8_bank,
    // 0x1E8E bit 0. Clear, the IDE ROM's work RAM at 0xDA000-0xDBFFF reads 0xFF and drops stores
    // (docs/probes/SHADOWW.TXT:226-231).
    output reg ide_ram_gate,
    // 0x043F = 0x80. The ITF writes it before storing its drive bitmap, which the IDE ROM reads back later
    // (BANK4@0x1CD/0x19CE).
    output reg        top_shadow_en,
    // 0x053D bit 1: the writable BIOS copy. Clear, the machine shows ROM and discards stores; the ITF sets it before
    // it builds the copy (BANK4@0xF825B/0xFA508).
    output reg bios_ram_gate,
    output reg a20_enable,
    output reg cpu_reset_req,
    output reg [15:0] unmapped_writes,
    output reg [15:0] unmapped_reads,
    output reg [15:0] last_unmapped_port,
    output reg  [7:0] post_code,
    output reg        post_write,
    output reg        soft_reboot,

    // The EGC registers are writable only with the EGC on. Both known enable sequences do that first (master.lib
    // EGC_ON; BANK7@0x0B08).
    input wire        egc_gate,

    // What the 0x09A0 query reads from the GDC registers (NP2kai gdc_i9a0, io/gdc.c:969-1030).
    input wire [10:0] gdc_ff2_state,

    // Even address = low byte, odd = high (NP2kai egc_o4a0, io/egc.c:24-95).
    output reg [15:0] egc_access,
    output reg [15:0] egc_fgbg,
    output reg [15:0] egc_ope,
    output reg [15:0] egc_fg,
    output reg [15:0] egc_mask,
    output reg [15:0] egc_bg,
    output reg [15:0] egc_sft,
    output reg [15:0] egc_leng,
    // These two registers re-arm the shifter (NP2kai egcshift(), io/egc.c:78-95).
    output reg        egc_shift_we,

    output wire [3:0] dbg_gate,

    // The ITF writes its test number here: 0x1D is the EMS check at BANK4@0xF8290.
    output wire [7:0] dbg_itf_stage,

    output wire [15:0] dbg_artic_hi,

    output reg  [15:0] dbg_last_io_addr,
    output reg  [7:0]  dbg_last_io_data,
    output reg         dbg_last_io_rd,
    output reg         dbg_last_io_wr,
    output reg         dbg_last_io_stb,

    output wire [7:0]  dbg_fdc_state,
    output wire [7:0]  dbg_fdc_cmd,
    output wire [31:0] dbg_fdc_result,
    output wire [31:0] dbg_fdc_chrn,

    output wire        cache_flush_req,
    input  wire        cache_flush_busy,
    input  wire        cache_flush_done,

    output wire        crt31k
);

  import pc9821_ports_pkg::*;
  reg [7:0] itf_stage;
  assign dbg_itf_stage = itf_stage;

  localparam [15:0] IO_MIN_HOLD = 16'd4;
  localparam [15:0] IO_PIT_HOLD = 16'((SYS_CLOCK_HZ + 32'd2_457_599) / 32'd2_457_600);

  // The `net_ns` column of docs/probes/XE10T-XE10.TXT /IO, decoded by tools/hwprobe/xe10t/xe10t_decode.py.
  localparam [15:0] IO_NS_SLOW_R  = 16'((SYS_CLOCK_HZ * 64'd792  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_SLOW_W  = 16'((SYS_CLOCK_HZ * 64'd823  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGC_R   = 16'((SYS_CLOCK_HZ * 64'd350  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAST_W  = 16'((SYS_CLOCK_HZ * 64'd318  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC1    = 16'((SYS_CLOCK_HZ * 64'd414  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC2    = 16'((SYS_CLOCK_HZ * 64'd639  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGCF_HI = 16'((SYS_CLOCK_HZ * 64'd5990 + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_9A0     = 16'((SYS_CLOCK_HZ * 64'd353  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAA     = 16'((SYS_CLOCK_HZ * 64'd255  + 64'd999_999_999) / 64'd1_000_000_000);
  // The IDE data port read 16 bits wide: `T IDE R8NEXT` 358 PIT counts a sector, 569 ns a word, less REP INS's own
  // 73 ns (docs/probes/XAUTO2-XE10-IOK.TXT INSW_000A). A byte read is IO_NS_SLOW_R.
  localparam [15:0] IO_NS_IDE_W16 = 16'((SYS_CLOCK_HZ * 64'd496  + 64'd999_999_999) / 64'd1_000_000_000);

  // The core's own share of `in al,dx`: 12 clocks (docs/probes/core/KIT2-CORE-SPEED.TXT at 90 MHz, `IN02 188.90
  // ns/op`) less IO_MIN_HOLD.
  localparam [15:0] IO_XE10_CPU_CYC = 16'd8;
  localparam [15:0] IO_XE10_ODD_OVL = 16'((SYS_CLOCK_HZ * 64'd127) / 64'd1_000_000_000);

  function automatic [15:0] io_access_cycles(input [15:0] portnum, input wr, input xe10);
    begin
      if (!xe10) begin
        // 0x5F has no arm: its read is the default class (788.4 ns, XE10T-XE10.TXT R8_005F) and its write is posted
        // (IO_POST_5F below).
        if ((portnum & 16'hFFF0) == 16'h04A0)
          io_access_cycles = IO_MIN_HOLD;
        else case (portnum)
          16'h0071, 16'h0073, 16'h0075, 16'h0077,
          16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF: io_access_cycles = wr ? IO_PIT_HOLD
                                                                     : IO_MIN_HOLD;
          16'h0640, 16'h0641:  io_access_cycles = IO_MIN_HOLD;
          16'h0642, 16'h0644, 16'h0646, 16'h0648, 16'h064A,
          16'h064C, 16'h064E, 16'h074C, 16'h074E,
          16'h0430, 16'h0432, 16'h1E8E: io_access_cycles = IO_MIN_HOLD;
          16'h0060, 16'h0062:  io_access_cycles = IO_MIN_HOLD;
          16'h00A0, 16'h00A2:  io_access_cycles = IO_MIN_HOLD;
          16'h006A, 16'h007C, 16'h007E, 16'h00A6: io_access_cycles = IO_MIN_HOLD;
          default:             io_access_cycles = IO_MIN_HOLD;
        endcase
      end else begin
        if ((portnum & 16'hFFF0) == 16'h04A0)
          io_access_cycles = wr ? IO_NS_FAST_W
                                : !portnum[0] ? IO_NS_EGCF_HI
                                              : IO_NS_SLOW_R;
        else case (portnum)
          16'h005F:            io_access_cycles = wr ? IO_MIN_HOLD : IO_NS_SLOW_R;
          16'h0071, 16'h0073, 16'h0075, 16'h0077,
          16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF: io_access_cycles = wr ? IO_NS_SLOW_W : IO_NS_SLOW_R;
          16'h0060, 16'h0062:  io_access_cycles = IO_NS_GDC1;
          16'h00A0, 16'h00A2:  io_access_cycles = IO_NS_GDC2;
          16'h006A, 16'h00A6:  io_access_cycles = wr ? IO_NS_FAST_W : IO_NS_EGC_R;
          16'h007C, 16'h007E, 16'h0064,
          16'h00A1, 16'h00A3, 16'h00A4,
          16'h00A5:            io_access_cycles = wr ? IO_NS_FAST_W : IO_NS_SLOW_R;
          16'h09A0, 16'h09A8:  io_access_cycles = IO_NS_9A0;
          16'h0FAA:            io_access_cycles = IO_NS_FAA;
          default:             io_access_cycles = wr ? IO_NS_SLOW_W : IO_NS_SLOW_R;
        endcase
      end
    end
  endfunction
  function automatic [15:0] io_access_hold(input [15:0] lane0_port,
                                          input [3:0] be_walk, input [3:0] be_fetch,
                                          input wr);
    reg [15:0] total;
    reg [15:0] port;
    integer    l;
    begin
      total = 16'd0;
      port  = lane0_port;
      for (l = 0; l < 4; l = l + 1) begin
        if (be_walk[l] && be_fetch[l])
          total = total + io_access_cycles(port, wr, 1'b0) - 16'd1;
        port = port + 16'd1;
      end
      total = total - 16'd2;
      io_access_hold = total;
    end
  endfunction

  reg [11:0] io_hold;
  reg [1:0]  hold_xe10;
  reg [3:0]  hold_walk;
  reg [1:0]  hold_free;
  reg [11:0] hold_c01, hold_c23;
  wire [12:0] xe10_hold_sum = {1'b0, hold_c01} + {1'b0, hold_c23}
                              - 13'd2 - 13'(IO_XE10_CPU_CYC) - 13'd2 - {11'd0, hold_free};
  localparam [11:0] IO_POST_5F = 12'((SYS_CLOCK_HZ * 64'd1744 + 64'd999_999_999) / 64'd1_000_000_000);
  localparam integer POST_W = $clog2(IO_POST_5F);
  reg [POST_W-1:0] post_5f;
  reg [2:0] state;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [31:0] base_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [31:0] write_data;
  reg [3:0] pending_be;
  reg request_write;
  reg [31:0] read_data;
  assign cpu_dout = read_data;
  reg flush_start;
  assign cache_flush_req = flush_start;
  wire flush_busy = cache_flush_busy;
  wire flush_done = cache_flush_done;
  reg rom_gate_ide;
  // 0x063C reads back the whole byte from iobus_mem (docs/probes/D8BANK-XE10.TXT); low 2 bits kept in flops.
  reg [1:0] d8_bank_q;
  reg [7:0] system_port_c;

  // 0x09A0: the query index, and whether one was written. Until then the machine answers 0x01
  // (docs/probes/PORTS.TXT), where NP2kai's index 0 answers 0xFF.
  reg [7:0] gdc_ff2;
  reg       gdc_ff2_written;
  // 0x09A8 reads back (docs/probes/RDBACK.TXT `port=09A8 before=00 wrote=01 after=01 back=00`).
  reg       gdc_9a8_31k;
  reg       gdc_9a8_b1;
  assign crt31k = gdc_9a8_31k;

  assign beep_mute = system_port_c[3];

  // 0x063C does not gate the IDE ROM: the BIOS sets its low bits to 3 just before `call far D800:000C` (BANK6 offset
  // 0x567C-0x5698).
  assign ide_rom_enable = rom_gate_ide;
  assign dbg_gate = {ide_rom_enable, rom_gate_ide, d8_bank_q};
  assign d8_bank = d8_bank_q;

  wire [115:0] hit;

  // synthesis translate_off
`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && ($countones(hit) > 1))
      $fatal(1, "pc9821_iobus: more than one hit[] line set for port %04h", port_addr);
  end
`endif
  always @(posedge clk) begin
    if (!reset && flush_start && flush_busy)
      $fatal(1, "pc9821_iobus: cache_flush request issued while the core is busy (a redundant walk)");
  end
  // synthesis translate_on

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic [1:0] first_lane(input [3:0] be);
    /* verilator lint_on UNUSEDSIGNAL */
    begin
      if (be[0]) first_lane = 2'd0;
      else if (be[1]) first_lane = 2'd1;
      else if (be[2]) first_lane = 2'd2;
      else first_lane = 2'd3;
    end
  endfunction

  reg  [1:0] lane;
  wire [15:0] port_addr = {base_addr[15:2], lane};
  // What a 16-bit IN at an 8-bit port answers on the Xe10 (docs/probes/XE10T-XE10-AUDIT.TXT, the `X AUDIT W<port>`
  // rows).
  localparam [1:0] TERM_NONE  = 2'd0,
                   TERM_PLUS  = 2'd1,
                   TERM_MINUS = 2'd2;
  /* verilator lint_off UNUSEDSIGNAL */  // NP2kai decodes only bits 11:10 and 7:0
  function automatic [1:0] xe10_term_class(input [15:0] p);
    /* verilator lint_on UNUSEDSIGNAL */
    begin
      xe10_term_class = TERM_NONE;
      if (p[11:10] == 2'b00) begin
        case (p[7:0])
          8'h30, 8'h32, 8'h34, 8'h36,
          8'h40, 8'h42, 8'h44, 8'h46,
          8'h7C:                                 xe10_term_class = TERM_PLUS;
          // 0x20 and 0x22 split: docs/probes/KIT14-XE10-WIO.TXT:27 `X WIO WS0020 af21=00 af23=00 b20_23=FF05EF05
          // w20=05FF w22=05EF d20=05EF05FF`
          8'h26,
          8'h60, 8'h62, 8'h64, 8'h68, 8'h6A, 8'h6C,
          8'h70, 8'h72, 8'h74, 8'h76, 8'h7A,
          8'hA0, 8'hA2, 8'hA4, 8'hA6, 8'hA8, 8'hAC: xe10_term_class = TERM_MINUS;
          default:                               xe10_term_class = TERM_NONE;
        endcase
      end
    end
  endfunction
  function automatic [7:0] term_hi(input [1:0] c);
    term_hi = (c == TERM_PLUS) ? 8'hFF : 8'h00;
  endfunction
  wire [3:0] access_be_walk  = (cpu_be == 4'd0) ? 4'b0001 : cpu_be;
  wire       term_head0 = !cpu_write && cpu_be[0] && cpu_be[1];
  wire       term_head2 = !cpu_write && cpu_be[2] && cpu_be[3];
  wire [1:0] term_cls0 = term_head0 ? xe10_term_class({cpu_addr[15:2], 2'd0}) : TERM_NONE;
  wire [1:0] term_cls2 = term_head2 ? xe10_term_class({cpu_addr[15:2], 2'd2}) : TERM_NONE;
  wire [3:0] term_tail = {term_cls2 != TERM_NONE, 1'b0, term_cls0 != TERM_NONE, 1'b0};
  wire [31:0] term_fill = {term_tail[3] ? term_hi(term_cls2) : 8'hFF, 8'hFF,
                           term_tail[1] ? term_hi(term_cls0) : 8'hFF, 8'hFF};
  wire [3:0] access_be_fetch = access_be_walk & ~term_tail;
  wire       xe10_odd_word = (hold_walk == 4'b0110);
  wire [3:0] xe10_pair_hi = {hold_walk[2] & pending_be[2], xe10_odd_word & request_write,
                             hold_walk[0] & pending_be[0], 1'b0};
  // A 16-bit access costs its low lane's class alone: `out dx,ax` at 0xA4 317.9 ns and `in ax,dx` at 0x30 791.5 ns
  // net (docs/probes/KIT13-XE10-MISAL2.TXT `IOOW_4`, `IOIW_0`), the byte classes. The high lane's walk cycle is
  // taken out of the hold.
  wire [3:0] xe10_walk_free = xe10_pair_hi & hold_walk & pending_be;
  wire       xe10_ide_word = (base_addr[15:0] == 16'h0640) && (&(hold_walk[1:0] & pending_be[1:0])) && !request_write;
  wire [3:0] xe10_cls_on = hold_walk & pending_be & ~xe10_pair_hi;
  wire [11:0] xe10_lane_cls [0:3];
  genvar     xl;
  generate
    for (xl = 0; xl < 4; xl = xl + 1) begin : g_lane_cls
      /* verilator lint_off WIDTHTRUNC */
      assign xe10_lane_cls[xl] = ((xl == 0 && xe10_ide_word) ? IO_NS_IDE_W16
                                  : io_access_cycles(base_addr[15:0] + 16'(xl), request_write, 1'b1)) - 16'd1
                                 - ((xl == 2 && xe10_odd_word && !request_write) ? IO_XE10_ODD_OVL : 16'd0);
      /* verilator lint_on WIDTHTRUNC */
    end
  endgenerate
  wire [1:0] term_skip_n = {1'b0, term_tail[1]} + {1'b0, term_tail[3]};
  localparam [3:0] BANK_ITF = 4'd8;
  localparam [3:0] BANK_BIOS_TOP = 4'd9;

  wire [7:0] lane_wdata = write_data[{lane, 3'b000} +: 8];
  wire [3:0] lane_mask = 4'b0001 << lane;
  wire last_lane = (pending_be & ~lane_mask) == 4'd0;
  wire next_ide_from_gate = lane_wdata[4];
  // 0x053D bit 1 selects RAM or ROM in the firmware windows (QEMU mem_apply_top_bank).
  wire next_bios_from_gate = lane_wdata[1];
  wire [3:0] next_bank_043d =
      (lane_wdata == 8'h02 || lane_wdata == 8'h12) ? BANK_BIOS_TOP :
      (lane_wdata == 8'h00 || lane_wdata == 8'h10 ||
       lane_wdata == 8'h18) ? BANK_ITF : top_bank;
  // 0x043F moves the bank only while 0x043D holds the ITF state: under 0x043D = 0x02 the BIOS top stays
  // (docs/probes/SHADOWW.TXT st06 `043D=02 043F=E8 ... F8000:0000=A1 F8E8F/90=00/04`, against st04/st05).
  wire [3:0] next_bank_043f =
      (lane_wdata[7:4] == 4'hE && top_bank != BANK_BIOS_TOP) ? {1'b0, lane_wdata[3:1]} :
                                                              top_bank;
  // docs/probes/EMS.TXT `B0000 under 20/22/24: 1111 2222 FFFF`.
  wire [1:0] next_ems_state =
      (lane_wdata[7:4] == 4'h2) ? ((lane_wdata[3:0] == 4'h0) ? 2'd0 :
                                   (lane_wdata[3:0] == 4'h2) ? 2'd1 :
                                   (ems_state == 2'd0)       ? 2'd0 : 2'd2) :
                                   ems_state;
  wire next_top_shadow_en = (lane_wdata[7:4] == 4'h8) ? 1'b1 : top_shadow_en;
  // Bit 0 is dropped from the page (QEMU pc98-mem.c:295,708) but reads back set: see the read arms.
  wire [7:0] next_win0 = lane_wdata & 8'hFE;
  wire next_sys16m_en = ~lane_wdata[2];

  wire fw_map_change = ((hit[HX_043D]) && (next_bank_043d != top_bank)) ||
                       ((hit[HX_043F]) && (next_bank_043f != top_bank)) ||
                       ((hit[HX_043F]) && (next_top_shadow_en != top_shadow_en));
  wire ems_map_change = (hit[HX_043F]) && (next_ems_state != ems_state);
  // 0x063C swaps code under 0xD8000-0xDBFFF, which the CPU caches (docs/probes/D8BANK-XE10.TXT).
  wire [1:0] d8_view_now  = d8_bank_q[0] ? d8_bank_q : 2'b00;
  wire [1:0] d8_view_next = lane_wdata[0] ? lane_wdata[1:0] : 2'b00;
  wire d8_map_change = (hit[HX_063C]) && (d8_view_next != d8_view_now);
  wire mapping_flush_required = request_write &&
      (fw_map_change || ems_map_change || d8_map_change ||
       (hit[HX_0461]) && (win0_sel != next_win0) ||
       (hit[HX_043B]) && (sys16m_en != next_sys16m_en) ||
       ((hit[HX_053D]) &&
        ((ide_rom_enable != next_ide_from_gate) ||
         (bios_ram_gate  != next_bios_from_gate))));

  // The firmware writes 0xA0 before every `mov cr0` (BANK7 offset 0x5F83; BANK4 0x6020/0x6044) and before its RAM
  // checks (BANK4 0x16B9/0x1779/0x1894/0x23A1).
  wire cache_flush_required = request_write && (hit[HX_043F]) &&
                              (lane_wdata == 8'hA0);
  wire flush_required = mapping_flush_required || cache_flush_required;

  wire flush_trig  = (state == S_BYTE) && flush_required;
  wire flush_committed = flush_start || flush_busy;
  wire flush_launch = flush_trig & ~flush_committed;
  /* verilator lint_off UNUSEDSIGNAL */
  wire dma_mem_tc;
  wire fdc_res_done;
  /* verilator lint_on UNUSEDSIGNAL */
  always @(posedge clk) begin
    if (reset) flush_start <= 1'b0;
    else       flush_start <= flush_launch;
  end

  wire hb_00 = (port_addr[15:8] == 8'h00);
  wire hb_01 = (port_addr[15:8] == 8'h01);
  wire hb_04 = (port_addr[15:8] == 8'h04);
  wire hb_05 = (port_addr[15:8] == 8'h05);
  wire hb_06 = (port_addr[15:8] == 8'h06);
  wire hb_09 = (port_addr[15:8] == 8'h09);
  wire hb_0B = (port_addr[15:8] == 8'h0B);
  wire hb_0E = (port_addr[15:8] == 8'h0E);
  wire hb_0F = (port_addr[15:8] == 8'h0F);
  wire hb_18 = (port_addr[15:8] == 8'h18);
  wire hb_1E = (port_addr[15:8] == 8'h1E);
  wire hb_7F = (port_addr[15:8] == 8'h7F);
  wire hb_98 = (port_addr[15:8] == 8'h98);
  wire hb_A4 = (port_addr[15:8] == 8'hA4);
  wire hb_BF = (port_addr[15:8] == 8'hBF);
  wire lb_00 = (port_addr[7:0] == 8'h00);
  wire lb_01 = (port_addr[7:0] == 8'h01);
  wire lb_02 = (port_addr[7:0] == 8'h02);
  wire lb_03 = (port_addr[7:0] == 8'h03);
  wire lb_05 = (port_addr[7:0] == 8'h05);
  wire lb_07 = (port_addr[7:0] == 8'h07);
  wire lb_09 = (port_addr[7:0] == 8'h09);
  wire lb_0B = (port_addr[7:0] == 8'h0B);
  wire lb_0D = (port_addr[7:0] == 8'h0D);
  wire lb_0F = (port_addr[7:0] == 8'h0F);
  wire lb_10 = (port_addr[7:0] == 8'h10);
  wire lb_11 = (port_addr[7:0] == 8'h11);
  wire lb_13 = (port_addr[7:0] == 8'h13);
  wire lb_19 = (port_addr[7:0] == 8'h19);
  wire lb_1B = (port_addr[7:0] == 8'h1B);
  wire lb_21 = (port_addr[7:0] == 8'h21);
  wire lb_23 = (port_addr[7:0] == 8'h23);
  wire lb_25 = (port_addr[7:0] == 8'h25);
  wire lb_27 = (port_addr[7:0] == 8'h27);
  wire lb_29 = (port_addr[7:0] == 8'h29);
  wire lb_30 = (port_addr[7:0] == 8'h30);
  wire lb_31 = (port_addr[7:0] == 8'h31);
  wire lb_32 = (port_addr[7:0] == 8'h32);
  wire lb_33 = (port_addr[7:0] == 8'h33);
  wire lb_34 = (port_addr[7:0] == 8'h34);
  wire lb_35 = (port_addr[7:0] == 8'h35);
  wire lb_36 = (port_addr[7:0] == 8'h36);
  wire lb_37 = (port_addr[7:0] == 8'h37);
  wire lb_39 = (port_addr[7:0] == 8'h39);
  wire lb_3B = (port_addr[7:0] == 8'h3B);
  wire lb_3C = (port_addr[7:0] == 8'h3C);
  wire lb_3D = (port_addr[7:0] == 8'h3D);
  wire lb_3E = (port_addr[7:0] == 8'h3E);
  wire lb_3F = (port_addr[7:0] == 8'h3F);
  wire lb_40 = (port_addr[7:0] == 8'h40);
  wire lb_42 = (port_addr[7:0] == 8'h42);
  wire lb_44 = (port_addr[7:0] == 8'h44);
  wire lb_49 = (port_addr[7:0] == 8'h49);
  wire lb_5C = (port_addr[7:0] == 8'h5C);
  wire lb_5D = (port_addr[7:0] == 8'h5D);
  wire lb_5E = (port_addr[7:0] == 8'h5E);
  wire lb_5F = (port_addr[7:0] == 8'h5F);
  wire lb_6C = (port_addr[7:0] == 8'h6C);
  wire lb_60 = (port_addr[7:0] == 8'h60);
  wire lb_61 = (port_addr[7:0] == 8'h61);
  wire lb_63 = (port_addr[7:0] == 8'h63);
  wire lb_67 = (port_addr[7:0] == 8'h67);
  wire lb_8E = (port_addr[7:0] == 8'h8E);
  wire lb_90 = (port_addr[7:0] == 8'h90);
  wire lb_92 = (port_addr[7:0] == 8'h92);
  wire lb_94 = (port_addr[7:0] == 8'h94);
  wire lb_A0 = (port_addr[7:0] == 8'hA0);
  wire lb_A1 = (port_addr[7:0] == 8'hA1);
  wire lb_A2 = (port_addr[7:0] == 8'hA2);
  wire lb_A3 = (port_addr[7:0] == 8'hA3);
  wire lb_A4 = (port_addr[7:0] == 8'hA4);
  wire lb_A5 = (port_addr[7:0] == 8'hA5);
  wire lb_A6 = (port_addr[7:0] == 8'hA6);
  wire lb_A7 = (port_addr[7:0] == 8'hA7);
  wire lb_A8 = (port_addr[7:0] == 8'hA8);
  wire lb_A9 = (port_addr[7:0] == 8'hA9);
  wire lb_AA = (port_addr[7:0] == 8'hAA);
  wire lb_AB = (port_addr[7:0] == 8'hAB);
  wire lb_AC = (port_addr[7:0] == 8'hAC);
  wire lb_AD = (port_addr[7:0] == 8'hAD);
  wire lb_AE = (port_addr[7:0] == 8'hAE);
  wire lb_AF = (port_addr[7:0] == 8'hAF);
  wire lb_BE = (port_addr[7:0] == 8'hBE);
  wire lb_BF = (port_addr[7:0] == 8'hBF);
  wire lb_C8 = (port_addr[7:0] == 8'hC8);
  wire lb_CA = (port_addr[7:0] == 8'hCA);
  wire lb_CC = (port_addr[7:0] == 8'hCC);
  wire lb_D7 = (port_addr[7:0] == 8'hD7);
  wire lb_D9 = (port_addr[7:0] == 8'hD9);
  wire lb_DB = (port_addr[7:0] == 8'hDB);
  wire lb_DD = (port_addr[7:0] == 8'hDD);
  wire lb_DF = (port_addr[7:0] == 8'hDF);
  wire lb_E0 = (port_addr[7:0] == 8'hE0);
  wire lb_F0 = (port_addr[7:0] == 8'hF0);
  wire lb_F1 = (port_addr[7:0] == 8'hF1);
  wire lb_F2 = (port_addr[7:0] == 8'hF2);
  wire lb_F3 = (port_addr[7:0] == 8'hF3);
  wire lb_F4 = (port_addr[7:0] == 8'hF4);
  wire lb_F6 = (port_addr[7:0] == 8'hF6);
  assign hit[HX_0001] = (hb_00 && lb_01);
  assign hit[HX_0003] = (hb_00 && lb_03);
  assign hit[HX_0005] = (hb_00 && lb_05);
  assign hit[HX_0007] = (hb_00 && lb_07);
  assign hit[HX_0009] = (hb_00 && lb_09);
  assign hit[HX_000B] = (hb_00 && lb_0B);
  assign hit[HX_000D] = (hb_00 && lb_0D);
  assign hit[HX_000F] = (hb_00 && lb_0F);
  assign hit[HX_0011] = (hb_00 && lb_11);
  assign hit[HX_0019] = (hb_00 && lb_19);
  assign hit[HX_001B] = (hb_00 && lb_1B);
  assign hit[HX_0021] = (hb_00 && lb_21);
  assign hit[HX_0023] = (hb_00 && lb_23);
  assign hit[HX_0025] = (hb_00 && lb_25);
  assign hit[HX_0027] = (hb_00 && lb_27);
  assign hit[HX_0029] = (hb_00 && lb_29);
  assign hit[HX_0031] = (hb_00 && lb_31);
  assign hit[HX_0032] = (hb_00 && lb_32);
  assign hit[HX_0033] = (hb_00 && lb_33);
  assign hit[HX_0035] = (hb_00 && lb_35);
  assign hit[HX_0037] = (hb_00 && lb_37);
  assign hit[HX_0040] = (hb_00 && lb_40);
  assign hit[HX_0042] = (hb_00 && lb_42);
  assign hit[HX_0044] = (hb_00 && lb_44);
  assign hit[HX_005C] = (hb_00 && lb_5C);
  assign hit[HX_005D] = (hb_00 && lb_5D);
  assign hit[HX_005E] = (hb_00 && lb_5E);
  assign hit[HX_005F] = (hb_00 && lb_5F);
  assign hit[HX_006C] = (hb_00 && lb_6C);
  assign hit[HX_0090] = (hb_00 && lb_90);
  assign hit[HX_0092] = (hb_00 && lb_92);
  assign hit[HX_0094] = (hb_00 && lb_94);
  assign hit[HX_00A7] = (hb_00 && lb_A7);
  // The FDC's 2HD/2DD mode register (NP2kai fdc_obe/fdc_ibe, io/fdc.c:1182-1203). NP2kai aliases it with mask 0x0cff;
  // the machine's aliases are unmeasured, so this decode is exact.
  assign hit[HX_00BE] = (hb_00 && lb_BE);
  assign hit[HX_00BF] = (hb_00 && lb_BF);
  // One FDC at both windows: NP2kai io/fdc.c:1253-1258, qemu-pc98 hw/block/pc98-fdc.c:2808-2818 and :2986-2987, MAME
  // pc9801.h:162 `// TODO: should really be one FDC`.
  assign hit[HX_00C8] = (hb_00 && lb_C8);
  assign hit[HX_00CA] = (hb_00 && lb_CA);
  assign hit[HX_00CC] = (hb_00 && lb_CC);
  assign hit[HX_00F0] = (hb_00 && lb_F0);
  assign hit[HX_00F1] = (hb_00 && lb_F1);
  assign hit[HX_00F2] = (hb_00 && lb_F2);
  assign hit[HX_00F4] = (hb_00 && lb_F4);
  assign hit[HX_00F6] = (hb_00 && lb_F6);
  assign hit[HX_0134] = (hb_01 && lb_34);
  assign hit[HX_0149] = (hb_01 && lb_49);
  assign hit[HX_0434] = (hb_04 && lb_34);
  assign hit[HX_0436] = (hb_04 && lb_36);
  assign hit[HX_0439] = (hb_04 && lb_39);
  assign hit[HX_043B] = (hb_04 && lb_3B);
  assign hit[HX_043D] = (hb_04 && lb_3D);
  assign hit[HX_043F] = (hb_04 && lb_3F);
  // The motherboard configurator's index and data (undoc98 io_mbcfg.txt).
  assign hit[HX_0411] = (hb_04 && lb_11);
  assign hit[HX_0413] = (hb_04 && lb_13);
  // The OUT 5Fh wait setting (undoc98 io_tstmp.txt).
  assign hit[HX_045F] = (hb_04 && lb_5F);
  assign hit[HX_0461] = (hb_04 && lb_61);
  assign hit[HX_0463] = (hb_04 && lb_63);
  assign hit[HX_04A0] = (hb_04 && lb_A0);
  assign hit[HX_04A1] = (hb_04 && lb_A1);
  assign hit[HX_04A2] = (hb_04 && lb_A2);
  assign hit[HX_04A3] = (hb_04 && lb_A3);
  assign hit[HX_04A4] = (hb_04 && lb_A4);
  assign hit[HX_04A5] = (hb_04 && lb_A5);
  assign hit[HX_04A6] = (hb_04 && lb_A6);
  assign hit[HX_04A7] = (hb_04 && lb_A7);
  assign hit[HX_04A8] = (hb_04 && lb_A8);
  assign hit[HX_04A9] = (hb_04 && lb_A9);
  assign hit[HX_04AA] = (hb_04 && lb_AA);
  assign hit[HX_04AB] = (hb_04 && lb_AB);
  assign hit[HX_04AC] = (hb_04 && lb_AC);
  assign hit[HX_04AD] = (hb_04 && lb_AD);
  assign hit[HX_04AE] = (hb_04 && lb_AE);
  assign hit[HX_04AF] = (hb_04 && lb_AF);
  // The FDC's 1.44 MB register (NP2kai fdc_o4be/fdc_i4be, io/fdc.c:1205-1222).
  assign hit[HX_04BE] = (hb_04 && lb_BE);
  assign hit[HX_0530] = (hb_05 && lb_30);
  assign hit[HX_0531] = (hb_05 && lb_31);
  assign hit[HX_0534] = (hb_05 && lb_34);
  assign hit[HX_053D] = (hb_05 && lb_3D);
  assign hit[HX_053E] = (hb_05 && lb_3E);
  // The ITF writes 0x0567 seven times (BANK4 offsets 0xA7A, 0xB1F, 0xB31, 0x125F, 0x142E, 0x14AD, 0x23F2) and never
  // reads it; no reference gives it readable state.
  assign hit[HX_0567] = (hb_05 && lb_67);
  assign hit[HX_0610] = (hb_06 && lb_10);
  assign hit[HX_0611] = (hb_06 && lb_11);
  assign hit[HX_063C] = (hb_06 && lb_3C);
  assign hit[HX_063D] = (hb_06 && lb_3D);
  assign hit[HX_063E] = (hb_06 && lb_3E);
  assign hit[HX_063F] = (hb_06 && lb_3F);
  assign hit[HX_09A0] = (hb_09 && lb_A0);
  assign hit[HX_09A8] = (hb_09 && lb_A8);
  assign hit[HX_09AE] = (hb_09 && lb_AE);
  // The C-bus control index word and data (undoc98 io_mbcfg.txt).
  assign hit[HX_0B00] = (hb_0B && lb_00);
  assign hit[HX_0B01] = (hb_0B && lb_01);
  assign hit[HX_0B02] = (hb_0B && lb_02);
  assign hit[HX_0E00] = (hb_0E && lb_00);
  assign hit[HX_0E02] = (hb_0E && lb_02);
  assign hit[HX_0E05] = (hb_0E && lb_05);
  assign hit[HX_0E07] = (hb_0E && lb_07);
  assign hit[HX_0E09] = (hb_0E && lb_09);
  assign hit[HX_0E0B] = (hb_0E && lb_0B);
  assign hit[HX_0E0F] = (hb_0E && lb_0F);
  assign hit[HX_0EE0] = (hb_0E && lb_E0);
  assign hit[HX_0FAA] = (hb_0F && lb_AA);
  assign hit[HX_0FAB] = (hb_0F && lb_AB);
  assign hit[HX_0FAC] = (hb_0F && lb_AC);
  assign hit[HX_18F0] = (hb_18 && lb_F0);
  assign hit[HX_18F1] = (hb_18 && lb_F1);
  assign hit[HX_18F2] = (hb_18 && lb_F2);
  assign hit[HX_18F3] = (hb_18 && lb_F3);
  assign hit[HX_1E8E] = (hb_1E && lb_8E);
  assign hit[HX_7FD9] = (hb_7F && lb_D9);
  assign hit[HX_7FDB] = (hb_7F && lb_DB);
  assign hit[HX_7FDD] = (hb_7F && lb_DD);
  assign hit[HX_7FDF] = (hb_7F && lb_DF);
  // 0x98E0 is not decoded: the machine reads open bus there (/MODE).
  assign hit[HX_9892] = (hb_98 && lb_92);
  assign hit[HX_9894] = (hb_98 && lb_94);
  assign hit[HX_98D7] = (hb_98 && lb_D7);
  // 0xA460 reads 0x40 (the -86's ID: NP2kai cbus/pcm86io.c, qemu-pc98 PC98_OPNA_SOUND_ID) plus the written bits.
  assign hit[HX_A460] = (hb_A4 && lb_60);
  assign hit[HX_BFDB] = (hb_BF && lb_DB);

  // 0x043B bit 2 set turns the 15-16 MiB space off (NP2kai issue #107; qemu pc98-mem.c mem_sys16m_write).
  reg sys16m_en_q;
  assign sys16m_en = sys16m_en_q;

  // 0x7E on the Xe10 (docs/probes/XE10T-XE10-AUDIT.TXT B0534 `v=7E v2=7E`).
  localparam [7:0] CPU_MODE_STRAP = 8'h7E;

  // 0x0411 reads back its index; index 00 steps a four-read sequence, which any 0x0411 write restarts
  // (docs/probes/XPORT-XE10-XPMB.TXT, `X XPMB I00 v=13,53,93,D3,13,53,93,D3`; XUNI-XE10-XPMBPH.TXT). No capture
  // writes 0x0413, so its writes are dropped.
  reg [7:0]  mbcfg_idx;
  reg        a460_b1;   // 0xA460 bit 1: stored, no effect on the output (docs/probes/XAUD-XE10-decode.txt A460W)
  reg [1:0]  mbcfg_ph;
  // 0x0B00 reads back its word (docs/probes/XPORT-XE10-XPCB.TXT). No capture writes 0x0B02, so its writes are
  // dropped.
  reg [15:0] cbctl_idx;
  // 0x0530/0x0531: twenty cells indexed by bits 7 and 3:0 of 0x0530 (docs/probes/XUNI-XE10-MEMRW.TXT: 0x79 reads
  // 0x09's byte).
  reg [7:0] msw_addr;
  wire [4:0] msw_cell = {msw_addr[7], msw_addr[3:0]};
  reg        msw_w19;

  /* verilator lint_off PROCASSINIT */
  reg  [6:0] cfg_ram_mib_eff = 7'd16;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) cfg_ram_mib_eff <= cfg_ram_mib;
  end
  wire [7:0] msw_size = (cfg_ram_mib_eff > 7'd2) ? ({1'b0, cfg_ram_mib_eff} - 8'd2) : 8'h00;
  // What a 32 MiB Xe10 reads at power-up (docs/probes/XUNI-XE10-MEMRW.TXT `0530=00`..`0530=89`). 0x89 is the size
  // less 2 (docs/probes/MEMSW-XE10-MEMSW0.TXT:146 `0531 (read-only, deliberately never written): 1E 1E`); the rest
  // were measured at that one size.
  function automatic [7:0] msw_seed(input [4:0] c, input [7:0] size);
    case (c)
      5'h00, 5'h01, 5'h08, 5'h09: msw_seed = 8'h10;
      5'h02, 5'h03, 5'h04, 5'h05: msw_seed = 8'h20;
      5'h06, 5'h07:               msw_seed = 8'h7E;
      5'h10, 5'h18:               msw_seed = 8'h0E;
      5'h11, 5'h12, 5'h13, 5'h14, 5'h15: msw_seed = 8'h1E;
      5'h19:                      msw_seed = size;
      default:                    msw_seed = 8'h00;
    endcase
  endfunction
  initial begin : msw_init
    msw_addr = 8'h00;
    msw_w19  = 1'b0;
  end

  // 0x18F0/0x18F2: the ITF writes four words to 0x18F2, re-selects 0x18F0 and reads them back (BANK4@0x5460-0x54A6).
  reg  [5:0] unk_ptr;
  wire       unk_port = (hit[HX_18F2]) || (hit[HX_18F3]);
  initial unk_ptr = 6'd0;

  // The ITF writes a code per POST stage to 0x610 (BANK4@0x61..0x2329, values 0x01..0x2B).

  // The ITF and the disk BIOS write 0x15 and 0x17 (BANK4.BIN:0x664F, BIOS.ROM:0x17A69).
  wire       dma_port = (port_addr <= 16'h0029) && port_addr[0];
  wire       dma_hi   = hit[HX_0E05] || hit[HX_0E07] || hit[HX_0E09] || hit[HX_0E0B];
  wire [1:0] dma_hi_ch = port_addr[2:1] - 2'd2;
  wire [4:0] dma_idx  = dma_hi ? {3'b110, dma_hi_ch} : port_addr[5:1];
  wire       dma_sel  = (state == S_BYTE) && (dma_port || dma_hi);
  wire [7:0] dma_reg_dout;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [3:0] dma_dev_dack;
  wire       dma_dev_we, dma_dev_stb, dma_dev_tc;
  wire [1:0] dma_dev_ch;
  wire [7:0] dma_dev_dout;
  /* verilator lint_on UNUSEDSIGNAL */
  wire       fdc_drq;
  wire [7:0] fdc_dma_out;
  wire       fdc_irq_raw;
  wire       fdc_strap_2hd;
  wire       fdc_drq_ch2 = fdc_drq & fdc_strap_2hd;
  wire       fdc_drq_ch3 = fdc_drq & ~fdc_strap_2hd;
  wire [1:0] fdc_dma_ch  = fdc_strap_2hd ? 2'd2 : 2'd3;

  pc9821_dmac u_dma (
      .clk(clk), .reset(reset),
      .sel(dma_sel), .write(request_write), .idx(dma_idx), .din(lane_wdata),
      /* verilator lint_off PINCONNECTEMPTY */
      .dout_comb(dma_reg_dout),
      /* verilator lint_on PINCONNECTEMPTY */
      // Channel 2 is the 2HD interface, channel 3 the 2DD one (NP2kai io/fdc.c:22-27, :85-92); the ITF programs
      // either by the same mode bit (BANK4 0x14B3).
      .dev_drq({fdc_drq_ch3, fdc_drq_ch2, 2'b00}),
      .dev_dack(dma_dev_dack), .dev_we(dma_dev_we), .dev_stb(dma_dev_stb),
      .dev_tc(dma_dev_tc), .dev_ch(dma_dev_ch), .dev_dout(dma_dev_dout),
      .dev_din(fdc_dma_out),
      .mem_addr(dma_mem_addr), .mem_addr_nx(dma_mem_addr_nx), .mem_load(dma_mem_load), .mem_load_we(dma_mem_load_we), .mem_we(dma_mem_we), .mem_be(dma_mem_be),
      .mem_din(dma_mem_din), .mem_dout(dma_mem_dout), .mem_req(dma_mem_req),
      .mem_ready(dma_mem_ready), .mem_resp_valid(dma_mem_resp_valid),
      .mem_tc(dma_mem_tc)
  );

  // 307200 Hz (QEMU pc98-sys.c TIMESTAMP_HZ; NP2kai io/artic.c). 0x5E reads the same byte as 0x5D on the machine.
  localparam [31:0] ARTIC_HZ = 32'd307200;
  function automatic integer artic_gcd(input integer a, input integer b);
    integer t;
    begin
      while (b != 0) begin t = b; b = a % b; a = t; end
      artic_gcd = a;
    end
  endfunction
  localparam integer ARTIC_GCD = artic_gcd(ARTIC_HZ, SYS_CLOCK_HZ);
  localparam integer ARTIC_INC = ARTIC_HZ / ARTIC_GCD;
  localparam integer ARTIC_MOD = SYS_CLOCK_HZ / ARTIC_GCD;
  localparam integer ARTIC_W   = $clog2(ARTIC_MOD + 1);
  reg  [ARTIC_W-1:0] artic_phase;
  reg  [31:0]        artic_cnt;
  // The IDE ROM's delay() spins on this value (BANK3@0x0B1B and 0x0B2A).
  assign dbg_artic_hi = artic_cnt[23:8];
  localparam integer ARTIC_TH = ARTIC_MOD - ARTIC_INC;   localparam [ARTIC_W-1:0] ARTIC_ADJ = ARTIC_W'(ARTIC_INC - ARTIC_MOD);
  wire [ARTIC_W-1:0] artic_sum  = artic_phase + ARTIC_INC[ARTIC_W-1:0];
  wire               artic_tick = (artic_phase >= ARTIC_TH[ARTIC_W-1:0]);
  wire [ARTIC_W-1:0] artic_wrap = artic_phase + ARTIC_ADJ;
  // One counter value per access (NP2kai io/artic.c artic_r16; MAME pc9801.cpp timestamp_r).
  wire artic_freeze = (state != S_IDLE) && (base_addr[15:2] == 14'h0017);
  reg  artic_pend;
  // A 0x4AE lane whose 0x4AF lane follows in the same access: the arm waits for the high byte.
  reg  egc_arm_wait;

  /* verilator lint_off PROCASSINIT */
  reg gdc_strap_eff = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) gdc_strap_eff <= gdc_clock_5m;
  end

  /* verilator lint_off PROCASSINIT */
  reg msw_hold_eff = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) msw_hold_eff <= msw_hold;
  end

  /* verilator lint_off PROCASSINIT */
  reg text20_eff = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) text20_eff <= text_lines_20;
  end

  /* verilator lint_off PROCASSINIT */
  reg [1:0] fdmode_eff = 2'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) fdmode_eff <= floppy_mode;
  end

  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] sdip_ctrl;
  /* verilator lint_on UNUSEDSIGNAL */
  // Bank B is writable too: the firmware writes it with 0xC0 selected (BANK4 offsets 0x47A and 0x7E9, BANK3 0x2A8F).
  wire sdip_writable = SDIP_WRITES_ENABLED && sdip_ctrl[7];
  // Unified 1024x8 SDP M10K (#39): sdip[0..23] at 0x000, msw_reg[0..31] at 0x020, unk_win[0..63] at 0x040,
  // live scratch slots at 0x080..0x08C, constant ports at 0x0A0..0x0AB, scratch reset ROM at 0x0C0..0x0CB,
  // mbcfg_table at 0x100..0x1FF, and cbctl_table at 0x200..0x2FF.
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] iobus_mem [0:1023];
  reg  [7:0] iobus_mem_q;
  reg        mem_rd_use_q;
  reg [11:0] scratch_dirty;

  reg  [1:0] sdip_vol_a;
  reg  [1:0] sdip_vol_b;
  reg        sdip_msw_a;
  // SETUP stores the floppy disk mode in bank A only (docs/probes/XE10CFG-XE10-CFG0/CFGF3/CFGF1/CFGF0.TXT).
  reg  [1:0] sdip_fd_a;
  reg  [2:0] sdip_mstrap_a;

  assign beep_vol = sdip_ctrl[6] ? sdip_vol_b : sdip_vol_a;
  // The mouse strap is bank A's under either bank select (docs/probes/LNX-XE10-BEEPSTRAP.TXT:80 `O 0x18` with
  // 0x8F1F = C0, where 0x871E reads bank B's 80 at :88).
  wire [2:0] mouse_dip_strap = sdip_mstrap_a;

  // 0x841E stores bits 1 and 0 in both banks (docs/probes/XE10Z-XE10.TXT:208 `wrote=7E got=7E`, :210
  // `wrote=8D got=8D`).

  // Bank B is the firmware's factory table (BANK4 offset 0x818).
  function automatic [7:0] sdip_powerup(input [4:0] idx);
    case (idx)
      5'd0:  sdip_powerup = 8'h7C;
      5'd1:  sdip_powerup = 8'h02;
      5'd2:  sdip_powerup = 8'h76;
      5'd3:  sdip_powerup = 8'h3E;
      5'd4:  sdip_powerup = 8'h7C;   // bit 5 set: SETUP's Sound not used, as found;
                                      // "used" reads 0xDC (docs/probes/XE10CFG-XE10-CFGSND.TXT)
      5'd5:  sdip_powerup = 8'h7F;
      5'd6:  sdip_powerup = 8'hFF;
      5'd7:  sdip_powerup = 8'hBF;
      5'd8:  sdip_powerup = 8'h7F;
      5'd9:  sdip_powerup = 8'h7F;
      5'd10: sdip_powerup = 8'h49;
      5'd11: sdip_powerup = 8'h98;
      5'd12: sdip_powerup = 8'h8F;
      5'd13: sdip_powerup = 8'h80;
      5'd14: sdip_powerup = 8'h80;
      5'd15: sdip_powerup = 8'h80;
      5'd16: sdip_powerup = 8'h80;
      5'd17: sdip_powerup = 8'h80;
      5'd18: sdip_powerup = 8'h80;
      5'd19: sdip_powerup = 8'h80;
      5'd20: sdip_powerup = 8'h80;
      5'd21: sdip_powerup = 8'h80;
      5'd22: sdip_powerup = 8'h80;
      5'd23: sdip_powerup = 8'h80;
      default: sdip_powerup = 8'h80;
    endcase
  endfunction

  wire [3:0] sdip_index = port_addr[11:8] - 4'h4;
  // Bank B starts at index 12 (QEMU pc98-sys.c:484-489 `return (sdip_bank & 0x40) ? nibble + 8 : nibble - 4;`).
  wire [4:0] sdip_bank_index = sdip_ctrl[6] ? ({1'b0, sdip_index} + 5'd12)
                                            : {1'b0, sdip_index};
  wire sdip_data_port = (port_addr[7:0] == 8'h1E) &&
                        (port_addr[15:8] >= 8'h84) &&
                        (port_addr[15:8] <= 8'h8F);
  wire sdip_ctrl_port = (port_addr == 16'h8F1F);

  // 0x871E bit 5, the memory switch item the OSD carries: 1 = initialise, 0 = keep (BANK3@0x1581/@0x15F7; NP2kai
  // io/dipsw.c). docs/dev/bios-setup.md, DIP switch 2.
  function automatic [7:0] sdip_odd7(input [6:0] d);
    sdip_odd7 = {~(^d), d};
  endfunction
  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] sdip_img_a3 = sdip_powerup(5'd3);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a3 = sdip_odd7({sdip_img_a3[6], ~msw_hold_eff, sdip_img_a3[4:0]});
  function automatic [1:0] fdmode_setup(input [1:0] pos);
    case (pos)
      2'd0:    fdmode_setup = 2'd3;
      2'd1:    fdmode_setup = 2'd2;
      2'd2:    fdmode_setup = 2'd1;
      default: fdmode_setup = 2'd0;
    endcase
  endfunction
  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] sdip_img_a2 = sdip_powerup(5'd2);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a2 = sdip_odd7({sdip_img_a2[6:2], fdmode_setup(fdmode_eff)});
  function automatic [7:0] sdip_seed_byte(input [4:0] idx, input [7:0] a3, input [7:0] a2,
                                          input [7:0] a1);
    sdip_seed_byte = (idx == 5'd3) ? a3 : (idx == 5'd2) ? a2 : (idx == 5'd1) ? a1
                                   : sdip_powerup(idx);
  endfunction

  // The ITF's factory image, installed when a byte fails its parity check (BANK4@0xFC7B2, table at BANK4@0x480C).
  reg       sdip_seq_active;
  reg [4:0] sdip_seq_idx;
  reg       sdip_reset_d;
  /* verilator lint_off PROCASSINIT */
  initial begin
    sdip_seq_active = 1'b0;
    sdip_seq_idx    = 5'd0;
    sdip_reset_d    = 1'b0;
  end
  /* verilator lint_on PROCASSINIT */
  // Every reboot passes through 0x0534: SETUP's exit (BANK4@0x256C-0x2574) and the BIOS's reset entry
  // (BANK7@0xFD81F-0xFD83D).
  wire [4:0] seed_src    = {fdmode_eff, gdc_strap_eff, msw_hold_eff, text20_eff};
  wire [4:0] seed_src_in = {floppy_mode, gdc_clock_5m, msw_hold, text_lines_20};
  /* verilator lint_off PROCASSINIT */
  reg        seed_moved_q = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) seed_moved_q <= reset && (seed_src_in != seed_src);
  wire seed_src_moved  = reset && seed_moved_q;
  wire sdip_seed_start = (reset && !sdip_reset_d) || seed_src_moved || soft_reboot;
  assign sdip_seed_pulse = sdip_seed_start;

  wire       sdip_guest_we = !reset && (state == S_BYTE) && request_write && !lane_wr_wait &&
                             sdip_data_port && sdip_writable;
  // 0x851E in bank A stores bit 4 alone (docs/probes/XE10CFG-XE10-CFGWR.TXT `RT 851E was=02 wrote=12 got=12 ...
  // back=02`, and 02 after the ITF wrote E3, BANK4@0x46CC-0x46D9).
  wire [7:0] sdip_wmask = (sdip_bank_index == 5'd1) ? 8'h10 : 8'hFF;
  wire [7:0] sdip_guest_data = (iobus_mem_q & ~sdip_wmask) | (lane_wdata & sdip_wmask);

  wire device_port = dev_bus_cs;
  wire system_port = |hit[115:0] || sdip_data_port || sdip_ctrl_port || dma_port;
  assign device_io_addr = port_addr;
  assign device_io_din = lane_wdata;
  wire lane_wr_wait = device_port && request_write && device_wr_wait;
  wire msw_we = !reset && (state == S_BYTE) && request_write && !lane_wr_wait && hit[HX_0531];
  wire unk_we = !reset && (state == S_BYTE) && request_write && !lane_wr_wait && unk_port;

  // Scratch slot write decode (slots 0..11 use scratch_dirty; slot 12 = 0x18F0/18F1 never clears on reset).
  reg        scratch_we;
  reg  [3:0] scratch_wslot;
  reg  [7:0] scratch_wdata;
  always @* begin
    scratch_we    = 1'b0;
    scratch_wslot = 4'd0;
    scratch_wdata = lane_wdata;
    if (!reset && (state == S_BYTE) && request_write && !lane_wr_wait) begin
      case (1'b1) // synthesis parallel_case
        hit[HX_0040]: begin scratch_we = 1'b1; scratch_wslot = 4'd0;  scratch_wdata = lane_wdata; end
        hit[HX_0044]: begin scratch_we = 1'b1; scratch_wslot = 4'd1;  scratch_wdata = lane_wdata; end
        hit[HX_006C]: begin scratch_we = 1'b1; scratch_wslot = 4'd2;  scratch_wdata = {lane_wdata[7:4], 4'h0}; end
        hit[HX_0149]: begin scratch_we = 1'b1; scratch_wslot = 4'd3;  scratch_wdata = lane_wdata & 8'h53; end
        hit[HX_0436]: begin scratch_we = 1'b1; scratch_wslot = 4'd4;  scratch_wdata = lane_wdata; end
        hit[HX_0439]: begin scratch_we = 1'b1; scratch_wslot = 4'd5;  scratch_wdata = lane_wdata; end
        hit[HX_0463]: begin scratch_we = 1'b1; scratch_wslot = 4'd6;  scratch_wdata = lane_wdata | 8'h01; end
        hit[HX_063F]: begin scratch_we = 1'b1; scratch_wslot = 4'd7;  scratch_wdata = lane_wdata | 8'h4C; end
        hit[HX_9892]: if (lane_wdata[7:4] == 4'h0) begin
          scratch_we = 1'b1; scratch_wslot = 4'd8; scratch_wdata = {4'hF, lane_wdata[3], 3'b000};
        end
        hit[HX_9894]: if (lane_wdata[7:4] == 4'h0) begin
          scratch_we = 1'b1; scratch_wslot = 4'd9; scratch_wdata = {4'hF, lane_wdata[3], 3'b000};
        end
        hit[HX_00F4]: begin scratch_we = 1'b1; scratch_wslot = 4'd10; scratch_wdata = {7'b1111_110, lane_wdata[0]}; end
        hit[HX_063C]: begin scratch_we = 1'b1; scratch_wslot = 4'd11; scratch_wdata = lane_wdata; end
        hit[HX_18F0]: begin scratch_we = 1'b1; scratch_wslot = 4'd12; scratch_wdata = lane_wdata; end
        default: ;
      endcase
    end
  end

  wire guest_mem_we  = sdip_guest_we || msw_we || unk_we || scratch_we;
  wire sdip_seq_step = sdip_seq_active && !(guest_mem_we && !sdip_guest_we);
  wire sdip_we       = sdip_guest_we || sdip_seq_step;
  wire [4:0] sdip_waddr = sdip_guest_we ? sdip_bank_index : sdip_seq_idx;
  wire [7:0] sdip_wdata = sdip_guest_we ? sdip_guest_data
                                : sdip_seed_byte(sdip_seq_idx, sdip_seed_a3, sdip_seed_a2,
                                                 sdip_seed_a1);
  wire       mem_we    = guest_mem_we || sdip_seq_active;
  wire [9:0] mem_waddr = msw_we     ? {5'b00001, msw_cell} :
                         unk_we     ? {4'b0001, unk_ptr} :
                         scratch_we ? {6'b001000, scratch_wslot} :
                                      {5'b00000, sdip_waddr};
  wire [7:0] mem_wdata = msw_we     ? lane_wdata :
                         unk_we     ? lane_wdata :
                         scratch_we ? scratch_wdata :
                                      sdip_wdata;

  always @(posedge clk) begin
    sdip_reset_d <= reset;
    if (sdip_seed_start) begin
      sdip_seq_active <= 1'b1;
      sdip_seq_idx    <= 5'd0;
    end else if (sdip_seq_step) begin
      if (sdip_seq_idx == 5'd23) begin
        sdip_seq_active <= 1'b0;
        sdip_seq_idx    <= 5'd0;
      end else begin
        sdip_seq_idx <= sdip_seq_idx + 5'd1;
      end
    end
  end

  always @(posedge clk) begin
    if (sdip_we && (sdip_waddr == 5'd3))  sdip_vol_a <= sdip_wdata[3:2];
    if (sdip_we && (sdip_waddr == 5'd3))  sdip_msw_a <= sdip_wdata[5];
    if (sdip_we && (sdip_waddr == 5'd2))  sdip_fd_a  <= sdip_wdata[1:0];
    if (sdip_we && (sdip_waddr == 5'd15)) sdip_vol_b <= sdip_wdata[3:2];
    // Index 0 is 0x841E (NP2kai dipsw[0]), index 10 is 0x8E1E, whose bit 4 is dipsw[2] bit 7 (io/dipsw.c:105-111).
    if (sdip_we && (sdip_waddr == 5'd0))  sdip_mstrap_a[1:0] <= ~sdip_wdata[5:4];
    if (sdip_we && (sdip_waddr == 5'd10)) sdip_mstrap_a[2]   <= sdip_wdata[4];
    if (msw_we && (msw_cell == 5'h19)) msw_w19 <= 1'b1;
  end

  /* verilator lint_off UNUSEDSIGNAL */
  initial begin
    reg [7:0] img;
    img = sdip_powerup(5'd3);   sdip_vol_a = img[3:2];  sdip_msw_a = img[5];
    img = sdip_powerup(5'd2);   sdip_fd_a  = img[1:0];
    img = sdip_powerup(5'd15);  sdip_vol_b = img[3:2];
    img = sdip_powerup(5'd0);   sdip_mstrap_a[1:0] = ~img[5:4];
    img = sdip_powerup(5'd10);  sdip_mstrap_a[2]   = img[4];
  end
  /* verilator lint_on UNUSEDSIGNAL */
  assign device_io_wr = (state == S_BYTE) && request_write && device_port && !device_wr_wait;
  assign device_io_rd = (state == S_BYTE) && !request_write && device_port;

  // The window the mode bit does not select reads 0xFF and drops writes (NP2kai io/fdc.c:1128, 1138, 1156, 1063,
  // 1084). qemu-pc98 and MAME answer at both; MAME's TODO says it should not (pc9801.cpp:567-569).
  wire fdc_win_2hd = hit[HX_0090] || hit[HX_0092] || hit[HX_0094];
  wire fdc_win_2dd = hit[HX_00C8] || hit[HX_00CA] || hit[HX_00CC];
  wire fdc_win_sel = fdc_win_2dd ? ~fdc_strap_2hd : fdc_strap_2hd;
  wire fdc_cs = ((fdc_win_2hd || fdc_win_2dd) && fdc_win_sel) ||
                (hit[HX_00BE]) || (hit[HX_00BF]) ||
                (hit[HX_04BE]);
  wire fdc_wr = (state == S_BYTE) && request_write && fdc_cs;
  wire fdc_rd = (state == S_BYTE) && !request_write && fdc_cs;
  wire [7:0] fdc_dout;
  pc9821_fdc #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) fdc (
      .clk(clk), .reset(reset), .cs(fdc_cs),
      .fd_640k(~sdip_fd_a[1]), .fd_auto(sdip_fd_a[0]),
      .addr((hit[HX_00BE] || hit[HX_00BF]) ? 3'd4 :
            hit[HX_04BE] ? 3'd3 : {1'b0, port_addr[2:1]}),
      .win_2dd(fdc_win_2dd), .strap_2hd(fdc_strap_2hd),
      .wr(fdc_wr), .rd(fdc_rd), .din(lane_wdata), .dout(fdc_dout),
      .irq(fdc_irq_raw),
      .media_present(fdd_present),
      .writeprotect(fdd_wp),
      .media_chg(fdd_chg), .frame_tick(fdd_frame_tick),
      .media_req(fdd_req), .media_req_hdr(fdd_req_hdr), .media_unit(fdd_unit),
      .media_c(fdd_c), .media_h(fdd_h), .media_tc(fdd_tc), .media_hd(fdd_hd), .media_mf(fdd_mf), .media_2hd(fdd_2hd), .media_rpm(fdd_rpm), .media_r(fdd_r), .media_n(fdd_n),
      .media_idx(fdd_idx),
      .media_ready(fdd_ready), .media_rdy(fdd_rdy), .media_hdrv(fdd_hdrv),
      .media_err(fdd_err), .media_dout(fdd_dout),
      .media_hr(fdd_hr), .media_hn(fdd_hn), .media_hs(fdd_hs),
      .media_sdel(fdd_sdel), .media_scrc(fdd_scrc), .media_sierr(fdd_sierr),
      .media_ord(fdd_ord), .media_del(fdd_del), .media_hc(fdd_hc), .media_hh(fdd_hh), .media_swc(fdd_swc),
      .media_adv(fdd_adv),
      .media_wr(fdd_req_wr), .media_din(fdd_din), .media_abort(fdd_abort),
      .dma_drq(fdc_drq),
      .dma_dack(fdc_strap_2hd ? dma_dev_dack[2] : dma_dev_dack[3]),
      .dma_stb(dma_dev_stb && (dma_dev_ch == fdc_dma_ch)),
      .dma_tc(dma_dev_tc && (dma_dev_ch == fdc_dma_ch)),
      .dma_dout(fdc_dma_out),
      .dma_we(dma_dev_we), .dma_din(dma_dev_dout),
      .res_done(fdc_res_done),
      .dbg_state(dbg_fdc_state), .dbg_cmd(dbg_fdc_cmd),
      .dbg_result(dbg_fdc_result), .dbg_chrn(dbg_fdc_chrn)
  );

  // IRQ11 for 2HD, IRQ10 for 2DD (NP2kai fdc_intwait, io/fdc.c:43-56).
  assign fdc_irq   = fdc_irq_raw & fdc_strap_2hd;
  assign fdc_irq10 = fdc_irq_raw & ~fdc_strap_2hd;

  wire mouse_cs = hit[HX_7FD9] || hit[HX_7FDB] || hit[HX_7FDD] ||
                  hit[HX_7FDF] || hit[HX_BFDB];
  wire mouse_wr = (state == S_BYTE) && request_write && mouse_cs;
  wire mouse_rd = (state == S_BYTE) && !request_write && mouse_cs;
  wire [7:0] mouse_dout;
  pc9821_mouse #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) mouse (
      .clk(clk), .reset(reset), .cs(mouse_cs),
      .addr(hit[HX_BFDB] ? 3'd4 : {1'b0, port_addr[2:1]}),
      .wr(mouse_wr), .rd(mouse_rd), .din(lane_wdata), .dout(mouse_dout),
      .dip_strap(mouse_dip_strap),
      .ps2_mouse(ps2_mouse), .irq(mouse_irq)
  );

  function automatic [7:0] gdc_ff2_query(input [7:0] idx, input [10:0] s);
    reg [7:0] ret;
    begin
      ret = 8'h00;
      case (idx)
        8'h00: ret = 8'hFF;
        8'h01: ret = {7'b0, s[0]};
        8'h02: ret = {7'b0, s[1]};
        8'h03: ret = {7'b0, s[2]};
        8'h04: ret = {7'b0, s[3]};
        8'h05: ret = {7'b0, s[6]};
        8'h07: ret = {7'b0, s[4]};
        8'h08: ret = {7'b0, s[5]};
        8'h09: ret = {7'b0, s[7]};
        8'h0A: ret = {7'b0, s[9]};
        // docs/probes/RDBACK.TXT `port=09A0 before=01 wrote=0B after=FF back=00`; NP2kai answers 1.
        8'h0B: ret = 8'hFF;
        // docs/probes/KIT15-XE10-Q9A0R.TXT:1 `i06=FF` and `i0C=FF i0D=00 i0E=FF i0F=FF`; NP2kai answers 0.
        8'h06, 8'h0C, 8'h0E, 8'h0F: ret = 8'hFF;
        8'h0D: ret = {7'b0, s[10]};
        default: ret = 8'h00;
      endcase
      // Clock bit 1 reads at index 9 only (docs/probes/KIT14-XE10-Q9A0.TXT:38 `C10 q00=FF q04=00 q07=00 q08=00
      // q09=02`); NP2kai ORs it into every answer.
      gdc_ff2_query = (idx == 8'h09) ? (ret | {6'b0, s[8], 1'b0}) : ret;
    end
  endfunction

  // docs/probes/XPORT-XE10-XPMBS.TXT S01-SF0, one read per index 01-FF.
  function automatic [7:0] mbcfg_table(input [7:0] ix);
    case (ix)
      8'h01, 8'h03, 8'h04, 8'h05, 8'h06,
      8'h63, 8'h71, 8'h83, 8'h93:                mbcfg_table = 8'h00;
      8'h21, 8'h31, 8'h61, 8'h81, 8'h82,
      8'h91, 8'hA1, 8'hA2, 8'hB1, 8'hB2:         mbcfg_table = 8'h01;
      8'h92:                                     mbcfg_table = 8'h02;
      8'h32:                                     mbcfg_table = 8'h03;
      default:                                   mbcfg_table = 8'hFF;
    endcase
  endfunction
  // docs/probes/XPORT-XE10-XPCBS.TXT S00-SF0, indices 0000-00FF; none above was read.
  function automatic [7:0] cbctl_table(input [15:0] ix);
    case (ix)
      16'h0000, 16'h005C, 16'h00A0: cbctl_table = 8'hFC;
      16'h0050, 16'h0058:           cbctl_table = 8'h70;
      16'h0051:                     cbctl_table = 8'h71;
      16'h0052:                     cbctl_table = 8'h72;
      16'h0053:                     cbctl_table = 8'h7F;
      16'h0054:                     cbctl_table = 8'h74;
      16'h0055:                     cbctl_table = 8'h75;
      16'h0057:                     cbctl_table = 8'h77;
      16'h0059:                     cbctl_table = 8'h79;
      16'h005A:                     cbctl_table = 8'h7A;
      16'h005B:                     cbctl_table = 8'h7B;
      16'h005D:                     cbctl_table = 8'h7D;
      16'h005E:                     cbctl_table = 8'h7E;
      16'h0068:                     cbctl_table = 8'h76;
      16'h0069:                     cbctl_table = 8'hFD;
      16'h00F1:                     cbctl_table = 8'hBF;
      default:                      cbctl_table = 8'hFF;
    endcase
  endfunction

  initial begin : iobus_mem_init
    integer j;
    for (j = 0; j < 1024; j = j + 1) iobus_mem[j] = 8'hFF;
    for (j = 0; j < 24; j = j + 1)   iobus_mem[j] = sdip_powerup(j[4:0]);
    for (j = 0; j < 32; j = j + 1)   iobus_mem[32 + j] = msw_seed(j[4:0], 8'h00);
    for (j = 0; j < 64; j = j + 1)   iobus_mem[64 + j] = 8'h00;
    for (j = 0; j < 13; j = j + 1)   iobus_mem[128 + j] = 8'h00;
    // Constant-readback ports (0x0A0..0x0AB)
    iobus_mem[10'h0A0] = 8'h45;           // 0x0032
    iobus_mem[10'h0A1] = 8'h94;           // 0x0042
    iobus_mem[10'h0A2] = 8'h5E;           // 0x00F6
    iobus_mem[10'h0A3] = 8'h0F;           // 0x0134
    iobus_mem[10'h0A4] = 8'hBE;           // 0x0434
    iobus_mem[10'h0A5] = 8'hC4;           // 0x043F
    iobus_mem[10'h0A6] = 8'h6F;           // 0x045F
    iobus_mem[10'h0A7] = CPU_MODE_STRAP;  // 0x0534
    iobus_mem[10'h0A8] = 8'hFC;           // 0x053E
    iobus_mem[10'h0A9] = 8'hEC;           // 0x063D
    iobus_mem[10'h0AA] = 8'hFE;           // 0x063E
    iobus_mem[10'h0AB] = 8'h0D;           // 0x98D7
    // Scratch reset ROM bank (0x0C0..0x0CB)
    iobus_mem[10'h0C0] = 8'h00;  // 0x0040 prt_last_data
    iobus_mem[10'h0C1] = 8'h81;  // 0x0044 prt_i44_data
    iobus_mem[10'h0C2] = 8'h00;  // 0x006C border_6c
    iobus_mem[10'h0C3] = 8'h00;  // 0x0149 latch_149
    iobus_mem[10'h0C4] = 8'h04;  // 0x0436 config_436
    iobus_mem[10'h0C5] = 8'h00;  // 0x0439 config_439
    iobus_mem[10'h0C6] = 8'h0B;  // 0x0463 win1_sel (0x0A | 0x01)
    iobus_mem[10'h0C7] = 8'h6C;  // 0x063F config_63f (0x6C | 0x4C)
    iobus_mem[10'h0C8] = 8'hF0;  // 0x9892
    iobus_mem[10'h0C9] = 8'hF0;  // 0x9894
    iobus_mem[10'h0CA] = 8'hFC;  // 0x00F4 dma_clk_f4
    iobus_mem[10'h0CB] = 8'hFC;  // 0x063C pci_d8_select
    for (j = 0; j < 256; j = j + 1)  iobus_mem[256 + j] = mbcfg_table(j[7:0]);
    for (j = 0; j < 256; j = j + 1)  iobus_mem[512 + j] = cbctl_table({8'h00, j[7:0]});
  end

  // The ITF merges this read into 0x851E and requires odd parity of (port31 & 0xEF) | (sdip1 & 0x10)
  // (BANK4@0xFC6C0-0xFC6DA).
  wire [7:0] dip2_reg    = {~gdc_strap_eff, 2'b11, ~msw_hold_eff, text20_eff, 3'b011};
  assign setup_cfg = {sdip_seed_a2, sdip_seed_a3, dip2_reg};
  wire       dip2_parity = ~(^(dip2_reg & 8'hEF));

  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] sdip_img_a1  = sdip_powerup(5'd1);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a1 = {sdip_img_a1[7:5], dip2_parity, sdip_img_a1[3:0]};

  // Port 0x31 follows the software DIP store (docs/probes/XE10CFG-XE10-CFGWR.TXT): bit 4 is bank A 0x871E bit 5 (`RT
  // 871E was=3E wrote=1E got=1E p31=E3`), and bits 7:5 and 3:0 are the last bank-A 0x851E write's (`RT 851E ...
  // wrote=12 got=12 p31=12 back=02 p31=12`), without NP2kai's parity gate. A write to 0x31 does not land (`RT 0031
  // was=F3 wrote=0C got=F3`).
  /* verilator lint_off PROCASSINIT */
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] p31_lat = 8'hF3;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset || soft_reboot) p31_lat <= dip2_reg;
    else if (sdip_guest_we && (sdip_bank_index == 5'd1)) p31_lat <= lane_wdata;
  end
  wire [7:0] p31_rd = {p31_lat[7:5], sdip_msw_a, p31_lat[3:0]};

  reg [7:0] lane_rdata;
  always @* begin
    if (device_port) lane_rdata = device_io_dout;
    else if (dma_port) lane_rdata = dma_reg_dout;
    else if (mem_rd_use_q) lane_rdata =
        (hit[HX_0531] && (msw_cell == 5'h19) && !msw_w19) ? msw_size :
        (hit[HX_0413] && (mbcfg_idx == 8'h00))            ? {mbcfg_ph, 6'h13} :
                                                            iobus_mem_q;
    else case (1'b1) // synthesis parallel_case
      hit[HX_0EE0]: lane_rdata = DBG_STATUS_PORT ? debug_status : 8'hFF;
      // NP2kai fdc_i4be: rpm | 0xFE.
      hit[HX_0090], hit[HX_0092], hit[HX_0094],
      hit[HX_00C8], hit[HX_00CA], hit[HX_00CC], hit[HX_04BE],
      hit[HX_00BE]: lane_rdata = fdc_dout;
      // 0x00BF reads FF in every floppy mode (docs/probes/FDMODE-XE10-FDM0/FDMF3/FDMF1/FDMF0.TXT `PORT 00BF=FF`;
      // NP2kai io/fdc.c:1265 attaches 0x00BE alone).
      hit[HX_00BF]: lane_rdata = 8'hFF;
      // Bit 2 reads back (NP2kai io/necio.c:15-23) on the measured base byte.
      hit[HX_043B]: lane_rdata = sys16m_en ? 8'hFB : 8'hFF;
      hit[HX_1E8E]: lane_rdata = {7'b1111_111, ide_ram_gate};
      hit[HX_09A0]: lane_rdata = gdc_ff2_written ?
                            gdc_ff2_query(gdc_ff2, gdc_ff2_state) : 8'h01;
      // docs/probes/PORTS.TXT `00F0 A9`; the ITF tests bits 5 and 6 together (BANK4@0xF8207).
      hit[HX_00F0]: lane_rdata = (8'hA9 & ~{2'b00, ide_unit0_present, 5'b00000})
                                 | {1'b0, !ide_unit2_present, 6'b000000};
      hit[HX_00F1]: lane_rdata = 8'hFF;
      // Bit 0 = A20 masked (NP2kai cpuio_if2, io/cpuio.c:71-78).
      hit[HX_00F2]: lane_rdata = a20_enable ? 8'hFE : 8'hFF;
      hit[HX_0031]: lane_rdata = p31_rd;
      hit[HX_0033]: lane_rdata = 8'hF8 | {7'b0, cal_cdat};
      hit[HX_0035]: lane_rdata = system_port_c;
      // 0x5E reads 0x5D's byte (NP2kai artic_bind); the machine may read one more, when a tick lands between.
      hit[HX_005C]: lane_rdata = artic_cnt[7:0];
      hit[HX_005D]: lane_rdata = artic_cnt[15:8];
      hit[HX_005E]: lane_rdata = artic_cnt[15:8];
      hit[HX_005F]: lane_rdata = artic_cnt[23:16];
      hit[HX_043D]: lane_rdata = 8'hFF;
      // Bit 0 reads 1 on the machine; QEMU returns it clear (pc98-mem.c:708).
      hit[HX_0461]: lane_rdata = win0_sel | 8'h01;
      // Not QEMU's 0x04 at 0x63D: the firmware branches on bit 6, which is set here.
      hit[HX_0610]: lane_rdata = 8'hFF;
      hit[HX_0411]: lane_rdata = mbcfg_idx;
      hit[HX_0B00]: lane_rdata = cbctl_idx[7:0];
      hit[HX_0B01]: lane_rdata = cbctl_idx[15:8];
      hit[HX_053D]: lane_rdata = {3'b000, rom_gate_ide, 2'b11, bios_ram_gate, 1'b1};
      hit[HX_09A8]: lane_rdata = {6'b0, gdc_9a8_b1, gdc_9a8_31k};
      // The bus mouse's 8255 (NP2kai io/mouseif.c).
      hit[HX_7FD9], hit[HX_7FDB], hit[HX_7FDD],
      hit[HX_7FDF]: lane_rdata = mouse_dout;
      // POST writes it (BANK4 0xFC103, 0xFC2F7, 0xFC2FB).
      hit[HX_00A7]: lane_rdata = 8'hFF;
      hit[HX_0E05], hit[HX_0E07], hit[HX_0E09], hit[HX_0E0B]: lane_rdata = dma_reg_dout;
      // No reference or capture gives 0x0E00/0x0E02, 0x0E0F or 0xFAA-0xFAC readable state: open bus.
      hit[HX_04A0], hit[HX_04A1], hit[HX_04A2], hit[HX_04A3],
      hit[HX_04A4], hit[HX_04A5], hit[HX_04A6], hit[HX_04A7],
      hit[HX_04A8], hit[HX_04A9], hit[HX_04AA], hit[HX_04AB],
      hit[HX_04AC], hit[HX_04AD], hit[HX_04AE], hit[HX_04AF]: lane_rdata = 8'hFF;
      hit[HX_0530]: lane_rdata = msw_addr;
      hit[HX_A460]: lane_rdata = sound_spb ? 8'hFF : {6'b010000, a460_b1, sound_extend};
      default:      lane_rdata = 8'hFF;
    endcase
  end

  always @(posedge clk) begin
    if (reset) begin
      dbg_last_io_addr <= 16'd0;
      dbg_last_io_data <= 8'd0;
      dbg_last_io_rd   <= 1'b0;
      dbg_last_io_wr   <= 1'b0;
      dbg_last_io_stb  <= 1'b0;
    end else if (state == S_BYTE &&
                 !(device_port && !request_write && device_rd_wait) && !lane_wr_wait) begin
      dbg_last_io_addr <= port_addr;
      dbg_last_io_data <= request_write ? lane_wdata : lane_rdata;
      dbg_last_io_rd   <= !request_write;
      dbg_last_io_wr   <= request_write;
      dbg_last_io_stb  <= 1'b1;
    end else if (state == S_DEVWAIT) begin
      dbg_last_io_addr <= port_addr;
      dbg_last_io_data <= lane_rdata;
      dbg_last_io_rd   <= 1'b1;
      dbg_last_io_wr   <= 1'b0;
      dbg_last_io_stb  <= !device_rd_hold;
    end else begin
      dbg_last_io_stb  <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      base_addr <= 32'd0;
      write_data <= 32'd0;
      pending_be <= 4'd0;
      request_write <= 1'b0;
      hold_xe10 <= 2'd0;
      read_data <= 32'hFFFF_FFFF;
      top_bank <= BANK_ITF;
      ems_state <= 2'd0;
      top_shadow_en <= 1'b0;
      // QEMU pc98_mem_reset: "the BX2 firmware expects the IDE ROM visible from reset".
      rom_gate_ide <= 1'b1;
      bios_ram_gate <= 1'b0;
      // The ITF writes 0x81 itself (BANK4 offset 0x9BF7).
      ide_ram_gate <= 1'b0;
      // The machine reads FC, the IDE ROM (docs/probes/D8BANK-XE10.TXT). QEMU's DWIN_IDE = 1 is another encoding.
      d8_bank_q <= 2'b00;
      scratch_dirty <= 12'd0;
      system_port_c <= 8'hB8;
      gdc_ff2 <= 8'h00;
      gdc_ff2_written <= 1'b0;
      gdc_9a8_31k <= 1'b0;
      gdc_9a8_b1  <= 1'b0;
      // Masked at power-on (NP2kai i386c/ia32/interface.c:88; QEMU target/i386/cpu.c:9421). Only bit 20 is masked
      // (docs/probes/A20MAP-XE10.TXT, BIT20-ONLY).
      a20_enable <= 1'b0;
      cpu_reset_req <= 1'b0;
      unmapped_writes <= 16'd0;
      unmapped_reads <= 16'd0;
      last_unmapped_port <= 16'd0;
      post_code <= 8'd0;
      post_write <= 1'b0;
      soft_reboot <= 1'b0;
      sdip_ctrl <= 8'd0;
      // On out of reset, so 0x043B reads 0xFB (NP2kai io/necio.c; qemu-pc98 hw/i386/pc98-mem.c `s->sys16m = 1`).
      sys16m_en_q  <= 1'b1;
      msw_addr <= 8'h00;
      mbcfg_idx  <= 8'h63;     // docs/probes/XPORT-XE10-XPMB.TXT `i411=63,63`
      mbcfg_ph   <= 2'd0;      // its I00's first read is 13
      cbctl_idx  <= 16'h0069;  // docs/probes/XPORT-XE10-XPCB.TXT `i0b00=0069,0069`
      // 0x18C/0x18E answer 0xFF until 0xA460 bit 0 is written (NP2kai).
      sound_extend <= 1'b0;
      a460_b1      <= 1'b0;
      win0_sel   <= 8'h08;
      win0_sel_moved <= 1'b0;
      itf_stage  <= 8'h00;
      // NP2kai egc_reset(), io/egc.c:118-125.
      egc_access <= 16'hFFF0;
      egc_fgbg   <= 16'h00FF;
      egc_ope    <= 16'h0000;
      egc_fg     <= 16'h0000;
      egc_mask   <= 16'hFFFF;
      egc_bg     <= 16'h0000;
      egc_sft    <= 16'h0000;
      egc_leng   <= 16'h000F;
      egc_shift_we <= 1'b0;
      egc_arm_wait <= 1'b0;
      artic_phase <= {ARTIC_W{1'b0}};
      artic_cnt   <= 32'd0;
      artic_pend  <= 1'b0;
    end else begin
      if (artic_tick) artic_phase <= artic_wrap;
      else            artic_phase <= artic_sum[ARTIC_W-1:0];
      if (artic_freeze) begin
        if (artic_tick) artic_pend <= 1'b1;
      end else begin
        artic_cnt  <= artic_cnt + {31'd0, artic_tick} + {31'd0, artic_pend};
        artic_pend <= 1'b0;
      end
      // A reboot restarts it (docs/probes/KIT1-XE10-BOOTLOG.TXT:3 `STAMP B rtc=000000000045 edge=41CD90`).
      if (soft_reboot) begin
        artic_phase <= {ARTIC_W{1'b0}};
        artic_cnt   <= 32'd0;
        artic_pend  <= 1'b0;
      end
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_reset_req <= sdip_seq_active;
      post_write <= 1'b0;
      soft_reboot <= 1'b0;
      egc_shift_we <= 1'b0;

      case (state)
        S_IDLE: begin
          if (cpu_valid) begin
            base_addr <= {cpu_addr[31:2], 2'b00};
            write_data <= cpu_din;
            pending_be <= access_be_walk & ~term_tail;
            request_write <= cpu_write;
            read_data <= term_fill;
            /* verilator lint_off WIDTHTRUNC */
            io_hold <= io_access_hold(cpu_addr[15:0] & 16'hFFFC,
                                      access_be_walk, access_be_fetch, cpu_write) +
                       {14'd0, term_skip_n};
            hold_xe10 <= (io_timing_xe10 &&
                          !(cpu_write && (cpu_addr[15:2] == 14'h0017) && (access_be_walk == 4'b1000)))
                         ? 2'd1 : 2'd0;
            hold_walk <= access_be_walk;
            /* verilator lint_on WIDTHTRUNC */
            state <= S_IOWAIT;
          end
        end

        S_IOWAIT: begin
          if (hold_xe10 == 2'd1) begin
            hold_xe10 <= 2'd2;
            hold_free <= {1'b0, xe10_walk_free[0]} + {1'b0, xe10_walk_free[1]} + {1'b0, xe10_walk_free[2]} +
                         {1'b0, xe10_walk_free[3]};
            hold_c01 <= ({12{xe10_cls_on[0]}} & xe10_lane_cls[0]) | ({12{xe10_cls_on[1]}} & xe10_lane_cls[1]);
            hold_c23 <= ({12{xe10_cls_on[2]}} & xe10_lane_cls[2]) | ({12{xe10_cls_on[3]}} & xe10_lane_cls[3]);
          end else if (hold_xe10 == 2'd2) begin
            hold_xe10 <= 2'd0;
            io_hold <= xe10_hold_sum[12] ? 12'd0 : xe10_hold_sum[11:0];
          end else if (io_hold == 12'd0) begin
            if (post_5f == '0)
              state <= S_BYTE;
          end else begin
            io_hold <= io_hold - 12'd1;
          end
        end

        S_BYTE: begin
          if (device_port && !request_write && !flush_required &&
              device_rd_wait) begin
            state <= S_DEVWAIT;
          end else if (lane_wr_wait) begin
          end else begin
            pending_be <= pending_be & ~lane_mask;
            if ((state == S_BYTE) && unk_port) unk_ptr <= unk_ptr + 6'd1;
            if (!device_port && !system_port) begin
              last_unmapped_port <= port_addr;
              if (request_write) begin
                if (unmapped_writes != 16'hFFFF)
                  unmapped_writes <= unmapped_writes + 16'd1;
              end else if (unmapped_reads != 16'hFFFF) begin
                unmapped_reads <= unmapped_reads + 16'd1;
              end
            end
            if (request_write) begin
              case (1'b1) // synthesis parallel_case
                // QEMU mem_bankflip_write: 0x00/0x10/0x18 = ITF, 0x02/0x12 = top BIOS (NP2kai's CPU_ITFBANK name is
                // inverted).
                hit[HX_043D]: begin
                  case (lane_wdata)
                    8'h00, 8'h10, 8'h18: top_bank <= BANK_ITF;
                    8'h02, 8'h12: top_bank <= BANK_BIOS_TOP;
                    default: ;
                  endcase
                end
                // QEMU mem_bankctl_write.
                hit[HX_043F]: begin
                  top_shadow_en <= next_top_shadow_en;
                  top_bank <= next_bank_043f;
                  ems_state <= next_ems_state;
                  // Every other nibble leaves the EMS window alone (QEMU pc98-mem.c:688 `switch (data & 0xf0)`).
                end
                hit[HX_0035]: system_port_c <= lane_wdata;
                hit[HX_0037]: if (lane_wdata[7:4] == 4'd0) begin
                  if (lane_wdata[0])
                    system_port_c <= system_port_c |
                                     (8'b0000_0001 << lane_wdata[3:1]);
                  else
                    system_port_c <= system_port_c &
                                     ~(8'b0000_0001 << lane_wdata[3:1]);
                  // Port C bit 4 is not a second A20 control: the ITF opens the gate, then pulses that bit around its
                  // extended memory walk (BANK4@0xF8952/0xF8956), and masking there would zero its own GDT and IDT.
                end else if (lane_wdata[7]) begin
                  // A mode word clears port C: docs/probes/KIT13-XE10-PECHO.TXT:56 `X PECHO M37 c0=B8 c1=00 c2=B8`.
                  system_port_c <= 8'h00;
                end
                hit[HX_053D]: begin
                  rom_gate_ide <= lane_wdata[4];
                  bios_ram_gate <= lane_wdata[1];
                end
                hit[HX_063C]: d8_bank_q <= lane_wdata[1:0];
                hit[HX_00F0]: begin
                  // Any write resets the CPU, not the machine, and masks A20 (NP2kai io/cpuio.c cpuio_of0).
                  cpu_reset_req <= 1'b1;
                  a20_enable <= 1'b0;
                end
                hit[HX_00F2]: a20_enable <= 1'b1;
                hit[HX_00F4]: ;
                // NP2kai cpuio_of6 and MAME pc9801.cpp a20_ctrl_w: 0x02 opens, 0x03 masks.
                hit[HX_00F6]: if (lane_wdata[7:1] == 7'h01) a20_enable <= ~lane_wdata[0];
                hit[HX_0EE0]: begin
                  post_code <= lane_wdata;
                  post_write <= 1'b1;
                end
                hit[HX_0090], hit[HX_0092], hit[HX_0094],
                hit[HX_00C8], hit[HX_00CA], hit[HX_00CC], hit[HX_04BE],
                hit[HX_00BE], hit[HX_00BF]: ;
                hit[HX_043B]: sys16m_en_q <= ~lane_wdata[2];
                // QEMU acts only on 0x80 and 0x81 (pc98-mem.c:791 `switch (data)`).
                hit[HX_1E8E]: ide_ram_gate <= lane_wdata[0];
                hit[HX_09A0]: begin
                  gdc_ff2 <= lane_wdata;
                  gdc_ff2_written <= 1'b1;
                end
                hit[HX_09A8]: begin
                  gdc_9a8_31k <= lane_wdata[0];
                  gdc_9a8_b1  <= lane_wdata[1];
                end
                hit[HX_005F]: ;
                hit[HX_98D7], hit[HX_09AE],
                // pc9821_mouse takes these writes.
                hit[HX_7FD9], hit[HX_7FDB], hit[HX_7FDD], hit[HX_7FDF],
                hit[HX_BFDB]: ;
                hit[HX_0040], hit[HX_0044]: ;
                // Accepted and not modelled: the firmware writes 0xA7 (BANK4@0xFC103, 0xFC2F7, 0xFC2FB), and
                // 0x0E0F (BANK4@0xFCB81-0xFCB9E, BANK2@0x0005) and the accelerator's 0xFAA-0xFAC
                // (BANK4@0xFD27B, 0xFD28F, 0xFD3AE, 0xFD3C6, 0xFD3E4).
                hit[HX_00A7],
                hit[HX_0E00], hit[HX_0E02], hit[HX_0E0F],
                // pc9821_dmac takes these.
                hit[HX_0E05], hit[HX_0E07], hit[HX_0E09], hit[HX_0E0B],
                hit[HX_0FAA], hit[HX_0FAB], hit[HX_0FAC]: ;
                hit[HX_9894], hit[HX_9892]: ;
                // Written only with the EGC on, and the mask only while 0x4A2 bits 13-14 are 0 (NP2kai egc_o4a0).
                hit[HX_04A0]: if (egc_gate) egc_access[7:0]   <= lane_wdata;
                hit[HX_04A1]: if (egc_gate) egc_access[15:8]  <= lane_wdata;
                hit[HX_04A2]: if (egc_gate) egc_fgbg[7:0]     <= lane_wdata;
                hit[HX_04A3]: if (egc_gate) egc_fgbg[15:8]    <= lane_wdata;
                hit[HX_04A4]: if (egc_gate) egc_ope[7:0]      <= lane_wdata;
                hit[HX_04A5]: if (egc_gate) egc_ope[15:8]     <= lane_wdata;
                hit[HX_04A6]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))
                  egc_fg[7:0]   <= lane_wdata;
                hit[HX_04A7]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))
                  egc_fg[15:8]  <= lane_wdata;
                hit[HX_04A8]: if (egc_gate && (egc_fgbg[14:13] == 2'b00))
                  egc_mask[7:0]  <= lane_wdata;
                hit[HX_04A9]: if (egc_gate && (egc_fgbg[14:13] == 2'b00))
                  egc_mask[15:8] <= lane_wdata;
                hit[HX_04AA]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))
                  egc_bg[7:0]   <= lane_wdata;
                hit[HX_04AB]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))
                  egc_bg[15:8]  <= lane_wdata;
                // Mid-run, only a 0x4AE write re-arms the shifter; 0x4AC, 0x4AD and 0x4AF do not, and a new
                // shift takes effect (docs/probes/KIT15-XE10-SHRA2.TXT:49 `cfg=W4AC5 c16=1 p0=000141270AD7935E`,
                // :51 `cfg=W4AE c16=1 p0=000141270405C9AF`, :57 `cfg=W4AF c16=1 p0=00014127856BC9AF`).
                hit[HX_04AC]: if (egc_gate) egc_sft[7:0]  <= lane_wdata;
                hit[HX_04AD]: if (egc_gate) egc_sft[15:8] <= lane_wdata;
                // A word write sets all sixteen length bits before the arm (NP2kai io/iocore.c:721
                // `if ((port & 0xfff1) == 0x04a0) {`, io/egc.c:184 `egc.leng = value;`, :185 `egcshift();`).
                hit[HX_04AE]: if (egc_gate) begin
                  egc_leng[7:0] <= lane_wdata;
                  egc_shift_we  <= !pending_be[3];
                  egc_arm_wait  <= pending_be[3];
                end
                hit[HX_04AF]: if (egc_gate) begin
                  egc_leng[15:8] <= lane_wdata;
                  egc_shift_we   <= egc_arm_wait;
                  egc_arm_wait   <= 1'b0;
                end
                hit[HX_18F0]: unk_ptr <= 6'd0;
                hit[HX_18F2], hit[HX_18F3]: ;
                hit[HX_0530]: msw_addr <= lane_wdata;
                hit[HX_0531]: ;
                hit[HX_0610]: itf_stage  <= lane_wdata;
                hit[HX_0436], hit[HX_0439], hit[HX_063F]: ;
                hit[HX_0461]: begin
                  win0_sel       <= next_win0;
                  win0_sel_moved <= (next_win0 != 8'h08);
                end
                hit[HX_0463], hit[HX_0149], hit[HX_006C]: ;
                hit[HX_0411]: begin
                  mbcfg_idx <= lane_wdata;
                  mbcfg_ph  <= 2'd0;
                end
                hit[HX_0B00]: cbctl_idx[7:0]  <= lane_wdata;
                hit[HX_0B01]: cbctl_idx[15:8] <= lane_wdata;
                hit[HX_0413], hit[HX_045F], hit[HX_0B02]: ;
                hit[HX_A460]: if (!sound_spb) {a460_b1, sound_extend} <= lane_wdata[1:0];
                hit[HX_0534]: if (lane_wdata[0]) begin
                  cpu_reset_req   <= 1'b1;
                  a20_enable      <= 1'b0;
                  top_bank        <= BANK_ITF;
                  rom_gate_ide    <= 1'b1;
                  bios_ram_gate   <= 1'b0;
                  ide_ram_gate    <= 1'b0;
                  d8_bank_q       <= 2'b00;
                  scratch_dirty[11] <= 1'b0;
                  win0_sel        <= 8'h08;
                  win0_sel_moved  <= 1'b0;
                  scratch_dirty[6]  <= 1'b0;
                  top_shadow_en   <= 1'b0;
                  soft_reboot <= 1'b1;
                end
                // Dropped: the ITF writes a complement here and expects to read the strap
                // (BANK4@0x46AB/0x47D7/0x4AE9, then 0x46D2).
                hit[HX_0031]: ;
                default: begin
                  if (sdip_ctrl_port) begin
                    sdip_ctrl <= lane_wdata;
                  end
                end
              endcase
              if (scratch_we && (scratch_wslot < 4'd12))
                scratch_dirty[scratch_wslot] <= 1'b1;
            end else begin
              read_data[{lane, 3'b000} +: 8] <= lane_rdata;
              // A 0x11 read also clears the DMA status's low nibble (NP2kai io/dmac.c:293 `dmac.stat &= 0xf0`).
              if (hit[HX_0413] && (mbcfg_idx == 8'h00)) mbcfg_ph <= mbcfg_ph + 2'd1;
            end
            state <= flush_required ? S_FLUSH :
                     (last_lane ? S_REPLY : S_BYTE);
          end
        end

        S_DEVWAIT: begin
          if (!device_rd_hold) begin
            read_data[{lane, 3'b000} +: 8] <= lane_rdata;
            pending_be <= pending_be & ~lane_mask;
            state <= last_lane ? S_REPLY : S_BYTE;
          end
        end

        S_FLUSH: if (flush_done)
          state <= (pending_be == 4'd0) ? S_REPLY : S_BYTE;

        S_REPLY: begin
          cpu_ready <= 1'b1;
          cpu_resp_valid <= !request_write;
          state <= S_HOLD;
        end

        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase

      if (triple_fault_reset) begin
        cpu_reset_req <= 1'b1;
        a20_enable    <= 1'b0;
      end
    end
  end

  // The machine posts `out 0x5f`: back-to-back writes take 1744 ns however much work sits between them, up to 340 ns
  // (docs/probes/XE10T-XE10.TXT /IO W8_005F, `SWEEP W8_005F period 1751.6 ns ... KNEE-NOT-FOUND`). The BIOS times the
  // timer interrupt with it: its poll must outlast one 2.4576 MHz terminal count (BANK4@0x487).
  wire        post_5f_load = (state == S_BYTE) && request_write && hit[HX_005F];
  always @(posedge clk) begin
    if (reset)              post_5f <= '0;
    else if (post_5f_load)  post_5f <= POST_W'(IO_POST_5F - 12'd2);
    else if (post_5f != 0)  post_5f <= post_5f - 1'b1;
  end

`ifdef VERILATOR
  reg hold_q;
  reg win0_reset_seen;
  always @(posedge clk) if (reset) win0_reset_seen <= 1'b1;
  reg req_live;
  always @(posedge clk) begin
    if (reset) begin
      hold_q   <= 1'b0;
      req_live <= 1'b0;
    end else begin
      if (ems_state == 2'd3)
        $fatal(1, "pc9821_iobus: ems_state 3 (the register holds 0, 1 or 2)");
      if (top_bank > 4'd9)
        $fatal(1, "pc9821_iobus: top_bank %0d above 9", top_bank);
      if (cpu_valid && (|cpu_addr[31:16]))
        $fatal(1, "pc9821_iobus: I/O address %08x above 0xFFFF", cpu_addr);
      if (win0_reset_seen && (win0_sel_moved != (win0_sel != 8'h08)))
        $error("pc9821_iobus: win0_sel_moved=%b disagrees with win0_sel=%02x", win0_sel_moved, win0_sel);
      if (artic_freeze && artic_tick && artic_pend)
        $error("pc9821_iobus: a second ARTIC tick inside one 0x5C-0x5F access - the deferral holds one");
      if ((state == S_REPLY) && egc_arm_wait)
        $error("pc9821_iobus: a 0x4AE arm waited for a 0x4AF lane that never came - the arm is lost (R7)");
      if ((state == S_HOLD) && hold_q)
        $error("pc9821_iobus: S_HOLD lasted more than one cycle - the bubble must not observe cpu_valid (R6)");
      if ((state == S_IDLE) && cpu_valid && req_live)
        $error("pc9821_iobus: cpu_valid was never released between two I/O accesses - the CPU's accept gap is what the unconditional S_HOLD bubble rests on (R6/R8)");
      hold_q <= (state == S_HOLD);
      if (!cpu_valid)         req_live <= 1'b0;
      else if (state == S_IDLE) req_live <= 1'b1;
    end
  end
`endif

  wire        lane_idle_acc = (state == S_IDLE) && cpu_valid;
  wire        lane_advance  = ((state == S_BYTE) &&
                               !(device_port && !request_write && !flush_required && device_rd_wait) &&
                               !lane_wr_wait)
                           || ((state == S_DEVWAIT) && !device_rd_hold);
  wire [3:0]  pending_be_nx = reset         ? 4'd0 :
                              lane_idle_acc ? (access_be_walk & ~term_tail) :
                              lane_advance  ? (pending_be & ~lane_mask) : pending_be;
  wire [15:2] base_port_nx  = reset         ? 14'd0 :
                              lane_idle_acc ? cpu_addr[15:2] : base_addr[15:2];
  wire [1:0]  lane_nx       = first_lane(pending_be_nx);
  wire [15:0] port_addr_nx  = {base_port_nx, lane_nx};
  always @(posedge clk) lane <= lane_nx;

  // Unified M10K read-address decode from registered base_addr/pending_be (off cpu_addr, #39).
  wire [3:0]  mem_be_nx   = lane_advance ? (pending_be & ~lane_mask) : pending_be;
  wire [1:0]  mem_lane_nx = first_lane(mem_be_nx);
  wire [15:0] mem_port_nx = {base_addr[15:2], mem_lane_nx};
  wire        sdip_data_port_nx = (mem_port_nx[7:0] == 8'h1E) &&
                                  (mem_port_nx[15:8] >= 8'h84) &&
                                  (mem_port_nx[15:8] <= 8'h8F);
  wire [4:0]  sdip_bank_index_nx = sdip_ctrl[6] ? ({1'b0, mem_port_nx[11:8] - 4'h4} + 5'd12)
                                                : {1'b0, mem_port_nx[11:8] - 4'h4};
  wire [5:0]  unk_ptr_nx = ((state == S_BYTE) && unk_port && !lane_wr_wait)
                           ? (unk_ptr + 6'd1)
                           : ((state == S_BYTE) && request_write && !lane_wr_wait && hit[HX_18F0])
                             ? 6'd0 : unk_ptr;
  reg  [9:0]  mem_raddr;
  reg         mem_rd_use_nx;
  always @* begin
    mem_rd_use_nx = 1'b1;
    if (sdip_data_port_nx) begin
      mem_raddr = {5'b00000, sdip_bank_index_nx};
    end else case (mem_port_nx)
      16'h0531: mem_raddr = {5'b00001, msw_cell};
      16'h18F2,
      16'h18F3: mem_raddr = {4'b0001, unk_ptr_nx};
      // Live scratch vs reset ROM bank (0x080 vs 0x0C0)
      16'h0040: mem_raddr = scratch_dirty[0]  ? 10'h080 : 10'h0C0;
      16'h0044: mem_raddr = scratch_dirty[1]  ? 10'h081 : 10'h0C1;
      16'h006C: mem_raddr = scratch_dirty[2]  ? 10'h082 : 10'h0C2;
      16'h0149: mem_raddr = scratch_dirty[3]  ? 10'h083 : 10'h0C3;
      16'h0436: mem_raddr = scratch_dirty[4]  ? 10'h084 : 10'h0C4;
      16'h0439: mem_raddr = scratch_dirty[5]  ? 10'h085 : 10'h0C5;
      16'h0463: mem_raddr = scratch_dirty[6]  ? 10'h086 : 10'h0C6;
      16'h063F: mem_raddr = scratch_dirty[7]  ? 10'h087 : 10'h0C7;
      16'h9892: mem_raddr = scratch_dirty[8]  ? 10'h088 : 10'h0C8;
      16'h9894: mem_raddr = scratch_dirty[9]  ? 10'h089 : 10'h0C9;
      16'h00F4: mem_raddr = scratch_dirty[10] ? 10'h08A : 10'h0CA;
      16'h063C: mem_raddr = scratch_dirty[11] ? 10'h08B : 10'h0CB;
      16'h18F0,
      16'h18F1: mem_raddr = 10'h08C;
      // Constant-readback ports (0x0A0..0x0AB)
      16'h0032: mem_raddr = 10'h0A0;
      16'h0042: mem_raddr = 10'h0A1;
      16'h00F6: mem_raddr = 10'h0A2;
      16'h0134: mem_raddr = 10'h0A3;
      16'h0434: mem_raddr = 10'h0A4;
      16'h043F: mem_raddr = 10'h0A5;
      16'h045F: mem_raddr = 10'h0A6;
      16'h0534: mem_raddr = 10'h0A7;
      16'h053E: mem_raddr = 10'h0A8;
      16'h063D: mem_raddr = 10'h0A9;
      16'h063E: mem_raddr = 10'h0AA;
      16'h98D7: mem_raddr = 10'h0AB;
      // ROM tables (0x100..0x2FF)
      16'h0413: mem_raddr = {2'b01, mbcfg_idx};
      16'h0B02: mem_raddr = (cbctl_idx[15:8] == 8'h00) ? {2'b10, cbctl_idx[7:0]} : 10'h1FF;
      default: begin
        mem_raddr     = 10'h000;
        mem_rd_use_nx = 1'b0;
      end
    endcase
  end

  always @(posedge clk) begin
    if (mem_we) iobus_mem[mem_waddr] <= mem_wdata;
    iobus_mem_q  <= iobus_mem[mem_raddr];
    mem_rd_use_q <= mem_rd_use_nx;
  end

  wire dev_bus_cs;
  wire pic_master_nx, pic_slave_nx, pit_nx, interrupt_nx, cal_nx, kbd_nx, ata_nx, opna_nx,
       pcm_nx, gameport_nx, mpu_nx, sdph_nx, dev_bus_nx, gdc_nx;
  pc9821_device_select #(.MPU_EN(MPU_EN), .SDRAM_PHASE_DYN(SDRAM_PHASE_DYN),
                         .GAMEPORT_118(GAMEPORT_118)) u_device_select (
                             .addr(port_addr_nx), .spb(sound_spb),
                             .pic_master_cs(pic_master_nx), .pic_slave_cs(pic_slave_nx), .pit_cs(pit_nx),
                             .interrupt_cs(interrupt_nx), .cal_cs(cal_nx), .kbd_cs(kbd_nx),
                             .ata_cs(ata_nx), .opna_cs(opna_nx), .pcm_cs(pcm_nx), .gameport_cs(gameport_nx),
                             .mpu_cs(mpu_nx), .sdph_cs(sdph_nx), .dev_bus_cs(dev_bus_nx), .gdc_cs(gdc_nx)
                         );
  reg [13:0] sel_q;
  always @(posedge clk)
    sel_q <= {pic_master_nx, pic_slave_nx, pit_nx, interrupt_nx, cal_nx, kbd_nx, ata_nx,
              opna_nx, pcm_nx, gameport_nx, mpu_nx, sdph_nx, dev_bus_nx, gdc_nx};
  assign {pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs, ata_cs,
          opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, dev_bus_cs, gdc_cs} = sel_q;

  // Declared SYS_CLOCK_HZ range. Floor: ceil(255 ns x clk) must cover the hold's 1 + 2 + IO_XE10_CPU_CYC + 2
  // cycles (the 0x0FAA class, docs/probes/XE10T-XE10.TXT). Ceiling: the SDRAM timing table is characterised to 133 MHz.
  localparam [31:0] SYS_CLOCK_MIN_HZ = 32'd47_058_824;
  localparam [31:0] SYS_CLOCK_MAX_HZ = 32'd133_000_000;
  // synthesis translate_off
  initial if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ || SYS_CLOCK_HZ > SYS_CLOCK_MAX_HZ)
    $fatal(1, "pc9821_iobus: SYS_CLOCK_HZ %0d outside %0d..%0d", SYS_CLOCK_HZ, SYS_CLOCK_MIN_HZ, SYS_CLOCK_MAX_HZ);
  // synthesis translate_on

endmodule

`default_nettype wire
