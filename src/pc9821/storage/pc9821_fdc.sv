// Floppy disk controller (uPD765A class) behind its two PC-98 port windows. Reference: NP2kai io/fdc.c;
// Xe10 hardware captures are cited where the machine differs. 0x00BE bit 2 (`fd_auto`) with bit 0 set makes
// POST skip the 640 KB window (BANK7@0x7CAE) and INT 1Bh answer AH=0x40 (BANK7@0x74D3;
// docs/probes/FDMODE-XE10.TXT `SENSE DA=70 AH=40 CF=1`). Clear, the IPL retry toggles the interface
// (BANK7@0x7E2E-0x7E5E; docs/probes/FDMODE-XE10-FDMF3.TXT).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; `SYS_CLOCK_HZ >= 200_000` (default `0`, enforced at elaboration so all
//      derived cycle counts >= 2 and `REV_W >= 8`). `RECAL_CYCLES` overrides recalibrate/seek execution delay
//      (default `SYS_CLOCK_HZ / 50_000`, 20 us).
//    - Active-high synchronous `reset` resets controller FSM, timers, track registers, `ctrlreg`, `rpm`,
//      `chgreg = 8'h03`, and pending interrupts, while `chg_q` is NOT reset so media mounts during reset do
//      not generate spurious ready-change interrupts.
// 2. Handshake:
//    - Host I/O (`cs`, `addr[2:0]`, `wr`, `rd`, `din[7:0]`, `dout[7:0]`, `win_2dd`, `fd_640k`, `fd_auto`,
//      `strap_2hd`, `irq`): 1-cycle `wr`/`rd` strobes gated by `cs`; `dout` is 0-cycle combinational (`8'hFF`
//      when `!cs` or unmapped `addr`). `win_2dd` selects 640 KB window readback on `A_DOR`; `strap_2hd` exposes
//      `chgreg[0]`; `fd_640k`/`fd_auto` reflect inverted into `A_CHGREG[3:2]`. `irq` is level-high.
//    - Media status (`media_present[3:0]`, `writeprotect[3:0]`, `media_chg[3:0]`, `frame_tick`): `FDD_DRIVES = 2`
//      equipped drives (`media_present[3:2]` must be `2'b00`, sim-only `$fatal`; units 2..3 report unequipped).
//      `media_chg[1:0]` is a per-drive toggle input (each edge arms a 20-`frame_tick` insert delay and queues
//      `ST0 = C8|u`). `frame_tick` is a 1-cycle per-frame pulse stepping the insert delay.
//    - Media backend (`media_req`, `media_req_hdr`, `media_unit[1:0]`, `media_c/h/tc/r/n/idx[7:0]`, `media_hd`,
//      `media_mf`, `media_2hd`, `media_rpm`, `media_wr`, `media_ord`, `media_del`, `media_din[7:0]`,
//      `media_adv`, `media_abort`, `media_ready`, `media_rdy`, `media_hdrv`, `media_err`, `media_dout[7:0]`,
//      `media_hc/hh/hr/hn/hs[7:0]`, `media_sdel`, `media_scrc`, `media_sierr[1:0]`, `media_swc[1:0]`):
//      `media_ready` = backend idle and able to accept `media_req` (and write-back done in `X_WEND`);
//      `media_rdy` = current byte valid/writable; `media_hdrv` = `READ ID` header outputs valid (or format-ID
//      mode indicator on FORMAT). `media_req` asserts in `X_REQ` until `media_ready`; `media_adv` and
//      `media_abort` are registered 1-cycle pulses (`media_din` registered with `media_adv`); `media_req &&
//      media_abort` is sim-only `$fatal`.
//    - DMA (`dma_drq`, `dma_dack`, `dma_stb`, `dma_tc`, `dma_we`, `dma_dout[7:0]`, `dma_din[7:0]`): `dma_drq`
//      is level-high; `dma_stb && dma_dack` transfers one byte (`dma_tc` = terminal count). `dma_we` polarity:
//      `1` = memory-to-device (write/format consumes `dma_din`), `0` = device-to-memory (read drives `dma_dout`;
//      SCAN consumes `dma_din` regardless of `dma_we`).
//    - Minimum 2-cycle byte-strobe spacing precondition: because `media_adv` is registered (1-cycle handoff to
//      `media_rdy`), no DMA or PIO byte strobe may arrive on the cycle immediately after a taken byte
//      (`adv_q == 1`, sim-only `$fatal`).
// 3. Latency & Mode Asymmetry:
//    - `dout` is 0-cycle combinational; `media_adv`/`media_abort`/`media_din` are 1-cycle registered, giving a
//      1-cycle `media_adv` -> `media_rdy` blanking window (`m_rdy = media_rdy && !adv_q`).
//    - DMA (`nd = 0`) vs PIO (`nd = 1`): in DMA mode, MSR reads `0x10` (CB alone, no drive-busy bit for data
//      commands; `docs/probes/XE10T-XE10-FDC2A.TXT`, `docs/probes/XE10T-XE10-FDC2C.TXT`,
//      `docs/probes/XAUTO2-XE10-FDW.TXT`) during data phase and CPU `A_DATA` reads peek `media_dout` without
//      advancing (`docs/probes/XE10FD-XE10-F2A.TXT`); in PIO mode, `A_DATA` accesses advance bytes and MSR sets
//      `NDM (0x20)`.
//    - Timers & Xe10 command quirks:
//      - `RECALIBRATE`/`SEEK`: show `MSR = 0x10` during seek (`RECAL_CYCLES`, faster than Xe10's measured
//        `(16 - SRT) ms + ~1 ms` in `docs/probes/XAUTO-XE10-FDW.TXT`), then `RQM|CB|drv_busy` for `cb_tail`
//        (6 ARTIC ticks; `docs/probes/XE10FD-XE10-F2A.TXT`) before raising IRQ. Data commands do not move the
//        head cylinder (`treg`; `docs/probes/XE10FD-XE10-F2A.TXT`).
//      - Not-ready abort latency: 6 ARTIC ticks (`READ DATA`), 9 ARTIC ticks (`READ ID`), reporting `ST0 = 0x48|hd|u`
//        (`docs/probes/XE10T-XE10-FDC2A.TXT`, `docs/probes/XE10T-XE10-FDC2B.TXT`, `docs/probes/XE10T-XE10-FDC2C.TXT`).
//      - `READ ID` waits 1 sector period (+ 7.26% index gap after index; `docs/probes/XE10FD-XE10-F2A.TXT`);
//        missing ID/sector ends after 2 spindle revolutions (`360 rpm` 2HD, `300 rpm` 2DD/rpm-bit; `ST1 MA` on
//        `READ ID` per `docs/probes/XAUTO2-XE10-FDW.TXT`).
//      - Reset drive poll runs 1.024 ms after reset release without needing the motor bit
//        (`docs/probes/XE10T-XE10-FDC2A.TXT`, `docs/probes/XE10T-XE10-FDC2B.TXT`). VFO timer expires at 90.6 ms
//        and holds its expiry while `TMSK` (`ctrlreg[2]`) is clear (`docs/probes/XE10T-XE10-FDC2A.TXT`,
//        `docs/probes/XE10T-XE10-FDC2C.TXT`, `docs/probes/KIT2-XE10-FD0.TXT`).
//      - `SENSE DRIVE STATUS` reports `WP=1` on empty drive 1 (`docs/probes/XE10T-XE10-FDC2A.TXT`); commands
//        without variable upper bits (`0x03/0x04/0x07/0x08/0x0F`) decode all 8 bits and invalid opcodes return
//        1-byte `ST0 = 0x80` (`docs/probes/XE10FD-XE10-F2A.TXT`).
//      - End-of-sector C/H/R result advancement applies at `TC` (at or below `EOT`) while reaching `EOT` without
//        `TC` ends with `IC=01, ST1 EN` and unstepped C/H/R (`docs/probes/XE10T-XE10-FDC.TXT`,
//        `docs/probes/XE10T-XE10-FDC2A.TXT`, `docs/probes/XAUTO2-XE10-FDW.TXT`, `docs/probes/XE10FD-XE10-FDW.TXT`);
//        writes cut short by `TC` pad the remainder with `0x00` (`docs/probes/XAUTO2-XE10-FDW.TXT`).
//      - `FORMAT TRACK` consumes all `4*SC` ID bytes over DMA and returns `C=cyl, H=1<<N, R=SC`
//        (`docs/probes/XAUTO2-XE10-FDW.TXT`, `docs/probes/XE10FD-XE10-FDW.TXT`).
//      - `READ DIAGNOSTIC` sets `ST1 ND` on header mismatch, sets `ST1 DE + ST2 DD` on `N` mismatch, reads past
//        track end up to `EOT`, and honors `SK` on deleted sectors (`docs/probes/XAUTO2-XE10-FDW.TXT`,
//        `docs/probes/XE10FD-XE10-FDW.TXT`).
//      - `SCAN` (`0x11`/`0x19`/`0x1D`) sets `ST2 SH (0x08)` or `ST2 SN (0x04)` without stepping C/H/R
//        (`docs/probes/XE10FD-XE10-F2A.TXT`).
// 4. Packing & Valid Ranges:
//    - `addr[2:0]`: `0` = `A_MSR` (0x90/0xC8), `1` = `A_DATA` (0x92/0xCA), `2` = `A_DOR` (0x94 reads `0x44`,
//      0xCC reads `{3'b011, sel_rdy, 4'b0100}` = `0x64` idle; `docs/probes/FDMODE-XE10.TXT`,
//      `docs/probes/FDMODE-XE10-FDMF0.TXT`, `docs/probes/FDMODE-XE10-FDMF1.TXT`), `3` = `A_REG144` (0x04BE reads
//      `{3'b111, chgreg[0], 3'b111, rpm[reg144_sel]}`, `0xEE` strap 0 / `0xFE` strap 1 when `rpm=0`;
//      `docs/probes/FDMODE-XE10-FDMF0.TXT`, `docs/probes/FDMODE-XE10-FDMF1.TXT`), `4` = `A_CHGREG` (0x00BE reads
//      `{4'b1111, ~fd_640k, ~fd_auto, chgreg[1:0]}` = `F4/F0/FD/FB`; `docs/probes/XE10CFG-XE10-CFGF0.TXT`);
//      `5..7` read `8'hFF`, writes ignored.
//    - `FDD_DRIVES = 2`: `media_present[3:2]` must be `2'b00`.
//    - `media_idx[7:0]` overload: ordinal `x_idx` for reads / READ ID / READ DIAGNOSTIC (`media_wr = 0`);
//      `EOT` / `SC` (`x_eot`) for writes / FORMAT (`media_wr = 1`).
//    - `media_sierr[1:0]`: `0` ok, `1` ID CRC (`ST1 DE`), `2` missing ID mark (`ST1 MA`), `3` missing data mark
//      (`ST1 MA + ST2 MD`). `media_swc[1:0]`: `[0]` wrong cylinder (`ST2 WC`), `[1]` bad cylinder `0xFF` (`ST2 BC`).
//    - Debug encodings: `dbg_state[7:0] = {irq, dma_drq, 1'b0, st[1:0], x_st[2:0]}`,
//      `dbg_cmd[7:0] = {cmd_mt, 2'b00, cmd[4:0]}`, `dbg_result[31:0] = {res0, res1, 8'h00, exec_st0}`,
//      `dbg_chrn[31:0] = {x_c, x_h, x_r, x_n}`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_fdc #(
    parameter integer SYS_CLOCK_HZ = 0,
    // Much shorter than the machine's seek, (16 - SRT) ms plus about 1 ms (docs/probes/XAUTO-XE10-FDW.TXT:41 `X FDW
    // SEEK s=C1 from=0 to=40 art=50638`): a known issue in docs/user/troubleshooting.md.
    parameter [15:0] RECAL_CYCLES = 16'(SYS_CLOCK_HZ / 50_000)
) (
    input  wire       clk,
    input  wire       reset,
    // 0x00BE bits 3:2 (docs/probes/XE10CFG-XE10-CFGF0/CFGF1/CFG0/CFGF3.TXT: F4/F0/FD/FB; BIOS BANK7@0x5982-0x598A).
    input  wire       fd_640k,
    input  wire       fd_auto,
    input  wire       cs,
    input  wire [2:0] addr,
    input  wire       wr,
    input  wire       rd,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    output reg        irq,
    input  wire       win_2dd,
    // NP2kai fdc_intwait io/fdc.c:43-56, fdc_dmaready :85-92.
    output wire       strap_2hd,

    // Equipped drive count is FDD_DRIVES = 2 (units 0..1; media_present[3:2] must be 0).
    input  wire [3:0] media_present,
    // Per-drive write-protect flags (units 0..FDD_DRIVES-1); NP2kai FDC_DriveCheck(TRUE), io/fdc.c:175-193.
    input  wire [3:0] writeprotect,
    // A mount during reset is not a change: NP2kai fdc_reset (io/fdc.c:1236).
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [3:0] media_chg,
    /* verilator lint_on UNUSEDSIGNAL */
    // NP2kai counts its insert delay in guest frames (pccore.c:2016).
    input  wire       frame_tick,
    output wire       media_req,
    output wire       media_req_hdr,
    output wire [1:0] media_unit,
    // NP2kai finds a sector on the drive's track and matches the command's C/H (fdd_d88.c fdd_read_d88,
    // searchsector_d88).
    output wire [7:0] media_c,
    output wire [7:0] media_h,
    output wire [7:0] media_tc,
    output wire       media_hd,
    // The BIOS boot tries FM first, then MFM (NP2kai get_mtmfsk).
    output wire       media_mf,
    // NP2kai CTRL_FDMEDIA (io/fdc.c fdc_obe) and fdc.rpm[us].
    output wire       media_2hd,
    output wire       media_rpm,
    output wire [7:0] media_r,
    output wire [7:0] media_n,
    output wire [7:0] media_idx,
    // NP2kai writes the sector before it reports success (io/fdc.c:394-405, :457-485).
    output wire       media_wr,
    output wire [7:0] media_din,
    // A terminal count inside a sector stops the read (NP2kai io/fdc.c:1016-1026, :936-943).
    output wire       media_abort,
    input  wire       media_ready,
    input  wire       media_rdy,
    input  wire       media_hdrv,
    input  wire       media_err,
    input  wire [7:0] media_dout,
    input  wire [7:0] media_hr,
    input  wire [7:0] media_hn,
    input  wire [7:0] media_hs,
    // Recorded sector status from the media backend: deleted mark, data CRC, and ID/data mark error code.
    input  wire       media_sdel,
    input  wire       media_scrc,
    input  wire [1:0] media_sierr,
    // Media backend ordinal/deleted-write/header-echo/wrong-cylinder seam. READ DIAGNOSTIC reads the track from
    // the index (MAME upd765.cpp read_track_continue WAIT_INDEX), where NP2kai runs READ DATA (io/fdc.c FDC_ReadDiagnostic).
    output wire       media_ord,
    output wire       media_del,
    input  wire [7:0] media_hc,
    input  wire [7:0] media_hh,
    input  wire [1:0] media_swc,
    output wire       media_adv,
    output wire       dma_drq,
    input  wire       dma_dack,
    input  wire       dma_stb,
    input  wire       dma_tc,
    output wire [7:0] dma_dout,
    // A port-to-memory DMA gives a write no byte (NP2kai io/fdc.c:985-1036).
    input  wire       dma_we,
    input  wire [7:0] dma_din,
    output wire [7:0] dbg_state,
    output wire [7:0] dbg_cmd,
    output wire [31:0] dbg_result,
    output wire [31:0] dbg_chrn
);
  // Equipped drives: units 0..FDD_DRIVES-1 (media_present[3:2] must be 0).
  // The BIOS recalibrates four units and takes one as present when ST0 has no IC bit (BANK7 0xFF6CC, 0xFF22B,
  // 0xFF716). SENSE DRIVE STATUS on units 2 and 3 answers the fault bit (NP2kai fdc.c:374-376, qemu pc98-fdc.c:2234).
  localparam [1:0] FDD_DRIVES = 2'd2;

  // Minimum SYS_CLOCK_HZ = 200_000 keeps all derived counts >= 2 (NR_DATA_CYCLES >= 2) and REV_W >= 8.
  localparam integer SYS_CLOCK_MIN_HZ = 200_000;
  localparam bit     BAD_SYSCLK       = (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ);
  generate
    if (BAD_SYSCLK) begin : g_bad_sys_clock_hz
      pc9821_fdc_requires_sys_clock_hz_ge_200khz u_err ();
    end
  endgenerate
  localparam integer CLK_SAFE = BAD_SYSCLK ? SYS_CLOCK_MIN_HZ : SYS_CLOCK_HZ;

  localparam [2:0] A_MSR  = 3'd0, A_DATA = 3'd1, A_DOR = 3'd2, A_REG144 = 3'd3,
                   A_CHGREG = 3'd4;

  localparam [1:0] ST_IDLE   = 2'd0,
                   ST_PARAM  = 2'd1,
                   ST_EXEC   = 2'd2,
                   ST_RESULT = 2'd3;

  reg [1:0]  st;
  reg [4:0]  cmd;
  reg        cmd_mt;
  reg        cmd_mf;
  reg        cmd_sk;
  reg [3:0]  param_left;
  reg [2:0]  p_idx;
  reg [7:0]  cmds [0:7];
  reg [1:0]  drv;
  localparam [15:0] NR_DATA_CYCLES = 16'(CLK_SAFE / 100_000);
  localparam [15:0] NR_RID_CYCLES  = 16'(CLK_SAFE / 40_000);
  localparam integer DELAY_W = $clog2(((RECAL_CYCLES > NR_RID_CYCLES) ? RECAL_CYCLES : NR_RID_CYCLES) + 2);
  reg [DELAY_W-1:0] delay;
  // Carry-out timer, loaded outside ST_EXEC: carries delay_k clocks into it.
  wire [DELAY_W-1:0] delay_k = ((cmd == 5'h07) || (cmd == 5'h0F)) ? DELAY_W'(RECAL_CYCLES) :
                               (cmd == 5'h0A) ? DELAY_W'(NR_RID_CYCLES) : DELAY_W'(NR_DATA_CYCLES);
  wire              executing  = (st == ST_EXEC);
  wire [DELAY_W:0]  delay_next = {1'b0, executing ? delay : ~delay_k} + {{DELAY_W{1'b0}}, executing};
  wire              delay_end  = delay_next[DELAY_W];

  // After a head move's CB-alone phase the machine shows RQM with CB and the drive's busy bit for 7 and 5 ARTIC ticks
  // (docs/probes/XE10FD-XE10-F2A.TXT `MSRSK40 da=90 msr0=10 log=091@6,081@13,181@50426`, `MSRRCL da=90 msr0=10
  // log=010@6,091@13,081@18,181@50699`): 6 ticks of the 307.2 kHz ARTIC.
  // The move's interrupt comes at its end.
  localparam integer CB_TAIL_C = int'((64'(CLK_SAFE) * 64'd6) / 64'd307200);
  localparam integer CB_TAIL_N = (CB_TAIL_C > 2) ? CB_TAIL_C : 2;
  localparam integer CB_TAIL_W = $clog2(CB_TAIL_N + 1);
  reg [CB_TAIL_W-1:0] cb_tail;
  reg  [1:0]          mv_drv;
  reg                 mv_b6, mv_b3;

  // NP2kai FDC_Recalibrate, io/fdc.c:592-628.
  reg [7:0]  exec_st0;
  reg        exec_res;

  // busy and nd: NP2kai fdc.status low nibble and NDM (io/fdc.c:1123-1132, :345). The machine sets no busy bit for a
  // data command (docs/probes/XE10T-XE10-FDC2A.TXT, -FDC2C.TXT `DMA_MSR`, `NRID`/`NRRD`; XAUTO2-XE10-FDW.TXT:78,
  // :82).
  reg [3:0]  busy;
  reg        nd;

  // NP2kai fdc.treg[us], the drive's track (ST3 T0: io/fdc.c:364-366).
  reg [7:0]  treg [0:3];
  reg [7:0]  crcn;             // READ ID's position on the track (NP2kai fdd_d88.c:487-548)

  // 0x04BE: NP2kai fdc_o4be/fdc_i4be, io/fdc.c:1205-1222.
  reg [1:0]  reg144_sel;
  reg [3:0]  rpm;

  // 0x00BE: NP2kai fdc_obe/fdc_ibe, io/fdc.c:1182-1203; 3 at reset (:1250). Bit 2 gates the insert's ready interrupt
  // (fdd/diskdrv.c:239).
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0]  chgreg;
  /* verilator lint_on UNUSEDSIGNAL */

  // 0x94/0xCC write: a bit-4 change or a rising bit 7 resets the controller (NP2kai fdc_o94, io/fdc.c:1078-1121).
  reg [7:0]  ctrlreg;

  reg [3:0]  pend;
  // Of a queued ST0 only bits 7 (a ready change, drives 0 and 1), 6 and 3 vary on their own: 20|u, 28|u, 68|u, 70|u
  // (drives 2 and 3), C0|u or C8|u.
  reg [1:0]  pend_b7;
  reg [3:0]  pend_b6, pend_b3;

  reg [7:0]  res0, res1;
  reg [2:0]  res_len, res_idx;
  reg        res_pop;
  reg        res_rel;
  reg        res_irq;
  reg [1:0]  res_drv;
  // SENSE INTERRUPT STATUS clears the status when it is accepted (NP2kai FDC_SenceintStatus).
  reg        res_renewed;

  // A data read's recorded sector status, as MAME upd765.cpp read_data_continue answers it (SCAN_ID `st1 |=
  // ST1_DE` on an ID CRC; SECTOR_READ `st1 |= ST1_DE; st2 |= ST2_DD` on a data CRC; ST2_CM from
  // SEARCH_ADDRESS_MARK_DATA; ST1_MA and ST2_MD from SEARCH_ADDRESS_MARK_DATA_FAILED). Cleared by each command.
  reg        x_de, x_dd, x_cm, x_md, x_ma;
  // ST2 WC and BC of a failed search (media_swc); READ DIAGNOSTIC's ST1 ND, kept once a sector's ID
  // differs from the expected C, H, R, N (docs/probes/XAUTO2-XE10-FDW.TXT:132 `XRTRACK ... st0=00 st1=04 st2=40
  // c=49 h=00 r=01`: the eight sectors read and R stepped through IDs R1 R2 R1 (C80 H1 R4) R5-R8).
  reg        x_wc, x_bc, x_nd;
  // SK set: a sector whose mark sets CM is skipped, its data not moved (XAUTO2-XE10-FDW.TXT:122 `XRSK_R6 ...
  // st0=40 st1=80 st2=40 ... r=06 dmacnt=03FF`). MAME reads it.
  reg        x_skip;
  // The sector being moved ends the command: a data CRC, or a CM with SK clear (SECTOR_READ).
  reg        x_stop_crc, x_stop_cm;
  // SCAN EQUAL, LOW OR EQUAL, HIGH OR EQUAL (0x11, 0x19, 0x1D): the sector's bytes against the host's, ST2 SH (all
  // equal) or SN (the condition failed), C, H, R not stepped (docs/probes/XE10FD-XE10-F2A.TXT `SCANEQ ... st2=08
  // c=00 h=00 r=01`, `SCANEQ_X ... st2=04`, `SCANLE_X ... st2=00`, `SCANHE_X ... st2=04`: one byte of the host's
  // 1024 is one higher). sc_eq and sc_ok hold over the sector so far.
  reg        x_scan;
  reg        x_sh, x_sn;
  reg        sc_eq, sc_ok;
  // READ DIAGNOSTIC counts the sectors it passes, from the index, against EOT, and reads on past the track's last
  // one (docs/probes/XE10FD-XE10-FDW.TXT `XRTK_R3 ... st0=00 ... c=49 h=00 r=01 dmacnt=FFFF`, eight sectors from R3
  // with EOT 8; `XRTK_EOT12`, twelve sectors from R1, the track's first four twice).
  reg [7:0]  x_cnt;

  wire [7:0] res_byte = (res_idx == 3'd0) ? res0 :
                        (res_idx == 3'd1) ? (res1 | {2'b00, x_de, 2'd0, x_nd, 2'd0}) :
                        (res_idx == 3'd2) ? {1'b0, x_cm, x_dd, x_wc, x_sh, x_sn, x_bc, x_md} :
                        (res_idx == 3'd3) ? x_c :
                        (res_idx == 3'd4) ? x_h :
                        (res_idx == 3'd5) ? x_r : x_n;

  wire [1:0] pend_drv = pend[0] ? 2'd0 : pend[1] ? 2'd1 : pend[2] ? 2'd2 : 2'd3;
  wire       pend_ai  = !pend_drv[1] && pend_b7[pend_drv[0]];
  wire [7:0] pend_st0 = {pend_ai, pend_b6[pend_drv], !pend_ai,
                         pend_drv[1] && pend_b6[pend_drv] && !pend_b3[pend_drv], pend_b3[pend_drv], 1'b0, pend_drv};

  localparam [2:0] X_IDLE  = 3'd0,
                   X_REQ   = 3'd1,
                   X_XFER  = 3'd2,
                   X_WEND  = 3'd3,
                   X_NDW   = 3'd4,
                   X_IDW   = 3'd5;
  reg [2:0]  x_st;
  reg        x_isid;
  reg        x_wr;
  // NP2kai fdd_formatinit_xdf, diskimage/fd/fdd_xdf.c:433-517.
  reg        x_fmt;
  // A D88 FORMAT takes C, H, R, N per sector from the host (NP2kai io/fdc.c:781-800).
  reg  [1:0] x_fid;
  reg        x_pad;
  reg        x_tc;
  reg [1:0]  x_us;
  reg        x_hd;
  reg [7:0]  x_c, x_h, x_r, x_n, x_eot;
  reg        x_mt;
  reg        x_mf;
  reg [7:0]  x_idx;
  reg [15:0] x_left;
  reg        x_req_sent;
  reg        nd_idx;

  // 360 rpm for 1.2 MB media; 300 rpm with the unit's 0x04BE bit or on the 640 KB interface.
  localparam integer REV_360 = CLK_SAFE / 6;
  localparam integer REV_300 = CLK_SAFE / 5;
  localparam integer REV_W   = $clog2(REV_300);
  reg  [REV_W-1:0] spin;
  wire [REV_W:0]   spin_dec  = {1'b0, spin} - 1'b1;
  wire             idx_pulse = spin_dec[REV_W];
  wire             spin_360  = strap_2hd && !rpm[x_us];
  always @(posedge clk) begin
    if (reset)          spin <= REV_W'(REV_360 - 1);
    else if (idx_pulse) spin <= spin_360 ? REV_W'(REV_360 - 1) : REV_W'(REV_300 - 1);
    else                spin <= spin_dec[REV_W-1:0];
  end

  // READ ID answers one sector period later, and the first header after the index one index gap later still
  // (docs/probes/XE10FD-XE10-F2A.TXT `RIDRUN`, 8 x 1024: 5913-5922 ARTIC ticks, 9814-9818 across the index;
  // -F2B.TXT `RIDRUN`, 26 x 256: 1827-1835 and 5434-5435). The gap is what the sectors leave of a 51200-tick turn:
  // 51200 - 8 x 5917.5 = 3860 and 51200 - 26 x 1831.4 = 3584, a mean of 3722 ticks, 7.27% of a turn; the constant is
  // 7.26% (12.1 ms). The sectors share the rest. At 300 rpm it is the same share of a turn (not measured). Windows
  // 95's HSFLOP.PDR needs the wait (tb_pc9821_fdc_readid_wait).
  localparam integer IDGAP_360 = int'((64'(REV_360) * 64'd726) / 64'd10000);
  localparam integer IDGAP_300 = int'((64'(REV_300) * 64'd726) / 64'd10000);
  reg  [REV_W:0]   idw;
  reg  [7:0]       idw_hs;
  reg              idw_gap;
  wire [REV_W:0]   idw_lim  = spin_360 ? (REV_W+1)'(REV_360 - IDGAP_360) : (REV_W+1)'(REV_300 - IDGAP_300);
  wire [REV_W:0]   idw_glen = spin_360 ? (REV_W+1)'(IDGAP_360) : (REV_W+1)'(IDGAP_300);
  wire [REV_W:0]   idw_next = idw + {{(REV_W-7){1'b0}}, idw_hs};
  wire             idw_done = (idw_next >= idw_lim);
  wire             idw_gend = ((idw + 1'b1) >= idw_glen);

  function automatic bit drive_equipped(input [1:0] u);
    drive_equipped = (u < FDD_DRIVES);
  endfunction

  // An empty drive reads present to that test with NP2kai's ST0 28|u (io/fdc.c:613-621), which is kept; the machine
  // answers 68|u (docs/probes/XE10T-XE10-FDC2A.TXT:32, and the
  // FDC2B and FDC2C captures; todo/storage/fdc-empty-drive.md).

  // NP2kai FDCCMD_TABLE, fdc.c:30.
  function automatic [3:0] cmd_params(input [4:0] c);
    begin
      case (c)
        5'h02: cmd_params = 4'd8;
        5'h03: cmd_params = 4'd2;
        5'h04: cmd_params = 4'd1;
        5'h05: cmd_params = 4'd8;
        5'h06: cmd_params = 4'd8;
        5'h07: cmd_params = 4'd1;
        5'h09: cmd_params = 4'd8;
        5'h0A: cmd_params = 4'd1;
        5'h0C: cmd_params = 4'd8;
        5'h0D: cmd_params = 4'd5;
        5'h0F: cmd_params = 4'd2;
        5'h11, 5'h19, 5'h1D: cmd_params = 4'd8;
        default: cmd_params = 4'd0;
      endcase
    end
  endfunction

  // NP2kai FDC_Ope[], fdc.c:883-931.
  function automatic bit cmd_is_read(input [4:0] c);
    cmd_is_read = (c == 5'h02) || (c == 5'h06) || (c == 5'h0C);
  endfunction
  function automatic bit cmd_is_write(input [4:0] c);
    cmd_is_write = (c == 5'h05) || (c == 5'h09);
  endfunction
  function automatic bit cmd_is_scan(input [4:0] c);
    cmd_is_scan = (c == 5'h11) || (c == 5'h19) || (c == 5'h1D);
  endfunction

  // The commands with no MT, MF or SK bit are decoded in all eight bits: 0x43, 0x48, 0x87 and 0x8F answer 80 at once
  // (docs/probes/XE10FD-XE10-F2A.TXT `DEC43 ... nres=1 st0=80`, `DEC48`, `DEC87`, `DEC8F`; MAME upd765.cpp
  // check_command "The real 765 completely decodes the commands that don't have variable upper bits").
  wire op_bad = (din[7:5] != 3'd0) &&
                ((din[4:0] == 5'h03) || (din[4:0] == 5'h04) || (din[4:0] == 5'h07) ||
                 (din[4:0] == 5'h08) || (din[4:0] == 5'h0F));

  wire [2:0] cur_p0 = (p_idx == 3'd0) ? din[2:0] : cmds[0][2:0];
  wire [7:0] cur_p1 = (p_idx == 3'd1) ? din : cmds[1];

  // NP2kai fdc.equip, fdd_diskready and the forced ready bit 0x40 (io/fdc.c:1240, :367; diskimage/fddfile.c:639-645).
  wire [3:0] drv_equipped = (4'd1 << FDD_DRIVES) - 4'd1;
  // A mount leaves ST0 = C8|u and interrupts; the insert is ready 20 frames later and then raises AI|u, if 0x00BE bit
  // 2 is clear or the motor bit is set (NP2kai fdd/diskdrv.c:225-306).
  localparam [4:0] DISK_DELAY = 5'd20;   // NP2kai fdd/diskdrv.c:15 "#define DISK_DELAY 20"
  reg  [1:0] chg_q;
  initial chg_q = 2'b00;
  reg  [1:0] armed;
  reg  [4:0] ins_dly [0:1];
  wire [1:0] chg_ev   = media_chg[1:0] ^ chg_q;
  wire       ai_gate  = !chgreg[2] || ctrlreg[3];
  // Else when the motor bit rises (NP2kai fdc_o94).
  wire       dor_ai   = cs && wr && (addr == A_DOR) && chgreg[2] && !ctrlreg[3] && din[3];
  wire [1:0] ai_ready;
  genvar gu;
  generate
    for (gu = 0; gu < 2; gu = gu + 1) begin : g_ai
      assign ai_ready[gu] = armed[gu] && (ins_dly[gu] == 5'd0) && media_present[gu];
    end
  endgenerate
  wire [3:0] drv_media    = media_present & ~{2'b00, armed};
  wire [3:0] drv_forced   = {4{ctrlreg[6]}};
  wire [3:0] drv_ready    = drv_equipped & (drv_media | drv_forced);
  wire [1:0] cur_u        = cur_p0[1:0];
  wire       cur_hd       = cur_p0[2];

  // The drive poll after a reset: 1.024 ms (uPD765A datasheet), skipped if a command starts (MAME upd765.cpp
  // end_reset, run_drive_ready_polling). It needs no motor bit (docs/probes/XE10T-XE10-FDC2A.TXT:63-65; -FDC2B.TXT
  // with both drives empty). Statuses of drives that are not ready are kept, as NP2kai does and MAME does not. NP2kai
  // waits 6 frames. Windows 95's HSFLOP.PDR sleeps on this interrupt.
  localparam integer FDC_CLOCK_HZ  = 8_000_000;   // MAME pc9801.cpp UPD765A at 8'000'000
  localparam integer POLL_FDC_CLKS = 8192;        // 1.024 ms (uPD765A datasheet)
  localparam integer POLL_CYCLES   = int'((64'(CLK_SAFE) * 64'(POLL_FDC_CLKS)) / 64'(FDC_CLOCK_HZ));
  localparam integer POLL_W        = $clog2(POLL_CYCLES);
  reg  [POLL_W-1:0] poll_cnt;
  reg               poll_arm;
  wire       dor_wr    = cs && wr && (addr == A_DOR);
  wire       dor_reset = dor_wr && (|((ctrlreg ^ din) & 8'h10) || (|((ctrlreg ^ din) & 8'h80) && din[7]));
  wire       rst_rel   = dor_wr && ctrlreg[7] && !din[7];
  wire       poll_idle = (st == ST_IDLE) && (x_st == X_IDLE) && !(cs && wr && (addr == A_DATA));
  // Carry-out timer: carries POLL_CYCLES - 1 clocks after a load.
  localparam [POLL_W-1:0] POLL_START = POLL_W'((1 << POLL_W) - POLL_CYCLES);
  wire [POLL_W:0] poll_next = {1'b0, poll_arm ? poll_cnt : POLL_START} + {{POLL_W{1'b0}}, poll_arm};
  wire       poll_hit  = poll_arm && poll_next[POLL_W];
  wire       rst_poll  = poll_hit && poll_idle && !dor_wr;
  always @(posedge clk) begin
    poll_cnt <= (rst_rel || poll_hit) ? POLL_START : poll_next[POLL_W-1:0];
    // An unchanged reset bit does nothing (MAME upd765.cpp reset_w).
    if (reset || (dor_wr && din[7])) poll_arm <= 1'b0;
    else if (rst_rel)                poll_arm <= 1'b1;
    else if (rst_poll)               poll_arm <= 1'b0;
  end

  // VFO timer, 0x94/0xCC bit 0 TTRG and bit 2 TMSK (undoc98 io_fdd.txt): one interrupt 91.2 / 90.0 ms after 0x94 <-
  // 09, 0C (docs/probes/XE10T-XE10-FDC2A.TXT `VFO ... t_irq_art=28018`, -FDC2C.TXT `t_irq_art=27649`). An expiry is
  // held while TMSK is clear, which fits docs/probes/KIT2-XE10-FD0.TXT:4 `rise=00000003`; a line that idles high
  // would fit it too. The BIOS re-triggers with 0D, 0C (BANK7@0x7AAB-0x7AD1).
  localparam integer VFO_CYCLES = int'((64'(CLK_SAFE) * 64'd906) / 64'd10000);
  localparam integer VFO_W      = $clog2(VFO_CYCLES + 1);
  wire              vfo_trig = dor_wr && din[0];
  reg  [VFO_W-1:0]  vfo_cnt;
  reg               vfo_run;
  // Carry-out timer: carries VFO_CYCLES - 1 clocks after the trigger.
  localparam [VFO_W-1:0] VFO_START = VFO_W'((1 << VFO_W) - VFO_CYCLES);
  wire [VFO_W:0]    vfo_next = {1'b0, vfo_trig ? VFO_START : vfo_cnt} + {{VFO_W{1'b0}}, !vfo_trig};
  wire              vfo_end  = vfo_run && vfo_next[VFO_W];
  reg               vfo_out;
  reg               vfo_q;
  always @(posedge clk) begin
    vfo_cnt <= vfo_next[VFO_W-1:0];
    if (reset) begin
      vfo_run <= 1'b0;
      vfo_out <= 1'b0;
      vfo_q   <= 1'b0;
    end else if (vfo_trig) begin
      vfo_run <= 1'b1;
      vfo_out <= 1'b0;
      vfo_q   <= 1'b0;
    end else begin
      if (vfo_end) vfo_run <= 1'b0;
      vfo_out <= vfo_out || vfo_end;
      vfo_q   <= (vfo_out || vfo_end) && (dor_wr ? din[2] : ctrlreg[2]);
    end
  end

  // 0xCC bit 4, the selected drive's RDY on the 640K interface (undoc98 io_fdd.txt; BIOS BANK7@0x7E67-0x7E7E,
  // 0x74E7-0x750D, 0x7525-0x7535). The machine reads 64 at the DOS prompt (docs/probes/FDMODE-XE10-FDMF0.TXT,
  // -FDMF1.TXT). The timing is unmeasured: todo/capture-pending/port-0cc-rdy.md.
  reg  [1:0]        sel_u;
  reg               sel_run;
  reg  [POLL_W-1:0] sel_cnt;
  wire       sel_set  = cs && wr && (addr == A_DATA) && (st == ST_PARAM) && (p_idx == 3'd0) &&
                        (cmd != 5'h03);
  wire       cmd_idle = (st == ST_IDLE) && (x_st == X_IDLE);
  // Carry-out timer: carries POLL_CYCLES - 1 idle clocks after a load.
  localparam [POLL_W-1:0] SEL_START = POLL_W'((1 << POLL_W) - (POLL_CYCLES - 1));
  wire              sel_load = sel_set || !cmd_idle;
  wire [POLL_W:0]   sel_next = {1'b0, sel_load ? SEL_START : sel_cnt} + {{POLL_W{1'b0}}, !sel_load};
  always @(posedge clk) begin
    sel_cnt <= sel_next[POLL_W-1:0];
    if (reset || (dor_wr && din[7])) begin
      sel_u   <= 2'd0;
      sel_run <= 1'b0;
    end else begin
      if (sel_set) sel_u <= din[1:0];
      sel_run <= sel_set || (sel_run && !sel_next[POLL_W]);
    end
  end
  wire       sel_rdy  = sel_run && drv_equipped[sel_u] && drv_media[sel_u];

  wire [1:0] rdy_ai;
  generate
    for (gu = 0; gu < 2; gu = gu + 1) begin : g_rdy_ai
      assign rdy_ai[gu] = (ai_ready[gu] && ai_gate) || (dor_ai && drv_media[gu] && !armed[gu]) ||
                          (rst_poll && drv_ready[gu]);
    end
  endgenerate

  // The INT flag as MAME upd765.cpp keeps it: a completion or a ready change sets it; a data access, a reset or SENSE
  // INTERRUPT STATUS clears it. A ready change during a command waits for idle (MAME run_drive_ready_polling).
  reg        int_q;
  reg        int_def;
  wire       int_acc     = cs && (rd || wr) && (addr == A_DATA);
  wire       int_rst     = dor_wr && din[7];
  wire [1:0] fdd_ev      = chg_ev | rdy_ai;
  wire       int_rdy     = |fdd_ev;
  // A head-move completion fires at the tail's end (or early if a second move finishes before it); DOR reset cancels.
  wire       cb_tail_end = ((cb_tail == CB_TAIL_W'(1)) || ((cb_tail != '0) && executing && delay_end && !exec_res)) && !dor_reset;
  wire       int_done    = cb_tail_end;
  wire       done_now    = int_done && poll_idle;
  wire       done_def    = int_done && !poll_idle;
  wire       int_set     = done_now || ((int_rdy || int_def) && poll_idle);

  // NP2kai FDC_Recalibrate, io/fdc.c:592-628: 68|u not equipped, 70|u forced ready, 28|u empty.
  wire [7:0] rec_st0 =
        drv_media[cur_u]                           ? (8'h20 | {6'd0, cur_u}) :
        !drv_equipped[cur_u]                       ? ((ctrlreg[6] ? 8'h70 : 8'h68) |
                                                      {6'd0, cur_u}) :
                                                     (8'h28 | {6'd0, cur_u});

  // docs/probes/XE10T-XE10-FDC2A.TXT, -FDC2B.TXT, -FDC2C.TXT rows NRID, NRRD, NRID_U2; NP2kai's READ ID has no NR
  // bit.
  wire [7:0] data_st0 = 8'h48 | {5'd0, cur_hd, cur_u};
  // READ DATA ends after 6 ticks of 3.255 us, READ ID after 9 (XE10T-XE10-FDC2A.TXT `NRRD ... msr=D0:1:6`, -FDC2B.TXT
  // `NRID da=90 end=I t_end_art=9`).
  // NP2kai FDC_Seek: IC0|NR.
  wire [7:0] seek_st0 = 8'h68 | {6'd0, cur_u};
  wire [7:0] deferred_st0 = (cmd == 5'h07) ? rec_st0 :
                            (cmd == 5'h0F) ? seek_st0 : data_st0;

  // NP2kai fdd_d88.c takes N >= 8 as 128 << 8.
  wire [15:0] x_secbytes = (x_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << x_n[2:0]);

  // The end-of-sector step (uPD765A datasheet C/H/R/N table), taken at a terminal count too, at EOT or below it
  // (docs/probes/XE10T-XE10-FDC.TXT `X READ8 sectors=8 ... c=01 h=00 r=01`, XE10T-XE10-FDC2A.TXT:37 `TC_R3`,
  // XAUTO2-XE10-FDW.TXT:86 `WRTCEOT ... c=4A h=00 r=05`). NP2kai differs.
  wire       stp_eot  = (cmd == 5'h02) ? (x_cnt == x_eot) : (x_r == x_eot);
  wire       stp_flip = stp_eot && x_mt;
  wire       stp_cinc = stp_eot && (!x_mt || (x_h == 8'h01));
  wire [7:0] stp_r    = stp_eot ? 8'h01 : (x_r + 8'd1);
  wire [7:0] stp_h    = stp_flip ? (x_h ^ 8'h01) : x_h;
  wire [7:0] stp_c    = stp_cinc ? (x_c + 8'd1) : x_c;

  // NP2kai fdd_d88.c:494-500. A data command leaves the head where SEEK or RECALIBRATE put it (docs/probes/
  // XE10FD-XE10-F2A.TXT:54 `RCCSEL_A ... st0=40 st1=04 st2=10 ... rid=00/00000103`); NP2kai moves it to C after a
  // RECALIBRATE that follows a SEEK elsewhere (io/fdc.c:435-436, :549-550).
  assign media_req     = (x_st == X_REQ) && !x_req_sent && media_ready;
  assign media_req_hdr = x_isid || x_fmt;
  assign media_unit    = x_us;
  assign media_c       = x_isid ? treg[x_us] : x_c;
  assign media_h       = x_isid ? {7'd0, x_hd} : x_h;
  assign media_tc      = treg[x_us];
  assign media_hd      = x_hd;
  assign media_mf      = x_mf;
  assign media_2hd     = chgreg[1];
  assign media_rpm     = rpm[x_us];
  assign media_r       = x_r;
  assign media_ord     = !x_isid && !x_wr && (cmd == 5'h02);
  assign media_del     = (cmd == 5'h09);
  assign media_n       = x_n;
  // A raw write fails if EOT is past the track's sectors (NP2kai fdd_xdf.c:399-404).
  assign media_idx     = x_wr ? x_eot : x_idx;

  wire m_rdy     = media_rdy && !adv_q;
  wire xfer_now  = (x_st == X_XFER) && !x_wr && m_rdy;
  wire xfer_dma  = (st == ST_IDLE) && dma_dack && dma_stb;
  // In DMA mode a read of the data port returns the waiting byte and takes none (docs/probes/XE10FD-XE10-F2A.TXT
  // `DMA_92 ... diff=0 first=FFFF rd92=1F@1DFF,A9@15FF,93@0DFF,C9@05FF`: the bytes at 0x200, 0x9FF, 0x1200 and
  // 0x1A00 of the read, which arrives whole).
  wire xfer_pio  = cs && rd && (addr == A_DATA) && nd;
  // A SCAN takes the host's byte: by DMA, or written to the data port in non-DMA mode.
  wire xfer_go   = xfer_now && (xfer_dma || (x_scan ? (cs && wr && (addr == A_DATA) && nd) : xfer_pio));
  wire [7:0] sc_host = xfer_dma ? dma_din : din;
  wire       sc_byte_ok = (cmd == 5'h11) ? (media_dout == sc_host) :
                          (cmd == 5'h19) ? (media_dout <= sc_host) : (media_dout >= sc_host);
  wire       sc_eq_n = sc_eq && (media_dout == sc_host);
  wire       sc_ok_n = sc_ok && sc_byte_ok;
  // The next sector is R + STP, STP 1 or 2 (uPD765A datasheet, SCAN commands); the SCAN ends past EOT.
  wire [7:0] sc_stp  = (cmds[7] == 8'h02) ? 8'd2 : 8'd1;
  wire       sc_last = ({1'b0, x_r} + {1'b0, sc_stp}) > {1'b0, x_eot};
  // A sector cut short by a terminal count is padded with 0x00 (docs/probes/XAUTO2-XE10-FDW.TXT:92 `RB74H0 ...
  // sec=1024.4.4,1024.726.1`); NP2kai writes stale bytes.
  wire wx_ok     = m_rdy;
  wire wx_dma    = xfer_dma && dma_we;
  wire wx_pio    = cs && wr && (addr == A_DATA) && nd;
  wire wx_go     = (x_st == X_XFER) && x_wr && wx_ok && (x_pad || wx_dma || wx_pio);
  wire wx_tcnow  = !x_pad && wx_dma && dma_tc;
  wire [7:0] din_go  = (x_fmt && x_pad) ? cmds[4] : x_pad ? 8'h00 : (wx_dma ? dma_din : din);
  // A raw image's medium takes only the data, not the ID bytes (even if TC sets x_pad early).
  wire       adv_go  = xfer_go || (wx_go && !(x_fmt && !media_hdrv && (x_left > x_secbytes)));
  assign media_wr  = x_wr;
  assign dma_drq   = xfer_now || ((x_st == X_XFER) && x_wr && !x_pad && wx_ok);
  assign dma_dout  = xfer_now ? media_dout : 8'hFF;
  // An ID CRC ends a data read before its data field, READ DIAGNOSTIC reads on with ST1 DE (MAME upd765.cpp
  // read_data_continue SCAN_ID `if(cur_live.crc) { fi.st0 |= ST0_FAIL; st1 |= ST1_DE;`, read_track_continue SCAN_ID
  // `if(cur_live.crc) { st1 |= ST1_DE; }`). NP2kai's controller ignores a D88 status (`fdcresult` is FALSE but for
  // NFD, diskimage/fddfile.c:41, fd/fdd_nfd.c:471) and reads such a sector's data under every read command.
  wire x_idcrc   = (x_st == X_REQ) && x_req_sent && !x_isid && !x_wr && m_rdy && (media_sierr == 2'd1);
  wire idcrc_end = x_idcrc && (cmd != 5'h02);
  // READ DIAGNOSTIC skips a deleted sector under SK as READ DATA does, and counts it (docs/probes/XE10FD-XE10-FDW.TXT
  // `XRTK_SK ... st0=40 st1=84 st2=40 c=48 h=00 r=08 dmacnt=03FF`: seven sectors moved, R6 not among them).
  wire x_skipnow = (x_st == X_REQ) && x_req_sent && !x_isid && !x_wr && m_rdy && !idcrc_end && cmd_sk &&
                   (((cmd == 5'h06) || (cmd == 5'h02)) ? media_sdel : (cmd == 5'h0C) && !media_sdel);
  wire abort_go  = (dor_reset && (x_st != X_IDLE)) || idcrc_end || x_skipnow ||
                   (xfer_go && dma_tc && xfer_dma && (x_left != 16'd1));

  reg       adv_q;
  reg       abort_q;
  reg [7:0] din_q;
  always @(posedge clk) begin
    adv_q   <= !reset && adv_go;
    abort_q <= !reset && abort_go;
    din_q   <= din_go;
  end
  assign media_adv   = adv_q;
  assign media_din   = din_q;
  assign media_abort = abort_q;

  integer k;

  // Explicit set-wins next-state signals for pend / pend_b* / res_renewed (R2/R3).
  wire       sis_pop_end = cs && (st == ST_RESULT) && rd && (addr == A_DATA) &&
                           (res_idx + 3'd1 >= res_len) && res_pop && !res_renewed;
  wire       sis_acc_now = cs && wr && (addr == A_DATA) && (st == ST_IDLE) && (x_st == X_IDLE) &&
                           !op_bad && (din[4:0] == 5'h08) && (|pend);
  wire [3:0] pend_chg_w  = {2'b00, chg_ev};
  wire [3:0] pend_rdy_w  = {2'b00, rdy_ai & ~chg_ev};
  wire [3:0] pend_mv_w   = cb_tail_end ? (4'd1 << mv_drv) : 4'd0;
  wire [3:0] pend_clr_w  = sis_pop_end ? (4'd1 << res_drv) : 4'd0;
  wire       res_ren_ev  = (!res_drv[1] && (chg_ev[res_drv[0]] || rdy_ai[res_drv[0]])) ||
                           (cb_tail_end && (mv_drv == res_drv));

  always @(posedge clk) begin
    delay <= delay_next[DELAY_W-1:0];
    if (reset) begin
      st <= ST_IDLE;
      cmd <= 5'd0;
      cmd_mt <= 1'b0;
      cmd_mf <= 1'b0;
      cmd_sk <= 1'b0;
      x_de <= 1'b0;
      x_dd <= 1'b0;
      x_cm <= 1'b0;
      x_md <= 1'b0;
      x_ma <= 1'b0;
      x_wc <= 1'b0;
      x_bc <= 1'b0;
      x_nd <= 1'b0;
      x_skip <= 1'b0;
      x_stop_crc <= 1'b0;
      x_stop_cm <= 1'b0;
      param_left <= 4'd0;
      p_idx <= 3'd0;
      drv <= 2'd0;
      exec_st0 <= 8'h00;
      exec_res <= 1'b0;
      pend <= 4'd0;
      busy <= 4'd0;
      nd <= 1'b0;
      res0 <= 8'h80;
      res1 <= 8'h00;
      res_len <= 3'd0;
      res_idx <= 3'd0;
      res_pop <= 1'b0;
      res_rel <= 1'b0;
      res_irq <= 1'b0;
      res_drv <= 2'd0;
      res_renewed <= 1'b0;
      reg144_sel <= 2'd0;
      ctrlreg <= 8'h00;
      rpm <= 4'h0;
      chgreg <= 8'h03;   // NP2kai io/fdc.c:1250
      crcn <= 8'h00;
      for (k = 0; k < 4; k = k + 1) treg[k] <= 8'h00;
      x_st <= X_IDLE;
      x_isid <= 1'b0;
      x_us <= 2'd0;
      x_hd <= 1'b0;
      x_c <= 8'h00;
      x_h <= 8'h00;
      x_r <= 8'h00;
      x_n <= 8'h00;
      x_eot <= 8'h00;
      x_mt <= 1'b0;
      x_mf <= 1'b0;
      x_idx <= 8'h00;
      x_left <= 16'd0;
      x_req_sent <= 1'b0;
      x_wr <= 1'b0;
      x_fmt <= 1'b0;
      x_fid <= 2'd0;
      x_pad <= 1'b0;
      x_tc <= 1'b0;
      idw <= '0;
      idw_hs <= 8'd1;
      idw_gap <= 1'b0;
      x_scan <= 1'b0;
      x_sh <= 1'b0;
      x_sn <= 1'b0;
      sc_eq <= 1'b0;
      sc_ok <= 1'b0;
      x_cnt <= 8'd0;
      pend_b7 <= 2'b00;
      pend_b6 <= 4'h0;
      pend_b3 <= 4'h0;
      mv_drv  <= 2'd0;
      mv_b6   <= 1'b0;
      mv_b3   <= 1'b0;
      for (k = 0; k < 8; k = k + 1) cmds[k] <= 8'h00;
      armed <= 2'b00;
      ins_dly[0] <= 5'd0;
      ins_dly[1] <= 5'd0;
      int_q   <= 1'b0;
      int_def <= 1'b0;
    end else begin
      int_q   <= (int_q & ~(int_acc | int_rst)) | int_set;
      int_def <= (int_def & ~(poll_idle | int_rst)) | ((int_rdy & ~poll_idle) | done_def);

      // Single next-state update for pend, pend_b* and res_renewed (set wins over SIS pop; change > ready > move).
      res_renewed <= sis_acc_now ? ((!pend_drv[1] && fdd_ev[pend_drv[0]]) || (cb_tail_end && (mv_drv == pend_drv))) :
                     ((st == ST_RESULT) && res_pop && res_ren_ev) ? 1'b1 :
                     res_renewed;
      for (k = 0; k < 4; k = k + 1) begin
        pend[k] <= (pend[k] && !pend_clr_w[k]) || pend_chg_w[k] || pend_rdy_w[k] || pend_mv_w[k];
        if (pend_chg_w[k]) begin
          if (k < 2) pend_b7[k[0]] <= 1'b1;        // C8|k: AI | NR | drive (NP2kai diskdrv.c:264)
          pend_b6[k] <= 1'b1;
          pend_b3[k] <= 1'b1;
        end else if (pend_rdy_w[k]) begin
          if (k < 2) pend_b7[k[0]] <= 1'b1;        // C0|k
          pend_b6[k] <= 1'b1;
          pend_b3[k] <= 1'b0;
        end else if (pend_mv_w[k]) begin
          if (k < 2) pend_b7[k[0]] <= 1'b0;
          pend_b6[k] <= mv_b6;
          pend_b3[k] <= mv_b3;
        end
      end

      // A DOR software reset keeps the pending statuses (NP2kai fdcstatusreset, io/fdc.c:936-943); the BIOS writes
      // 0x98 (BANK7@0x7467). Explicitly gate the main FSM branches against dor_reset (R2).
      if (dor_reset) begin
        st         <= ST_IDLE;
        x_st       <= X_IDLE;
        busy       <= 4'd0;
        res_irq    <= 1'b0;
        res_pop    <= 1'b0;
        res_rel    <= 1'b0;
        x_req_sent <= 1'b0;
      end else begin
      // A result phase left standing would hold MSR at 0xD0 and block the BIOS ISR's SENSE INTERRUPT STATUS.
      if (executing && delay_end) begin
        if (exec_res) begin
          exec_res <= 1'b0;
          res_irq <= 1'b1;
          st <= ST_RESULT;
        end else begin
          // A head move shows CB alone after its last parameter, then RQM with CB (cb_tail) and the drive's busy bit
          // (docs/probes/XE10FD-XE10-F2A.TXT `MSRSK40 da=90 msr0=10 log=091@6,081@13,181@50426`, `MSRRCL ... msr0=10`).
          busy[drv] <= 1'b1;
          mv_drv <= drv;
          mv_b6  <= exec_st0[6];
          mv_b3  <= exec_st0[3];
          st <= ST_IDLE;
        end
      end
      if (cs && (st == ST_RESULT) && rd && (addr == A_DATA)) begin
        res_idx <= res_idx + 3'd1;
        if (res_idx + 3'd1 >= res_len) begin
          st <= ST_IDLE;
          if (res_rel) busy[res_drv] <= 1'b0;
          if (res_irq) begin
            res_irq <= 1'b0;
            res_rel <= 1'b0;
          end
        end
      end

      if (cs && wr && (addr == A_DATA) && (st == ST_IDLE) && (x_st == X_IDLE)) begin
        cmd <= op_bad ? 5'h00 : din[4:0];
        cmd_mt <= din[7];
        cmd_mf <= din[6];
        cmd_sk <= din[5];
        x_de <= 1'b0;
        x_dd <= 1'b0;
        x_cm <= 1'b0;
        x_md <= 1'b0;
        x_ma <= 1'b0;
        x_wc <= 1'b0;
        x_bc <= 1'b0;
        x_nd <= 1'b0;
        x_skip <= 1'b0;
        x_sh <= 1'b0;
        x_sn <= 1'b0;
        p_idx <= 3'd0;
        if (op_bad) begin
          res0 <= 8'h80;
          res_len <= 3'd1;
          res_pop <= 1'b0;
          res_rel <= 1'b0;
          res_irq <= 1'b0;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (din[4:0] == 5'h08) begin
          if (|pend) begin
            res_drv <= pend_drv;
            res0 <= pend_st0;
            res1 <= treg[pend_drv];
            res_len <= 3'd2;
            res_pop <= 1'b1;
            res_rel <= 1'b1;
            res_irq <= 1'b0;
          end else begin
            res0 <= 8'h80;
            res_len <= 3'd1;
            res_pop <= 1'b0;
            res_rel <= 1'b0;
            res_irq <= 1'b0;
          end
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (cmd_params(din[4:0]) != 4'd0) begin
          param_left <= cmd_params(din[4:0]);
          st <= ST_PARAM;
        end else begin
          res0 <= 8'h80;
          res_len <= 3'd1;
          res_pop <= 1'b0;
          res_rel <= 1'b0;
          res_irq <= 1'b0;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end
      end else if (cs && wr && (addr == A_DATA) && (st == ST_PARAM)) begin
        cmds[p_idx] <= din;
        if (param_left == 4'd1) begin
          if (cmd == 5'h03) begin
            nd <= din[0];   // NP2kai fdc.c:345
            st <= ST_IDLE;
          end else if (cmd == 5'h04) begin
            // ST3: NP2kai fdc.c:354-384; qemu pc98-fdc.c:2234.
            res0 <= drive_equipped(din[1:0]) ? (8'h08 | {5'd0, din[2:0]} |
                                                  (treg[din[1:0]] == 8'h00 ? 8'h10 : 8'h00) |
                                                  (drv_ready[din[1:0]] ? 8'h20 : 8'h00) |
                                                  // WP reads set with unit 1 empty (docs/probes/XE10T-XE10-FDC2A.TXT:31-32).
                                                  ((writeprotect[din[1:0]] || ((din[1:0] == 2'd1) && !drv_media[1]))
                                                   ? 8'h40 : 8'h00))
                                               : (8'h80 | {5'd0, din[2:0]});
            res_len <= 3'd1;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b0;
            res_drv <= din[1:0];
            busy[din[1:0]] <= 1'b1;  // NP2kai fdc.c:381-382
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else if (drive_equipped(cur_u) &&
                       ((cmd == 5'h0F) ? drv_media[cur_u]
                                       : ((cmd == 5'h07) && (drv_media[cur_u] || ctrlreg[6])))) begin
            // NP2kai FDC_Seek and FDC_Recalibrate, io/fdc.c:600-644, :822-855, except its READ ID position after a
            // seek (fdd_d88.c:507-547): the uPD765A answers the first ID field it reads.
            crcn <= 8'h00;
            x_st <= X_IDLE;
            drv  <= cur_u;
            exec_st0 <= 8'h20 | {6'd0, cur_u};
            treg[cur_u] <= (cmd == 5'h0F) ? cur_p1 : 8'h00;
            exec_res <= 1'b0;
            st <= ST_EXEC;
          end else if (drv_media[cur_u] && (cmd_is_read(cmd) || cmd_is_write(cmd) || cmd_is_scan(cmd) ||
                                            (cmd == 5'h0D) || (cmd == 5'h0A))) begin
            // NP2kai get_hdus/get_chrn, fdc.c:201-215.
            x_us   <= cur_u;
            x_hd   <= cur_hd;
            x_c    <= cmds[1];
            x_h    <= cmds[2];
            x_r    <= cmds[3];
            x_n    <= cmds[4];
            x_eot  <= cmds[5];
            x_mt   <= cmd_mt;
            x_mf   <= cmd_mf;
            x_isid <= 1'b0;
            x_scan <= cmd_is_scan(cmd);
            x_cnt  <= 8'd1;
            x_idx  <= (cmd == 5'h02) ? 8'h00 : crcn;
            x_wr   <= 1'b0;
            x_fmt  <= 1'b0;
            x_pad  <= 1'b0;
            x_tc   <= 1'b0;
            st     <= ST_IDLE;
            if (cmd_is_write(cmd) && !writeprotect[cur_p0[1:0]]) begin
              // NP2kai FDC_WriteData, io/fdc.c:427-455.
              x_wr <= 1'b1;
              x_st <= X_REQ;
              x_req_sent <= 1'b0;
            end else if ((cmd == 5'h0D) && !writeprotect[cur_p0[1:0]]) begin
              // FORMAT: NP2kai FDC_WriteID, io/fdc.c:738-800. Four ID bytes per sector over DMA on every image (the
              // Xe10 takes SC 8's 32: docs/probes/XAUTO2-XE10-FDW.TXT:78 `FMT74H0 ... dmacnt=FFFF`); a raw image
              // keeps none of them, where NP2kai's raw format takes none (diskimage/fd/fdd_xdf.c:433-517).
              x_c   <= treg[cur_p0[1:0]];
              x_h   <= {7'd0, cur_p0[2]};
              x_r   <= 8'h01;
              x_n   <= cmds[1];
              x_eot <= cmds[2];
              x_mt  <= 1'b0;
              x_wr  <= 1'b1;
              x_fmt <= 1'b1;
              x_pad <= 1'b1;
              crcn  <= 8'h01;
              x_st  <= X_REQ;
              x_req_sent <= 1'b0;
            end else if (cmd_is_write(cmd) || (cmd == 5'h0D)) begin
              // NP2kai io/fdc.c:175-193, :98-119.
              x_st <= X_IDLE;
              res_drv <= cur_p0[1:0];
              busy[cur_p0[1:0]] <= 1'b1;
              res0 <= 8'h40 | {5'd0, cur_p0[2], cur_p0[1:0]};
              res1 <= 8'h02;
              res_len <= 3'd7;
              res_pop <= 1'b0;
              res_rel <= 1'b1;
              res_irq <= 1'b1;
              res_idx <= 3'd0;
              st <= ST_RESULT;
            end else if (cmd == 5'h0A) begin
              x_isid <= 1'b1;
              x_st <= X_REQ;
              x_req_sent <= 1'b0;
            end else begin
              x_st <= X_REQ;
              x_req_sent <= 1'b0;
            end
          end else begin
            drv <= cur_p0[1:0];
            exec_st0 <= deferred_st0;
            st <= ST_EXEC;
            if ((cmd == 5'h07) || (cmd == 5'h0F)) begin
              exec_res <= 1'b0;
              busy[cur_p0[1:0]] <= 1'b1;
            end else begin
              // NRRD answers C/H/R/N 00 00 01 03; READ ID answers the previous command's (captures: see data_st0).
              exec_res <= 1'b1;
              res_drv  <= cur_u;
              res0     <= deferred_st0;
              res1     <= 8'h00;
              res_len  <= 3'd7;
              res_pop  <= 1'b0;
              res_rel  <= 1'b1;
              res_irq  <= 1'b0;
              res_idx  <= 3'd0;
              if (cmd_is_read(cmd) || cmd_is_write(cmd) || cmd_is_scan(cmd)) begin
                x_c <= cmds[1];
                x_h <= cmds[2];
                x_r <= cmds[3];
                x_n <= cmds[4];
              end
            end
          end
        end else begin
          param_left <= param_left - 4'd1;
          p_idx <= p_idx + 3'd1;
        end
      end

      case (x_st)
        X_IDLE: ;

        X_REQ: begin
          if (!x_req_sent) begin
            if (media_ready) x_req_sent <= 1'b1;
          end else if (media_err && x_fmt) begin
            // FORMAT fills to the index (uPD765A datasheet), so SC = 0 is a whole track (MAME upd765.cpp). Windows
            // 95's full format sends SC = 0; NP2kai writes nothing then.
            x_st <= X_IDLE;
            x_wr <= 1'b0;
            x_fmt <= 1'b0;
            res_drv <= x_us;
            res0 <= (x_r == 8'h01) ? (8'h40 | {5'd0, x_hd, x_us}) : {5'd0, x_hd, x_us};
            res1 <= (x_r == 8'h01) ? 8'h02 : 8'h00;
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else if ((media_err && (media_sierr == 2'd3)) || idcrc_end) begin
            // A missing data mark ends with ST1 MA and ST2 MD (MAME SECTOR_READ); an ID CRC, see idcrc_end.
            x_st <= X_IDLE;
            res_drv <= x_us;
            res0 <= 8'h40 | {5'd0, x_hd, x_us};
            res1 <= idcrc_end ? 8'h00 : 8'h01;
            x_de <= idcrc_end;
            x_md <= !idcrc_end;
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else if (media_err) begin
            x_st <= X_NDW;
            nd_idx <= 1'b0;
            x_ma <= (media_sierr == 2'd2);
            x_wc <= !x_isid && media_swc[0];
            x_bc <= !x_isid && media_swc[1];
            if (x_isid) crcn <= 8'h00;             // NP2kai fdd_d88.c:545-546
          end else if (x_isid ? media_hdrv : m_rdy) begin
            if (x_isid) begin
              x_st <= X_IDW;
              crcn <= ((crcn + 8'd1) >= media_hs) ? 8'h00 : (crcn + 8'd1);
              x_c <= media_hc;
              x_h <= media_hh;
              x_r <= media_hr;
              x_n <= media_hn;
              idw <= '0;
              idw_hs <= (media_hs == 8'd0) ? 8'd1 : media_hs;
              idw_gap <= (crcn == 8'h00);
            end else if (x_skipnow) begin
              x_st   <= X_WEND;
              x_skip <= 1'b1;
              x_cm   <= 1'b1;
              if (media_ord && ({media_hc, media_hh, media_hr, media_hn} != {x_c, x_h, x_r, x_n})) x_nd <= 1'b1;
              x_stop_crc <= 1'b0;
              x_stop_cm  <= 1'b0;
            end else begin
              x_st <= X_XFER;
              x_left <= x_secbytes | (x_fmt ? 16'd4 : 16'd0);
              sc_eq <= 1'b1;
              sc_ok <= 1'b1;
              if (media_ord && ({media_hc, media_hh, media_hr, media_hn} != {x_c, x_h, x_r, x_n})) x_nd <= 1'b1;
              // READ DATA or READ DIAGNOSTIC meets a deleted mark, READ DELETED DATA a normal one (MAME
              // READ_DATA_BLOCK_HEADER `(command[0] & 0x08) == 0 && cur_live.data_reg == 0xf8`). READ DIAGNOSTIC goes
              // on past a data CRC or a CM (MAME read_track_continue SECTOR_READ).
              if (!x_wr) begin
                if (x_idcrc) x_de <= 1'b1;
                // READ DIAGNOSTIC with an N other than the sector's reads a CRC that does not match (docs/probes/
                // XE10FD-XE10-FDW.TXT `XRTK_N2 ... st1=A4 st2=60 ... n=02 dmacnt=0FFF`: N 2 on N 3 sectors).
                if (media_scrc || (media_ord && (media_hn != x_n))) begin
                  x_de <= 1'b1;
                  x_dd <= 1'b1;
                end
                if (((cmd == 5'h06) || (cmd == 5'h02)) ? media_sdel : (cmd == 5'h0C) && !media_sdel) x_cm <= 1'b1;
              end
              x_stop_crc <= !x_wr && media_scrc && (cmd != 5'h02);
              x_stop_cm  <= !x_wr && !cmd_sk && ((cmd == 5'h06) ? media_sdel : (cmd == 5'h0C) && !media_sdel);
              if (x_fmt) begin
                x_pad <= 1'b0;
                x_fid <= 2'd0;
              end
            end
          end
        end

        X_XFER: if (media_err) begin
          x_st <= X_IDLE;
          res_drv <= x_us;
          res0 <= 8'h40 | {5'd0, x_hd, x_us};
          res1 <= 8'h04;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (x_wr) begin
          if (wx_go) begin
            if (wx_tcnow) x_tc <= 1'b1;
            if (x_fmt && !x_pad) x_fid <= x_fid + 2'd1;
            if (x_left == 16'd1) x_st <= X_WEND;
            else begin
              x_left <= x_left - 16'd1;
              if (wx_tcnow || (x_fmt && !x_pad && (x_fid == 2'd3))) x_pad <= 1'b1;
            end
          end
        end else if (xfer_go) begin
          if (x_scan) begin
            sc_eq <= sc_eq_n;
            sc_ok <= sc_ok_n;
          end
          if (dma_tc && xfer_dma) begin
            // The end-of-sector step, see stp_*; NP2kai forces R = 1. A sector that ends the command is not
            // stepped past (MAME SECTOR_READ, COMMAND_DONE before the step).
            x_st <= X_IDLE;
            res_drv <= x_us;
            res0 <= {1'b0, x_stop_crc, 3'd0, x_hd, x_us};
            res1 <= 8'h00;
            x_sh <= x_scan && sc_ok_n && sc_eq_n;
            x_sn <= x_scan && !sc_ok_n;
            if (!x_stop_crc && !x_stop_cm && !x_scan) begin
              x_c <= stp_c;
              x_h <= stp_h;
              x_r <= stp_r;
            end
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else if (x_left == 16'd1) begin
            x_st <= X_WEND;
          end else begin
            x_left <= x_left - 16'd1;
          end
        end

        // NP2kai io/fdc.c:457-485, error :400-403. HD is the last sector's head (docs/probes/XAUTO2-XE10-FDW.TXT:90
        // `WRMT ... st0=04 ... h=01 r=03`; XE10FD-XE10-FDW.TXT `WRTCMT0 ... st0=00 ... c=4A h=01 r=01`, `WRTCMT1 ...
        // st0=04 ... c=4B h=00 r=01`).
        X_WEND: if (media_ready && media_err && !x_skip) begin
          x_st <= X_IDLE;
          x_wr <= 1'b0;
          x_fmt <= 1'b0;
          res_drv <= x_us;
          res0 <= 8'h40 | {5'd0, x_hd, x_us};
          res1 <= 8'h04;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (!x_wr && (x_stop_crc || x_stop_cm)) begin
          x_st <= X_IDLE;
          res_drv <= x_us;
          res0 <= {1'b0, x_stop_crc, 3'd0, x_hd, x_us};
          res1 <= 8'h00;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (x_scan && (sc_ok || sc_last)) begin
          // A sector that meets the condition ends the SCAN; one that fails it at EOT ends with EN and SN, as a
          // read at EOT does (not measured).
          x_st <= X_IDLE;
          res_drv <= x_us;
          res0 <= (sc_ok ? 8'h00 : 8'h40) | {5'd0, x_hd, x_us};
          res1 <= sc_ok ? 8'h00 : 8'h80;
          x_sh <= sc_ok && sc_eq;
          x_sn <= !sc_ok;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (x_scan) begin
          if (media_ready) begin
            x_r <= x_r + sc_stp;
            x_st <= X_REQ;
            x_req_sent <= 1'b0;
          end
        end else if (stp_cinc && (!x_wr || (!x_fmt && !x_tc && media_ready))) begin
          // Reaching EOT without a terminal count ends with IC=01 and EN, C/H/R not stepped
          // (docs/probes/XE10T-XE10-FDC2A.TXT:43 `EOT_NT`, :45 `EOT_MT`; a write too, XAUTO2-XE10-FDW.TXT:88
          // `WREOT`). NP2kai ends normally.
          x_st <= X_IDLE;
          x_wr <= 1'b0;
          res_drv <= x_us;
          res0 <= 8'h40 | {5'd0, x_hd, x_us};
          res1 <= 8'h80;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else if (media_ready) begin
          x_pad <= x_fmt;
          x_skip <= 1'b0;
          if (media_ord) x_idx <= (stp_flip || ((media_hs != 8'd0) && ((x_idx + 8'd1) >= media_hs))) ? 8'h00
                                                                                                  : (x_idx + 8'd1);
          x_cnt <= stp_flip ? 8'd1 : (x_cnt + 8'd1);
          // FORMAT answers C = the cylinder, H = 1 << N, R = SC (docs/probes/XE10FD-XE10-FDW.TXT `FMT9 ... c=4A h=08
          // r=09 n=03`, `BCFMT74H1 ... h=08 r=02 n=03`, `FMFMT74H1 ... h=01 r=1A n=00`; XAUTO2-XE10-FDW.TXT FMT74H0).
          x_c <= x_fmt ? x_c : stp_c;
          x_h <= (x_fmt && (x_tc || stp_cinc)) ? (8'd1 << x_n[2:0]) : stp_h;
          x_r <= (x_fmt && (x_tc || stp_cinc)) ? x_eot : stp_r;
          if (stp_flip) x_hd <= ~x_hd;
          if (x_tc || stp_cinc) begin
            x_st <= X_IDLE;
            x_wr <= 1'b0;
            x_fmt <= 1'b0;
            res_drv <= x_us;
            res0 <= {5'd0, x_hd, x_us};
            res1 <= 8'h00;
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else begin
            x_st <= X_REQ;
            x_req_sent <= 1'b0;
          end
        end

        // A missing ID ends after two index holes (MAME upd765.cpp SCAN_ID `fi.counter == 2`). ST1 is ND; READ ID's
        // is MA (docs/probes/XAUTO2-XE10-FDW.TXT:58 `SETTLE i=0 ... st0=40 st1=01 st2=00`).
        X_NDW: if (idx_pulse) begin
          if (nd_idx) begin
            x_st <= X_IDLE;
            res_drv <= x_us;
            res0 <= 8'h40 | {5'd0, x_hd, x_us};
            res1 <= (x_isid || x_ma) ? 8'h01 : 8'h04;
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else nd_idx <= 1'b1;
        end

        X_IDW: if (idw_gap) begin
          idw     <= idw_gend ? '0 : (idw + 1'b1);
          idw_gap <= !idw_gend;
        end else if (idw_done) begin
          x_st <= X_IDLE;
          res_drv <= x_us;
          res0 <= {5'd0, x_hd, x_us};
          res1 <= 8'h00;
          res_len <= 3'd7;
          res_pop <= 1'b0;
          res_rel <= 1'b1;
          res_irq <= 1'b1;
          res_idx <= 3'd0;
          st <= ST_RESULT;
        end else begin
          idw <= idw_next;
        end

        default: x_st <= X_IDLE;
      endcase
      end

      // Change/ready arming timers (pend/pend_b*/res_renewed updated in the single-writer block above).
      for (k = 0; k < 2; k = k + 1) begin
        if (chg_ev[k]) begin
          armed[k]    <= 1'b1;
          ins_dly[k]  <= DISK_DELAY;
        end else begin
          if (frame_tick && (ins_dly[k] != 5'd0)) ins_dly[k] <= ins_dly[k] - 5'd1;
          if (ai_ready[k]) armed[k] <= 1'b0;
        end
      end

      if (cs && wr && (addr == A_REG144)) begin
        reg144_sel <= din[6:5];
        if (din[4]) rpm[din[6:5]] <= din[0];
      end

      if (cs && wr && (addr == A_CHGREG)) chgreg <= din;

      if (dor_wr) ctrlreg <= din;
    end
  end

  always @(posedge clk) chg_q <= media_chg[1:0];

  // NP2kai fdc.c:446-448, 534-536, 770-772.
  wire ndm_run = nd && (((st == ST_EXEC) && ((cmd == 5'h06) || (cmd == 5'h0D))) ||
                        ((x_st != X_IDLE) && !x_isid));

  always @(posedge clk) begin
    if (reset || dor_reset) cb_tail <= '0;
    else if (executing && delay_end && !exec_res) cb_tail <= CB_TAIL_W'(CB_TAIL_N);
    else if (cb_tail != '0) cb_tail <= cb_tail - CB_TAIL_W'(1);
  end

  always @* begin
    dout = 8'hFF;
    if (cs) case (addr)
      // A DMA-mode data phase shows CB alone, where NP2kai shows RQM|DIO (docs/probes/XE10T-XE10-FDC2A.TXT `DMA_MSR
      // ... msr=10:18698:6,D0:65535:98835`; writes and FORMAT: XAUTO2-XE10-FDW.TXT:82). Non-DMA phases are NP2kai's
      // (io/fdc.c:531-536, :148-150, :443-445), not captured.
      A_MSR:  dout = ((x_st != X_IDLE)  ? (x_isid ? 8'h10 :
                                           (x_wr || x_scan) ? ((nd && (x_scan ? xfer_now : wx_ok)) ? 8'h90 : 8'h10)
                                                : (!nd ? 8'h10 : xfer_now ? 8'hD0 : 8'h50)) :
                      (st == ST_EXEC)  ? 8'h10 :
                      (st == ST_PARAM) ? 8'h90 :
                      (st == ST_RESULT) ? 8'hD0 :
                      (cb_tail != '0)   ? 8'h90 :
                                          8'h80)
                     | {4'b0000, busy}
                     | (ndm_run ? 8'h20 : 8'h00);
      A_DATA: dout = (st == ST_RESULT) ? res_byte :
                     (x_st == X_XFER)  ? media_dout : 8'h80;
      // 0x44 and 0x64: docs/probes/FDMODE-XE10.TXT `PORT 0094=44`, FDMODE-XE10-FDMF0.TXT and -FDMF1.TXT `PORT
      // 00CC=64`. NP2kai's 2DD read is 0x74.
      A_DOR:  dout = win_2dd ? {3'b011, sel_rdy, 4'b0100} : 8'h44;
      // docs/probes/FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT: `PORT 04BE=EE` with the strap at 0, FE at 1. undoc98
      // io_fdd.txt agrees on bit 4.
      A_REG144: dout = {3'b111, chgreg[0], 3'b111, rpm[reg144_sel]};
      // Bits 7:4 = 1, bits 3:2 = {~fd_640k, ~fd_auto} (Floppy mode: F0/F4/FB/FD/FF across
      // docs/probes/FDMODE-XE10*.TXT), bits 1:0 the last write (NP2kai fdc_ibe).
      A_CHGREG: dout = {4'b1111, ~fd_640k, ~fd_auto, chgreg[1:0]};
      default: dout = 8'hFF;
    endcase
  end

  // res_irq: NP2kai fdcsend_error7, io/fdc.c:111-118.
  assign irq = (int_q && |pend) || res_irq || vfo_q;

  assign strap_2hd = chgreg[0];

  assign dbg_state  = {irq, dma_drq, 1'b0, st, x_st};
  assign dbg_cmd    = {cmd_mt, 2'b00, cmd};
  assign dbg_result = {res0, res1, 8'h00, exec_st0};
  assign dbg_chrn   = {x_c, x_h, x_r, x_n};

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && ((media_present >> FDD_DRIVES) != 4'd0))
      $fatal(1, "pc9821_fdc: media_present %b outside its declared range (units >= %0d absent)",
             media_present, FDD_DRIVES);
  always @(posedge clk)
    if (!reset && int_q && (st == ST_EXEC))
      $fatal(1, "pc9821_fdc %m: the INT flag is up while a command executes");
  always @(posedge clk)
    if (!reset && adv_q && (x_st == X_XFER) && (xfer_dma || xfer_pio || wx_dma || wx_pio))
      $fatal(1, "pc9821_fdc: a byte strobe in the registered handoff's in-flight cycle");
  always @(posedge clk)
    if (!reset && media_req && abort_q)
      $fatal(1, "pc9821_fdc: a media request with an abort in flight");
  // synthesis translate_on

endmodule

`default_nettype wire
