`timescale 1ns / 1ps
`default_nettype none

// The PC-98 I/O port decoder: routes each byte access to its device, and holds the system ports that have no device
// of their own. BANKn@ and BIOS.ROM@ cite offsets in the machine's firmware banks.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-high `reset`.
//    - Parameter `SYS_CLOCK_HZ` (32-bit unsigned, default 0; must be in `47_058_824..133_000_000` Hz,
//      elaboration-guarded). Feature parameters: `SDIP_WRITES_ENABLED` (default 1), `MPU_EN` (default 0),
//      `SDRAM_PHASE_DYN` (default 0), `GAMEPORT_118` (default 0), `DBG_STATUS_PORT` (default 0: `0x0EE0` reads
//      open-bus `0xFF`; 1: reads `debug_status`).
//    - Reset-sampled inputs: `cfg_ram_mib[6:0]` (RAM size in MiB, `0..127`), `gdc_clock_5m`, `msw_hold`,
//      `text_lines_20`, `floppy_mode[1:0]`.
//    - Reset state: `state=S_IDLE`, `cpu_ready=0`, `cpu_resp_valid=0`, `top_bank=4'd8` (`BANK_ITF`),
//      `rom_bank_43f=4'd8`, `0x043F=0xC4`, `ems_state=2'd0`, `top_shadow_en=0`, `ide_rom_enable=1`,
//      `bios_ram_gate=0`, `ide_ram_gate=0` (`0x1E8E=0xFE`), `d8_bank=2'd0` (`0x063C=0xFC`), `dma_1m_mask=0`,
//      `beep_mute=1` (`system_port_c=8'hB8`), `a20_enable=0`, `sys16m_en=1` (`0x043B=0xFB`),
//      `sound_extend=0`, `a460_b1=0`, `win0_sel=8'h08`, `win0_sel_moved=0`, `crt31k=0` (`0x09A8=0x00`),
//      `gdc_9a2_hi=2'b00` (`0x09A2=0x00`), `cpu_reset_req=0`, `post_write=0`, `soft_reboot=0`,
//      `cache_flush_req=0`, `unmapped_writes=0`, `unmapped_reads=0`.
// 2. Handshakes & Timing:
//    - CPU I/O bus (`cpu_addr`, `cpu_din`, `cpu_be`, `cpu_valid`, `cpu_write`, `cpu_dout`, `cpu_ready`,
//      `cpu_resp_valid`): accepted in `S_IDLE` when `cpu_valid=1` (`cpu_addr[31:16]==0`, sim-only `$fatal`;
//      `cpu_be==4'd0` treated as `4'b0001`), waits in `S_IOWAIT`, walks active lanes in `S_BYTE`, asserts
//      1-cycle registered `cpu_ready` (and `cpu_resp_valid` on reads) in `S_REPLY` with `cpu_dout` valid, then
//      takes an unconditional 1-cycle `S_HOLD` bubble to `S_IDLE`. Caller MUST drop `cpu_valid` for >= 1 cycle
//      between accesses so `S_IDLE` never re-accepts the prior request (sim-only `$fatal`).
//    - Device bus (`device_io_*`, `*_cs`, `device_rd_wait`, `device_rd_hold`, `device_wr_wait`): all 13 `*_cs`
//      outputs are registered 1-cycle lookaheads from `port_addr_nx`. On reads, `device_io_rd` asserts in
//      `S_BYTE`; if `device_rd_wait=0`, `device_io_dout` is captured at the end of `S_BYTE`; if `device_rd_wait=1`
//      (and `!flush_required`), FSM enters `S_DEVWAIT`, clears `device_io_rd`, and captures `device_io_dout` when
//      `!device_rd_hold`. On writes, `device_wr_wait=1` stalls `S_BYTE` and masks `device_io_wr` until cleared.
//    - Direct sub-buses (`dma_*`, `fdc_*`, `mouse_*`): `dma_sel`/`fdc_rd`/`fdc_wr`/`mouse_rd`/`mouse_wr`
//      strobe in `S_BYTE` with 0-cycle combinational `*_rdata`; `dma_port`, `fdc_win_2dd`, `fdc_cs`, and
//      `mouse_cs` are state-independent decodes of the active address; `dma_1m_mask` is a registered level.
//    - Cache flush (`cache_flush_req`, `cache_flush_busy`, `cache_flush_done`): mapping changes (`0x043B/043D/
//      043F/0461/053D/063C`) or `0x043F <= 0xA0` assert 1-cycle registered `cache_flush_req` (sim-only `$fatal`
//      if `cache_flush_busy` is already set) and wait in `S_FLUSH` until `cache_flush_done=1`.
//    - Pulse vs level outputs: `soft_reboot` (`0x0534[0]=1`), `post_write` (`0x0EE0` write), `sdip_seed_pulse`,
//      `egc_shift_we`, and `dbg_last_io_stb` are 1-cycle active-high pulses. `cpu_reset_req` is a registered
//      level active while `sdip_busy`, `triple_fault_reset`, or on `0x00F0`/`0x0534[0]=1` writes.
//      `triple_fault_reset` forces `cpu_reset_req` high and clears `a20_enable` with priority over A20 port writes.
// 3. Latency, Mode Asymmetry & Xe10 System-Port Readback Contract:
//    - 16-bit word-read termination applies identically in BOTH `io_timing_xe10` modes (0 and 1); only the
//      wait classes depend on `io_timing_xe10` (`1` applies measured Xe10 wait classes, `docs/probes/XE10T-XE10.TXT`;
//      `0` uses minimum hold except PIT writes and the 1744 ns `0x5F` posted-write cooldown).
//    - `sound_spb=1` disables `0xA460` decode (reads `0xFF`, ignores writes); when `sound_spb=0`, `0xA460` reads
//      `{6'b010000, a460_b1, sound_extend}` where `a460_b1` is stored with no output effect
//      (`docs/probes/XAUD-XE10-decode.txt`). `egc_gate=1` enables EGC writes at `0x04A0..0x04AF` (write-only,
//      reads `0xFF`). ARTIC (`0x5C..0x5F`) freezes on any read across all non-`S_IDLE` states and ignores writes
//      (`docs/probes/LNX-XE10-ARTIC_WR.TXT`).
//    - Bank/EMS/gate latches & readbacks:
//        * `0x043D` bit 1 (`0x02`/`0x12` = `BANK_BIOS_TOP` vs `0x00`/`0x10`/`0x18` = `rom_bank_43f`) and
//          `0x043F = Ex` (`rom_bank_43f`) are two independent latches (`docs/probes/SHBANK-XE10.TXT`). `0x043F`
//          decodes bits `7:5` and reads back `{bank43f_rd[2], bank43f_rd[2:0], reg_43f_c4[1:0], reg_43f_80,
//          reg_43f_20}` (`docs/probes/RISKY-XE10-43F.TXT`, `docs/probes/RISKY-XE10-43FSEQ.TXT`); EMS nibble
//          `0x20`/`0x22`/`0x24` selects VRAM/64 KiB RAM/unmapped (`docs/probes/EMS.TXT`).
//        * `0x063C` resets to `0xFC` (IDE ROM), reads back the full byte from `iobus_mem`, selects BIOS banks
//          (`1`/`3`) vs IDE ROM (`0`/`2`) on bits `1:0`, and flushes cache on view changes
//          (`docs/probes/D8BANK-XE10.TXT`). `0x1E8E` gates IDE work RAM at `0xDA000-0xDBFFF`
//          (`docs/probes/SHADOWW.TXT`). `0x043B` resets to `0xFB` (`sys16m_en=1`; `docs/probes/KIT2-XE10-RISKY-43B.TXT`).
//        * `0x00BF` reads `0xFF` in every floppy mode (`docs/probes/FDMODE-XE10.TXT`). `0x00F0` reads IDE
//          unit-0/2 connect status on bits `6:5` (`0xA9`/`0x89`, `docs/probes/PORTS.TXT`). `0x0EE0` reads open-bus
//          `0xFF` when `DBG_STATUS_PORT=0` (`docs/probes/PORTS.TXT`). A20 gate masks bit 20 only (`BIT20-ONLY`,
//          `docs/probes/A20MAP-XE10.TXT`). `0x0037` mode word (bit 7 = 1) clears Port C
//          (`docs/probes/KIT13-XE10-PECHO.TXT`).
//    - Extended-video query & display latches (`0x09A0`, `0x09A2`, `0x09A8`):
//        * `0x09A0`: un-written reads `0x01` (`docs/probes/PORTS.TXT`); when `gdc_ff2_ext[4]` (`q9a0_dis`, set by
//          `0x6A=0x45` or `0x87` under `mode2_wren=1`) is high, all reads return `0xFF`
//          (`docs/probes/LNX-XE10-P6AEXT.TXT`). Otherwise full 256-index map: `0x00, 0x06, 0x0B, 0x0C, 0x0E, 0x0F,
//          0x18..0x1F, 0x25..0xFF` -> `0xFF`; `0x10..0x17, 0x24` -> `0x00`; `0x01..0x05, 0x07..0x0A, 0x0D` -> live
//          `gdc_ff2_state` bits (with `gdc_clock[1]` OR'd at index `0x09` only); `0x20..0x23` -> `{7'b0,
//          gdc_ff2_ext[idx-0x20]}` (`docs/probes/KIT14-XE10-Q9A0.TXT`, `docs/probes/KIT15-XE10-Q9A0R.TXT`,
//          `docs/probes/RDBACK.TXT`, `docs/probes/LNX-XE10-P9A0EXT.TXT`, `docs/probes/LNX-XE10-P6AQ20.TXT`).
//        * `0x09A2`: resets to `0x00`, latches `wdata[7:6]`, reads back `{gdc_9a2_hi, 6'b00_0000}` (`& 0xC0`;
//          `docs/probes/LNX-XE10-BIOS_IO_SUSPECTS.TXT`, `docs/probes/LNX-XE10-P6AQ20.TXT`).
//        * `0x09A8`: 2-bit readback latch `{6'b0, gdc_9a8_b1, gdc_9a8_31k}` (`docs/probes/RDBACK.TXT`,
//          `docs/probes/LNX-XE10-P9A0EXT.TXT`).
// 4. Packing & Valid Ranges:
//    - `gdc_ff2_state[10:0]` (queried via `0x09A0`): `[0]` `mode1[1]` (color/mono, q01), `[1]` `mode1[4]`
//      (200-line, q02), `[2]` `mode1[7]` (display on, q03), `[3]` `mode2_16color` (q04), `[4]` `mode2_egc` (q07),
//      `[5]` `mode2_wren` (q08), `[6]` `mode2_textshift` (q05), `[7]` `gdc_clock[0]` (q09 bit 0), `[8]`
//      `gdc_clock[1]` (q09 bit 1), `[9]` `mode2_256col` (q0A), `[10]` `mode2_256e` (q0D).
//    - `gdc_ff2_ext[4:0]` (queried via `0x09A0`): `[0]` `mode2_q20` (q20), `[1]` `mode2_q21` (q21),
//      `[2]` `mode2_q22` (q22), `[3]` `mode2_q23` (q23), `[4]` `q9a0_dis` (forces all `0x09A0` reads to `0xFF`).
//    - `floppy_mode[1:0]`: `0` = Auto 1M, `1` = 1M (2HD), `2` = Auto 640K, `3` = 640K (2DD).
//    - `setup_cfg[23:0]`: `{sdip_seed_a2[7:0], sdip_seed_a3[7:0], dip2_reg[7:0]}`.
//    - `dbg_gate[3:0]`: `{ide_rom_enable, rom_gate_ide, d8_bank[1:0]}`.
//    - `ems_state[1:0]`: `0` = VRAM, `1` = 64 KiB page, `2` = unmapped (`3` forbidden, sim-only `$fatal`).
//    - `top_bank[3:0]`: `0..7` BIOS banks, `8` `BANK_ITF`, `9` `BANK_BIOS_TOP` (`> 9` forbidden, sim-only `$fatal`).
//    - `beep_vol[1:0]` (`0..3`), `mouse_dip_strap[2:0]`, `d8_bank[1:0]`: live SDIP / `0x063C` outputs.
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

    // DMA sub-bus (to pc9821_legacy_periph)
    output wire       dma_sel,
    output wire       dma_wr,
    output wire [4:0] dma_idx,
    output wire [7:0] dma_wdata,
    output wire       dma_1m_mask,
    input  wire [7:0] dma_rdata,

    // FDC sub-bus (to pc9821_legacy_periph)
    output wire       fdc_cs,
    output wire       fdc_wr,
    output wire       fdc_rd,
    output wire [2:0] fdc_addr,
    output wire       fdc_win_2dd,
    output wire [7:0] fdc_wdata,
    output wire       fdc_fd_640k,
    output wire       fdc_fd_auto,
    input  wire [7:0] fdc_rdata,
    input  wire       fdc_strap_2hd,

    // Bus mouse sub-bus (to pc9821_legacy_periph)
    output wire       mouse_cs,
    output wire       mouse_wr,
    output wire       mouse_rd,
    output wire [2:0] mouse_addr,
    output wire [7:0] mouse_wdata,
    output wire [2:0] mouse_dip_strap,
    input  wire [7:0] mouse_rdata,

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

    // What the 0x09A0 query reads from the GDC registers (NP2kai gdc_i9a0, io/gdc.c:969-1030;
    // docs/probes/LNX-XE10-P6AEXT.TXT, LNX-XE10-P9A0EXT.TXT, LNX-XE10-P6AQ20.TXT).
    input wire [10:0] gdc_ff2_state,
    input wire [4:0]  gdc_ff2_ext,

    // Even address = low byte, odd = high (NP2kai egc_o4a0, io/egc.c:24-95).
    output wire [15:0] egc_access,
    output wire [15:0] egc_fgbg,
    output wire [15:0] egc_ope,
    output wire [15:0] egc_fg,
    output wire [15:0] egc_mask,
    output wire [15:0] egc_bg,
    output wire [15:0] egc_sft,
    output wire [15:0] egc_leng,
    // These two registers re-arm the shifter (NP2kai egcshift(), io/egc.c:78-95).
    output wire        egc_shift_we,

    output wire [3:0] dbg_gate,

    // The ITF writes its test number here: 0x1D is the EMS check at BANK4@0xF8290.
    output wire [7:0] dbg_itf_stage,

    output wire [15:0] dbg_artic_hi,

    output reg  [15:0] dbg_last_io_addr,
    output reg  [7:0]  dbg_last_io_data,
    output reg         dbg_last_io_rd,
    output reg         dbg_last_io_wr,
    output reg         dbg_last_io_stb,

    output wire        cache_flush_req,
    input  wire        cache_flush_busy,
    input  wire        cache_flush_done,

    output wire        crt31k
);

  import pc9821_ports_pkg::*;

  // Declared SYS_CLOCK_HZ range. Floor: ceil(255 ns x clk) must cover the hold's 1 + 2 + IO_XE10_CPU_CYC + 2
  // cycles (the 0x0FAA class, docs/probes/XE10T-XE10.TXT). Ceiling: the SDRAM timing table is characterised to 133 MHz.
  localparam [31:0] SYS_CLOCK_MIN_HZ = 32'd47_058_824;
  localparam [31:0] SYS_CLOCK_MAX_HZ = 32'd133_000_000;
  generate
    if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ || SYS_CLOCK_HZ > SYS_CLOCK_MAX_HZ) begin : g_bad_sysclk
      pc9821_iobus_requires_valid_sys_clock_hz u_err ();
    end
  endgenerate

  localparam [2:0] S_IDLE    = 3'd0;
  localparam [2:0] S_BYTE    = 3'd1;
  localparam [2:0] S_FLUSH   = 3'd2;
  localparam [2:0] S_REPLY   = 3'd3;
  localparam [2:0] S_HOLD    = 3'd4;
  localparam [2:0] S_DEVWAIT = 3'd5;
  localparam [2:0] S_IOWAIT  = 3'd6;

  localparam [3:0] BANK_ITF      = 4'd8;
  localparam [3:0] BANK_BIOS_TOP = 4'd9;

  reg [2:0]  state;
  /* verilator lint_off UNUSEDSIGNAL */ // upper 16 bits are asserted zero in sim; low 2 bits come from lane
  reg [31:0] base_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [31:0] write_data;
  reg [3:0]  pending_be;
  reg        request_write;
  reg [31:0] read_data;
  assign cpu_dout = read_data;

  reg [7:0] itf_stage;
  assign dbg_itf_stage = itf_stage;

  reg        flush_start;
  assign cache_flush_req = flush_start;
  wire flush_busy = cache_flush_busy;
  wire flush_done = cache_flush_done;

  reg       rom_gate_ide;
  // 0x063C reads back the whole byte from iobus_mem (docs/probes/D8BANK-XE10.TXT); low 2 bits kept in flops.
  reg [1:0] d8_bank_q;
  reg [7:0] system_port_c;

  // 0x09A0: the query index, and whether one was written. Until then the machine answers 0x01
  // (docs/probes/PORTS.TXT), where NP2kai's index 0 answers 0xFF.
  reg [7:0] gdc_ff2;
  reg       gdc_ff2_written;
  // 0x09A2: 2-bit upper-nibble latch (docs/probes/LNX-XE10-BIOS_IO_SUSPECTS.TXT, LNX-XE10-P6AQ20.TXT).
  reg [1:0] gdc_9a2_hi;
  // 0x09A8 reads back (docs/probes/RDBACK.TXT `port=09A8 before=00 wrote=01 after=01 back=00`).
  reg       gdc_9a8_31k;
  reg       gdc_9a8_b1;
  assign crt31k = gdc_9a8_31k;

  assign beep_mute = system_port_c[3];

  // 0x063C does not gate the IDE ROM: the BIOS sets its low bits to 3 just before `call far D800:000C` (BANK6 offset
  // 0x567C-0x5698).
  assign ide_rom_enable = rom_gate_ide;
  assign dbg_gate       = {ide_rom_enable, rom_gate_ide, d8_bank_q};
  assign d8_bank        = d8_bank_q;

  // 0x043B bit 2 set turns the 15-16 MiB space off (NP2kai issue #107; qemu pc98-mem.c mem_sys16m_write).
  reg sys16m_en_q;
  assign sys16m_en = sys16m_en_q;

  // 0xA460 bit 1: stored, no effect on the output (docs/probes/XAUD-XE10-decode.txt A460W).
  reg a460_b1;

  // Reset-sampled guest RAM size in MiB (V-RTL-13: sampled on reset cycle for zero lag).
  /* verilator lint_off PROCASSINIT */ // matches 16 MiB default before first reset
  reg [6:0] cfg_ram_mib_eff = 7'd16;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) cfg_ram_mib_eff <= cfg_ram_mib;
  end

  /* verilator lint_off UNUSEDSIGNAL */ // be[3] is the default fall-through when be[2:0]==0
  function automatic [1:0] first_lane(input [3:0] be);
    /* verilator lint_on UNUSEDSIGNAL */
    begin
      if (be[0]) first_lane = 2'd0;
      else if (be[1]) first_lane = 2'd1;
      else if (be[2]) first_lane = 2'd2;
      else first_lane = 2'd3;
    end
  endfunction

  reg  [1:0]  lane;
  wire [15:0] port_addr  = {base_addr[15:2], lane};
  wire [7:0]  lane_wdata = write_data[{lane, 3'b000} +: 8];
  wire [3:0]  lane_mask  = 4'b0001 << lane;
  wire        last_lane  = (pending_be & ~lane_mask) == 4'd0;

  // Combinational port decoder (116 packed hit[] entries plus hit_09a2).
  wire [HX_COUNT-1:0] hit;
  wire                hit_09a2;
  pc9821_iobus_hit_decode u_hit_decode (
      .port_addr(port_addr),
      .hit(hit),
      .hit_09a2(hit_09a2)
  );

  // I/O wait-state timer, Xe10 class/word-termination calculator, and 0x5F posted-write timer.
  wire [3:0]  access_be_walk = (cpu_be == 4'd0) ? 4'b0001 : cpu_be;
  wire [3:0]  term_tail;
  wire [31:0] term_fill;
  wire        wait_hold_done;
  wire        lane_idle_acc = (state == S_IDLE) && cpu_valid;
  wire        post_5f_load  = (state == S_BYTE) && request_write && hit[HX_005F];

  pc9821_iobus_wait #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ)
  ) u_wait (
      .clk(clk),
      .reset(reset),
      .io_timing_xe10(io_timing_xe10),
      .req_start(lane_idle_acc),
      .req_addr(cpu_addr[15:0]),
      .req_be(cpu_be),
      .req_write(cpu_write),
      .post_5f_load(post_5f_load),
      .in_wait(state == S_IOWAIT),
      .term_tail(term_tail),
      .term_fill(term_fill),
      .hold_done(wait_hold_done)
  );

  // Memory-mapping & cache-flush decode.
  wire next_ide_from_gate  = lane_wdata[4];
  // 0x053D bit 1 selects RAM or ROM in the firmware windows (QEMU mem_apply_top_bank).
  wire next_bios_from_gate = lane_wdata[1];
  // 0x043D bit 1 and 0x043F = Ex are two independent latches (docs/probes/SHBANK-XE10.TXT: AFT/RE0/UND/ALT/ALU/ALX):
  // 0x043F = Ex always updates rom_bank_43f (reset to BANK_ITF), while 0x043D = 02/12 shows TOP and 00/10/18 shows rom_bank_43f.
  reg  [3:0] rom_bank_43f;
  wire [3:0] next_bank_043d =
      (lane_wdata == 8'h02 || lane_wdata == 8'h12) ? BANK_BIOS_TOP :
      (lane_wdata == 8'h00 || lane_wdata == 8'h10 ||
       lane_wdata == 8'h18) ? rom_bank_43f : top_bank;
  wire [3:0] next_bank_043f =
      (lane_wdata[7:5] == 3'b111 && top_bank != BANK_BIOS_TOP) ? {1'b0, lane_wdata[3:1]} :
                                                                 top_bank;
  // docs/probes/EMS.TXT `B0000 under 20/22/24: 1111 2222 FFFF`.
  wire [1:0] next_ems_state =
      (lane_wdata[7:4] == 4'h2) ? ((lane_wdata[3:0] == 4'h0) ? 2'd0 :
                                   (lane_wdata[3:0] == 4'h2) ? 2'd1 :
                                   (ems_state == 2'd0)       ? 2'd0 : 2'd2) :
                                   ems_state;
  wire next_top_shadow_en = (lane_wdata[7:4] == 4'h8) ? 1'b1 : top_shadow_en;
  // Bit 0 is dropped from the page (QEMU pc98-mem.c:295,708) but reads back set: see the read arms.
  wire [7:0] next_win0     = lane_wdata & 8'hFE;
  wire       next_sys16m_en = ~lane_wdata[2];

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
  wire cache_flush_required = request_write && (hit[HX_043F]) && (lane_wdata == 8'hA0);
  wire flush_required       = mapping_flush_required || cache_flush_required;

  wire flush_trig      = (state == S_BYTE) && flush_required;
  wire flush_committed = flush_start || flush_busy;
  wire flush_launch    = flush_trig & ~flush_committed;

  always @(posedge clk) begin
    if (reset) flush_start <= 1'b0;
    else       flush_start <= flush_launch;
  end

  // Device bus & byte-commit strobes.
  wire device_port  = dev_bus_cs;
  wire lane_wr_wait = device_port && request_write && device_wr_wait;
  wire byte_wr      = (state == S_BYTE) && request_write && !lane_wr_wait;
  wire byte_rd      = (state == S_BYTE) && !request_write &&
                      !(device_port && !flush_required && device_rd_wait);

  assign device_io_addr = port_addr;
  assign device_io_din  = lane_wdata;
  assign device_io_wr   = (state == S_BYTE) && request_write && device_port && !device_wr_wait;
  assign device_io_rd   = (state == S_BYTE) && !request_write && device_port;

  // Next-lane & next-port lookahead for registered device select and M10K store read port.
  wire lane_advance = byte_wr || byte_rd || ((state == S_DEVWAIT) && !device_rd_hold);
  wire [3:0]  pending_be_nx = reset         ? 4'd0 :
                              lane_idle_acc ? (access_be_walk & ~term_tail) :
                              lane_advance  ? (pending_be & ~lane_mask) : pending_be;
  wire [15:2] base_port_nx  = reset         ? 14'd0 :
                              lane_idle_acc ? cpu_addr[15:2] : base_addr[15:2];
  wire [1:0]  lane_nx       = first_lane(pending_be_nx);
  wire [15:0] port_addr_nx  = {base_port_nx, lane_nx};
  always @(posedge clk) lane <= lane_nx;

  wire [3:0]  mem_be_nx   = lane_advance ? (pending_be & ~lane_mask) : pending_be;
  wire [1:0]  mem_lane_nx = first_lane(mem_be_nx);
  wire [15:0] mem_port_nx = {base_addr[15:2], mem_lane_nx};

  // Unified M10K storage, SDIP seed FSM, MSW, UNK, scratch, MBCFG, CBCTL.
  wire       store_rd_sel;
  wire [7:0] store_rdata;
  wire       sdip_port_hit;
  wire       sdip_busy;
  wire       fd_640k;
  wire       fd_auto;

  pc9821_iobus_store #(
      .SDIP_WRITES_ENABLED(SDIP_WRITES_ENABLED)
  ) u_store (
      .clk(clk),
      .reset(reset),
      .soft_reboot(soft_reboot),
      .gdc_clock_5m(gdc_clock_5m),
      .msw_hold(msw_hold),
      .text_lines_20(text_lines_20),
      .floppy_mode(floppy_mode),
      .cfg_ram_mib(cfg_ram_mib_eff),
      .port_addr(port_addr),
      .mem_port_nx(mem_port_nx),
      .hit(hit),
      .byte_wr(byte_wr),
      .byte_rd(byte_rd),
      .wdata(lane_wdata),
      .store_rd_sel(store_rd_sel),
      .store_rdata(store_rdata),
      .sdip_port_hit(sdip_port_hit),
      .sdip_seed_pulse(sdip_seed_pulse),
      .sdip_busy(sdip_busy),
      .setup_cfg(setup_cfg),
      .beep_vol(beep_vol),
      .mouse_dip_strap(mouse_dip_strap),
      .fd_640k(fd_640k),
      .fd_auto(fd_auto)
  );

  // 307.2 kHz Bresenham ARTIC timestamp counter.
  // One counter value per read access; writes to 0x5C-0x5F leave the counter running (NP2kai io/artic.c artic_r16;
  // docs/probes/LNX-XE10-ARTIC_WR.TXT:181 `O 0x5fe7`, :186 `O 0x6095` across OUTW 0x5C 0x0000).
  wire        artic_freeze = (state != S_IDLE) && !request_write && (base_addr[15:2] == 14'h0017);
  /* verilator lint_off UNUSEDSIGNAL */ // bits [31:24] are part of the 32-bit ARTIC counter; ports read [23:0]
  wire [31:0] artic_cnt;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_artic #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ)
  ) u_artic (
      .clk(clk),
      .reset(reset),
      .soft_reboot(soft_reboot),
      .freeze(artic_freeze),
      .cnt(artic_cnt),
      .hi(dbg_artic_hi)
  );

  // EGC register bank (0x04A0..0x04AF).
  wire egc_we = byte_wr && (port_addr[15:4] == 12'h04A);
  pc9821_iobus_egc_regs u_egc_regs (
      .clk(clk),
      .reset(reset),
      .egc_gate(egc_gate),
      .we(egc_we),
      .addr(port_addr[3:0]),
      .wdata(lane_wdata),
      .hi_follows(pending_be[3]),
      .access_done(state == S_REPLY),
      .egc_access(egc_access),
      .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope),
      .egc_fg(egc_fg),
      .egc_mask(egc_mask),
      .egc_bg(egc_bg),
      .egc_sft(egc_sft),
      .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we)
  );

  // DMAC (uPD71071) sub-bus decode.
  wire       dma_port  = (port_addr <= 16'h0029) && port_addr[0];
  wire       dma_hi    = hit[HX_0E05] || hit[HX_0E07] || hit[HX_0E09] || hit[HX_0E0B];
  wire [1:0] dma_hi_ch = port_addr[2:1] - 2'd2;
  reg        dma_1m_mask_q;
  assign dma_sel     = (state == S_BYTE) && (dma_port || dma_hi);
  assign dma_wr      = request_write;
  assign dma_idx     = dma_hi ? {3'b110, dma_hi_ch} : port_addr[5:1];
  assign dma_wdata   = lane_wdata;
  assign dma_1m_mask = dma_1m_mask_q;

  // FDC (uPD765A) sub-bus decode: one controller at 2HD (0x90/92/94) and 2DD (0xC8/CA/CC) windows.
  // The window the mode bit does not select reads 0xFF and drops writes (NP2kai io/fdc.c:1128, 1138, 1156, 1063,
  // 1084). qemu-pc98 and MAME answer at both; MAME's TODO says it should not (pc9801.cpp:567-569).
  wire fdc_win_2hd = hit[HX_0090] || hit[HX_0092] || hit[HX_0094];
  assign fdc_win_2dd = hit[HX_00C8] || hit[HX_00CA] || hit[HX_00CC];
  wire fdc_win_sel = fdc_win_2dd ? ~fdc_strap_2hd : fdc_strap_2hd;
  assign fdc_cs      = ((fdc_win_2hd || fdc_win_2dd) && fdc_win_sel) ||
                       hit[HX_00BE] || hit[HX_00BF] || hit[HX_04BE];
  assign fdc_wr      = (state == S_BYTE) && request_write && fdc_cs;
  assign fdc_rd      = (state == S_BYTE) && !request_write && fdc_cs;
  assign fdc_addr    = (hit[HX_00BE] || hit[HX_00BF]) ? 3'd4 :
                       hit[HX_04BE] ? 3'd3 : {1'b0, port_addr[2:1]};
  assign fdc_wdata   = lane_wdata;
  assign fdc_fd_640k = fd_640k;
  assign fdc_fd_auto = fd_auto;

  // Bus mouse (8255 PPI at 0x7FD9/B/D/F and 0xBFDB) sub-bus decode.
  assign mouse_cs    = hit[HX_7FD9] || hit[HX_7FDB] || hit[HX_7FDD] ||
                       hit[HX_7FDF] || hit[HX_BFDB];
  assign mouse_wr    = (state == S_BYTE) && request_write && mouse_cs;
  assign mouse_rd    = (state == S_BYTE) && !request_write && mouse_cs;
  assign mouse_addr  = hit[HX_BFDB] ? 3'd4 : {1'b0, port_addr[2:1]};
  assign mouse_wdata = lane_wdata;

  wire system_port = |hit[HX_COUNT-1:0] || hit_09a2 || sdip_port_hit || dma_port;

  function automatic [7:0] gdc_ff2_query(input [7:0] idx, input [10:0] s, input [4:0] ext);
    reg [7:0] ret;
    begin
      if (ext[4]) begin
        // 0x6A=0x45 or 0x87 under mode2_wren=1 disables 0x09A0 query (docs/probes/LNX-XE10-P6AEXT.TXT).
        gdc_ff2_query = 8'hFF;
      end else begin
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
          // Real Xe10 full 256-index sweep (docs/probes/LNX-XE10-P9A0EXT.TXT, LNX-XE10-P6AQ20.TXT):
          // 0x10..0x17 and 0x24 read 0x00; 0x20..0x23 read extended FF2 latches; 0x18..0x1F and 0x25..0xFF read 0xFF.
          8'h10, 8'h11, 8'h12, 8'h13,
          8'h14, 8'h15, 8'h16, 8'h17,
          8'h24: ret = 8'h00;
          8'h20: ret = {7'b0, ext[0]};
          8'h21: ret = {7'b0, ext[1]};
          8'h22: ret = {7'b0, ext[2]};
          8'h23: ret = {7'b0, ext[3]};
          default: ret = 8'hFF;
        endcase
        // Clock bit 1 reads at index 9 only (docs/probes/KIT14-XE10-Q9A0.TXT:38 `C10 q00=FF q04=00 q07=00 q08=00
        // q09=02`); NP2kai ORs it into every answer.
        gdc_ff2_query = (idx == 8'h09) ? (ret | {6'b0, s[8], 1'b0}) : ret;
      end
    end
  endfunction

  // 0x043F readback latches (docs/probes/RISKY-XE10-43F.TXT: 256/256 low 7 bits, 254/256 exact;
  // docs/probes/RISKY-XE10-43FSEQ.TXT): bank[2], bank[2:0] (Ex/Fx), c4[1:0] (Cx/Dx), w80 (8x/9x), ems (2x/3x).
  reg  [1:0] reg_43f_c4;
  reg        reg_43f_80, reg_43f_20;
  wire [2:0] bank43f_rd = rom_bank_43f[3] ? 3'd4 : rom_bank_43f[2:0];

  reg [7:0] lane_rdata;
  always @* begin
    if (device_port)       lane_rdata = device_io_dout;
    else if (dma_port)     lane_rdata = dma_rdata;
    else if (store_rd_sel) lane_rdata = store_rdata;
    else case (1'b1) // synthesis parallel_case
      hit[HX_0EE0]: lane_rdata = DBG_STATUS_PORT ? debug_status : 8'hFF;
      // NP2kai fdc_i4be: rpm | 0xFE.
      hit[HX_0090], hit[HX_0092], hit[HX_0094],
      hit[HX_00C8], hit[HX_00CA], hit[HX_00CC], hit[HX_04BE],
      hit[HX_00BE]: lane_rdata = fdc_rdata;
      // 0x00BF reads FF in every floppy mode (docs/probes/FDMODE-XE10-FDM0/FDMF3/FDMF1/FDMF0.TXT `PORT 00BF=FF`;
      // NP2kai io/fdc.c:1265 attaches 0x00BE alone).
      hit[HX_00BF]: lane_rdata = 8'hFF;
      // Bit 2 reads back (NP2kai io/necio.c:15-23) on the measured base byte.
      hit[HX_043B]: lane_rdata = sys16m_en ? 8'hFB : 8'hFF;
      hit[HX_1E8E]: lane_rdata = {7'b1111_111, ide_ram_gate};
      hit[HX_09A0]: lane_rdata = gdc_ff2_ext[4] ? 8'hFF :
                                 gdc_ff2_written ? gdc_ff2_query(gdc_ff2, gdc_ff2_state, gdc_ff2_ext) : 8'h01;
      hit_09a2:     lane_rdata = {gdc_9a2_hi, 6'b00_0000};
      // docs/probes/PORTS.TXT `00F0 A9`; the ITF tests bits 5 and 6 together (BANK4@0xF8207).
      hit[HX_00F0]: lane_rdata = (8'hA9 & ~{2'b00, ide_unit0_present, 5'b00000})
                                 | {1'b0, !ide_unit2_present, 6'b000000};
      hit[HX_00F1]: lane_rdata = 8'hFF;
      // Bit 0 = A20 masked (NP2kai cpuio_if2, io/cpuio.c:71-78).
      hit[HX_00F2]: lane_rdata = a20_enable ? 8'hFE : 8'hFF;
      hit[HX_0033]: lane_rdata = 8'hF8 | {7'b0, cal_cdat};
      hit[HX_0035]: lane_rdata = system_port_c;
      // 0x5E reads 0x5D's byte (NP2kai artic_bind); the machine may read one more, when a tick lands between.
      hit[HX_005C]: lane_rdata = artic_cnt[7:0];
      hit[HX_005D]: lane_rdata = artic_cnt[15:8];
      hit[HX_005E]: lane_rdata = artic_cnt[15:8];
      hit[HX_005F]: lane_rdata = artic_cnt[23:16];
      hit[HX_043D]: lane_rdata = 8'hFF;
      hit[HX_043F]: lane_rdata = {bank43f_rd[2], bank43f_rd, reg_43f_c4, reg_43f_80, reg_43f_20};
      // Bit 0 reads 1 on the machine; QEMU returns it clear (pc98-mem.c:708).
      hit[HX_0461]: lane_rdata = win0_sel | 8'h01;
      hit[HX_0610]: lane_rdata = 8'hFF;
      hit[HX_053D]: lane_rdata = {3'b000, rom_gate_ide, 2'b11, bios_ram_gate, 1'b1};
      hit[HX_09A8]: lane_rdata = {6'b0, gdc_9a8_b1, gdc_9a8_31k};
      // The bus mouse's 8255 (NP2kai io/mouseif.c).
      hit[HX_7FD9], hit[HX_7FDB], hit[HX_7FDD],
      hit[HX_7FDF]: lane_rdata = mouse_rdata;
      // POST writes it (BANK4 0xFC103, 0xFC2F7, 0xFC2FB).
      hit[HX_00A7]: lane_rdata = 8'hFF;
      hit[HX_0E05], hit[HX_0E07], hit[HX_0E09], hit[HX_0E0B]: lane_rdata = dma_rdata;
      // No reference or capture gives 0x0E00/0x0E02, 0x0E0F or 0xFAA-0xFAC readable state: open bus.
      hit[HX_04A0], hit[HX_04A1], hit[HX_04A2], hit[HX_04A3],
      hit[HX_04A4], hit[HX_04A5], hit[HX_04A6], hit[HX_04A7],
      hit[HX_04A8], hit[HX_04A9], hit[HX_04AA], hit[HX_04AB],
      hit[HX_04AC], hit[HX_04AD], hit[HX_04AE], hit[HX_04AF]: lane_rdata = 8'hFF;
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

  wire cpu_reset_req_nx = sdip_busy || triple_fault_reset ||
                          (byte_wr && (hit[HX_00F0] || (hit[HX_0534] && lane_wdata[0])));

  // Single-writer A20 next-state (R2): triple_fault_reset takes priority over same-cycle A20 port writes.
  // 0xF0 masks A20 and resets CPU (NP2kai cpuio_of0); 0xF2 opens; 0xF6 0x02 opens / 0x03 masks (NP2kai cpuio_of6,
  // MAME a20_ctrl_w); 0x0534 bit 0 soft-reboots and masks A20.
  wire a20_enable_nx = triple_fault_reset ? 1'b0 :
                       (byte_wr && hit[HX_00F0]) ? 1'b0 :
                       (byte_wr && hit[HX_00F2]) ? 1'b1 :
                       (byte_wr && hit[HX_00F6] && (lane_wdata[7:1] == 7'h01)) ? ~lane_wdata[0] :
                       (byte_wr && hit[HX_0534] && lane_wdata[0]) ? 1'b0 :
                       a20_enable;

  always @(posedge clk) begin
    if (reset) begin
      state              <= S_IDLE;
      cpu_ready          <= 1'b0;
      cpu_resp_valid     <= 1'b0;
      base_addr          <= 32'd0;
      write_data         <= 32'd0;
      pending_be         <= 4'd0;
      request_write      <= 1'b0;
      read_data          <= 32'hFFFF_FFFF;
      top_bank           <= BANK_ITF;
      rom_bank_43f       <= BANK_ITF;
      reg_43f_c4         <= 2'b01;
      reg_43f_80         <= 1'b0;
      reg_43f_20         <= 1'b0;
      ems_state          <= 2'd0;
      top_shadow_en      <= 1'b0;
      // QEMU pc98_mem_reset: "the BX2 firmware expects the IDE ROM visible from reset".
      rom_gate_ide       <= 1'b1;
      bios_ram_gate      <= 1'b0;
      // The ITF writes 0x81 itself (BANK4 offset 0x9BF7).
      ide_ram_gate       <= 1'b0;
      // The machine reads FC, the IDE ROM (docs/probes/D8BANK-XE10.TXT). QEMU's DWIN_IDE = 1 is another encoding.
      d8_bank_q          <= 2'b00;
      dma_1m_mask_q      <= 1'b0;
      system_port_c      <= 8'hB8;
      gdc_ff2            <= 8'h00;
      gdc_ff2_written    <= 1'b0;
      gdc_9a2_hi         <= 2'b00;
      gdc_9a8_31k        <= 1'b0;
      gdc_9a8_b1         <= 1'b0;
      // Masked at power-on (NP2kai i386c/ia32/interface.c:88; QEMU target/i386/cpu.c:9421). Only bit 20 is masked
      // (docs/probes/A20MAP-XE10.TXT, BIT20-ONLY).
      a20_enable         <= 1'b0;
      cpu_reset_req      <= 1'b0;
      unmapped_writes    <= 16'd0;
      unmapped_reads     <= 16'd0;
      last_unmapped_port <= 16'd0;
      post_code          <= 8'd0;
      post_write         <= 1'b0;
      soft_reboot        <= 1'b0;
      // On out of reset, so 0x043B reads 0xFB (NP2kai io/necio.c; qemu-pc98 hw/i386/pc98-mem.c `s->sys16m = 1`).
      sys16m_en_q        <= 1'b1;
      // 0x18C/0x18E answer 0xFF until 0xA460 bit 0 is written (NP2kai).
      sound_extend       <= 1'b0;
      a460_b1            <= 1'b0;
      win0_sel           <= 8'h08;
      win0_sel_moved     <= 1'b0;
      itf_stage          <= 8'h00;
    end else begin
      cpu_ready      <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_reset_req  <= cpu_reset_req_nx;
      a20_enable     <= a20_enable_nx;
      post_write     <= 1'b0;
      soft_reboot    <= 1'b0;

      case (state)
        S_IDLE: begin
          if (cpu_valid) begin
            base_addr     <= {cpu_addr[31:2], 2'b00};
            write_data    <= cpu_din;
            pending_be    <= access_be_walk & ~term_tail;
            request_write <= cpu_write;
            read_data     <= term_fill;
            state         <= S_IOWAIT;
          end
        end

        S_IOWAIT: begin
          if (wait_hold_done)
            state <= S_BYTE;
        end

        S_BYTE: begin
          if (device_port && !request_write && !flush_required && device_rd_wait) begin
            state <= S_DEVWAIT;
          end else if (lane_wr_wait) begin
          end else begin
            pending_be <= pending_be & ~lane_mask;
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
                    8'h00, 8'h10, 8'h18: top_bank <= rom_bank_43f;
                    8'h02, 8'h12:        top_bank <= BANK_BIOS_TOP;
                    default: ;
                  endcase
                end
                // docs/probes/SHBANK-XE10.TXT, RISKY-XE10-43F.TXT: 0x043F decodes bits 7:5.
                hit[HX_043F]: begin
                  top_shadow_en <= next_top_shadow_en;
                  case (lane_wdata[7:5])
                    3'b001: reg_43f_20   <= lane_wdata[1];
                    3'b100: reg_43f_80   <= lane_wdata[1];
                    3'b110: reg_43f_c4   <= lane_wdata[2:1];
                    3'b111: rom_bank_43f <= {1'b0, lane_wdata[3:1]};
                    default: ;
                  endcase
                  top_bank  <= next_bank_043f;
                  ems_state <= next_ems_state;
                  // Every other nibble leaves the EMS window alone (QEMU pc98-mem.c:688 `switch (data & 0xf0)`).
                end
                hit[HX_0035]: system_port_c <= lane_wdata;
                // 8255A / uPD71055: bit 7 = 0 selects BSR mode with bits [6:4] don't-care (NP2kai io/sysport.c,
                // QEMU pc98-sys.c, MAME i8255.cpp).
                hit[HX_0037]: if (!lane_wdata[7]) begin
                  if (lane_wdata[0])
                    system_port_c <= system_port_c | (8'b0000_0001 << lane_wdata[3:1]);
                  else
                    system_port_c <= system_port_c & ~(8'b0000_0001 << lane_wdata[3:1]);
                  // Port C bit 4 is not a second A20 control: the ITF opens the gate, then pulses that bit around its
                  // extended memory walk (BANK4@0xF8952/0xF8956), and masking there would zero its own GDT and IDT.
                end else begin
                  // A mode word clears port C: docs/probes/KIT13-XE10-PECHO.TXT:56 `X PECHO M37 c0=B8 c1=00 c2=B8`.
                  system_port_c <= 8'h00;
                end
                hit[HX_053D]: begin
                  rom_gate_ide  <= lane_wdata[4];
                  bios_ram_gate <= lane_wdata[1];
                end
                hit[HX_063C]: d8_bank_q <= lane_wdata[1:0];
                hit[HX_0EE0]: begin
                  post_code  <= lane_wdata;
                  post_write <= 1'b1;
                end
                hit[HX_043B]: sys16m_en_q <= ~lane_wdata[2];
                // QEMU acts only on 0x80 and 0x81 (pc98-mem.c:791 `switch (data)`).
                hit[HX_1E8E]: ide_ram_gate <= lane_wdata[0];
                hit[HX_09A0]: begin
                  gdc_ff2         <= lane_wdata;
                  gdc_ff2_written <= 1'b1;
                end
                hit_09a2:     gdc_9a2_hi <= lane_wdata[7:6];
                hit[HX_09A8]: begin
                  gdc_9a8_31k <= lane_wdata[0];
                  gdc_9a8_b1  <= lane_wdata[1];
                end
                hit[HX_0610]: itf_stage     <= lane_wdata;
                hit[HX_0439]: dma_1m_mask_q <= lane_wdata[2];
                hit[HX_0461]: begin
                  win0_sel       <= next_win0;
                  win0_sel_moved <= (next_win0 != 8'h08);
                end
                hit[HX_A460]: if (!sound_spb) {a460_b1, sound_extend} <= lane_wdata[1:0];
                hit[HX_0534]: if (lane_wdata[0]) begin
                  top_bank       <= BANK_ITF;
                  rom_bank_43f   <= BANK_ITF;
                  reg_43f_c4     <= 2'b01;
                  reg_43f_80     <= 1'b0;
                  reg_43f_20     <= 1'b0;
                  ems_state      <= 2'd0;
                  rom_gate_ide   <= 1'b1;
                  bios_ram_gate  <= 1'b0;
                  ide_ram_gate   <= 1'b0;
                  d8_bank_q      <= 2'b00;
                  win0_sel       <= 8'h08;
                  win0_sel_moved <= 1'b0;
                  top_shadow_en  <= 1'b0;
                  sound_extend   <= 1'b0;
                  a460_b1        <= 1'b0;
                  sys16m_en_q    <= 1'b1;
                  soft_reboot    <= 1'b1;
                end
                default: ;
              endcase
            end else begin
              read_data[{lane, 3'b000} +: 8] <= lane_rdata;
            end
            state <= flush_required ? S_FLUSH :
                     (last_lane ? S_REPLY : S_BYTE);
          end
        end

        S_DEVWAIT: begin
          if (!device_rd_hold) begin
            read_data[{lane, 3'b000} +: 8] <= lane_rdata;
            pending_be <= pending_be & ~lane_mask;
            state      <= last_lane ? S_REPLY : S_BYTE;
          end
        end

        S_FLUSH: if (flush_done)
          state <= (pending_be == 4'd0) ? S_REPLY : S_BYTE;

        S_REPLY: begin
          cpu_ready      <= 1'b1;
          cpu_resp_valid <= !request_write;
          state          <= S_HOLD;
        end

        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  // synthesis translate_off
  reg hold_q;
  reg win0_reset_seen;
  always @(posedge clk) if (reset) win0_reset_seen <= 1'b1;
  reg req_live;
  always @(posedge clk) begin
    if (reset) begin
      hold_q   <= 1'b0;
      req_live <= 1'b0;
    end else begin
      if (flush_start && flush_busy)
        $fatal(1, "pc9821_iobus: cache_flush request issued while the core is busy (a redundant walk)");
      if (ems_state == 2'd3)
        $fatal(1, "pc9821_iobus: ems_state 3 (the register holds 0, 1 or 2)");
      if (top_bank > 4'd9)
        $fatal(1, "pc9821_iobus: top_bank %0d above 9", top_bank);
      if (cpu_valid && (|cpu_addr[31:16]))
        $fatal(1, "pc9821_iobus: I/O address %08x above 0xFFFF", cpu_addr);
      if (win0_reset_seen && (win0_sel_moved != (win0_sel != 8'h08)))
        $fatal(1, "pc9821_iobus: win0_sel_moved=%b disagrees with win0_sel=%02x", win0_sel_moved, win0_sel);
      if ((state == S_HOLD) && hold_q)
        $fatal(1, "pc9821_iobus: S_HOLD lasted more than one cycle - the bubble must not observe cpu_valid (R6)");
      if ((state == S_IDLE) && cpu_valid && req_live)
        $fatal(1, "pc9821_iobus: cpu_valid was never released between two I/O accesses - the CPU's accept gap is what the unconditional S_HOLD bubble rests on (R6/R8)");
      hold_q <= (state == S_HOLD);
      if (!cpu_valid)           req_live <= 1'b0;
      else if (state == S_IDLE) req_live <= 1'b1;
    end
  end
  // synthesis translate_on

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
