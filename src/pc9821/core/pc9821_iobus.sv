
`default_nettype none

module pc9821_iobus #(
    // Writes are ENABLED because the authentic ITF writes both banks back and read-back verifies
    // them before it draws anything (BANK4 0x44E/0x47A/0x7E9).
    parameter SDIP_WRITES_ENABLED = 1,
    parameter [31:0] SYS_CLOCK_HZ = 32'd50_000_000,
    parameter MPU_EN = 1'b0,
    parameter SDRAM_PHASE_DYN = 1'b0,
    parameter GAMEPORT_118 = 1'b0,
    // The machine answers open bus 0xFF there (docs/probes/PORTS.TXT `0EE0=FF`), so 0, the default,
    // does too; 1 is an instrument build whose guest can read the platform status byte.
    parameter DBG_STATUS_PORT = 1'b0
) (
    input wire clk,
    input wire reset,

    input wire [3:0] bios_set,

    // The machine's ITF reads 0xF0 bits 5/6 as the two IDE connectors' drive-present lines - bit 5
    // = unit 0, bit 6 = unit 2, active low - and builds from them the IDE drive bitmap
    // (BANK4@0x19DF-0x19F2), the D8000 IDE-ROM gate (BANK4@0x0207), the 0x435/0xB00 chipset set-up
    // (BANK4@0x1BCB, @0x1E43) and the 0x457 work byte (BANK4@0x1B6C-0x1B8F; NP2kai bios.c:322's
    // 0x457 formula keys the same two units).
    input wire       ide_unit0_present,
    input wire       ide_unit2_present,

    // On the machine this is port 0x31 bit 7 - the "DIP switch 2" strap, which reads 0xF3 with bit
    // 7 SET - and it is the whole software-visible GDC clock: the main BIOS copies that bit into
    // work-area 0x54D bit 5 (BIOS.ROM@0xFD93C-0xFD945) and the display-mode helper derives 0x54D
    // bit 2 from it (BIOS.ROM@0xF65AF-0xF65DF), which is the bit the games read
    // (rec98/th01/hardware/scrollup.cpp:22-27; TH03's own 5 MHz refusal, th03/op_01.cpp:836-847).
    input wire gdc_clock_5m,
    // THE MEMORY-SWITCH INIT SWITCH, port 0x31 bit 4 (MAME pc9801.cpp DSW2 SW2:5 "Memory Switch
    // Init": 0 = hold the memory-switch contents, 1 = initialise them with the system default;
    // NP2kai's default DIP 2 byte 0xE3 has it clear, pccore.c:135 `{0x3e, 0xe3, 0x7b}`; the
    // measured Xe10 reads 0xF3, bit 4 SET).
    input wire msw_hold,
    // The BIOS reads it at POST and passes it to its own CRT-mode call: BANK7@0x5952-0x5968 `mov
    // ah,0x4 / in al,0x31 / test al,0x4 / ... test al,0x8 / jz / or ah,0x1 / mov al,ah / mov ah,0xa
    // / int 0x18`, i.e. INT 18h AH=0Ah with AL bit 0 = 20 lines, as NP2kai bios/bios.c bios_screeninit
    // (`al += (pccore.dipsw[1] & 0x08) >> 3;`).
    input wire text_lines_20,
    input wire [1:0] floppy_mode,

    // 1 = "Xe10"  the machine's measured per-class, per-direction access times (docs/probes/XE10T-XE10.TXT
    // /IO), less the core CPU's own share of an I/O instruction (IO_XE10_CPU_CYC), so an
    // `in`/`out` takes the machine's time.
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
    input  wire       cfg_seed_en,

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
    // The machine has THREE measured states, not a page field 0x20 = the identity decode, i.e. the
    // ordinary VRAM planes; this is what the BIOS's own mode-set stub writes (BANK7@0xD2A writes
    // 0x20|strap) and the ITF writes back after its test (BANK4@0xF834D), so it must leave
    // 0xB0000-0xBFFFF as GVRAM or every mode set breaks the planes; 0x22 = the 64 KiB memory window
    // - the ITF's pass path fills and verifies all 0x4000 dwords of it at ES=0xB000
    // (BANK4@0xF82C7-0xF8317), so it is RAM; any other 0x2x (measured 0x24, and 0x21 does not share
    // 0x20's store) = unmapped - but only FROM THE PAGE: written from the identity, 0x24 leaves the
    // planes (docs/probes/DMAROUTE-XE10.TXT cases E1/E2, below). ems_state encodes exactly that: 0
    // = identity/VRAM, 1 = the RAM page, 2 = unmapped.
    output reg [1:0] ems_state,
    // On the real card that bit, not a strap, is what makes the 0x18C/0x18E bank answer (NP2kai
    // cbus/pcm86io.c fmboard_extenable; cbus/board86.c returns 0xFF until it is set).
    output reg sound_extend,
    // The Speak Board is fitted instead of the -86: 0xA460 is not decoded (NP2kai
    // cbus/boardspb.c attaches no 0xA460 handler; io/iocore.c definp8 `return(0xff);`).
    input wire sound_spb,
    // It is a MUTE, not an enable: SET silences the speaker, CLEAR lets the PIT's channel-1 square
    // wave through (NP2kai sound/beepc.c ANDs the PIT output with this bit). The firmware has the
    // same polarity -- the ITF unmutes before stage 0x1F and re-mutes after (BANK4@0x37F clears bit
    // 3, BANK4@0x3CB sets it).
    output wire       beep_mute,
    // NP2kai models the same register: io/dipsw.c:44-57 takes (value >> 2) & 3 from a 0x871E write
    // into BEEP_VOL, io/dipsw.c:97-103 reads it back, sound/beepg.c scales the beeper by it
    // (linear, 0 = mute).
    output wire [1:0] beep_vol,
    output wire       fdc_irq,
    // NP2kai fdc_intwait does exactly this (io/fdc.c:43-56: pic_setirq(0x0b) for chgreg & 1,
    // pic_setirq(0x0a) otherwise), and pc9821_system lands it on slave_irq[2], the 1'b0 that
    // reserved IRQ10.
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
    // 0x08 is the identity, 0x0E points at 0xE0000-0xFFFFF, 0x0C at 0xC0000-0xDFFFF
    // (BANK4@0x01D3/0x0201/0x0265).
    output reg [7:0] win0_sel,
    output reg       win0_sel_moved,
    // The Xe10 holds the same state at the DOS prompt (docs/probes/KIT2-XE10-RISKY-43B.TXT:3
    // `ASFOUND 043B=FB`, and its as-found row :5 reads F80000 as open bus and FA0000 as the 0A0000
    // mirror).
    output wire sys16m_en,
    output wire ide_rom_enable,
    // 0x063C bits 1-0, the 0xD8000 window's ROM bank select (docs/probes/D8BANK-XE10.TXT):
    // pc9821_memory_map serves the select-1/3 banks; 0 and 2 are the IDE option ROM.
    output wire [1:0] d8_bank,
    // The IDE option ROM's private 8 KiB work RAM at 0xDA000-0xDBFFF is behind this visibility gate
    // (port 0x1E8E bit 0, latched below): with it clear the machine reads 0xFF at the window and
    // drops its stores (docs/probes/ SHADOWW.TXT:226-231 - the marker read-back FFFF under 0x80,
    // 5AA5 under 0x81), so pc9821_memory_map routes the gated state to the absent-area responder.
    output reg ide_ram_gate,
    // The ITF writes 0x80 here before it stores its candidate-drive bitmap (BANK4@0x1CD/0x19CE) and
    // the option ROM reads that store back later, so the enable makes the memory map serve the
    // window's shadow instead of the pristine pack (pc9821_memory_map).
    output reg        top_shadow_en,
    // 0x053D bit 1: the writable BIOS RAM copy (QEMU bios_ram_gate). The ITF sets it before it
    // builds the shadow (BANK4@0xF825B/0xFA508), and with it clear the machine shows ROM and
    // discards stores, so the memory map uses it to gate firmware-window writes.
    output reg bios_ram_gate,
    output reg a20_enable,
    output reg cpu_reset_req,
    output reg [15:0] unmapped_writes,
    output reg [15:0] unmapped_reads,
    output reg [15:0] last_unmapped_port,
    output reg  [7:0] post_code,
    output reg        post_write,
    output reg        soft_reboot,

    // Every real sequence satisfies both -- master.lib EGC_ON writes `out 6Ah,07h / out 6Ah,05h /
    // out 7Ch,80h / out 6Ah,06h`, and the main BIOS's own enable (BANK7@0x0B08) is the same shape
    // -- so the register file is write-only while the EGC is off.
    input wire        egc_gate,

    // This module owns the port and the ff2 index latch; the bits the query table reads live with
    // the GDC registers (NP2kai gdc_i9a0, io/gdc.c:969-1030).
    input wire [10:0] gdc_ff2_state,

    // Byte ports write the low byte at the even address and the high byte at the odd one, which is
    // exactly NP2kai's egc_o4a0 (NP2kai/io/egc.c:24-95).
    output reg [15:0] egc_access,
    output reg [15:0] egc_fgbg,
    output reg [15:0] egc_ope,
    output reg [15:0] egc_fg,
    output reg [15:0] egc_mask,
    output reg [15:0] egc_bg,
    output reg [15:0] egc_sft,
    output reg [15:0] egc_leng,
    // Those two registers re-arm the shifter (NP2kai egcshift(), io/egc.c:78-95), which is the only
    // thing in the register file with a side effect.
    output reg        egc_shift_we,

    output wire [3:0] dbg_gate,

    // The ITF writes 0x1A, 0x1B, 0x1C, 0x1D ... in order as it works through POST, so the value
    // names the test it is in: 0x1D is the EMS check at BANK4@0xF8290.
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

  // Every value is the `net_ns` column of the Xe10's XE10T /IO section (docs/probes/XE10T-XE10.TXT,
  // decoded by tools/hwprobe/xe10t/xe10t_decode.py), ceil-converted from SYS_CLOCK_HZ.
  localparam [15:0] IO_NS_SLOW_R  = 16'((SYS_CLOCK_HZ * 64'd792  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_SLOW_W  = 16'((SYS_CLOCK_HZ * 64'd823  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGC_R   = 16'((SYS_CLOCK_HZ * 64'd350  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAST_W  = 16'((SYS_CLOCK_HZ * 64'd318  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC1    = 16'((SYS_CLOCK_HZ * 64'd414  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC2    = 16'((SYS_CLOCK_HZ * 64'd639  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGCF_HI = 16'((SYS_CLOCK_HZ * 64'd5990 + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_9A0     = 16'((SYS_CLOCK_HZ * 64'd353  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAA     = 16'((SYS_CLOCK_HZ * 64'd255  + 64'd999_999_999) / 64'd1_000_000_000);

  // The core's own clk_sys outside the bus for `in al,dx`: docs/probes/core/KIT2-CORE-SPEED.TXT at 90 MHz
  // (tools/hwprobe/speed/speed_decode.py: `IN02 188.90 ns/op`) = 12 clk_sys, less the Fast access IO_MIN_HOLD = 4.
  localparam [15:0] IO_XE10_CPU_CYC = 16'd8;
  localparam [15:0] IO_XE10_ODD_OVL = 16'((SYS_CLOCK_HZ * 64'd127) / 64'd1_000_000_000);

  function automatic [15:0] io_access_cycles(input [15:0] portnum, input wr, input xe10);
    begin
      if (!xe10) begin
        // 0x5F has no arm: its read is the default class here (the machine reads it at its default
        // read class, 788.4 ns net: docs/probes/XE10T-XE10.TXT /IO R8_005F, against 788.4-791.5 for
        // the other default ports), and its write is the floor too because the write is POSTED -
        // the bus stays busy behind it for IO_POST_5F (the posted-write block below the FSM), which
        // is what the BIOS POST's timer-interrupt test (BANK4@0x487) needs: it polls with `out
        // 0x5f` and the poll window must outlast a 2.4576 MHz terminal count or it prints TIMER
        // INTERRUPT ERROR (the 600 ns anchor was ~7 us, the terminal count ~10.6 us); back-to-back
        // `out 0x5f` still cost IO_POST_5F each.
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
          16'h00A3, 16'h00A4,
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
  reg [1:0]  hold_skip;
  reg [11:0] hold_cls [0:3];
  localparam [11:0] IO_POST_5F = 12'((SYS_CLOCK_HZ * 64'd1744 + 64'd999_999_999) / 64'd1_000_000_000);
  reg [11:0] post_5f;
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
  // 0x063C: a byte latch the machine reads back, whose bits 1-0 bank the 0xD8000 window
  // (docs/probes/D8BANK-XE10.TXT; NP2kai io/pcidev.c pci_o063c/pci_i063c latch the whole byte).
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] pci_d8_select;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [7:0] system_port_c;

  // ---- the read-back devices ---- 0x09A0's ff2 query index (NP2kai gdc.ff2, written by gdc_o9a0)
  // and its "nothing written yet" state: the machine answers 0x01 there (probes/R10.TXT `09A0=01`,
  // eleven snapshots, and PORTS.TXT), which is the one capture the power-up INDEX cannot
  // reconstruct - NP2kai's zeroed ff2 would answer 0xFF (its case 0x00), so the arm answers the
  // measured byte until the first write and the NP2kai table from then on.
  reg [7:0] gdc_ff2;
  reg       gdc_ff2_written;
  // 0x09A8: the 24/31 kHz select beside it, a LATCH (docs/probes/RDBACK.TXT `port=09A8 before=00
  // wrote=01 after=01 back=00`).
  reg       gdc_9a8_31k;
  reg       gdc_9a8_b1;
  assign crt31k = gdc_9a8_31k;

  // The printer port trio (NP2kai io/printif.c): 0x40 echoes lastData (the last byte written) and
  // 0x44 the i44Data strobe latch, so a read-modify-write round-trips (prt_i40/prt_i44,
  // printif.c:78-111).
  reg [7:0] prt_last_data;
  reg [7:0] prt_i44_data;
  reg [3:0] prt_select_count;
  reg       prt_select_busy;

  assign beep_mute = system_port_c[3];

  // A non-PCI PC-98 has no $PCI BIOS for 0x063C to select (QEMU's own mem_dwin_write carries a
  // "TODO: IDE BIOS/PCI/PnP ROM content banking at 0xd8000"), and the authentic main BIOS
  // preselects this window with 0x063C = (read & 0xFC) | 3 immediately before `call far D800:000C`
  // (BANK6 offset 0x567C-0x5698), so requiring the low two bits to be 01 hides the option ROM
  // exactly when the disk path needs it.
  assign ide_rom_enable = rom_gate_ide;
  assign dbg_gate = {ide_rom_enable, rom_gate_ide, pci_d8_select[1:0]};
  assign d8_bank = pci_d8_select[1:0];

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
  // THE WORD-READ TERMINATION: what a 16-bit IN at an 8-bit port answers on the Xe10
  // (docs/probes/XE10T-XE10-AUDIT.TXT, the `X AUDIT W<port>` rows: b0/b1 the two byte reads P and
  // P+1, w1/w2 `in ax,P` with EAX preloaded A55AC33C, d `in eax,P`).
  localparam [1:0] TERM_NONE  = 2'd0,
                   TERM_PLUS  = 2'd1,
                   TERM_MINUS = 2'd2;
  /* verilator lint_off UNUSEDSIGNAL */  // the class reads only bits 11:10 and 7:0 of the port, NP2kai's own decode
  function automatic [1:0] xe10_term_class(input [15:0] p);
  /* verilator lint_on UNUSEDSIGNAL */
    begin
      xe10_term_class = TERM_NONE;
      if (p[11:10] == 2'b00) begin
        case (p[7:0])
          8'h30, 8'h32, 8'h34, 8'h36,
          8'h40, 8'h42, 8'h44, 8'h46,
          8'h7C:                                 xe10_term_class = TERM_PLUS;
          8'h20, 8'h22, 8'h26,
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
  integer    xl;
  wire [1:0] term_skip_n = {1'b0, term_tail[1]} + {1'b0, term_tail[3]};
  localparam [3:0] BANK_ITF = 4'd8;
  localparam [3:0] BANK_BIOS_TOP = 4'd9;

  wire [7:0] lane_wdata = write_data[{lane, 3'b000} +: 8];
  wire [3:0] lane_mask = 4'b0001 << lane;
  wire last_lane = (pending_be & ~lane_mask) == 4'd0;
  wire next_ide_from_gate = lane_wdata[4];
  // 0x053D bit 1 is the writable-BIOS-copy gate, and it decides whether the firmware windows read
  // RAM or ROM (QEMU mem_apply_top_bank enables its f8000_ram/e8000_ram aliases on this bit).
  wire next_bios_from_gate = lane_wdata[1];
  wire [3:0] next_bank_043d =
      (lane_wdata == 8'h02 || lane_wdata == 8'h12) ? BANK_BIOS_TOP :
      (lane_wdata == 8'h00 || lane_wdata == 8'h10 ||
       lane_wdata == 8'h18) ? BANK_ITF : top_bank;
  // A 0x043F bank select moves the window only while 0x043D holds the ITF state: with 0x043D = 0x02
  // latched (top_bank == BANK_BIOS_TOP) the machine keeps the BIOS top and its shadow mapped
  // (docs/probes/SHADOWW.TXT st06 `043D=02 043F=E8 ... F8000:0000=A1 F8E8F/90=00/04`, the 0x043D
  // write first and the 0x043F write second, probe2.s sh_st_loop), while under 0x043D = 0x00 the
  // same select does move it (st04/st05).
  wire [3:0] next_bank_043f =
      (lane_wdata[7:4] == 4'hE && top_bank != BANK_BIOS_TOP) ? {1'b0, lane_wdata[3:1]} :
                                                              top_bank;
  // From the page: docs/probes/EMS.TXT `B0000 under 20/22/24: 1111 2222 FFFF` (probe2 sec_ems
  // writes 0x20, 0x22, 0x24 in that order, a marker under each, and reads back 0x24's own 0x4444 as
  // FFFF while 0x20/0x22 keep theirs).
  wire [1:0] next_ems_state =
      (lane_wdata[7:4] == 4'h2) ? ((lane_wdata[3:0] == 4'h0) ? 2'd0 :
                                   (lane_wdata[3:0] == 4'h2) ? 2'd1 :
                                   (ems_state == 2'd0)       ? 2'd0 : 2'd2) :
                                   ems_state;
  wire next_top_shadow_en = (lane_wdata[7:4] == 4'h8) ? 1'b1 : top_shadow_en;
  // QEMU drops the same bit before its alias offset (pc98-mem.c:295,708); the machine drops it from
  // the *page* but reads it back set -- see the read arms.
  wire [7:0] next_win0 = lane_wdata & 8'hFE;
  wire next_sys16m_en = ~lane_wdata[2];

  wire fw_map_change = ((hit[HX_043D]) && (next_bank_043d != top_bank)) ||
                       ((hit[HX_043F]) && (next_bank_043f != top_bank)) ||
                       ((hit[HX_043F]) && (next_top_shadow_en != top_shadow_en));
  wire ems_map_change = (hit[HX_043F]) && (next_ems_state != ems_state);
  // 0x063C's bits 1-0 swap the ROM under 0xD8000-0xDBFFF (selects 0/2 the IDE option ROM, 1 BANK0
  // 0x0000-0x3FFF, 3 BANK0 0x4000-0x7FFF: docs/probes/D8BANK-XE10.TXT), and the L1 I$ caches that
  // window's code.
  wire [1:0] d8_view_now  = pci_d8_select[0] ? pci_d8_select[1:0] : 2'b00;
  wire [1:0] d8_view_next = lane_wdata[0] ? lane_wdata[1:0] : 2'b00;
  wire d8_map_change = (hit[HX_063C]) && (d8_view_next != d8_view_now);
  wire mapping_flush_required = request_write &&
      (fw_map_change || ems_map_change || d8_map_change ||
       (hit[HX_0461]) && (win0_sel != next_win0) ||
       (hit[HX_043B]) && (sys16m_en != next_sys16m_en) ||
       ((hit[HX_053D]) &&
        ((ide_rom_enable != next_ide_from_gate) ||
         (bios_ram_gate  != next_bios_from_gate))));

  // The firmware writes it immediately before every `mov cr0` (BANK7 offset 0x5F83; BANK4
  // 0x6020/0x6044, which also bracket a CR0.CD|NW change) and before its RAM checks (BANK4
  // 0x16B9/0x1779/0x1894/0x23A1).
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
  // These are telemetry entries too: the ITF writes 0x11/0x1B (BANK4@0xFCA7F/0xFCA81).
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
  // The FDC's channel-group (2HD/2DD media) register at 0x00BE/0x00BF (NP2kai fdc_obe/fdc_ibe,
  // io/fdc.c:1182-1203): same class as the 0x04BE RPM register above, routed to the same pc9821_fdc
  // instance. NP2kai attaches the pair wide (its 0x0cff mask); the decode stays exact, aliases
  // unmeasured on this machine.
  assign hit[HX_00BE] = (hb_00 && lb_BE);
  assign hit[HX_00BF] = (hb_00 && lb_BF);
  // NP2kai binds the SAME handler table at 0x0090 and 0x00C8 with the 0x00f9 mask (fdc_bind,
  // io/fdc.c:1253-1258), so (port >> 1) & 3 indexes the register in either bank; qemu-pc98's one
  // FDCtrl has `case 0x90` and `case 0xc8` as adjacent arms of one switch
  // (hw/block/pc98-fdc.c:2808-2818) and registers DMA ch2 AND ch3 to the same transfer handler
  // (:2986-2987); MAME maps one upd765a_device at both windows (pc9821.cpp:725,732) under its own
  // `// TODO: should really be one FDC` (pc9801.h:162).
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
  // The motherboard configurator (undoc98 io_mbcfg.txt), index 0x0411, data 0x0413.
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
  // The FDC's 1.44M/RPM register (NP2kai io/fdc.c:1205-1222, fdc_o4be/fdc_i4be; support144 = 1 on
  // every PC-9821, so the Xe10's 1.44M FDD has it). NP2kai attaches 0x00BE wide (aliases unmeasured
  // on this machine, so the decode stays exact).
  assign hit[HX_04BE] = (hb_04 && lb_BE);
  assign hit[HX_0530] = (hb_05 && lb_30);
  assign hit[HX_0531] = (hb_05 && lb_31);
  assign hit[HX_0534] = (hb_05 && lb_34);
  assign hit[HX_053D] = (hb_05 && lb_3D);
  assign hit[HX_053E] = (hb_05 && lb_3E);
  // 0x0567: the ITF writes it seven times (BANK4 offsets 0xA7A, 0xB1F, 0xB31, 0x125F, 0x142E,
  // 0x14AD, 0x23F2, each `out dx,al`) and NEVER reads it back, and no reference gives the port any
  // readable state, so the read is the open bus 0xFF and the write is dropped.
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
  // The C-bus control on non-PCI machines (undoc98 io_mbcfg.txt): the index word at 0x0B00/0x0B01,
  // data 0x0B02.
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
  // The ITF reads 0x9894 at BANK4@0xFCAED (bit 3) and reads/writes 0x9892 beside it. 0x98E0 is
  // deliberately NOT decoded: the machine reads open bus there (/MODE), and the ITF's only write to
  // it (BANK4@0xFCB01) is unmapped traffic that names the fatal branch on the deployed build's
  // telemetry.
  assign hit[HX_9892] = (hb_98 && lb_92);
  assign hit[HX_9894] = (hb_98 && lb_94);
  assign hit[HX_98D7] = (hb_98 && lb_D7);
  // The read answers 0x40 | bit 0, because 0x40 is the -86's ID in both references (NP2kai
  // cbus/pcm86io.c, qemu-pc98 PC98_OPNA_SOUND_ID) and a write moves bit 0 ALONE -- so the ITF's
  // write-back reads 0x41, not 0x73.
  assign hit[HX_A460] = (hb_A4 && lb_60);
  assign hit[HX_BFDB] = (hb_BF && lb_DB);

  // NP2kai issue #107 prints exactly that (bit 2 set = "Memory hole at 15-16MB not enabled") and
  // qemu keys the same bit inverted (`enable = !(data & 0x04)`, pc98-mem.c mem_sys16m_write).
  reg sys16m_en_q;
  assign sys16m_en = sys16m_en_q;

  // The read is the CPU-mode strap: the Xe10 reads 0x7E at a DOS prompt
  // (docs/probes/XE10T-XE10-AUDIT.TXT B0534 `v=7E v2=7E`; QEMU's pc98_cpu_mode_read answers 0xEC).
  reg [7:0] cpu_mode_strap;

  // Only bit 3 is a contract and it must be CLEAR at boot: BANK4@0xFCAED continues the POST only
  // while it is clear, and bit 3 set diverts into the clock reprogram and `out 0xF0,0`.
  // BANK7@0xFD867 forwards the same bit as a reset operand that no reference consumes.
  reg [7:0] config_436, config_439, config_63f, latch_149;
  // 0x006C: bits 7-4 latch and read back, bits 3-0 read 0, 00 as found:
  // docs/probes/KIT1-XE10-CFGWR.TXT:8 `RT 006C was=00 wrote=70 got=70` and KIT1-XE10-CFGWR.TXT:9
  // `RT 006C was=00 wrote=5A got=50` (`back=00` after 00 is written back).
  reg [3:0] border_6c;
  // Kit 2's write-then-read (docs/probes/KIT2-XE10-RISKY-989.TXT): both read F0 as found; `W989
  // 9892 00`, `55` and `AA` leave 9892=F0 (lines 38-42), `W989 9892 08 -> ... 9892=F8` (line 44),
  // and the put-back `W989 9892 F0 -> ... 9892=F8` (line 47) is ignored; 0x9894 the same (lines
  // 49-58), each port on its own.
  reg r9892_b3, r9894_b3;
  // 0x0411 reads back the index written (docs/probes/XPORT-XE10-XPMB.TXT, 23 of 23 rows' `ix=`;
  // `X XPMB AF i411=63,63` as found) and index 00 steps a four-read sequence (`X XPMB I00
  // v=13,53,93,D3,13,53,93,D3`). No capture writes 0x0413, so its writes are dropped. Any 0x0411
  // write restarts the sequence, the same index rewritten included (docs/probes/XUNI-XE10-XPMBPH.TXT:
  // every K<k>A<t> and K<k>S<t> row reads `post=13,53,93,D3`).
  reg [7:0]  mbcfg_idx;
  reg        a460_b1;   // 0xA460 bit 1: stored and read back, no effect on the output (docs/probes/XAUD-XE10-decode.txt A460W: rb=42,43,40, every level 0.00 dB)
  reg [1:0]  mbcfg_ph;
  // 0x0B00 reads back the word written (docs/probes/XPORT-XE10-XPCB.TXT `X XPCB AF
  // i0b00=0069,0069`, every row's `ix=`). No capture writes 0x0B02, so its writes are dropped.
  reg [15:0] cbctl_idx;
  // 0x0530/0x0531: twenty cells indexed by bits 7 and 3:0 of the 0x0530 latch (bits 6:4 are not
  // decoded: 0x79 reads 0x09's byte and 0xF9 0x89's, docs/probes/XUNI-XE10-MEMRW.TXT). A cell
  // reads its power-up byte until a guest write to it, then the byte written.
  reg [7:0] msw_addr;
  wire [4:0] msw_cell = {msw_addr[7], msw_addr[3:0]};
  reg [31:0] msw_written;
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] msw_reg [0:31];
  initial begin : msw_init
    integer j;
    msw_addr = 8'h00;
    for (j = 0; j < 32; j = j + 1) msw_reg[j] = 8'h00;
    msw_written = 32'd0;
  end

  reg [7:0] msw_rdata;
  always @(posedge clk) begin
    if ((state == S_BYTE) && request_write && (hit[HX_0531]))
      msw_reg[msw_cell] <= lane_wdata;
    msw_rdata <= msw_reg[msw_cell];
  end

  /* verilator lint_off PROCASSINIT */
  reg  [6:0] cfg_ram_mib_eff = 7'd16;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) cfg_ram_mib_eff <= cfg_ram_mib;
  end
  wire [7:0] msw_size = (cfg_ram_mib_eff > 7'd2) ? ({1'b0, cfg_ram_mib_eff} - 8'd2) : 8'h00;
  // The power-up bytes a 32 MiB Xe10 reads (docs/probes/XUNI-XE10-MEMRW.TXT `0530=00`..`0530=89`):
  // 0x89 is the size cell (1E at 32 MiB, docs/probes/MEMSW-XE10-MEMSW0.TXT:145-146, total - 2);
  // the others are that machine's bytes at its one measured size.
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

  // 0x18F0/0x18F2: the pair the authentic ITF drives immediately before its stage-0x1B VRAM fill
  // and READS BACK at BANK4@0x054A6. THE INTERFACE IS FORCED BY THE FIRMWARE, NOT INVENTED: the
  // routine at BANK4@0x5460 writes four words to 0x18F2, re-selects 0x18F0, then reads four words
  // back from the beginning into the CG store.
  reg  [7:0] unk_sel;
  reg  [5:0] unk_ptr;
  (* ramstyle = "M10K" *) reg [7:0] unk_win [0:63];
  wire       unk_port = (hit[HX_18F2]) || (hit[HX_18F3]);
  initial begin : unk_init
    integer j;
    unk_sel = 8'h00;
    unk_ptr = 6'd0;
    for (j = 0; j < 64; j = j + 1) unk_win[j] = 8'h00;
  end

  reg [7:0] unk_rdata;
  always @(posedge clk) begin
    if ((state == S_BYTE) && request_write && unk_port)
      unk_win[unk_ptr] <= lane_wdata;
    unk_rdata <= unk_win[(unk_ptr + ((state == S_BYTE && unk_port) ? 6'd1 : 6'd0)) & 6'h3F];
  end

  // Reset 0x0A is QEMU's, confirmed by the measured first touch 0x463 = 0x0B.
  reg [7:0] win1_sel;
  // The ITF writes a unique per-stage code to 0x610 at each POST stage (BANK4@0x61..0x2329, values
  // 0x01..0x2B).

  // The ITF and the disk BIOS write 0x15 and 0x17 (BANK4.BIN:0x664F, BIOS.ROM:0x17A69), so those
  // ports must be decoded, not accepted and dropped.
  wire       dma_port = (port_addr <= 16'h0029) && port_addr[0];
  wire [4:0] dma_idx  = port_addr[5:1];
  wire       dma_sel  = (state == S_BYTE) && dma_port;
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
      // Channel 2 is the 2HD interface and channel 3 the 2DD one -- NP2kai FDC_DMACH2HD = 2 /
      // FDC_DMACH2DD = 3 (io/fdc.c:22-27), attached by the one fdc_reset and chosen per event by
      // fdc_dmaready (:85-92) from `chgreg & 1`; the machine's own firmware programs ch2 or ch3
      // from the same bit (ITF 0x14B3: 0x19/0x17/0x23/0x09/0x0B/0x15,0x02 for the 2HD window,
      // 0x19/0x17/0x25/0x0D/0x0F/0x15,0x03 for the 2DD one); qemu registers BOTH channels to the
      // same transfer handler.
      .dev_drq({fdc_drq_ch3, fdc_drq_ch2, 2'b00}),
      .dev_dack(dma_dev_dack), .dev_we(dma_dev_we), .dev_stb(dma_dev_stb),
      .dev_tc(dma_dev_tc), .dev_ch(dma_dev_ch), .dev_dout(dma_dev_dout),
      .dev_din(fdc_dma_out),
      .mem_addr(dma_mem_addr), .mem_addr_nx(dma_mem_addr_nx), .mem_load(dma_mem_load), .mem_load_we(dma_mem_load_we), .mem_we(dma_mem_we), .mem_be(dma_mem_be),
      .mem_din(dma_mem_din), .mem_dout(dma_mem_dout), .mem_req(dma_mem_req),
      .mem_ready(dma_mem_ready), .mem_resp_valid(dma_mem_resp_valid),
      .mem_tc(dma_mem_tc)
  );

  // 32 bits at 307200 Hz (QEMU pc98-sys.c TIMESTAMP_HZ and NP2kai artic.c agree). NP2kai settles it
  // (io/artic.c artic_bind attaches 0x5D and 0x5E to the same handler, `(UINT8)(cnt >> 8)`, and
  // artic_r16 shifts `cnt >>= 8` for `port & 2`), and the machine reads 0x5E equal to 0x5D or one
  // ahead (a tick lands between the two byte reads).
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
  // The firmware's delay() helper in the IDE option ROM spins on exactly this value (BANK3@0x0B1B
  // and 0x0B2A), so reporting it is what settles whether that loop can ever exit.
  assign dbg_artic_hi = artic_cnt[23:8];
  localparam integer ARTIC_TH = ARTIC_MOD - ARTIC_INC;   localparam [ARTIC_W-1:0] ARTIC_ADJ = ARTIC_W'(ARTIC_INC - ARTIC_MOD);
  wire [ARTIC_W-1:0] artic_sum  = artic_phase + ARTIC_INC[ARTIC_W-1:0];
  wire               artic_tick = (artic_phase >= ARTIC_TH[ARTIC_W-1:0]);
  wire [ARTIC_W-1:0] artic_wrap = artic_phase + ARTIC_ADJ;
  // Both references take one counter value per access (NP2kai io/artic.c artic_r16: `cnt =
  // artic_getcnt(); if (port & 2) cnt >>= 8;`; MAME pc9801.cpp timestamp_r).
  wire artic_freeze = (state != S_IDLE) && (base_addr[15:2] == 14'h0017);
  reg  artic_pend;

  /* verilator lint_off PROCASSINIT */
  reg [3:0] bios_set_eff = 4'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) bios_set_eff <= bios_set;
  end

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
  // The authentic ITF writes real data with 0xC0 selected in three independent places (BANK4
  // offsets 0x47A and 0x7E9, BANK3 0x2A8F) and reads bank B through the same control (BANK3 0x2E9),
  // so `!ctrl[6]` made the device unwritable exactly where the firmware writes it.
  wire sdip_writable = SDIP_WRITES_ENABLED && sdip_ctrl[7];
  // Two banks of twelve bytes: the ITF writes 12 bytes under 0x80 and 12 more under 0xC0 (BANK4
  // offsets 0x44E and 0x47A) and verifies both -- odd parity on bank A idx 0..4 and 7..11, an XOR
  // pair on idx 5/6, odd parity on bank B idx 0..9 (BANK4 offsets 0x6BA-0x726).
  (* ramstyle = "M10K" *) reg [7:0] sdip[0:23];
  reg  [7:0] sdip_q;

  initial begin : sdip_init
    reg [4:0] j;
    for (j = 0; j < 5'd24; j = j + 1) sdip[j] = sdip_powerup(j);
  end

  reg  [1:0] sdip_vol_a;
  reg  [1:0] sdip_vol_b;
  reg        sdip_msw_a;
  // Bank A only, as port 0x31's 0x871E bit: SETUP stores the item in bank A (the captures' SDIPA
  // rows move 76/F7/75/F4 while bank B stays 80, docs/probes/XE10CFG-
  // XE10-CFG0/CFGF3/CFGF1/CFGF0.TXT).
  reg  [1:0] sdip_fd_a;
  reg  [2:0] sdip_mstrap_a;
  reg  [2:0] sdip_mstrap_b;

  // 0x871E is sdip[3] with the bank-A select clear and sdip[15] with it set (qemu pc98-sys.c
  // sdip_index: nibble-4 / nibble+8 over the 24 bytes), so the volume tracks the selected bank's
  // byte like every other read of the port.
  assign beep_vol = sdip_ctrl[6] ? sdip_vol_b : sdip_vol_a;
  wire [2:0] mouse_dip_strap = sdip_ctrl[6] ? sdip_mstrap_b : sdip_mstrap_a;

  // 0x841E's bits 1 and 0 are stored too: the Xe10 stores them in both banks
  // (docs/probes/XE10Z-XE10.TXT:208-211 `SDIP bank=80 port=841E was=7C wrote=7E got=7E back=7C`,
  // `... wrote=7D got=7D ...`, `SDIP bank=C0 port=841E was=8F wrote=8D got=8D back=8F`, `...
  // wrote=8E got=8E ...`).

  // Bank B comes from the firmware's own factory table, which the ITF writes into bank B at BANK4
  // offset 0x818: every byte has the odd parity the verifier demands.
  function automatic [7:0] sdip_powerup(input [4:0] idx);
    case (idx)
      5'd0:  sdip_powerup = 8'h7C;
      5'd1:  sdip_powerup = 8'h02;
      5'd2:  sdip_powerup = 8'h76;
      5'd3:  sdip_powerup = 8'h3E;
      5'd4:  sdip_powerup = 8'h7C;   // bit 5 set: SETUP's Sound (the built-in codec) not used, as found;
                                      // set to "used" the machine reads 0xDC (docs/probes/XE10CFG-XE10-CFGSND.TXT)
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
  // The bank offset is +12, NOT +16: bank B's register n is at nibble n+4, and QEMU computes its
  // index straight from the port nibble -- `return (sdip_bank & 0x40) ? nibble + 8 : nibble - 4;`
  // (pc98-sys.c:484-489) over `uint8_t sdip[24]` -- so bank B occupies 12..23.
  wire [4:0] sdip_bank_index = sdip_ctrl[6] ? ({1'b0, sdip_index} + 5'd12)
                                            : {1'b0, sdip_index};
  wire sdip_data_port = (port_addr[7:0] == 8'h1E) &&
                        (port_addr[15:8] >= 8'h84) &&
                        (port_addr[15:8] <= 8'h8F);
  wire sdip_ctrl_port = (port_addr == 16'h8F1F);

  // ==================== THE OSD-OWNED SEED BYTE ==================== One bank-A byte of the image
  // holds a SETUP item the OSD carries (docs/dev/bios-setup.md, DIP switch 2): 0x871E bit 5, the memory
  // switch (1 = initialise, 0 = keep: SETUP writes the item there, BANK3@0x1581/@0x15F7, and NP2kai
  // io/dipsw.c makes the same bit its port-0x31 bit 4, `set = (value & 0x20) >> 1;`).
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

  // The ITF installs its FACTORY image over both banks when a byte fails its odd-parity verify
  // (BANK4@0xFC7B2, table at BANK4@0x480C).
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
  // Every reboot passes through it: SETUP's exit (BANK4@0x256C-0x2574 `out 0x37,0x0F / out
  // 0x37,0x0B` then the 0x534 toggle) and the main BIOS's reset entry with both SHUT bits set
  // (BANK7@0xFD81F-0xFD83D, the 0x534 declaration's note).
  wire [8:0] seed_src = {fdmode_eff, bios_set_eff, gdc_strap_eff, msw_hold_eff, text20_eff};
  /* verilator lint_off PROCASSINIT */
  reg  [8:0] seed_src_q = 9'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) seed_src_q <= seed_src;
  wire seed_src_moved  = reset && (seed_src != seed_src_q);
  wire sdip_seed_start = (reset && !sdip_reset_d) || seed_src_moved || soft_reboot;
  assign sdip_seed_pulse = sdip_seed_start;

  always @(posedge clk) begin
    sdip_reset_d <= reset;
    if (sdip_seed_start) begin
      sdip_seq_active <= 1'b1;
      sdip_seq_idx    <= 5'd0;
    end else if (sdip_seq_active) begin
      if (sdip_seq_idx == 5'd23) begin
        sdip_seq_active <= 1'b0;
        sdip_seq_idx    <= 5'd0;
      end else begin
        sdip_seq_idx <= sdip_seq_idx + 5'd1;
      end
    end
  end

  wire       sdip_guest_we = (state == S_BYTE) && request_write && sdip_data_port && sdip_writable;
  // Bank A's 0x851E (index 1) stores its bit 4 alone: the Xe10 reads 0x851E = 02 after the ITF's
  // boot merge wrote E3 there (BANK4@0x46CC-0x46D9; docs/probes/XE10CFG-XE10-CFG0.TXT), and 12 / 02
  // after writes of 12 / 02 (XE10CFG-XE10-CFGWR.TXT `RT 851E was=02 wrote=12 got=12 ... back=02`).
  wire [7:0] sdip_wmask = (sdip_bank_index == 5'd1) ? 8'h10 : 8'hFF;
  wire [7:0] sdip_guest_data = (sdip_q & ~sdip_wmask) | (lane_wdata & sdip_wmask);
  wire       sdip_we       = sdip_guest_we || sdip_seq_active;
  wire [4:0] sdip_waddr    = sdip_guest_we ? sdip_bank_index : sdip_seq_idx;
  wire [7:0] sdip_wdata    = sdip_guest_we ? sdip_guest_data
                                : sdip_seed_byte(sdip_seq_idx, sdip_seed_a3, sdip_seed_a2,
                                                 sdip_seed_a1);
  always @(posedge clk) begin
    if (sdip_we) sdip[sdip_waddr] <= sdip_wdata;
    if (sdip_we && (sdip_waddr == 5'd3))  sdip_vol_a <= sdip_wdata[3:2];
    if (sdip_we && (sdip_waddr == 5'd3))  sdip_msw_a <= sdip_wdata[5];
    if (sdip_we && (sdip_waddr == 5'd2))  sdip_fd_a  <= sdip_wdata[1:0];
    if (sdip_we && (sdip_waddr == 5'd15)) sdip_vol_b <= sdip_wdata[3:2];
    // The two sources are index 0 (0x841E, NP2kai's dipsw[0]) and index 10 (0x8E1E, whose bit 4 is
    // NP2kai's dipsw[2] bit 7 - io/dipsw.c:105-111); bank B's are 12 and 22.
    if (sdip_we && (sdip_waddr == 5'd0))  sdip_mstrap_a[1:0] <= ~sdip_wdata[5:4];
    if (sdip_we && (sdip_waddr == 5'd10)) sdip_mstrap_a[2]   <= sdip_wdata[4];
    if (sdip_we && (sdip_waddr == 5'd12)) sdip_mstrap_b[1:0] <= ~sdip_wdata[5:4];
    if (sdip_we && (sdip_waddr == 5'd22)) sdip_mstrap_b[2]   <= sdip_wdata[4];
    sdip_q <= sdip[sdip_bank_index];
  end

  /* verilator lint_off UNUSEDSIGNAL */
  initial begin
    reg [7:0] img;
    img = sdip_powerup(5'd3);   sdip_vol_a = img[3:2];  sdip_msw_a = img[5];
    img = sdip_powerup(5'd2);   sdip_fd_a  = img[1:0];
    img = sdip_powerup(5'd15);  sdip_vol_b = img[3:2];
    img = sdip_powerup(5'd0);   sdip_mstrap_a[1:0] = ~img[5:4];
    img = sdip_powerup(5'd10);  sdip_mstrap_a[2]   = img[4];
    img = sdip_powerup(5'd12);  sdip_mstrap_b[1:0] = ~img[5:4];
    img = sdip_powerup(5'd22);  sdip_mstrap_b[2]   = img[4];
  end
  /* verilator lint_on UNUSEDSIGNAL */

  wire device_port = dev_bus_cs;
  wire system_port = |hit[115:0] || sdip_data_port || sdip_ctrl_port || dma_port;
  assign device_io_addr = port_addr;
  assign device_io_din = lane_wdata;
  wire lane_wr_wait = device_port && request_write && device_wr_wait;
  assign device_io_wr = (state == S_BYTE) && request_write && device_port && !device_wr_wait;
  assign device_io_rd = (state == S_BYTE) && !request_write && device_port;

  // The unselected window is not decoded here at all, so it falls through to the open bus 0xFF and
  // its writes are dropped -- exactly NP2kai's gate, `if (((port >> 4) ^ fdc.chgreg) & 1) return
  // 0xff;` in fdc_i90/fdc_i92/fdc_i94 and the same test at the top of fdc_o92/fdc_o94
  // (io/fdc.c:1128, 1138, 1156, 1063, 1084). qemu-pc98 does NOT gate (both windows route to one
  // handler, hw/block/pc98-fdc.c:2808-2818) and MAME aliases with a TODO saying it should not
  // (pc9801.cpp:567-569, pc9801.h:162): the two are recorded as a dissent, and NP2kai's documented
  // behaviour is what is modelled.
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

  // One controller, two destinations: the strap picks IRQ11 or IRQ10 (NP2kai fdc_intwait,
  // io/fdc.c:43-56).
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
        // NP2kai answers a constant 1 here (`case 0x0b: ret = 1;`); the Xe10 reads 0xFF
        // (docs/probes/RDBACK.TXT `port=09A0 before=01 wrote=0B after=FF back=00`), and the capture
        // outranks it.
        8'h0B: ret = 8'hFF;
        8'h0D: ret = {7'b0, s[10]};
        default: ret = 8'h00;
      endcase
      // NP2kai ORs the clock bit into every answer (`ret |= (gdc.clock & 2)`); index 0x0A reads
      // 01 in the 640x480 256-colour mode and 00 in 31 kHz 640x400 after it on the Xe10, with the
      // clock bit set (docs/probes/XAUTO2-XE10-RAST2.TXT `STATE RAST2 mode=48 ... q0A=01`,
      // `mode=31 ... q0A=00`). The other indices are not captured at 31 kHz.
      gdc_ff2_query = (idx == 8'h0A) ? ret : (ret | {6'b0, s[8], 1'b0});
    end
  endfunction

  // docs/probes/XPORT-XE10-XPMBS.TXT S01-SF0, one read per index 01-FF; the XPMB rows read the
  // same values twice.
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
  // docs/probes/XPORT-XE10-XPCBS.TXT S00-SF0, one read per index 0000-00FF; no index above 00FF
  // was read.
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

  // The pack file IS the firmware set; the two ITFs read port 0xF0's bit 5 differently - the Xe10
  // tests bits 5 AND 6 together (BANK4@0xF8207: and al,0x60; xor al,0x60), the Xe tests BIT 5 ALONE
  // (BANK4@0xF81DF: test al,0x20).
  function automatic [7:0] machine_id_strap(input [3:0] set);
    case (set)
      4'd0:    machine_id_strap = 8'hA9;
      4'd1:    machine_id_strap = 8'h89;
      default: machine_id_strap = 8'hA9;
    endcase
  endfunction

  // The authentic ITF's verify of that register (BANK4@0xFC6C0-0xFC6DA) is a MERGE with the
  // port-0x31 read, not a parity test on the stored byte:  in al,0x851E / mov ah,al / in al,0x31 /
  // and ax,0x10EF / or al,ah / out al,(0x851E) -> merged = (port31 & 0xEF) | (sdip1 & 0x10), and
  // `test al,0FFh` / `jnp` requires it to have ODD parity.
  wire [7:0] dip2_reg    = {~gdc_strap_eff, 2'b11, ~msw_hold_eff, text20_eff, 3'b011};
  assign setup_cfg = {sdip_seed_a2, sdip_seed_a3, dip2_reg};
  wire       dip2_parity = ~(^(dip2_reg & 8'hEF));

  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] sdip_img_a1  = sdip_powerup(5'd1);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a1 = {sdip_img_a1[7:5], dip2_parity, sdip_img_a1[3:0]};
  wire [7:0] sdip_read_byte = sdip_q;

  // ==== P31: WHAT PORT 0x31 ANSWERS ==== Not a constant: the Xe10's port 0x31 follows the
  // software-DIP store at run time (docs/probes/XE10CFG-XE10-CFGWR.TXT): - bit 4 is bank A 0x871E
  // bit 5: `RT 871E was=3E wrote=1E got=1E p31=E3 back=3E p31=F3` (NP2kai io/dipsw.c's 0x0700 arm,
  // `set = (value & 0x20) >> 1;`, without its parity gate: 1E is even and lands); - bits 7:5 and
  // 3:0 are the last bank-A 0x851E write's: `RT 851E ... wrote=12 got=12 p31=12 back=02 p31=12`
  // (NP2kai's 0x0500 arm masks 0xEF the same way; again no gate); - a write to port 0x31 itself
  // does not land: `RT 0031 was=F3 wrote=0C got=F3`.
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
    else case (1'b1) // synthesis parallel_case
      // The machine has nothing at 0x0EE0 and answers the open bus 0xFF there
      // (docs/probes/PORTS.TXT's `0EE0=FF`), and so does this core unless DBG_STATUS_PORT builds
      // the read-back of the platform status byte (the watchdog telemetry's `ST` field carries the
      // same byte without it).
      hit[HX_0EE0]: lane_rdata = DBG_STATUS_PORT ? debug_status : 8'hFF;
      // 0x04BE is the 1.44M/RPM register (NP2kai fdc_i4be: rpm | 0xFE).
      hit[HX_0090], hit[HX_0092], hit[HX_0094],
      hit[HX_00C8], hit[HX_00CA], hit[HX_00CC], hit[HX_04BE],
      hit[HX_00BE]: lane_rdata = fdc_dout;
      // 0x00BF does not read the channel-group register: the Xe10 answers FF there in every floppy
      // disk mode while 0x00BE reads FD/FB/F0/F4 (docs/probes/FDMODE-XE10-FDM0/FDMF3/
      // FDMF1/FDMF0.TXT `PORT 00BF=FF`), and NP2kai attaches its reader at 0x00BE alone
      // (io/fdc.c:1265 `iocore_attachsysinpex(0x00be, 0x0cff, fdcibe, 1);`).
      hit[HX_00BF]: lane_rdata = 8'hFF;
      // 0x043B bit 2 round-trips the guest's own request bit (NP2kai echoes the live latch:
      // necio_o043b stores `dat & 0x04` and necio_i043b returns it, io/necio.c:15-23) on the
      // machine's measured base byte.
      hit[HX_043B]: lane_rdata = sys16m_en ? 8'hFB : 8'hFF;
      hit[HX_1E8E]: lane_rdata = {7'b1111_111, ide_ram_gate};
      // 0x9A0: an INDEX/DATA QUERY, not a constant (NP2kai gdc_i9a0, io/gdc.c:969-1030).
      hit[HX_09A0]: lane_rdata = gdc_ff2_written ?
                            gdc_ff2_query(gdc_ff2, gdc_ff2_state) : 8'h01;
      hit[HX_0032]: lane_rdata = 8'h45;
      // 0x0044 echoes the strobe latch (NP2kai prt_i44, io/printif.c:114-117): a write-then-read
      // round-trips instead of answering the constant 0x81. The power-up value is the machine's
      // capture (PORTS.TXT `0044 81`), which NP2kai's 0x00 static disagrees with.
      hit[HX_0044]: lane_rdata = prt_i44_data;
      hit[HX_00F4]: lane_rdata = 8'hFC;
      hit[HX_0134]: lane_rdata = 8'h0F;   // docs/probes/PORTS.TXT:215 `013440F`
      hit[HX_0434]: lane_rdata = 8'hBE;
      hit[HX_053E]: lane_rdata = 8'hFC;
      // 0xF6 reads the machine's constant 0x5E, released OR masked: a20map masks with `out
      // 0xF6,0x03` and reads "after masking: F6=5E F2=FF" while its masked reads wrap bit 20
      // (docs/probes/A20MAP-XE10.TXT:2,9,19). NP2kai cpuio_if6 / MAME report bit 0 = masked; the
      // capture outranks them.
      hit[HX_00F6]: lane_rdata = 8'h5E;
      // QEMU models 0xF1 as 0x2E and 0xF6 as 0x5E; the machine agrees on 0xF6 and disagrees on
      // 0xF1.
      hit[HX_00F0]: lane_rdata = (machine_id_strap(bios_set_eff) & ~{2'b00, ide_unit0_present, 5'b00000})
                                 | {1'b0, !ide_unit2_present, 6'b000000};
      hit[HX_00F1]: lane_rdata = 8'hFF;
      // 0xF2 tracks the A20 state: NP2kai's cpuio_if2 returns 0xFF - bit20(CPU_ADRSMASK)
      // (io/cpuio.c:71-78).
      hit[HX_00F2]: lane_rdata = a20_enable ? 8'hFE : 8'hFF;
      // Measured on a PC-9821Xe10 (tools/hwprobe): DIP switch 2 reads 0xF3, i.e. bit 7 SET, which
      // is the BIOS's 2.5 MHz GDC clock (BIOS.ROM@0xFD93C).
      hit[HX_0031]: lane_rdata = p31_rd;
      hit[HX_0033]: lane_rdata = 8'hF8 | {7'b0, cal_cdat};
      hit[HX_0035]: lane_rdata = system_port_c;
      // NP2kai's prt_i42 computes 0x84 | the 8 MHz strap (0x20) | dipsw[0] bits 2/7 (0x10/0x08) |
      // the V30/EPSON bit (0x02) (io/printif.c:83-112); for the Xe10 that is 0x84|0x10 = 0x94, the
      // measured byte, plus the read side effect: seven consecutive DC1 data bytes arm a one-shot
      // SELECT-BUSY (prt_o40 - the counter must exceed 5) and the next read answers bit 2 CLEAR
      // once and disarms.
      hit[HX_0042]: lane_rdata = prt_select_busy ? (8'h94 & ~8'h04) : 8'h94;
      // 0x5E MIRRORS 0x5D (both cnt[15:8]) - NP2kai's artic_bind() attaches 0x5D and 0x5E to the
      // same handler, and the real machine reads 0x5E equal to 0x5D or 0x5D+1 (one tick lands
      // between the two byte reads).
      hit[HX_005C]: lane_rdata = artic_cnt[7:0];
      hit[HX_005D]: lane_rdata = artic_cnt[15:8];
      hit[HX_005E]: lane_rdata = artic_cnt[15:8];
      hit[HX_005F]: lane_rdata = artic_cnt[23:16];
      hit[HX_006C]: lane_rdata = {border_6c, 4'h0};
      hit[HX_043D]: lane_rdata = 8'hFF;
      hit[HX_043F]: lane_rdata = 8'hC4;
      hit[HX_0436]: lane_rdata = config_436;
      hit[HX_0439]: lane_rdata = config_439;
      // QEMU returns (value & 0xFE) (pc98-mem.c:708); the machine returns (value | 1).
      hit[HX_0461]: lane_rdata = win0_sel | 8'h01;
      hit[HX_0149]: lane_rdata = latch_149;
      // The firmware tests only 0x63D bit 6, which is set in 0xEC (do not adopt QEMU's 0x04, which
      // would flip the branch), and read-modify-writes 0x63F.
      hit[HX_0610]: lane_rdata = 8'hFF;
      hit[HX_0463]: lane_rdata = win1_sel | 8'h01;
      hit[HX_063D]: lane_rdata = 8'hEC;
      hit[HX_063E]: lane_rdata = 8'hFE;
      hit[HX_0411]: lane_rdata = mbcfg_idx;
      hit[HX_0413]: lane_rdata = (mbcfg_idx == 8'h00) ? {mbcfg_ph, 6'h13} : mbcfg_table(mbcfg_idx);
      // docs/probes/XPORT-XE10-XP45F.TXT `X XP45F RD port=045F v=6F,6F,6F,6F`; never written there.
      hit[HX_045F]: lane_rdata = 8'h6F;
      hit[HX_0B00]: lane_rdata = cbctl_idx[7:0];
      hit[HX_0B01]: lane_rdata = cbctl_idx[15:8];
      hit[HX_0B02]: lane_rdata = cbctl_table(cbctl_idx);
      hit[HX_063F]: lane_rdata = config_63f;
      hit[HX_0534]: lane_rdata = cpu_mode_strap;
      hit[HX_053D]: lane_rdata = {3'b000, rom_gate_ide, 2'b11, bios_ram_gate, 1'b1};
      hit[HX_063C]: lane_rdata = pci_d8_select;
      hit[HX_09A8]: lane_rdata = {6'b0, gdc_9a8_b1, gdc_9a8_31k};
      hit[HX_98D7]: lane_rdata = 8'h0D;
      // 0x0040 echoes lastData, the last byte written (NP2kai prt_i40, io/printif.c:78-81): a
      // write-then-read round-trips instead of answering the constant 0x00. The power-up value is
      // the machine's capture (PORTS.TXT `0040 00`).
      hit[HX_0040]: lane_rdata = prt_last_data;
      hit[HX_9894]: lane_rdata = {4'hF, r9894_b3, 3'b000};
      hit[HX_9892]: lane_rdata = {4'hF, r9892_b3, 3'b000};
      // ---- the bus mouse's uPD8255 PPI (pc9821_mouse; NP2kai io/mouseif.c).
      hit[HX_7FD9], hit[HX_7FDB], hit[HX_7FDD],
      hit[HX_7FDF]: lane_rdata = mouse_dout;
      // POST drives it as a byte port three times in BANK4 (0xFC103, 0xFC2F7, 0xFC2FB), so it is
      // real traffic.
      hit[HX_00A7]: lane_rdata = 8'hFF;
      // The DMA extended bank registers read 70 each as found on the Xe10
      // (docs/probes/XAUTO2-XE10-DMAK.TXT:31 PORTS); no capture reads one after a write.
      hit[HX_0E05], hit[HX_0E07], hit[HX_0E09], hit[HX_0E0B]: lane_rdata = 8'h70;
      // The 0x0E00/0x0E02 pair, 0x0E0F and the accelerator's 0xFAA/0xFAB index/data pair with its
      // 0xFAC relay latch have NO readable state in any reference and no measurement: open bus.
      hit[HX_04A0], hit[HX_04A1], hit[HX_04A2], hit[HX_04A3],
      hit[HX_04A4], hit[HX_04A5], hit[HX_04A6], hit[HX_04A7],
      hit[HX_04A8], hit[HX_04A9], hit[HX_04AA], hit[HX_04AB],
      hit[HX_04AC], hit[HX_04AD], hit[HX_04AE], hit[HX_04AF]: lane_rdata = 8'hFF;
      hit[HX_18F0], hit[HX_18F1]: lane_rdata = unk_sel;
      hit[HX_18F2], hit[HX_18F3]: lane_rdata = unk_rdata;
      hit[HX_0530]: lane_rdata = msw_addr;
      hit[HX_0531]: lane_rdata = (cfg_seed_en && !msw_written[msw_cell])
                             ? msw_seed(msw_cell, msw_size) : msw_rdata;
      hit[HX_A460]: lane_rdata = sound_spb ? 8'hFF : {6'b010000, a460_b1, sound_extend};
      default:  lane_rdata = sdip_data_port ? sdip_read_byte : 8'hFF;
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
      // QEMU pc98_mem_reset: `ide_rom_gate = has_pci ? 0 : 1`, with the comment "the BX2 firmware
      // expects the IDE ROM visible from reset".
      rom_gate_ide <= 1'b1;
      bios_ram_gate <= 1'b0;
      // The ITF does not rely on this reset: it writes 0x81 itself (BANK4 offset 0x9BF7).
      ide_ram_gate <= 1'b0;
      // On the Xe10 that is bits 1-0 = 00 (the machine reads FC, and selects 0 and 2 both show the
      // IDE ROM: docs/probes/D8BANK-XE10.TXT); QEMU's DWIN_IDE = 1 is a different encoding - on the
      // Xe10 select 1 is BANK0.BIN's first half.
      pci_d8_select <= 8'hFC;
      system_port_c <= 8'hB8;
      gdc_ff2 <= 8'h00;
      gdc_ff2_written <= 1'b0;
      gdc_9a8_31k <= 1'b0;
      gdc_9a8_b1  <= 1'b0;
      prt_last_data <= 8'h00;
      prt_i44_data  <= 8'h81;
      prt_select_count <= 4'd0;
      prt_select_busy  <= 1'b0;
      // On the PC-98 the gate clears physical bit 20 (the Xe10's A20MAP verdict BIT20-ONLY,
      // docs/probes/A20MAP-XE10.TXT; NP2kai and QEMU model it as a 1 MiB wrap) and power-on leaves
      // it closed: NP2kai's CPU reset sets CPU_ADRSMASK = 0x000fffff (i386c/ia32/interface.c:88)
      // and QEMU's PC-98 CPU resets a20_mask to 0xfffff (target/i386/cpu.c:9421, the pc98-a20-mask
      // property).
      a20_enable <= 1'b0;
      cpu_reset_req <= 1'b0;
      unmapped_writes <= 16'd0;
      unmapped_reads <= 16'd0;
      last_unmapped_port <= 16'd0;
      post_code <= 8'd0;
      post_write <= 1'b0;
      soft_reboot <= 1'b0;
      sdip_ctrl <= 8'd0;
      // Bit 2 CLEAR out of reset, so the system space is enabled and 0x043B reads 0xFB: NP2kai's
      // necio latch is zero until written (io/necio.c necio_i043b `return(necio.port043b);`) and
      // qemu-pc98 powers up `s->sys16m = 1` (hw/i386/pc98-mem.c), which reads 0x00.
      sys16m_en_q  <= 1'b1;
      cpu_mode_strap <= 8'h7E;
      msw_addr <= 8'h00;
      config_436 <= 8'h04;
      config_439 <= 8'h00;
      config_63f <= 8'h6C;
      latch_149  <= 8'h00;
      border_6c  <= 4'h0;  // 00 as found (KIT1-XE10-CFGWR.TXT:8 `was=00`)
      r9892_b3   <= 1'b0;  // F0 as found (KIT2-XE10-RISKY-989.TXT:6,8)
      r9894_b3   <= 1'b0;
      mbcfg_idx  <= 8'h63;     // XPORT-XE10-XPMB.TXT `i411=63,63` as found
      mbcfg_ph   <= 2'd0;      // XPORT-XE10-XPMB.TXT I00's first read 13
      cbctl_idx  <= 16'h0069;  // XPORT-XE10-XPCB.TXT `i0b00=0069,0069` as found
      // The -86 extension bank is closed out of reset: 0x18C/0x18E answer 0xFF until a 0xA460 bit-0
      // write opens it (NP2kai).
      sound_extend <= 1'b0;
      a460_b1      <= 1'b0;
      win0_sel   <= 8'h08;
      win0_sel_moved <= 1'b0;
      win1_sel   <= 8'h0A;  // QEMU win_map[1] resets to 0x0a; measured 0x0B
      itf_stage  <= 8'h00;
      // Power-up values are NP2kai's egc_reset() (io/egc.c:118-125): access 0xFFF0 (all four
      // planes enabled -- the field is active low), fgbg 0x00FF (read plane B, no colour-register
      // pattern select, so the mask register IS writable), mask 0xFFFF, leng 0x000F, ope/fg/bg/sft
      // 0.
      egc_access <= 16'hFFF0;
      egc_fgbg   <= 16'h00FF;
      egc_ope    <= 16'h0000;
      egc_fg     <= 16'h0000;
      egc_mask   <= 16'hFFFF;
      egc_bg     <= 16'h0000;
      egc_sft    <= 16'h0000;
      egc_leng   <= 16'h000F;
      egc_shift_we <= 1'b0;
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
            hold_skip <= term_skip_n;
            /* verilator lint_on WIDTHTRUNC */
            state <= S_IOWAIT;
          end
        end

        S_IOWAIT: begin
          if (hold_xe10 == 2'd1) begin
            hold_xe10 <= 2'd2;
            for (xl = 0; xl < 4; xl = xl + 1)
              /* verilator lint_off WIDTHTRUNC */
              hold_cls[xl] <= (hold_walk[xl] && pending_be[xl] && !xe10_pair_hi[xl])
                              ? io_access_cycles(base_addr[15:0] + 16'(xl), request_write, 1'b1) - 16'd1
                                - ((xl == 2 && xe10_odd_word && !request_write) ? IO_XE10_ODD_OVL : 16'd0)
                              : 16'd0;
              /* verilator lint_on WIDTHTRUNC */
          end else if (hold_xe10 == 2'd2) begin
            hold_xe10 <= 2'd0;
            io_hold <= hold_cls[0] + hold_cls[1] + hold_cls[2] + hold_cls[3] + {10'd0, hold_skip}
                       - 12'd2 - 12'(IO_XE10_CPU_CYC) - 12'd2;
          end else if (io_hold == 12'd0) begin
            if (post_5f == 12'd0)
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
              // Matches QEMU pc98 mem_bankflip_write (0x00/0x10/0x18 -> ITF, 0x02/0x12 -> top
              // BIOS); NP2kai's CPU_ITFBANK naming is inverted relative to this but describes the
              // same behaviour.
              hit[HX_043D]: begin
                case (lane_wdata)
                  8'h00, 8'h10, 8'h18: top_bank <= BANK_ITF;
                  8'h02, 8'h12: top_bank <= BANK_BIOS_TOP;
                  default: ;
                endcase
              end
              // QEMU's mem_bankctl_write: case 0xe0 -> top_bank = (data >> 1) & 7.
              hit[HX_043F]: begin
                top_shadow_en <= next_top_shadow_en;
                top_bank <= next_bank_043f;
                ems_state <= next_ems_state;
                // Every OTHER nibble leaves ems_state alone (next_ems_state holds it): qemu's
                // mem_bankctl_write acts only on 0x20 (EMS) and 0xE0 (bank) (pc98-mem.c:684-701),
                // so 0x80 (the shadow enable above) / 0xA0 (the 486 cache flush the firmware emits
                // before every `mov cr0`) / 0xC4 fall through with the EMS window untouched - an
                // EMM386-style driver that enables 0x22 and then toggles paging keeps its page
                // (tb_pc9821_ems pins it).
              end
              hit[HX_0035]: system_port_c <= lane_wdata;
              hit[HX_0037]: if (lane_wdata[7:4] == 4'd0) begin
                if (lane_wdata[0])
                  system_port_c <= system_port_c |
                                   (8'b0000_0001 << lane_wdata[3:1]);
                else
                  system_port_c <= system_port_c &
                                   ~(8'b0000_0001 << lane_wdata[3:1]);
                // It is NOT a second A20 control, and driving A20 from it breaks the authentic ITF:
                // its second protected-mode block RELEASES the gate with `out 0xF2,0` / `out
                // 0xF6,2` (BANK4@0xF8952/0xF8956) and then pulses port C bit 4 with the BSR bytes
                // 0x09/0x08 around its extended-memory walk, masking that walk's 128 KiB zero-fill
                // onto physical 0-0x1FFFF and destroying the GDT image at 0x8000 and the IDT at
                // 0x9000 it had just installed.
              end
              hit[HX_053D]: begin
                rom_gate_ide <= lane_wdata[4];
                bios_ram_gate <= lane_wdata[1];
              end
              hit[HX_063C]: pci_d8_select <= lane_wdata;
              hit[HX_00F0]: begin
                // NP2kai's handler is unconditional (io/cpuio.c cpuio_of0 latches the CPU mode,
                // clears A20, raises CPU_RESETREQ, discards the data byte) and CPU_RESETREQ is
                // CPU_SHUT plus the IDE/host/PCI base resets, not a whole-machine reset; QEMU's
                // 8255 port-C "arm" bits are its model alone.
                cpu_reset_req <= 1'b1;
                a20_enable <= 1'b0;
              end
              hit[HX_00F2]: a20_enable <= 1'b1;
              // NP2kai cpuio_of6 `switch(dat) { case 0x02: ... case 0x03: ... }` and MAME pc9801.cpp
              // a20_ctrl_w (`data == 0x02` / `data == 0x03`) agree.
              hit[HX_00F6]: if (lane_wdata[7:1] == 7'h01) a20_enable <= ~lane_wdata[0];
              hit[HX_0EE0]: begin
                post_code <= lane_wdata;
                post_write <= 1'b1;
              end
              hit[HX_0090], hit[HX_0092], hit[HX_0094],
              hit[HX_00C8], hit[HX_00CA], hit[HX_00CC], hit[HX_04BE],
              hit[HX_00BE], hit[HX_00BF]: ;
              // Bit 2 SET asks for RAM at 15-16 MiB, so the hole enable is its INVERSE (qemu
              // `enable = !(data & 0x04)`; NP2kai #107's debug print agrees).
              hit[HX_043B]: sys16m_en_q <= ~lane_wdata[2];
              // Bit 0 round-trips with the read, which is what makes the IDE ROM's
              // save/0x81/restore idiom (BANK3 offsets 0xDA9/0xDB7) idempotent. QEMU accepts only
              // the exact bytes 0x80/0x81 (pc98-mem.c:788-801); bit 0 is equivalent for every value
              // the firmware writes or reads back.
              hit[HX_1E8E]: ide_ram_gate <= lane_wdata[0];
              // 0x9A0: the ff2 query INDEX (NP2kai gdc_o9a0 stores dat, io/gdc.c:963-967).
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
              // The bus mouse's uPD8255 PPI latches and its 0xBFDB timer port are consumed by
              // pc9821_mouse on the same strobe (the three latches, the 8255 control word's mode
              // and bit set/reset forms, and the timing field - NP2kai
              // mouseif_o7fd9/o7fdb/o7fdd/o7fdf and mouseif_obfdb, io/mouseif.c:179-218, 309-312).
              hit[HX_7FD9], hit[HX_7FDB], hit[HX_7FDD], hit[HX_7FDF],
              hit[HX_BFDB]: ;
              // The printer port trio (NP2kai prt_o40/prt_o44, io/printif.c:44-76): 0x40 stores
              // lastData (and runs the SELECT-BUSY workaround - seven consecutive DC1 bytes arm the
              // one-shot busy 0x42's read clears), 0x44 the strobe latch.
              hit[HX_0040]: begin
                prt_last_data <= lane_wdata;
                if (lane_wdata == 8'h11) begin
                  if (prt_select_count > 4'd5) prt_select_busy <= 1'b1;
                  else prt_select_count <= prt_select_count + 4'd1;
                end else prt_select_count <= 4'd0;
              end
              hit[HX_0044]: prt_i44_data <= lane_wdata;
              // None is modelled: the CG-ROM block's 0xA7 (BANK4@0xFC103, 0xFC2F7, 0xFC2FB), the
              // DMA extended bank registers and 0x0E0F (BANK4@0xFCB81-0xFCB9E, BANK2@0x0005), and
              // the accelerator's index/data pair with its relay latch (BANK4@0xFD27B writes 0xFAC,
              // and 0xFD28F/0xFD3AE/0xFD3C6/0xFD3E4 write the 0xFAA pair as a 16-bit `out dx,ax`,
              // so 0xFAB is the pair's high byte).
              hit[HX_00A7],
              hit[HX_0E00], hit[HX_0E02], hit[HX_0E05], hit[HX_0E07],
              hit[HX_0E09], hit[HX_0E0B], hit[HX_0E0F],
              hit[HX_0FAA], hit[HX_0FAB], hit[HX_0FAC]: ;
              // The ITF's clock pair (BANK4@0xFCAF5): bit 3 latches from a write whose high nibble
              // is 0 (see r9894_b3).
              hit[HX_9894]: if (lane_wdata[7:4] == 4'h0) r9894_b3 <= lane_wdata[3];
              hit[HX_9892]: if (lane_wdata[7:4] == 4'h0) r9892_b3 <= lane_wdata[3];
              // Every write is gated by the EGC enable (NP2kai egc_o4a0 checks `vramop.operate &
              // (1<<VOPBIT_EGC)` before it does anything, so a guest that writes 0x4A4 without
              // enabling the EGC sees no effect), and the MASK register is gated again by the
              // foreground/background colour field: while 0x4A2's bits 13-14 are non-zero the mask
              // register is not writable (egc_o4a0 case 0x08/0x09).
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
              hit[HX_04AC]: if (egc_gate) begin
                 egc_sft[7:0] <= lane_wdata;
                 egc_shift_we <= 1'b1;
               end
              hit[HX_04AD]: if (egc_gate) begin
                 egc_sft[15:8] <= lane_wdata;
                 egc_shift_we <= 1'b1;
               end
              hit[HX_04AE]: if (egc_gate) begin
                 egc_leng[7:0] <= lane_wdata;
                 egc_shift_we <= 1'b1;
               end
              hit[HX_04AF]: if (egc_gate) begin
                 egc_leng[15:8] <= lane_wdata;
                 egc_shift_we <= 1'b1;
               end
              hit[HX_18F0]: begin unk_sel <= lane_wdata; unk_ptr <= 6'd0; end
              hit[HX_18F2], hit[HX_18F3]: ;
              hit[HX_0530]: msw_addr <= lane_wdata;
              hit[HX_0531]: msw_written[msw_cell] <= 1'b1;
              hit[HX_0610]: itf_stage  <= lane_wdata;
              hit[HX_0436]: config_436 <= lane_wdata;
              hit[HX_0439]: config_439 <= lane_wdata;
              hit[HX_063F]: config_63f <= lane_wdata;
              hit[HX_0461]: begin
                win0_sel       <= next_win0;
                win0_sel_moved <= (next_win0 != 8'h08);
              end
              hit[HX_0463]: win1_sel   <= lane_wdata;
              hit[HX_0149]: latch_149  <= lane_wdata;
              hit[HX_006C]: border_6c  <= lane_wdata[7:4];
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
                pci_d8_select   <= 8'hFC;
                win0_sel        <= 8'h08;
                win0_sel_moved  <= 1'b0;
                win1_sel        <= 8'h0A;
                top_shadow_en   <= 1'b0;
                soft_reboot <= 1'b1;
              end
              // 0x31: the ITF writes the complement of an SDIP image byte here
              // (BANK4@0x46AB/0x47D7/0x4AE9) and then reads the *strap* back later in the same
              // routine (BANK4@0x46D2), so latching the write would make the ITF's own bit-4 merge
              // self-defeating.
              hit[HX_0031]: ;
              default: begin
                if (sdip_ctrl_port) begin
                  sdip_ctrl <= lane_wdata;
                end
              end
            endcase
          end else begin
            read_data[{lane, 3'b000} +: 8] <= lane_rdata;
            // The read side effects: 0x11 clears dmac.stat's low nibble on the read (NP2kai
            // dmac_i11, io/dmac.c:290-295) and 0x42 consumes its one-shot SELECT-BUSY (prt_i42,
            // io/printif.c:83-112).
            if (hit[HX_0042]) prt_select_busy <= 1'b0;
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

  // ==================== THE POSTED 0x5F WRITE ============================= The machine POSTS `out
  // 0x5f`: the CPU goes on at once and the bus stays busy behind it. docs/probes/XE10T-XE10.TXT /IO
  // W8_005F times 1024 back-to-back writes with k nops between them (k = 0, 2, 4, 8, 16, 32): the
  // period is flat at 1744.0-1744.4 ns by the PIT (1751.6 ns by the coarser ARTIC) while the nops
  // alone grow from 19 to 340 ns (`SWEEP W8_005F period 1751.6 ns ... KNEE-NOT-FOUND`), so up to
  // 340 ns of following work overlaps each write and the write itself occupies the bus for 1744 ns.
  wire        post_5f_load = (state == S_BYTE) && request_write && hit[HX_005F];
  always @(posedge clk) begin
    if (reset)              post_5f <= 12'd0;
    else if (post_5f_load)  post_5f <= IO_POST_5F - 12'd2;
    else if (post_5f != 0)  post_5f <= post_5f - 12'd1;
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
      if (win0_reset_seen && (win0_sel_moved != (win0_sel != 8'h08)))
        $error("pc9821_iobus: win0_sel_moved=%b disagrees with win0_sel=%02x", win0_sel_moved, win0_sel);
      if (artic_freeze && artic_tick && artic_pend)
        $error("pc9821_iobus: a second ARTIC tick inside one 0x5C-0x5F access - the deferral holds one");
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

endmodule

`default_nettype wire
