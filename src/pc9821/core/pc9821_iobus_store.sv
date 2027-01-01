// Unified 1024x8 M10K storage, SDIP seed FSM, MSW/UNK/scratch/MBCFG/CBCTL register store for PC-9821 I/O ports.
//
// Port-group contract:
// 1. Clock/reset: single clock `clk`, active-high synchronous `reset`. `gdc_clock_5m`, `msw_hold`, `text_lines_20`,
//    and `floppy_mode` are sampled during `reset`; a rising edge of `reset`, a change in those straps during
//    `reset`, or a 1-cycle `soft_reboot` pulse launches the 24-cycle SDIP seed walk while asserting `sdip_busy`
//    (and `sdip_seed_pulse` on launch). `iobus_mem` occupies exactly one 1024x8 SDP M10K block.
// 2. Handshake:
//    - The M10K read port is registered: the caller presents `mem_port_nx[15:0]` one cycle ahead of the byte
//      commit cycle so `store_rd_sel` and `store_rdata` are valid combinationally during `byte_rd`/`byte_wr`.
//    - `byte_wr` and `byte_rd` are 1-cycle commit strobes (mutually exclusive) for `port_addr[15:0]` and `hit`.
// 3. Ownership, readbacks & soft-reboot reset:
//    - A `byte_wr` to `0x0534` with `wdata[0] == 1` clears `scratch_dirty[11]` (`0x063C`) and `scratch_dirty[6]`
//      (`0x0463`) on the same cycle; the registered `soft_reboot` pulse restores `p31_lat` and restarts SDIP seed.
//    - `sdip_port_hit` asserts when `port_addr` addresses `0x841E..0x8F1E` or `0x8F1F`.
//    - Xe10 register-table readbacks & power-up values:
//      - `0x0534` reads constant `0x7E` (`docs/probes/XE10T-XE10-AUDIT.TXT`).
//      - `0x0411`/`0x0413` (MBCFG): index `0x0411` resets to `0x63` and reads back; `0x0413` writes are dropped;
//        index `0x00` cycles `0x13, 0x53, 0x93, 0xD3` across consecutive reads (restarted by any `0x0411` write);
//        21 of indices `0x01..0xFF` read non-`0xFF` (`docs/probes/XPORT-XE10-XPMB.TXT`,
//        `docs/probes/XPORT-XE10-XPMBS.TXT`, `docs/probes/XUNI-XE10-XPMBPH.TXT`).
//      - `0x0B00`/`0x0B01`/`0x0B02` (CBCTL): 16-bit index resets to `0x0069` (reads `0xFD`) and reads back;
//        `0x0B02` writes are dropped; 19 of indices `0x0000..0x00FF` read non-`0xFF` and `>= 0x0100` reads `0xFF`
//        (`docs/probes/XPORT-XE10-XPCB.TXT`, `docs/probes/XPORT-XE10-XPCBS.TXT`).
//      - `0x0530`/`0x0531`: 20-cell table indexed by `{bit7, bits3:0}` (`0x79` aliases `0x09` = `0x10`) seeded
//        with 32 MiB Xe10 power-up values, with `0x89` reading `max(0, cfg_ram_mib - 2)` until written
//        (`docs/probes/XUNI-XE10-MEMRW.TXT`, `docs/probes/MEMSW-XE10-MEMSW0.TXT`).
//    - Xe10 SDIP & `0x9892`/`0x9894` write/bank asymmetries:
//      - SDIP bank A `0x851E` stores bit 4 alone; `0x0031` is read-only (powers up `0xF3`), with bit 4 tracking
//        bank A `0x871E` bit 5 and bits `7:5,3:0` tracking the last bank-A `0x851E` write (`docs/probes/XE10CFG-XE10-CFGWR.TXT`).
//      - Floppy mode and mouse strap live in bank A only (mouse strap exposes bank A under either bank select);
//        SDIP bank A `0x881E` powers up `0x7C` ("Sound not used"; "used" reads `0xDC`)
//        (`docs/probes/XE10CFG-XE10-CFGSND.TXT`, `docs/probes/LNX-XE10-BEEPSTRAP.TXT`).
//      - `0x9892` and `0x9894` reset to `0xF0` and store `{4'hF, wdata[3:0]}` only when `wdata[7:4] == 4'h0`;
//        writes with non-zero high nibbles are ignored (`docs/probes/RISKY-XE10-989B.TXT`).
// 4. Packing / valid ranges: `cfg_ram_mib[6:0]` is the active guest RAM size in MiB (`0..127`); `setup_cfg[23:0]`
//    packs `{sdip_seed_a2, sdip_seed_a3, dip2_reg}` for CG-RAM configuration seeding; `beep_vol[1:0]`,
//    `mouse_dip_strap[2:0]`, `fd_640k`, and `fd_auto` reflect the live SDIP shadow latches.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_iobus_store #(
    // The ITF writes both banks and verifies them before it draws anything (BANK4 0x44E/0x47A/0x7E9).
    parameter SDIP_WRITES_ENABLED = 1
) (
    input  wire                                  clk,
    input  wire                                  reset,
    input  wire                                  soft_reboot,

    input  wire                                  gdc_clock_5m,
    input  wire                                  msw_hold,
    input  wire                                  text_lines_20,
    input  wire [1:0]                            floppy_mode,
    input  wire [6:0]                            cfg_ram_mib,

    input  wire [15:0]                           port_addr,
    input  wire [15:0]                           mem_port_nx,
    /* verilator lint_off UNUSEDSIGNAL */ // only store-owned HX_* decode lines are inspected here
    input  wire [pc9821_ports_pkg::HX_COUNT-1:0] hit,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire                                  byte_wr,
    input  wire                                  byte_rd,
    input  wire [7:0]                            wdata,

    output wire                                  store_rd_sel,
    output reg  [7:0]                            store_rdata,
    output wire                                  sdip_port_hit,
    output wire                                  sdip_seed_pulse,
    output wire                                  sdip_busy,
    output wire [23:0]                           setup_cfg,
    output wire [1:0]                            beep_vol,
    output wire [2:0]                            mouse_dip_strap,
    output wire                                  fd_640k,
    output wire                                  fd_auto
);
  import pc9821_ports_pkg::*;

  // 0x7E on the Xe10 (docs/probes/XE10T-XE10-AUDIT.TXT B0534 `v=7E v2=7E`).
  localparam [7:0] CPU_MODE_STRAP = 8'h7E;

  // 0x0411 reads back its index; index 00 steps a four-read sequence, which any 0x0411 write restarts
  // (docs/probes/XPORT-XE10-XPMB.TXT, `X XPMB I00 v=13,53,93,D3,13,53,93,D3`; XUNI-XE10-XPMBPH.TXT). No capture
  // writes 0x0413, so its writes are dropped.
  reg [7:0]  mbcfg_idx;
  reg [1:0]  mbcfg_ph;
  // 0x0B00 reads back its word (docs/probes/XPORT-XE10-XPCB.TXT). No capture writes 0x0B02, so its writes are
  // dropped.
  reg [15:0] cbctl_idx;

  // 0x0530/0x0531: twenty cells indexed by bits 7 and 3:0 of 0x0530 (docs/probes/XUNI-XE10-MEMRW.TXT: 0x79 reads
  // 0x09's byte).
  reg [7:0]  msw_addr;
  wire [4:0] msw_cell = {msw_addr[7], msw_addr[3:0]};
  reg        msw_w19;

  wire [7:0] msw_size = (cfg_ram_mib > 7'd2) ? ({1'b0, cfg_ram_mib} - 8'd2) : 8'h00;

  // What a 32 MiB Xe10 reads at power-up (docs/probes/XUNI-XE10-MEMRW.TXT `0530=00`..`0530=89`). 0x89 is the size
  // less 2 (docs/probes/MEMSW-XE10-MEMSW0.TXT:146 `0531 (read-only, deliberately never written): 1E 1E`); the rest
  // were measured at that one size.
  function automatic [7:0] msw_seed(input [4:0] c, input [7:0] size);
    case (c)
      5'h00, 5'h01, 5'h08, 5'h09:        msw_seed = 8'h10;
      5'h02, 5'h03, 5'h04, 5'h05:        msw_seed = 8'h20;
      5'h06, 5'h07:                      msw_seed = 8'h7E;
      5'h10, 5'h18:                      msw_seed = 8'h0E;
      5'h11, 5'h12, 5'h13, 5'h14, 5'h15: msw_seed = 8'h1E;
      5'h19:                             msw_seed = size;
      default:                           msw_seed = 8'h00;
    endcase
  endfunction

  initial begin : msw_init
    msw_addr = 8'h00;
    msw_w19  = 1'b0;
  end

  // 0x18F0/0x18F2: the ITF writes four words to 0x18F2, re-selects 0x18F0 and reads them back (BANK4@0x5460-0x54A6).
  reg  [5:0] unk_ptr;
  wire       unk_port = hit[HX_18F2] || hit[HX_18F3];
  initial unk_ptr = 6'd0;

  /* verilator lint_off PROCASSINIT */ // reset-sampled strap latches power up to default DIP settings
  reg       gdc_strap_eff = 1'b0;
  reg       msw_hold_eff  = 1'b0;
  reg       text20_eff    = 1'b0;
  reg [1:0] fdmode_eff    = 2'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) begin
      gdc_strap_eff <= gdc_clock_5m;
      msw_hold_eff  <= msw_hold;
      text20_eff    <= text_lines_20;
      fdmode_eff    <= floppy_mode;
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */ // only bits 7 (write enable) and 6 (bank select) of 0x8F1F are used
  reg [7:0] sdip_ctrl;
  /* verilator lint_on UNUSEDSIGNAL */
  // Bank B is writable too: the firmware writes it with 0xC0 selected (BANK4 offsets 0x47A and 0x7E9, BANK3 0x2A8F).
  wire sdip_writable = SDIP_WRITES_ENABLED && sdip_ctrl[7];

  // Unified 1024x8 SDP M10K: sdip[0..23] at 0x000, msw_reg[0..31] at 0x020, unk_win[0..63] at 0x040,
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
  assign mouse_dip_strap = sdip_mstrap_a;
  assign fd_640k         = ~sdip_fd_a[1];
  assign fd_auto         = sdip_fd_a[0];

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

  wire [3:0] sdip_index      = port_addr[11:8] - 4'h4;
  // Bank B starts at index 12 (QEMU pc98-sys.c:484-489 `return (sdip_bank & 0x40) ? nibble + 8 : nibble - 4;`).
  wire [4:0] sdip_bank_index = sdip_ctrl[6] ? ({1'b0, sdip_index} + 5'd12)
                                            : {1'b0, sdip_index};
  wire sdip_data_port = (port_addr[7:0] == 8'h1E) &&
                        (port_addr[15:8] >= 8'h84) &&
                        (port_addr[15:8] <= 8'h8F);
  wire sdip_ctrl_port = (port_addr == 16'h8F1F);
  assign sdip_port_hit = sdip_data_port || sdip_ctrl_port;

  // 0x871E bit 5, the memory switch item the OSD carries: 1 = initialise, 0 = keep (BANK3@0x1581/@0x15F7; NP2kai
  // io/dipsw.c, DIP switch 2).
  function automatic [7:0] sdip_odd7(input [6:0] d);
    sdip_odd7 = {~(^d), d};
  endfunction

  /* verilator lint_off UNUSEDSIGNAL */ // bit 7 is recomputed as odd parity by sdip_odd7
  wire [7:0] sdip_img_a3  = sdip_powerup(5'd3);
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

  /* verilator lint_off UNUSEDSIGNAL */ // bit 7 is recomputed as odd parity by sdip_odd7; bits 1:0 replaced by fdmode
  wire [7:0] sdip_img_a2  = sdip_powerup(5'd2);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a2 = sdip_odd7({sdip_img_a2[6:2], fdmode_setup(fdmode_eff)});

  // The ITF merges this read into 0x851E and requires odd parity of (port31 & 0xEF) | (sdip1 & 0x10)
  // (BANK4@0xFC6C0-0xFC6DA).
  wire [7:0] dip2_in     = {~gdc_clock_5m, 2'b11, ~msw_hold, text_lines_20, 3'b011};
  wire [7:0] dip2_reg    = {~gdc_strap_eff, 2'b11, ~msw_hold_eff, text20_eff, 3'b011};
  assign setup_cfg = {sdip_seed_a2, sdip_seed_a3, dip2_reg};
  wire       dip2_parity = ~(^(dip2_reg & 8'hEF));

  /* verilator lint_off UNUSEDSIGNAL */ // bit 4 is replaced by dip2_parity
  wire [7:0] sdip_img_a1  = sdip_powerup(5'd1);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] sdip_seed_a1 = {sdip_img_a1[7:5], dip2_parity, sdip_img_a1[3:0]};

  function automatic [7:0] sdip_seed_byte(input [4:0] idx, input [7:0] a3, input [7:0] a2,
                                          input [7:0] a1);
    sdip_seed_byte = (idx == 5'd3) ? a3 : (idx == 5'd2) ? a2 : (idx == 5'd1) ? a1
                                   : sdip_powerup(idx);
  endfunction

  // The ITF's factory image, installed when a byte fails its parity check (BANK4@0xFC7B2, table at BANK4@0x480C).
  reg       sdip_seq_active;
  reg [4:0] sdip_seq_idx;
  reg       sdip_reset_d;
  /* verilator lint_off PROCASSINIT */ // seed FSM runs across reset and powers up idle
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
  /* verilator lint_off PROCASSINIT */ // detects strap changes while reset is held
  reg        seed_moved_q = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) seed_moved_q <= reset && (seed_src_in != seed_src);
  wire seed_src_moved  = seed_moved_q;
  wire sdip_seed_start = (reset && !sdip_reset_d) || seed_src_moved || soft_reboot;
  assign sdip_seed_pulse = sdip_seed_start;
  assign sdip_busy       = sdip_seq_active || sdip_seed_start;

  wire sdip_guest_we = !reset && byte_wr && sdip_data_port && sdip_writable;
  // 0x851E in bank A stores bit 4 alone (docs/probes/XE10CFG-XE10-CFGWR.TXT `RT 851E was=02 wrote=12 got=12 ...
  // back=02`, and 02 after the ITF wrote E3, BANK4@0x46CC-0x46D9).
  wire [7:0] sdip_wmask      = (sdip_bank_index == 5'd1) ? 8'h10 : 8'hFF;
  wire [7:0] sdip_guest_data = (iobus_mem_q & ~sdip_wmask) | (wdata & sdip_wmask);

  wire msw_we = !reset && byte_wr && hit[HX_0531];
  wire unk_we = !reset && byte_wr && unk_port;

  // Scratch slot write decode (slots 0..11 use scratch_dirty; slot 12 = 0x18F0/18F1 never clears on reset).
  reg        scratch_we;
  reg  [3:0] scratch_wslot;
  reg  [7:0] scratch_wdata;
  always @* begin
    scratch_we    = 1'b0;
    scratch_wslot = 4'd0;
    scratch_wdata = wdata;
    if (!reset && byte_wr) begin
      case (1'b1) // synthesis parallel_case
        hit[HX_0040]: begin scratch_we = 1'b1; scratch_wslot = 4'd0;  scratch_wdata = wdata; end
        hit[HX_0044]: begin scratch_we = 1'b1; scratch_wslot = 4'd1;  scratch_wdata = wdata; end
        hit[HX_006C]: begin scratch_we = 1'b1; scratch_wslot = 4'd2;  scratch_wdata = {wdata[7:4], 4'h0}; end
        hit[HX_0149]: begin scratch_we = 1'b1; scratch_wslot = 4'd3;  scratch_wdata = wdata & 8'h53; end
        hit[HX_0436]: begin scratch_we = 1'b1; scratch_wslot = 4'd4;  scratch_wdata = wdata; end
        hit[HX_0439]: begin scratch_we = 1'b1; scratch_wslot = 4'd5;  scratch_wdata = wdata; end
        hit[HX_0463]: begin scratch_we = 1'b1; scratch_wslot = 4'd6;  scratch_wdata = wdata | 8'h01; end
        hit[HX_063F]: begin scratch_we = 1'b1; scratch_wslot = 4'd7;  scratch_wdata = wdata | 8'h4C; end
        // docs/probes/RISKY-XE10-989B.TXT: low nibble 3:0 is stored when high nibble is 0; non-zero high nibbles ignored.
        hit[HX_9892]: if (wdata[7:4] == 4'h0) begin
          scratch_we = 1'b1; scratch_wslot = 4'd8; scratch_wdata = {4'hF, wdata[3:0]};
        end
        hit[HX_9894]: if (wdata[7:4] == 4'h0) begin
          scratch_we = 1'b1; scratch_wslot = 4'd9; scratch_wdata = {4'hF, wdata[3:0]};
        end
        hit[HX_00F4]: begin scratch_we = 1'b1; scratch_wslot = 4'd10; scratch_wdata = {7'b1111_110, wdata[0]}; end
        hit[HX_063C]: begin scratch_we = 1'b1; scratch_wslot = 4'd11; scratch_wdata = wdata; end
        hit[HX_18F0]: begin scratch_we = 1'b1; scratch_wslot = 4'd12; scratch_wdata = wdata; end
        default: ;
      endcase
    end
  end

  wire       guest_mem_we  = sdip_guest_we || msw_we || unk_we || scratch_we;
  // R4/R7: stall the factory seed walk on any guest write (including sdip_guest_we) so no seed slot is skipped.
  wire       sdip_seq_step = sdip_seq_active && !guest_mem_we;
  wire       sdip_we       = sdip_guest_we || sdip_seq_step;
  wire [4:0] sdip_waddr    = sdip_guest_we ? sdip_bank_index : sdip_seq_idx;
  wire [7:0] sdip_wdata    = sdip_guest_we ? sdip_guest_data
                                           : sdip_seed_byte(sdip_seq_idx, sdip_seed_a3, sdip_seed_a2,
                                                            sdip_seed_a1);
  wire       mem_we        = guest_mem_we || sdip_seq_active;
  wire [9:0] mem_waddr     = msw_we     ? {5'b00001, msw_cell} :
                             unk_we     ? {4'b0001, unk_ptr} :
                             scratch_we ? {6'b001000, scratch_wslot} :
                                          {5'b00000, sdip_waddr};
  wire [7:0] mem_wdata     = msw_we     ? wdata :
                             unk_we     ? wdata :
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
    if (reset)                            msw_w19 <= 1'b0;
    else if (msw_we && (msw_cell == 5'h19)) msw_w19 <= 1'b1;
  end

  /* verilator lint_off UNUSEDSIGNAL */ // only selected bit slices of power-up bytes are latched into shadows
  initial begin
    reg [7:0] img;
    img = sdip_powerup(5'd3);   sdip_vol_a = img[3:2];  sdip_msw_a = img[5];
    img = sdip_powerup(5'd2);   sdip_fd_a  = img[1:0];
    img = sdip_powerup(5'd15);  sdip_vol_b = img[3:2];
    img = sdip_powerup(5'd0);   sdip_mstrap_a[1:0] = ~img[5:4];
    img = sdip_powerup(5'd10);  sdip_mstrap_a[2]   = img[4];
  end
  /* verilator lint_on UNUSEDSIGNAL */

  // Port 0x31 follows the software DIP store (docs/probes/XE10CFG-XE10-CFGWR.TXT): bit 4 is bank A 0x871E bit 5 (`RT
  // 871E was=3E wrote=1E got=1E p31=E3`), and bits 7:5 and 3:0 are the last bank-A 0x851E write's (`RT 851E ...
  // wrote=12 got=12 p31=12 back=02 p31=12`), without NP2kai's parity gate. A write to 0x31 does not land (`RT 0031
  // was=F3 wrote=0C got=F3`).
  /* verilator lint_off PROCASSINIT */ // matches measured Xe10 power-up strap 0xF3 before first reset
  /* verilator lint_off UNUSEDSIGNAL */ // bit 4 of p31_lat is overridden by sdip_msw_a on read
  reg [7:0] p31_lat = 8'hF3;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset)            p31_lat <= dip2_in;
    else if (soft_reboot) p31_lat <= dip2_reg;
    else if (sdip_guest_we && (sdip_bank_index == 5'd1)) p31_lat <= wdata;
  end
  wire [7:0] p31_rd = {p31_lat[7:5], sdip_msw_a, p31_lat[3:0]};

  // Store-owned control registers and scratch-dirty bitmap.
  always @(posedge clk) begin
    if (reset) begin
      sdip_ctrl     <= 8'd0;
      msw_addr      <= 8'h00;
      unk_ptr       <= 6'd0;
      mbcfg_idx     <= 8'h63;     // docs/probes/XPORT-XE10-XPMB.TXT `i411=63,63`
      mbcfg_ph      <= 2'd0;      // its I00's first read is 13
      cbctl_idx     <= 16'h0069;  // docs/probes/XPORT-XE10-XPCB.TXT `i0b00=0069,0069`
      scratch_dirty <= 12'd0;
    end else begin
      if (byte_wr && sdip_ctrl_port) sdip_ctrl <= wdata;
      if (byte_wr && hit[HX_0530])   msw_addr  <= wdata;

      if ((byte_wr || byte_rd) && unk_port) unk_ptr <= unk_ptr + 6'd1;
      else if (byte_wr && hit[HX_18F0])     unk_ptr <= 6'd0;

      if (byte_wr && hit[HX_0411]) begin
        mbcfg_idx <= wdata;
        mbcfg_ph  <= 2'd0;
      end else if (byte_rd && hit[HX_0413] && (mbcfg_idx == 8'h00)) begin
        mbcfg_ph <= mbcfg_ph + 2'd1;
      end

      if (byte_wr && hit[HX_0B00]) cbctl_idx[7:0]  <= wdata;
      if (byte_wr && hit[HX_0B01]) cbctl_idx[15:8] <= wdata;

      if (byte_wr && hit[HX_0534] && wdata[0]) begin
        scratch_dirty[11] <= 1'b0;
        scratch_dirty[6]  <= 1'b0;
      end else if (scratch_we && (scratch_wslot < 4'd12)) begin
        scratch_dirty[scratch_wslot] <= 1'b1;
      end
    end
  end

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

  // Unified M10K read-address decode from next-cycle port address.
  wire       sdip_data_port_nx  = (mem_port_nx[7:0] == 8'h1E) &&
                                  (mem_port_nx[15:8] >= 8'h84) &&
                                  (mem_port_nx[15:8] <= 8'h8F);
  wire [4:0] sdip_bank_index_nx = sdip_ctrl[6] ? ({1'b0, mem_port_nx[11:8] - 4'h4} + 5'd12)
                                               : {1'b0, mem_port_nx[11:8] - 4'h4};
  wire [5:0] unk_ptr_nx         = ((byte_wr || byte_rd) && unk_port) ? (unk_ptr + 6'd1)
                                : (byte_wr && hit[HX_18F0])          ? 6'd0
                                                                     : unk_ptr;

  reg  [9:0] mem_raddr;
  reg        mem_rd_use_nx;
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

  assign store_rd_sel = mem_rd_use_q || hit[HX_0031] || hit[HX_0411] ||
                        hit[HX_0B00] || hit[HX_0B01] || hit[HX_0530];

  always @* begin
    if (mem_rd_use_q) begin
      store_rdata = (hit[HX_0531] && (msw_cell == 5'h19) && !msw_w19) ? msw_size :
                    (hit[HX_0413] && (mbcfg_idx == 8'h00))            ? {mbcfg_ph, 6'h13} :
                                                                        iobus_mem_q;
    end else case (1'b1) // synthesis parallel_case
      hit[HX_0031]: store_rdata = p31_rd;
      hit[HX_0411]: store_rdata = mbcfg_idx;
      hit[HX_0B00]: store_rdata = cbctl_idx[7:0];
      hit[HX_0B01]: store_rdata = cbctl_idx[15:8];
      hit[HX_0530]: store_rdata = msw_addr;
      default:      store_rdata = 8'hFF;
    endcase
  end

  // synthesis translate_off
  reg [15:0] mem_port_nx_q;
  always @(posedge clk) begin
    mem_port_nx_q <= mem_port_nx;
    if (!reset) begin
      if (byte_wr && byte_rd)
        $fatal(1, "pc9821_iobus_store: byte_wr and byte_rd asserted simultaneously");
      if ((byte_rd || byte_wr) && (store_rd_sel || sdip_data_port) &&
          (mem_port_nx_q != port_addr))
        $fatal(1, "pc9821_iobus_store: mem_port_nx (%04h) did not precede port_addr (%04h)",
               mem_port_nx_q, port_addr);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
