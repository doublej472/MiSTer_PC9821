// PC-98 floppy controller (uPD72065 / uPD765A class). Data path per NP2kai io/fdc.c; the probe subset serves the BIOS FDD probe, which polls DS:0x55E (BANK7@0x723F) for a nibble the IRQ11 ISR writes.
// 0xC8/0xCA/0xCC mirror 0x90/0x92/0x94; the 0x00BE strap (chgreg bit 0) picks the window, IRQ (11 vs 10) and DMA channel (2 vs 3).
// The inactive window reads 0xFF: NP2kai io/fdc.c fdc_i90; docs/probes/FDMODE-XE10.TXT `PORT 00C8=FF`.
// 0x00BE bit 2 (fd_auto): set with bit 0, POST skips the 640 KB window (BANK7@0x7CAE) and INT 1Bh answers AH=0x40 (BANK7@0x74D3; FDMODE-XE10.TXT `SENSE DA=70 AH=40 CF=1`); clear, the IPL retry toggles the interface (BANK7@0x7E2E-0x7E5E, 0x7736; docs/probes/FDMODE-XE10-FDMF3.TXT).
// MSR is NP2kai's fdc.status verbatim (fdc_i90, io/fdc.c:1123-1132).
// Where the machine differs from NP2kai (terminal count, EOT, DMA-mode MSR): docs/probes/XE10T-XE10-FDC.TXT READ1/READ8, XE10T-XE10-FDC2A.TXT `TC_R3`, `DMA_MSR`; see `stp_*` and X_WEND.

`default_nettype none

module pc9821_fdc #(
    parameter integer SYS_CLOCK_HZ = 50_000_000,
    // Not the machine's seek time: the Xe10 steps (16 - SRT) ms plus about 1 ms (docs/probes/XAUTO-XE10-FDW.TXT:41 `X FDW SEEK s=C1 from=0 to=40 art=50638`, 3.255 us ART ticks); NP2kai waits 6 frames (io/fdc.c:38 `#define FDC_INT_DELAY 6`); a known issue in docs/user/troubleshooting.md.
    parameter [15:0] RECAL_CYCLES = 16'(SYS_CLOCK_HZ / 50_000)
) (
    input  wire       clk,
    input  wire       reset,
    // SETUP's floppy disk mode, 0x00BE bits 3:2: docs/probes/XE10CFG-XE10-CFGF0/CFGF1/CFG0/CFGF3.TXT (0x00BE = F4/F0/FD/FB); MAME fdc_mode_r `(m_dsw3->read() & 3) << 2`; BIOS BANK7@0x5982-0x598A.
    input  wire       fd_640k,
    input  wire       fd_auto,
    input  wire       cs,
    input  wire [2:0] addr,
    input  wire       wr,
    input  wire       rd,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    output reg        irq,
    output wire       res_done,
    input  wire       win_2dd,
    // chgreg bit 0 selects IRQ: NP2kai fdc_intwait io/fdc.c:43-56; DMA channel: fdc_dmaready :85-92.
    output wire       strap_2hd,

    input  wire [3:0] media_present,
    // NP2kai FDC_DriveCheck(TRUE), io/fdc.c:175-193.
    input  wire [3:0] writeprotect,
    // A mount while held is not a change: NP2kai fdc_reset zeroes fdc.stat[] (io/fdc.c:1236).
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [3:0] media_chg,
    /* verilator lint_on UNUSEDSIGNAL */
    // NP2kai counts its insert delay in diskdrv_callback calls, once per guest frame (pccore.c:2016).
    input  wire       frame_tick,
    output wire       media_req,
    output wire       media_req_hdr,
    output wire [1:0] media_unit,
    // NP2kai locates a sector on track `(fdc.treg[us] << 1) + fdc.hd` (fdd_d88.c fdd_read_d88) and matches the command's C/H (searchsector_d88).
    output wire [7:0] media_c,
    output wire [7:0] media_h,
    output wire [7:0] media_tc,
    output wire       media_hd,
    // NP2kai get_mtmfsk, io/fdc.c; the BIOS boot tries FM first and retries MFM when it fails.
    output wire       media_mf,
    // NP2kai CTRL_FDMEDIA (io/fdc.c fdc_obe), fdc.rpm[us].
    output wire       media_2hd,
    output wire       media_rpm,
    output wire [7:0] media_r,
    output wire [7:0] media_n,
    output wire [7:0] media_idx,
    // NP2kai writesector: fdd_write() runs before fdcsend_success7, io/fdc.c:394-405, :457-485.
    output wire       media_wr,
    output wire [7:0] media_din,
    // NP2kai stops reading at a terminal count inside a sector (io/fdc.c:1016-1026); fdcstatusreset drops the event (:936-943).
    output wire       media_abort,
    input  wire       media_ready,
    input  wire       media_rdy,
    input  wire       media_hdrv,
    input  wire       media_err,
    input  wire [7:0] media_dout,
    input  wire [7:0] media_hr,
    input  wire [7:0] media_hn,
    input  wire [7:0] media_hs,
    output wire       media_adv,
    output wire       dma_drq,
    input  wire       dma_dack,
    input  wire       dma_stb,
    input  wire       dma_tc,
    output wire [7:0] dma_dout,
    // A port-to-memory strobe carries no byte for a write: NP2kai io/fdc.c:985-1036 has no BUFRECV arm for it.
    input  wire       dma_we,
    input  wire [7:0] dma_din,
    output wire [7:0] dbg_state,
    output wire [7:0] dbg_cmd,
    output wire [31:0] dbg_result,
    output wire [31:0] dbg_chrn
);
  localparam [2:0] A_MSR  = 3'd0, A_DATA = 3'd1, A_DOR = 3'd2, A_REG144 = 3'd3,
                   A_CHGREG = 3'd4;

  localparam [2:0] ST_IDLE   = 3'd0,
                   ST_PARAM  = 3'd1,
                   ST_EXEC   = 3'd2,
                   ST_RESULT = 3'd3;

  reg [2:0]  st;
  reg [4:0]  cmd;
  reg        cmd_mt;
  reg        cmd_mf;
  reg [3:0]  param_left;
  reg [2:0]  p_idx;
  reg [7:0]  cmds [0:7];
  reg [1:0]  drv;
  reg [15:0] delay;

  // Deferred ST0 classes: NP2kai FDC_Recalibrate, io/fdc.c:592-628.
  reg [7:0]  exec_st0;
  reg        exec_res;

  // busy/nd: NP2kai fdc.status low nibble and NDM (io/fdc.c:1123-1132; busy claimed :643-644, 854-855, 381-382, 111-113, 148-150, cleared :994-996; nd :345).
  // The machine sets no busy bit for READ DATA / READ ID (MSR 10 then D0): docs/probes/XE10T-XE10-FDC2A.TXT, -FDC2C.TXT `DMA_MSR`, `NRID`/`NRRD`; uPD765A datasheet D0B-D3B.
  // Nor for WRITE DATA / FORMAT: docs/probes/XAUTO2-XE10-FDW.TXT:82 `WR1 ... msr=10:11583:5`, :78 `FMT74H0 ... msr=10:25209:5`.
  reg [3:0]  busy;
  reg        nd;

  // NP2kai fdc.treg[us], io/fdc.h:66-79; ST3 T0 io/fdc.c:364-366.
  reg [7:0]  treg [0:3];
  // NP2kai fdc_lasttreg (io/fdc.c:21, set in FDC_Seek :850): READ/WRITE DATA replace treg with C only when it differs (:549-551, :435-437). Not the uPD765 datasheet; followed as the primary reference.
  reg [7:0]  lasttreg [0:3];
  reg [7:0]  crcn;             // READ ID's per-track header ordinal (fdd_d88.c:487-548)

  // 0x04BE: NP2kai fdc_o4be/fdc_i4be io/fdc.c:1205-1222.
  reg [1:0]  reg144_sel;
  reg [3:0]  rpm;

  // 0x00BE/0x00BF: NP2kai fdc_obe/fdc_ibe io/fdc.c:1182-1194, :1196-1203; fdc_reset chgreg = 3 (:1250); bit 2 gates the insert's ready interrupt (fdd/diskdrv.c:239).
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0]  chgreg;
  /* verilator lint_on UNUSEDSIGNAL */

  // 0x94/0xCC write: NP2kai fdc_o94 io/fdc.c:1078-1121 stores the byte and resets the controller on a bit-4 change or a 0->1 bit-7 edge.
  reg [7:0]  ctrlreg;

  reg [3:0]  pend;
  reg [7:0]  pend_st0 [0:3];

  reg [7:0]  res0, res1;
  reg [2:0]  res_len, res_idx;
  reg        res_pop;
  reg        res_rel;
  reg        res_irq;
  reg [1:0]  res_drv;
  // NP2kai FDC_SenceintStatus clears fdc.stat[us] when it accepts the command (io/fdc.c).
  reg        res_renewed;

  wire [7:0] res_byte = (res_idx == 3'd0) ? res0 :
                        (res_idx == 3'd1) ? res1 :
                        (res_idx == 3'd2) ? 8'h00 :
                        (res_idx == 3'd3) ? x_c :
                        (res_idx == 3'd4) ? x_h :
                        (res_idx == 3'd5) ? x_r : x_n;

  wire [1:0] pend_drv = pend[0] ? 2'd0 : pend[1] ? 2'd1 : pend[2] ? 2'd2 : 2'd3;

  localparam [2:0] X_IDLE  = 3'd0,
                   X_REQ   = 3'd1,
                   X_XFER  = 3'd2,
                   X_WEND  = 3'd3,
                   X_NDW   = 3'd4,
                   X_IDW   = 3'd5;
  reg [2:0]  x_st;
  reg        x_isid;
  // x_disc: NP2kai receives the whole 128 << N buffer before the lookup (io/fdc.c:427-455; fdd_write :394-405).
  reg        x_wr;
  // FORMAT on a raw image: NP2kai fdd_formatinit_xdf, diskimage/fd/fdd_xdf.c:433-517.
  reg        x_fmt;
  // A D88 FORMAT takes each sector's ID (C, H, R, N) from the host: NP2kai FDC_WriteID FDCEVENT_BUFRECV, io/fdc.c:781-800 (bufcnt = 4).
  reg  [1:0] x_fid;
  reg        x_disc;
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

  // Index hole: 360 rpm on the 1 MB interface (1.2 MB media), 300 rpm with the unit's 0x04BE rpm bit or on the 640 KB interface (NP2kai fdc_o4be fdc.rpm[]).
  localparam integer REV_360 = SYS_CLOCK_HZ / 6;
  localparam integer REV_300 = SYS_CLOCK_HZ / 5;
  localparam integer REV_W   = $clog2(REV_300);
  reg  [REV_W-1:0] spin;
  wire             idx_pulse = (spin == {REV_W{1'b0}});
  wire             spin_360  = strap_2hd && !rpm[x_us];
  always @(posedge clk) begin
    if (reset)          spin <= REV_W'(REV_360 - 1);
    else if (idx_pulse) spin <= spin_360 ? REV_W'(REV_360 - 1) : REV_W'(REV_300 - 1);
    else                spin <= spin - 1'b1;
  end

  // READ ID answers one sector period after the command: docs/probes/XE10T-XE10-FDC.TXT `T FDC READID trials=20 c2c_art=5908/5917/9842`; MAME upd765.cpp read_id_continue.
  // NP2kai answers at once and defers the interrupt 512 CPU clocks (io/fdc.c fdc_interrupt); Windows 95 HSFLOP.PDR needs the wait (tb_pc9821_fdc_readid_wait).
  reg  [REV_W:0]   idw;
  reg  [7:0]       idw_hs;
  wire [REV_W:0]   idw_rev  = spin_360 ? (REV_W+1)'(REV_360) : (REV_W+1)'(REV_300);
  wire [REV_W:0]   idw_next = idw + {{(REV_W-7){1'b0}}, idw_hs};
  wire             idw_done = (idw_next >= idw_rev);

  // The BIOS probe recalibrates four units (BANK7 0xFF6CC -> 0xFF22B) and marks one present when its SIS ST0 has neither IC bit (BANK7 0xFF716). Units 2/3: SENSE DRIVE STATUS answers fault bit 0x80 (NP2kai fdc.c:374-376, qemu pc98-fdc.c:2234).
  localparam [1:0] FDD_DRIVES = 2'd2;
  function automatic bit drive_equipped(input [1:0] u);
    drive_equipped = (u < FDD_DRIVES);
  endfunction

  // An equipped empty drive reads PRESENT: NP2kai FDC_Recalibrate SE|NR (io/fdc.c:613-621), BIOS test BANK7 0xFF716.
  // The machine ends an empty drive's RECALIBRATE with ST0 68|u: docs/probes/XE10T-XE10-FDC2A.TXT:32, -FDC2B.TXT:31, -FDC2C.TXT:31; NP2kai's 28|u is kept (todo/storage/fdc-empty-drive.md).
  // docs/probes/itf-paired-7287bed6/*/D2{COLD,WARM}.TXT read 0x01 with drive 1 unpowered: not evidence.

  // Opcode is the low five bits (NP2kai dispatches on fdc.cmd & 0x1f); parameter counts: NP2kai FDCCMD_TABLE fdc.c:30. The BIOS waits at BANK7 0x7D0A.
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
        default: cmd_params = 4'd0;
      endcase
    end
  endfunction

  // NP2kai FDC_Ope[0x02]/[0x06]/[0x0C] reach FDC_ReadData, fdc.c:883-931.
  function automatic bit cmd_is_read(input [4:0] c);
    cmd_is_read = (c == 5'h02) || (c == 5'h06) || (c == 5'h0C);
  endfunction
  function automatic bit cmd_is_write(input [4:0] c);
    cmd_is_write = (c == 5'h05) || (c == 5'h09);
  endfunction

  // NP2kai get_hdus reads fdc.cmds[0] after the byte is stored.
  wire [2:0] cur_p0 = (p_idx == 3'd0) ? din[2:0] : cmds[0][2:0];
  wire [7:0] cur_p1 = (p_idx == 3'd1) ? din : cmds[1];

  // NP2kai: fdc.equip (io/fdc.c:1240), fdd_diskready (diskimage/fddfile.c:639-645), forced ready fdc.ctrlreg & 0x40 (io/fdc.c:367).
  wire [3:0] drv_equipped = (4'd1 << FDD_DRIVES) - 4'd1;
  // NP2kai diskdrv_setfddex, fdd/diskdrv.c:256-284: every mount event leaves ST0 = AI|NR|drv (0xC8|u) and raises INT; an insert is not ready for DISK_DELAY = 20 guest frames (:15, :290-306); diskdrv_readyfddex (:225-249) then raises AI|drv only if `(!(fdc.chgreg & 4)) || (fdc.ctrlreg & 0x08)`.
  localparam [4:0] DISK_DELAY = 5'd20;   // NP2kai fdd/diskdrv.c:15 "#define DISK_DELAY 20"
  reg  [1:0] chg_q;
  initial chg_q = 2'b00;
  reg  [1:0] armed;
  reg  [4:0] ins_dly [0:1];
  wire [1:0] chg_ev   = media_chg[1:0] ^ chg_q;
  wire       ai_gate  = !chgreg[2] || ctrlreg[3];
  // Deferred to the motor bit's rise: NP2kai fdc_o94 io/fdc.c (every ready drive reports AI|drv).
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

  // Drive poll after a reset: uPD765A datasheet (1.024 ms); MAME upd765.cpp soft_reset / end_reset / run_drive_ready_polling (ST0_ABRT|fid|NR, skipped unless main_phase == PHASE_CMD and command_pos == 0); pc9801.cpp fdc_2hd_ctrl_w `reset_w(BIT(data, 7))`; UPD765A at 8 MHz.
  // NP2kai fdc_o94 delays 6 frames from bit 7's rise (FDC_INT_DELAY): not followed. The motor bit is not needed: docs/probes/XE10T-XE10-FDC2A.TXT:63-65 (`RST_M`/`RST_NM t_irq_art=330/329 sis=C000,80`); both drives empty: -FDC2B.TXT.
  // Pending statuses of non-ready drives are kept (NP2kai fdcstatusreset; MAME soft_reset clears them). Windows 95 HSFLOP.PDR resets with 0x98 then 0x18 and sleeps on the interrupt.
  localparam integer FDC_CLOCK_HZ  = 8_000_000;   // MAME pc9801.cpp UPD765A at 8'000'000
  localparam integer POLL_FDC_CLKS = 8192;        // 1.024 ms at 8 MHz (uPD765A datasheet)
  localparam integer POLL_CYCLES   = int'((64'(SYS_CLOCK_HZ) * 64'(POLL_FDC_CLKS)) / 64'(FDC_CLOCK_HZ));
  localparam integer POLL_W        = $clog2(POLL_CYCLES);
  reg  [POLL_W-1:0] poll_cnt;
  reg               poll_arm;
  wire       dor_wr   = cs && wr && (addr == A_DOR);
  wire       rst_rel  = dor_wr && ctrlreg[7] && !din[7];
  wire       poll_idle = (st == ST_IDLE) && (x_st == X_IDLE) && !(cs && wr && (addr == A_DATA));
  wire       poll_hit  = poll_arm && (poll_cnt == {POLL_W{1'b0}});
  wire       rst_poll  = poll_hit && poll_idle && !dor_wr;
  always @(posedge clk) begin
    if (reset) begin
      poll_arm <= 1'b0;
      poll_cnt <= {POLL_W{1'b0}};
    end else if (dor_wr && din[7]) begin
      poll_arm <= 1'b0;
      poll_cnt <= POLL_W'(POLL_CYCLES - 1);
    end else if (rst_rel) begin
      poll_arm <= 1'b1;
      poll_cnt <= POLL_W'(POLL_CYCLES - 1);
    end else if (poll_hit) begin
      // Only the RESET pin is wired to the latch: pc9801.cpp `reset_w(BIT(data, 7))`; MAME upd765.cpp reset_w ignores an unchanged level.
      poll_arm <= !rst_poll;
      poll_cnt <= POLL_W'(POLL_CYCLES - 1);
    end else if (poll_arm) begin
      poll_cnt <= poll_cnt - 1'b1;
    end
  end

  // VFO timer, 0x94/0xCC bit 0 TTRG / bit 2 TMSK: undoc98 io_fdd.txt (0094h/00CCh write). The machine raises one interrupt 91.2 / 90.0 ms after 0x94 <- 09, 0C, SIS answers 80, and the line then stays high: docs/probes/XE10T-XE10-FDC2A.TXT `VFO ... t_irq_art=28018`, -FDC2C.TXT `t_irq_art=27649`.
  // The BIOS IRQ11 handler re-triggers with 0D, 0C while [0x0485] is non-zero (BANK7@0x7AAB-0x7AD1). After 0x94 <- 09, 08, 200 ms, 0C the line is up within 3 ARTIC ticks of the 0C (docs/probes/KIT2-XE10-FD0.TXT:4 `rise=00000003`), modelled as an expiry held while TMSK is clear; a line that idles high without a trigger also fits the row.
  localparam integer VFO_CYCLES = int'((64'(SYS_CLOCK_HZ) * 64'd906) / 64'd10000);
  localparam integer VFO_W      = $clog2(VFO_CYCLES + 1);
  wire              vfo_trig = dor_wr && din[0];
  reg  [VFO_W-1:0]  vfo_cnt;
  reg               vfo_run;
  reg               vfo_out;
  reg               vfo_q;
  always @(posedge clk) begin
    if (reset) begin
      vfo_run <= 1'b0;
      vfo_cnt <= {VFO_W{1'b0}};
      vfo_out <= 1'b0;
      vfo_q   <= 1'b0;
    end else if (vfo_trig) begin
      vfo_run <= 1'b1;
      vfo_cnt <= VFO_W'(VFO_CYCLES - 1);
      vfo_out <= 1'b0;
      vfo_q   <= 1'b0;
    end else begin
      if (vfo_run) begin
        if (vfo_cnt == {VFO_W{1'b0}}) vfo_run <= 1'b0;
        else                          vfo_cnt <= vfo_cnt - 1'b1;
      end
      vfo_out <= vfo_out || (vfo_run && (vfo_cnt == {VFO_W{1'b0}}));
      vfo_q   <= (vfo_out || (vfo_run && (vfo_cnt == {VFO_W{1'b0}}))) &&
                 (dor_wr ? din[2] : ctrlreg[2]);
    end
  end

  // RDY pin, 0xCC bit 4 (640K I/F): undoc98 io_fdd.txt (I/O 0094h,00CCh [READ]); uPD765A drive polling. BIOS: BANK7@0x7E67-0x7E7E, 0x74E7-0x750D, 0x7525-0x7535; [0x500] bit 2 is set only by INT 1Bh 83h (undoc98 memsys.txt; BANK7@0x765C).
  // The machine: docs/probes/FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT read 0xCC = 64 at the DOS prompt. NP2kai fdc_i94 has no motor term; MAME pc9801.cpp:580 does. The capture that pins the timing: todo/capture-pending/port-0cc-rdy.md.
  reg  [1:0]        sel_u;
  reg  [POLL_W-1:0] sel_cnt;
  wire       sel_set  = cs && wr && (addr == A_DATA) && (st == ST_PARAM) && (p_idx == 3'd0) &&
                        (cmd != 5'h03);
  wire       cmd_idle = (st == ST_IDLE) && (x_st == X_IDLE);
  always @(posedge clk) begin
    if (reset || (dor_wr && din[7])) begin
      sel_u   <= 2'd0;
      sel_cnt <= {POLL_W{1'b0}};
    end else if (sel_set) begin
      sel_u   <= din[1:0];
      sel_cnt <= POLL_W'(POLL_CYCLES - 1);
    end else if (sel_cnt != {POLL_W{1'b0}}) begin
      sel_cnt <= cmd_idle ? sel_cnt - 1'b1 : POLL_W'(POLL_CYCLES - 1);
    end
  end
  wire       sel_rdy  = (sel_cnt != {POLL_W{1'b0}}) && drv_equipped[sel_u] && drv_media[sel_u];

  wire [1:0] rdy_ai;
  generate
    for (gu = 0; gu < 2; gu = gu + 1) begin : g_rdy_ai
      assign rdy_ai[gu] = (ai_ready[gu] && ai_gate) || (dor_ai && drv_media[gu] && !armed[gu]) ||
                          (rst_poll && drv_ready[gu]);
    end
  endgenerate

  // INT flag: MAME upd765.cpp keeps `irq`; command_end and run_drive_ready_polling set it, every fifo_w / fifo_r and soft_reset clear it, SENSE INTERRUPT STATUS always drops it. NP2kai: each fdc_interrupt() is a fresh PIC request (io/pic.c pic_setirq).
  // A ready change during a command is presented once idle in PHASE_CMD (MAME run_drive_ready_polling); NP2kai raises it at once.
  reg        int_q;
  reg        int_def;
  wire       int_acc   = cs && (rd || wr) && (addr == A_DATA);
  wire       int_rst   = dor_wr && din[7];
  wire [1:0] fdd_ev    = chg_ev | rdy_ai;
  wire       int_rdy   = |fdd_ev;
  wire       int_done  = (st == ST_EXEC) && (delay == 16'd0) && !exec_res;
  wire       int_set   = int_done || ((int_rdy || int_def) && poll_idle);

  // RECALIBRATE/SEEK that cannot be served: NP2kai FDC_Recalibrate io/fdc.c:592-628 (not equipped 0x68|u; forced ready 0x70|u :604-611; equipped, no media 0x28|u :613-621).
  // The machine ends an empty equipped drive's RECALIBRATE 0x68|u: docs/probes/XE10T-XE10-FDC2A.TXT:32, -FDC2B.TXT:31 (todo/storage/fdc-empty-drive.md).
  wire [7:0] rec_st0 =
        drv_media[cur_u]                           ? (8'h20 | {6'd0, cur_u}) :
        !drv_equipped[cur_u]                       ? ((ctrlreg[6] ? 8'h70 : 8'h68) |
                                                      {6'd0, cur_u}) :
                                                     (8'h28 | {6'd0, cur_u});

  // Data command on a drive that cannot serve it: the machine answers ST0 48|u (READ ID on unequipped unit 2: 4A): docs/probes/XE10T-XE10-FDC2A.TXT, -FDC2B.TXT, -FDC2C.TXT rows NRID, NRRD, NRID_U2. NP2kai FDC_DriveCheck io/fdc.c:175-186; its READ ID (FDC_ReadID :712-736) has no NR.
  wire [7:0] data_st0 = 8'h48 | {5'd0, cur_hd, cur_u};
  // Not-ready execution phase, ARTIC ticks of 3.255 us: READ DATA result at 6 ticks (docs/probes/XE10T-XE10-FDC2A.TXT `NRRD ... msr=D0:1:6`), READ ID interrupt at 9 ticks (-FDC2B.TXT `NRID da=90 end=I t_end_art=9`).
  localparam [15:0] NR_DATA_CYCLES = 16'(SYS_CLOCK_HZ / 100_000);
  localparam [15:0] NR_RID_CYCLES  = 16'(SYS_CLOCK_HZ / 40_000);
  // SEEK not ready: NP2kai FDC_Seek tests only fdd_diskready; IC0|NR = 0x68|u.
  wire [7:0] seek_st0 = 8'h68 | {6'd0, cur_u};
  wire [7:0] deferred_st0 = (cmd == 5'h07) ? rec_st0 :
                            (cmd == 5'h0F) ? seek_st0 : data_st0;

  // NP2kai clamps N >= 8 to 128 << 8: diskimage/fd/fdd_d88.c fdd_read_d88, fdd_write_d88.
  wire [15:0] x_secbytes = (x_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << x_n[2:0]);

  // End-of-sector step: uPD765A datasheet C/H/R/N table; MAME upd765.cpp read_data_continue / write_data_continue. Also applied at a terminal count: at R = EOT the machine answers the step, docs/probes/XE10T-XE10-FDC.TXT `X READ8 sectors=8 ... c=01 h=00 r=01`, DMAROUTE-XE10.TXT `RES=01000001000102`; below EOT too, docs/probes/XE10T-XE10-FDC2A.TXT:37 `TC_R3 da=90 r0=03 mt=00 eot=08 sectors=1`, ending `r=04`.
  // NP2kai differs there (fdc_dataread :1016-1026; FDC_WriteData). A write's TC below EOT: docs/probes/XAUTO2-XE10-FDW.TXT:86 `WRTCEOT ... c=4A h=00 r=05`.
  wire       stp_eot  = (x_r == x_eot);
  wire       stp_flip = stp_eot && x_mt;
  wire       stp_cinc = stp_eot && (!x_mt || (x_h == 8'h01));
  wire [7:0] stp_r    = stp_eot ? 8'h01 : (x_r + 8'd1);
  wire [7:0] stp_h    = stp_flip ? (x_h ^ 8'h01) : x_h;
  wire [7:0] stp_c    = stp_cinc ? (x_c + 8'd1) : x_c;

  // NP2kai track: fdd_readid_d88 `trkseek(fdd, (fdc.treg[us] << 1) + fdc.hd)` :494-500; READ DATA sets treg = C (FDC_ReadData :549-551).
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
  assign media_n       = x_n;
  // NP2kai fdd_write_xdf fails a raw write whose EOT is past the track's sector count: diskimage/fd/fdd_xdf.c:399-404.
  assign media_idx     = x_wr ? x_eot : x_idx;

  wire m_rdy     = media_rdy && !adv_q;
  wire xfer_now  = (x_st == X_XFER) && !x_wr && m_rdy;
  wire xfer_dma  = (st == ST_IDLE) && dma_dack && dma_stb;
  wire xfer_pio  = cs && rd && (addr == A_DATA);
  wire xfer_go   = xfer_now && (xfer_dma || xfer_pio);
  // A WRITE cut by a mid-sector terminal count pads the sector with 0x00: docs/probes/XAUTO2-XE10-FDW.TXT:92 `RB74H0 ... sec=1024.4.4,1024.726.1`; NP2kai writes its stale buffer tail (io/fdc.c:952).
  wire wx_ok     = x_disc || m_rdy;
  wire wx_dma    = xfer_dma && dma_we;
  wire wx_pio    = cs && wr && (addr == A_DATA);
  wire wx_go     = (x_st == X_XFER) && x_wr && wx_ok && (x_pad || wx_dma || wx_pio);
  wire wx_tcnow  = !x_pad && wx_dma && dma_tc;
  wire [7:0] din_go  = (x_fmt && x_pad) ? cmds[4] : x_pad ? 8'h00 : (wx_dma ? dma_din : din);
  wire       adv_go  = xfer_go || (wx_go && !x_disc);
  assign media_wr  = x_wr;
  assign dma_drq   = xfer_now || ((x_st == X_XFER) && x_wr && !x_pad && wx_ok);
  assign dma_dout  = xfer_now ? media_dout : 8'hFF;
  wire dor_reset = cs && wr && (addr == A_DOR) &&
                   (|((ctrlreg ^ din) & 8'h10) || (|((ctrlreg ^ din) & 8'h80) && din[7]));
  wire abort_go  = (dor_reset && (x_st != X_IDLE)) ||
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

  always @(posedge clk) begin
    if (reset) begin
      st <= ST_IDLE;
      cmd <= 5'd0;
      cmd_mt <= 1'b0;
      param_left <= 4'd0;
      p_idx <= 3'd0;
      drv <= 2'd0;
      delay <= 16'd0;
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
      chgreg <= 8'h03;   // NP2kai fdc_reset: fdc.chgreg = 3 (io/fdc.c:1250)
      crcn <= 8'h00;
      for (k = 0; k < 4; k = k + 1) treg[k] <= 8'h00;
      for (k = 0; k < 4; k = k + 1) lasttreg[k] <= 8'h00;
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
      x_idx <= 8'h00;
      x_left <= 16'd0;
      x_req_sent <= 1'b0;
      x_wr <= 1'b0;
      x_fmt <= 1'b0;
      x_fid <= 2'd0;
      x_disc <= 1'b0;
      x_pad <= 1'b0;
      x_tc <= 1'b0;
      idw <= '0;
      idw_hs <= 8'd1;
      for (k = 0; k < 4; k = k + 1) pend_st0[k] <= 8'h00;
      for (k = 0; k < 8; k = k + 1) cmds[k] <= 8'h00;
      armed <= 2'b00;
      ins_dly[0] <= 5'd0;
      ins_dly[1] <= 5'd0;
      int_q   <= 1'b0;
      int_def <= 1'b0;
    end else begin
      int_q   <= (int_q & ~(int_acc | int_rst)) | int_set;
      int_def <= (int_def & ~(poll_idle | int_rst)) | (int_rdy & ~poll_idle);
      // The BIOS driver calls the 0x7D0E wait before touching the DMA; a standing result phase would leave MSR 0xD0 and block the ISR's SENSE INTERRUPT STATUS.
      if ((st == ST_EXEC) && (delay == 16'd0)) begin
        if (exec_res) begin
          exec_res <= 1'b0;
          res_irq <= 1'b1;
          st <= ST_RESULT;
        end else begin
          pend[drv] <= 1'b1;
          pend_st0[drv] <= exec_st0;
          st <= ST_IDLE;
        end
      end else if (st == ST_EXEC) begin
        delay <= delay - 16'd1;
      end

      if (cs && (st == ST_RESULT) && rd && (addr == A_DATA)) begin
        res_idx <= res_idx + 3'd1;
        if (res_idx + 3'd1 >= res_len) begin
          st <= ST_IDLE;
          if (res_pop && !res_renewed) pend[res_drv] <= 1'b0;
          if (res_rel) busy[res_drv] <= 1'b0;
          if (res_irq) begin
            res_irq <= 1'b0;
            res_rel <= 1'b0;
          end
        end
      end

      if (cs && wr && (addr == A_DATA) && (st == ST_IDLE) && (x_st == X_IDLE)) begin
        cmd <= din[4:0];
        cmd_mt <= din[7];
        cmd_mf <= din[6];
        p_idx <= 3'd0;
        if (din[4:0] == 5'h08) begin
          if (|pend) begin
            res_drv <= pend_drv;
            // A change or ready event of that drive in the accept cycle renews the status, as in ST_RESULT below.
            res_renewed <= !pend_drv[1] && fdd_ev[pend_drv[0]];
            res0 <= pend_st0[pend_drv];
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
            nd <= din[0];   // NP2kai fdc.c:345: fdc.nd = fdc.cmds[1] & 1
            st <= ST_IDLE;
          end else if (cmd == 5'h04) begin
            // ST3: NP2kai FDC_SenseDeviceStatus fdc.c:354-384 (RDY :367 includes forced ready, WP :370-372); qemu pc98-fdc.c:2234.
            res0 <= drive_equipped(din[1:0]) ? (8'h08 | {5'd0, din[2:0]} |
                                                  (treg[din[1:0]] == 8'h00 ? 8'h10 : 8'h00) |
                                                  (drv_ready[din[1:0]] ? 8'h20 : 8'h00) |
                                                  (writeprotect[din[1:0]] ? 8'h40 : 8'h00))
                                               : (8'h80 | {5'd0, din[2:0]});
            res_len <= 3'd1;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b0;
            res_drv <= din[1:0];
            busy[din[1:0]] <= 1'b1;  // (fdc.c:381-382)
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else if (drive_equipped(cur_u) &&
                       ((cmd == 5'h0F) ? drv_media[cur_u]
                                       : ((cmd == 5'h07) && (drv_media[cur_u] || ctrlreg[6])))) begin
            // SEEK/RECALIBRATE on a ready drive: NP2kai FDC_Seek io/fdc.c:822-855 and FDC_Recalibrate :600-644 set treg, claim the drive and complete SE|us. Forced ready (ctrlreg & 0x40) reaches this for RECALIBRATE only (:613-621); an unequipped unit stays 0x70|u (:604-611).
            // Divergence: NP2kai sets READ ID's ordinal to 1 here (`fdc.R = 1; fdc.crcn = fdc.R;`, FDC_Seek :831-832, FDC_Recalibrate :616-617, :627-628), so its next D88 READ ID on a one-header track walks past the header and fails (fdd_d88.c:507-547); the uPD765A datasheet's READ ID answers the first ID field it reads.
            crcn <= 8'h00;
            x_st <= X_IDLE;
            drv  <= cur_u;
            exec_st0 <= 8'h20 | {6'd0, cur_u};
            treg[cur_u] <= (cmd == 5'h0F) ? cur_p1 : 8'h00;
            if (cmd == 5'h0F) lasttreg[cur_u] <= cur_p1;
            busy[cur_u] <= 1'b1;
            delay <= RECAL_CYCLES;
            exec_res <= 1'b0;
            st <= ST_EXEC;
          end else if (drv_media[cur_u] && (cmd_is_read(cmd) || cmd_is_write(cmd) ||
                                            (cmd == 5'h0D) || (cmd == 5'h0A))) begin
            // NP2kai get_hdus/get_chrn fdc.c:201-215; FDC_DriveCheck refuses an empty drive with IC0|NR (:175-186).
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
            x_idx  <= crcn;
            x_wr   <= 1'b0;
            x_fmt  <= 1'b0;
            x_disc <= 1'b0;
            x_pad  <= 1'b0;
            x_tc   <= 1'b0;
            st     <= ST_IDLE;
            if (cmd_is_write(cmd) && !writeprotect[cur_p0[1:0]]) begin
              // NP2kai FDC_WriteData CMDRECV, io/fdc.c:427-455.
              if (drive_equipped(cur_p0[1:0]) && (lasttreg[cur_p0[1:0]] != treg[cur_p0[1:0]]))
                treg[cur_p0[1:0]] <= cmds[1];
              x_wr <= 1'b1;
              x_st <= X_REQ;
              x_req_sent <= 1'b0;
            end else if ((cmd == 5'h0D) && !writeprotect[cur_p0[1:0]]) begin
              // FORMAT: NP2kai FDC_WriteID io/fdc.c:738-800; fdd_formatinit_xdf writes SC sectors of 128 << N bytes of D and answers success7 with no ID byte; a D88 medium (media_hdrv at its ready) takes the 4-byte ID of each sector first (fdd_formating_d88).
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
              // Protected medium: NP2kai FDC_DriveCheck(TRUE) io/fdc.c:175-193, fdcsend_error7 :98-119.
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
              if (drive_equipped(cur_p0[1:0]) && (lasttreg[cur_p0[1:0]] != treg[cur_p0[1:0]]))
                treg[cur_p0[1:0]] <= cmds[1];
              x_st <= X_REQ;
              x_req_sent <= 1'b0;
            end
          end else begin
            drv <= cur_p0[1:0];
            // NP2kai claim points: fdc.c:643-644, 854-855, 111-113, 148-150.
            exec_st0 <= deferred_st0;
            st <= ST_EXEC;
            if ((cmd == 5'h07) || (cmd == 5'h0F)) begin
              exec_res <= 1'b0;
              busy[cur_p0[1:0]] <= 1'b1;
              delay <= RECAL_CYCLES;
            end else begin
              // Not-ready result: docs/probes rows NRRD/NRID/NRID_U2 (see `data_st0`); NP2kai fdcsend_error7 io/fdc.c:98-119. NRRD answers c=00 h=00 r=01 n=03 (NP2kai get_chrn); READ ID answers the previous command's CHRN.
              exec_res <= 1'b1;
              delay    <= (cmd == 5'h0A) ? NR_RID_CYCLES : NR_DATA_CYCLES;
              res_drv  <= cur_u;
              res0     <= deferred_st0;
              res1     <= 8'h00;
              res_len  <= 3'd7;
              res_pop  <= 1'b0;
              res_rel  <= 1'b1;
              res_irq  <= 1'b0;
              res_idx  <= 3'd0;
              if (cmd_is_read(cmd) || cmd_is_write(cmd)) begin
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
            // Past the track's last sector the chip formats until the index: NEC uPD765A data sheet, FORMAT A TRACK; MAME upd765.cpp counts SC through 0 (`command[3]--`). NP2kai writes SC * (128 << N) bytes (fdd_formatinit_xdf), so SC = 0 writes nothing; Windows 95's full format sends SC = 0.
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
          end else if (media_err && x_wr) begin
            // NP2kai writesector() looks the sector up only after all its bytes are in: io/fdc.c:394-405, :945-956.
            x_disc <= 1'b1;
            x_st   <= X_XFER;
            x_left <= x_secbytes;
          end else if (media_err) begin
            x_st <= X_NDW;
            nd_idx <= 1'b0;
            if (x_isid) crcn <= 8'h00;             // fdd_d88.c:545-546
          end else if (x_isid ? media_hdrv : m_rdy) begin
            if (x_isid) begin
              x_st <= X_IDW;
              crcn <= ((crcn + 8'd1) >= media_hs) ? 8'h00 : (crcn + 8'd1);
              x_c <= treg[x_us];
              x_h <= {7'd0, x_hd};
              x_r <= media_hr;
              x_n <= media_hn;
              idw <= '0;
              idw_hs <= (media_hs == 8'd0) ? 8'd1 : media_hs;
            end else begin
              x_st <= X_XFER;
              x_left <= x_secbytes + ((x_fmt && media_hdrv) ? 16'd4 : 16'd0);
              if (x_fmt && media_hdrv) begin
                x_pad <= 1'b0;
                x_fid <= 2'd0;
              end
            end
          end
        end

        X_XFER: if (media_err && !x_disc) begin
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
          if (dma_tc && xfer_dma) begin
            // Terminal count: at R = EOT the machine reports the end-of-sector step, docs/probes/XE10T-XE10-FDC.TXT `X READ1 ... c=01 h=00 r=01`; below EOT the same step (XE10T-XE10-FDC2A.TXT `TC_R3`, r=03 -> r=04); NP2kai forces R = 1 (fdc_dataread :1016-1026).
            x_st <= X_IDLE;
            res_drv <= x_us;
            res0 <= {5'd0, x_hd, x_us};
            res1 <= 8'h00;
            x_c <= stp_c;
            x_h <= stp_h;
            x_r <= stp_r;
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

        // NP2kai writesector: fdd_write precedes the next sector and the result (io/fdc.c:457-485); failure is `us|hd<<2|IC0|ND` error7 (:400-403); success7 sends fdc.hd (flipped at EOT under MT). MAME sets HD from the last sector when a terminal count ends it (upd765.cpp read_data_continue). An MT write's TC on side 1: docs/probes/XAUTO2-XE10-FDW.TXT:90 `WRMT ... st0=04 ... h=01 r=03`.
        X_WEND: if (x_disc || (media_ready && media_err)) begin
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
        end else if (stp_cinc && (!x_wr || (!x_fmt && !x_tc && media_ready))) begin
          // A read reaching EOT without a terminal count ends abnormally (ST0 IC=01, ST1 EN, C/H/R unstepped): docs/probes/XE10T-XE10-FDC2A.TXT:43 `EOT_NT`, :45 `EOT_MT`, -FDC2C.TXT; uPD765A datasheet EN; MAME read_data_continue. NP2kai ends normally with C+1, R=1 (FDC_ReadData :555-575).
          // A write too, once its last sector is stored: docs/probes/XAUTO2-XE10-FDW.TXT:88 `WREOT ... st0=40 st1=80 st2=00 c=4A h=00 r=06`.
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
          // FORMAT end: the Xe10 answers C = the cylinder, H = R = 08, N = 03 for N 3, SC 8 (docs/probes/XAUTO2-XE10-FDW.TXT FMT74H0, FMT74H1, XFMT72); NP2kai success7 sends the previous commands' C/H/R.
          x_c <= x_fmt ? x_c : stp_c;
          x_h <= (x_fmt && (x_tc || stp_cinc)) ? x_eot : stp_h;
          x_r <= (x_fmt && (x_tc || stp_cinc)) ? x_eot : stp_r;
          if (stp_flip) x_hd <= ~x_hd;
          if (x_tc || stp_cinc) begin
            x_st <= X_IDLE;
            x_wr <= 1'b0;
            x_fmt <= 1'b0;
            res_drv <= x_us;
            res0 <= {5'd0, (stp_flip ? ~x_hd : x_hd), x_us};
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

        // ID search that finds nothing: uPD765A/uPD72065 ND after two index holes; MAME upd765.cpp index_callback SCAN_ID `fi.counter == 2`. NP2kai answers at once and defers the interrupt 512 CPU clocks (readsector :498-508; fdc_interrupt); Star Cruiser's loader (0060:1011 then `mov [0x100],3`) hangs on an instant answer. Result: ST0 us|hd<<2|IC0, ST1 ND (fdcsend_error7 :98-119); READ ID answers ST1 MA, docs/probes/XAUTO2-XE10-FDW.TXT:58 `SETTLE i=0 ... st0=40 st1=01 st2=00` (NP2kai FDC_ReadID answers ND, :728-730).
        X_NDW: if (idx_pulse) begin
          if (nd_idx) begin
            x_st <= X_IDLE;
            res_drv <= x_us;
            res0 <= 8'h40 | {5'd0, x_hd, x_us};
            res1 <= x_isid ? 8'h01 : 8'h04;
            res_len <= 3'd7;
            res_pop <= 1'b0;
            res_rel <= 1'b1;
            res_irq <= 1'b1;
            res_idx <= 3'd0;
            st <= ST_RESULT;
          end else nd_idx <= 1'b1;
        end

        X_IDW: if (idw_done) begin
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

      // diskdrv assigns fdc.stat[drv] outright, so a change overwrites a queued completion.
      for (k = 0; k < 2; k = k + 1) begin
        if ((chg_ev[k] || rdy_ai[k]) && (st == ST_RESULT) && res_pop && (res_drv == k[1:0]))
          res_renewed <= 1'b1;
        if (chg_ev[k]) begin
          pend[k]     <= 1'b1;
          pend_st0[k] <= 8'hC8 | k[7:0];          // FDCRLT_AI | FDCRLT_NR | drv (diskdrv.c:264)
          armed[k]    <= 1'b1;
          ins_dly[k]  <= DISK_DELAY;
        end else begin
          if (frame_tick && (ins_dly[k] != 5'd0)) ins_dly[k] <= ins_dly[k] - 5'd1;
          if (ai_ready[k]) armed[k] <= 1'b0;
          if (rdy_ai[k]) begin
            pend[k]     <= 1'b1;
            pend_st0[k] <= 8'hC0 | k[7:0];
          end
        end
      end

      if (cs && wr && (addr == A_REG144)) begin
        reg144_sel <= din[6:5];
        if (din[4]) rpm[din[6:5]] <= din[0];
      end

      if (cs && wr && (addr == A_CHGREG)) chgreg <= din;

      // 0x94/0xCC write: NP2kai fdc_o94 (io/fdc.c:1078-1121) calls fdcstatusreset (:936-943) on a bit-4 change or a 0->1 bit-7 edge; the BIOS resets with 0x98 (BANK7@0x7467). pend is NP2kai's int_stat[], untouched.
      if (cs && wr && (addr == A_DOR)) begin
        if (|((ctrlreg ^ din) & 8'h10) ||
            (|((ctrlreg ^ din) & 8'h80) && din[7])) begin
          st         <= ST_IDLE;
          x_st       <= X_IDLE;
          busy       <= 4'd0;
          res_irq    <= 1'b0;
          res_pop    <= 1'b0;
          res_rel    <= 1'b0;
          x_req_sent <= 1'b0;
        end
        ctrlreg <= din;
      end
    end
  end

  always @(posedge clk) chg_q <= media_chg[1:0];

  // NDM: NP2kai `if (fdc.nd) fdc.status |= FDCSTAT_NDM`, fdc.c:446-448, 534-536, 770-772.
  wire ndm_run = nd && (((st == ST_EXEC) && ((cmd == 5'h06) || (cmd == 5'h0D))) ||
                        ((x_st != X_IDLE) && !x_isid));

  always @* begin
    dout = 8'hFF;
    if (cs) case (addr)
      // MSR: NP2kai readsector :531-536 and fdcsend_success7 :148-150 (non-DMA data and result phases carry DIO), FDC_WriteData CMDRECV :443-445 (write: RQM|CB), fdc_dataread drops RQM between sectors. READ ID search: MAME upd765.cpp msr_r PHASE_EXEC `msr |= MSR_CB`.
      // A DMA-mode read shows CB alone through its data phase: docs/probes/XE10T-XE10-FDC2A.TXT `DMA_MSR ... msr=10:18698:6,D0:65535:98835`, -FDC2C.TXT; uPD765A datasheet DMA mode. NP2kai shows RQM|DIO. A DMA-mode WRITE/FORMAT too: docs/probes/XAUTO2-XE10-FDW.TXT:82 `WR1 ... msr=10:11583:5`; a PIO write keeps RQM (not captured; NP2kai FDC_WriteData).
      A_MSR:  dout = ((x_st != X_IDLE)  ? (x_isid ? 8'h10 :
                                           x_wr ? ((nd && wx_ok) ? 8'h90 : 8'h10)
                                                : (!nd ? 8'h10 : xfer_now ? 8'hD0 : 8'h50)) :
                      // NP2kai ends SEEK's command phase at once (FDC_Seek: RQM set, CB cleared).
                      (st == ST_EXEC)  ? 8'h10 :
                      (st == ST_PARAM) ? 8'h90 :
                      (st == ST_RESULT) ? 8'hD0 :
                                          8'h80)
                     | {4'b0000, busy}
                     | (ndm_run ? 8'h20 : 8'h00);
      A_DATA: dout = (st == ST_RESULT) ? res_byte :
                     (x_st == X_XFER)  ? media_dout : 8'h80;
      // 0x94/0xCC read: NP2kai fdc_i94 io/fdc.c:1152-1179. The machine: 2HD door 0x44 (docs/probes/FDMODE-XE10.TXT `PORT 0094=44`), 2DD door 0x64 in the 640K I/F mode (FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT `PORT 00CC=64`); bits: undoc98 io_fdd.txt. NP2kai sets bit 4 on every 2DD read (0x74); MAME pc9801.cpp:580 ORs the drive ready; BIOS 640K read path BANK7@0x7E7A.
      A_DOR:  dout = win_2dd ? {3'b011, sel_rdy, 4'b0100} : 8'h44;
      // 0x04BE read: NP2kai fdc_i4be (rpm[reg144[6:5]], constant 0xFE); undoc98 io_fdd.txt (04BEh read): bit 4 reads 0 in the 640KB I/F mode. The machine: `PORT 04BE=EE` with the strap at 0, FE at 1 (docs/probes/FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT, FDMODE-XE10.TXT, -FDMF3.TXT, -FDM0.TXT).
      A_REG144: dout = {3'b111, chgreg[0], 3'b111, rpm[reg144_sel]};
      // 0x00BE read: bits 7:2 docs/probes/FDMODE-XE10.TXT `PORT 00BE=FF`, MAME pc9801.cpp fdc_mode_r; bits 1:0 the last write, NP2kai fdc_ibe `(fdc.chgreg & 3) | 8 | 0xf0` (the machine's DOS prompt reads FD before an INT 1Bh SENSE and FF after it, docs/probes/FDMODE-XE10-FDM0.TXT:6, :30).
      A_CHGREG: dout = {4'b1111, ~fd_640k, ~fd_auto, chgreg[1:0]};
      default: dout = 8'hFF;
    endcase
  end

  // res_irq: NP2kai fdcsend_error7 -> fdc_interrupt, io/fdc.c:111-118.
  assign irq = (int_q && |pend) || res_irq || vfo_q;
  assign res_done = cs && rd && (addr == A_DATA) && (st == ST_RESULT) &&
                    (res_idx + 3'd1 >= res_len);

  assign strap_2hd = chgreg[0];

  assign dbg_state  = {irq, dma_drq, st, x_st};
  assign dbg_cmd    = {cmd_mt, 2'b00, cmd};
  assign dbg_result = {res0, res1, 8'h00, exec_st0};
  assign dbg_chrn   = {x_c, x_h, x_r, x_n};

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && int_q && (st == ST_EXEC))
      $error("pc9821_fdc: the INT flag is up while a command executes");
  always @(posedge clk)
    if (!reset && adv_q && (x_st == X_XFER) && (xfer_dma || xfer_pio || wx_dma || wx_pio))
      $fatal(1, "pc9821_fdc: a byte strobe in the registered handoff's in-flight cycle");
  always @(posedge clk)
    if (!reset && media_req && abort_q)
      $fatal(1, "pc9821_fdc: a media request with an abort in flight");
  // synthesis translate_on

endmodule

`default_nettype wire
