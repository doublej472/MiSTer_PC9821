`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// The FDC model is driven through its own three ports against NP2kai io/fdc.c with a PC-9821's two drives equipped and no diskette inserted, and each command's dispatch (which opcodes take parameters and how many), its status (ST0/ST1/ST3), its interrupt, the SENSE INTERRUPT STATUS drain and the DOR read-back are compared byte for byte. The real register bugs the model had are ASSERTED and fixed: the drive/unit is parameter 0 (not the last byte), RECALIBRATE/SEEK completion is the PER-STATE class -- an equipped drive with no diskette answers SE|NR = 0x28 to RECALIBRATE, which the BIOS's drive-present probe counts as PRESENT, and a unit whose READY is never asserted answers SE|IC0|NR = 0x68 and is not counted, with the guest's forced-ready strap adding EC (SE|IC0|EC = 0x70|unit for an unequipped unit, SE = 0x20 for an equipped one), while SEEK has NP2kai FDC_Seek's single not-ready class SE|IC0|NR = 0x68|unit even under forced ready -- a data command on a drive with no diskette answers the seven-byte result with its interrupt and ST0 = IC0|NR (0x48|u, READ ID included, where NP2kai's READ ID answers ND) after an MSR of CB alone with no drive-busy bit - the real Xe10's NRID/NRRD rows (docs/probes/XE10T-XE10-FDC2C.TXT) - and SENSE INTERRUPT STATUS then answers 80, the SENSE DRIVE STATUS ST3 bits are TS/T0/HD for an equipped drive and the fault bit 0x80 for a unit the PC-9821 does not equip (drives 2/3), its WP bit is the MOUNTED MEDIUM's protect state -- the D88 header's bit 4 OR the mount's read-only flag, never "media is present" -- the parameter-phase MSR is RQM|CB, the DOR read is NP2kai's computed 0x44, and the 0x92 idle byte is the MACHINE's 0x80 (R10.TXT/PORTS.TXT), not NP2kai's zeroed lastdata. WRITE DATA with no diskette is asserted as NP2kai FDC_WriteData answers it (its FDC_DriveCheck): MSR 0x90 after the opcode, eight parameters, the seven-byte result with ST0 = IC0|NR|u (0x48|u, units 0 and 1) and its interrupt, and READ TRACK/WRITE DATA/WRITE DELETED/READ DELETED (0x02/0x05/0x09/0x0C) dispatch their eight parameters. The reference deviations this model KEEPS are printed as WAIVED, not asserted: its explicit ST_EXEC MSR for FORMAT, the absent media/data phase, and the MSR right after a RECALIBRATE's or SEEK's last parameter while the head moves (the model keeps CB with the drive's busy bit, 0x11; NP2kai answers 0x81; the Xe10 reads 0x92 after a SEEK of its empty unit 1, docs/probes/XE10FD-XE10-F2A.TXT NRSEEK). The MSR read-back is pinned bit for bit against fdc.status (fdc_i90 returns it verbatim): the low nibble carries one drive-busy bit per unit from the command's claim to the result drain (set fdc.c:643-644/381-382/111-113, cleared fdc.c:994-996) and bit 5 NDM tracks the SPECIFY ND latch (fdc.c:345) over a data command's transfer window (fdc.c:534-536) -- FAIL-FIRST: the model answered 0x90/0xD0/0x80 only and 7 of the 12 new cases mismatched. The three SCANs (0x11/0x19/0x1D) take eight parameters and, with no diskette, answer IC0|NR as READ DATA does (MAME upd765.cpp scan_start), and the next command decodes in step; the commands with no MT, MF or SK bit are decoded in all eight bits, so 0x43, 0x48, 0x87 and 0x8F answer one byte 80 at once (docs/probes/XE10FD-XE10-F2A.TXT DEC43, DEC48, DEC87, DEC8F; FAIL-FIRST: they ran as SPECIFY, SENSE INTERRUPT STATUS, RECALIBRATE and SEEK). ST3 of an empty unit 1 is 59, WP set, and of an empty unit 0 is 18 (docs/probes/XE10T-XE10-FDC2A.TXT:31-32).


module tb_pc9821_fdc_conform;

  // ==== DUT ====
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg cs = 0, wr = 0, rd = 0;
  reg [1:0] addr = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  wire       strap_2hd;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),

      .win_2dd(1'b0), .strap_2hd(strap_2hd),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present(2'b00), .writeprotect(wp),

      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(), .media_req_hdr(), .media_unit(),
      .media_c(), .media_h(), .media_tc(), .media_hd(), .media_mf(), .media_2hd(), .media_rpm(), .media_r(), .media_n(), .media_idx(),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(1'b0), .media_err(1'b0),
      .media_dout(8'h00), .media_hr(8'h00), .media_hn(8'h00), .media_hs(8'h00),
      .media_adv(), .dma_drq(), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0),
      .dma_dout()
  );

  integer errors = 0, cases = 0, waivers = 0;
  integer i, n;
  reg [7:0] g_msr, g_b0, g_b1, g_sis0, g_sis1, g_dor;
  reg [3:0] wp = 4'b0000;
  integer g_len, g_irq, g_sislen, g_data;
  reg [7:0] rb [0:7];


  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_FDC_CONFORM: TIMEOUT");
  end

  // ==== STIMULUS ====
  // NP2kai io/fdc.c is the oracle (both drives equipped, no diskette, chgreg=3, no force-ready bit 0x40); qemu hw/block/pc98-fdc.c is cited where it agrees or differs.

  task automatic wr8(input [1:0] a, input [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 1; rd = 0; din = d;
      @(posedge clk);
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask


  task automatic rd8(input [1:0] a, output [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 0; rd = 1;
      #1 d = dout;
      @(posedge clk);
      @(negedge clk); cs = 0; rd = 0;
    end
  endtask

  task automatic reset_dut;
    begin
      reset = 1; repeat (4) @(negedge clk);
      reset = 0; repeat (2) @(negedge clk);
    end
  endtask

  task automatic get_msr; begin rd8(2'd0, g_msr); end endtask
  task automatic get_dor; begin rd8(2'd2, g_dor); end endtask
  task automatic cmd(input [7:0] op); begin wr8(2'd1, op); end endtask
  task automatic param(input [7:0] p); begin wr8(2'd1, p); end endtask

  integer wu;


  task automatic get_result;
    begin
      g_len = 0;
      for (i = 0; i < 8; i = i + 1) rb[i] = 8'hFF;
      rd8(2'd0, g_msr);
      while (((g_msr & 8'h40) != 0) && (g_len < 8)) begin
        rd8(2'd1, rb[g_len]);
        g_len = g_len + 1;
        rd8(2'd0, g_msr);
      end
      g_b0 = rb[0]; g_b1 = rb[1];
    end
  endtask


  task automatic get_sis;
    begin
      g_sislen = 0; g_sis0 = 8'hFF; g_sis1 = 8'hFF;
      cmd(8'h08);
      rd8(2'd0, g_msr);
      while (((g_msr & 8'h40) != 0) && (g_sislen < 2)) begin
        if (g_sislen == 0) rd8(2'd1, g_sis0); else rd8(2'd1, g_sis1);
        g_sislen = g_sislen + 1;
        rd8(2'd0, g_msr);
      end
    end
  endtask

  task automatic wait_irq(input integer maxc);
    begin
      g_irq = 0; n = 0;
      while (!irq && n < maxc) begin @(negedge clk); n = n + 1; end
      if (irq) g_irq = 1;
    end
  endtask

  // NP2kai FDCCMD_TABLE[op]: the parameter bytes each opcode waits for.
  function automatic [3:0] ref_params(input [4:0] op);
    begin
      case (op)
        5'h02: ref_params = 4'd8;
        5'h03: ref_params = 4'd2;
        5'h04: ref_params = 4'd1;
        5'h05: ref_params = 4'd8;
        5'h06: ref_params = 4'd8;
        5'h07: ref_params = 4'd1;
        5'h09: ref_params = 4'd8;
        5'h0A: ref_params = 4'd1;
        5'h0C: ref_params = 4'd8;
        5'h0D: ref_params = 4'd5;
        5'h0F: ref_params = 4'd2;
        5'h11: ref_params = 4'd8;
        5'h19: ref_params = 4'd8;
        5'h1D: ref_params = 4'd8;
        default: ref_params = 4'd0;
      endcase
    end
  endfunction

  // ==== CHECKS ====
  task automatic check(input [8*34-1:0] name, input [7:0] got, input [7:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%02x np2kai=0x%02x", name, got, want);
        errors = errors + 1;
      end else $display("ok       %0s = 0x%02x", name, got);
    end
  endtask

  task automatic check_dispatch(input [5:0] op, input [7:0] got, input [7:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH dispatch_%02x: rtl=%0d np2kai=%0d", op, got, want);
        errors = errors + 1;
      end else $display("ok       dispatch_%02x = %0d", op, got);
    end
  endtask


  task automatic waive(input [8*34-1:0] name, input [7:0] got, input [7:0] want);
    begin
      cases = cases + 1;
      waivers = waivers + 1;
      $display("WAIVED   %0s: rtl=0x%02x np2kai=0x%02x", name, got, want);
    end
  endtask

  initial begin
    // ---- reset/idle: fdcstatusreset() leaves RQM; fdc_i94 answers a computed 0x44 ----
    reset_dut();
    get_msr;  check("msr_reset", g_msr, 8'h80);
    // 0x92 idle: the machine reads 0x80 (R10.TXT five snapshots, PORTS.TXT, EMS.TXT); NP2kai's fdc_i92 returns its ZeroMemory'd lastdata = 0x00.
    rd8(2'd1, g_b0); check("data_reset", g_b0, 8'h80);
    get_dor;  check("dor_reset", g_dor, 8'h44);

    // NP2kai fdc_datawrite sets CB and, when FDCCMD_TABLE[data & 0x1f] is nonzero, enters FDCEVENT_CMDRECV.
    for (i = 0; i < 32; i = i + 1) begin
      reset_dut();
      cmd(i[7:0]);
      get_msr;
      check_dispatch(i[5:0], ((g_msr & 8'h40) == 0) ? 8'd1 : 8'd0,
                     (ref_params(i[4:0]) != 4'd0) ? 8'd1 : 8'd0);
    end

    // ---- The SCANs take eight parameters and run as data commands (docs/probes/XE10FD-XE10-F2A.TXT `SCANEQ`); with
    // no diskette they answer as READ DATA does, IC0|NR (MAME upd765.cpp scan_start `fi.st0 |= ST0_NR | ST0_FAIL;`).
    for (i = 0; i < 3; i = i + 1) begin
      reset_dut();
      cmd((i == 0) ? 8'h11 : (i == 1) ? 8'h19 : 8'h1D);
      repeat (7) param(8'h08);
      get_msr; check("scan_7_params_msr", g_msr, 8'h90);
      param(8'h00);
      wait_irq(3000); check("scan_irq", g_irq, 8'd1);
      get_result;
      check("scan_len", g_len[7:0], 8'd7);
      check("scan_st0", g_b0, 8'h48);
      get_msr; check("scan_msr_after", g_msr, 8'h80);
      cmd(8'h04); param(8'h00); get_result;
      check("scan_next_command", g_b0, 8'h18);
    end

    // ---- The commands with no MT, MF or SK bit are decoded in all eight bits: 0x43, 0x48, 0x87 and 0x8F answer
    // one byte 80 at once and the next command decodes in step (docs/probes/XE10FD-XE10-F2A.TXT `DEC43 ... nres=1
    // st0=80`, `DEC48`, `DEC87`, `DEC8F`). FAIL-FIRST: 0x43 ran as SPECIFY, 0x48 as SENSE INTERRUPT STATUS, 0x87 as
    // RECALIBRATE and 0x8F as SEEK.
    for (i = 0; i < 4; i = i + 1) begin
      reset_dut();
      cmd((i == 0) ? 8'h43 : (i == 1) ? 8'h48 : (i == 2) ? 8'h87 : 8'h8F);
      get_msr; check("decode_msr", g_msr, 8'hD0);
      get_result;
      check("decode_len", g_len[7:0], 8'd1);
      check("decode_st0", g_b0, 8'h80);
      wait_irq(3000); check("decode_irq", g_irq, 8'd0);
      cmd(8'h04); param(8'h00); get_result;
      check("decode_next_command", g_b0, 8'h18);
    end

    // ---- SPECIFY (0x03): FDC_Specify takes 2 parameters, then is NEUTRAL, no IRQ ----
    reset_dut();
    cmd(8'h03); get_msr; check("specify_msr_param", g_msr, 8'h90);
    param(8'hAF); param(8'h03);
    wait_irq(200);
    get_msr; check("specify_msr_after", g_msr, 8'h80);
    check("specify_irq", g_irq, 8'd0);

    // NP2kai FDC_SenseDeviceStatus ST3: equip bit set |0x08 TS, |0x10 T0 when treg==0, |0x20 RDY only when fdd_diskready() (or ctrlreg force-ready), |0x40 WP; dis-equipped |0x80.
    reset_dut();
    cmd(8'h04); param(8'h00);
    get_result;
    check("st3_len", g_len[7:0], 8'd1);
    check("st3_drive0", g_b0, 8'h18);
    wait_irq(200); check("st3_irq", g_irq, 8'd0);

    reset_dut();
    cmd(8'h04); param(8'h01); get_result;
    check("st3_drive1", g_b0, 8'h59);             // empty: WP set on unit 1 only (docs/probes/XE10T-XE10-FDC2A.TXT:31-32)

    reset_dut();
    cmd(8'h04); param(8'h04); get_result;
    check("st3_head1_drive0", g_b0, 8'h1C);

    // ST3 WP is the medium's protect state, per drive: the D88 header's bit 4 OR the mount's read-only flag (NP2kai io/fdc.c:370-372).
    reset_dut();
    wp = 4'b0001;
    cmd(8'h04); param(8'h00); get_result;
    check("st3_wp_unit0", g_b0, 8'h58);           // TS|T0 | WP
    reset_dut();
    wp = 4'b0010;
    cmd(8'h04); param(8'h00); get_result;
    check("st3_wp_other_unit", g_b0, 8'h18);      // unit 0 is writable
    reset_dut();
    wp = 4'b0000;
    cmd(8'h04); param(8'h00); get_result;
    check("st3_wp_clear", g_b0, 8'h18);

    // A unit that is not equipped answers ST3 0x80 (NP2kai fdc.c:374-376, qemu hw/block/pc98-fdc.c:2234).
    reset_dut();
    cmd(8'h04); param(8'h02); get_result;
    check("st3_unequipped_drive2", g_b0, 8'h82);
    reset_dut();
    cmd(8'h04); param(8'h03); get_result;
    check("st3_unequipped_drive3", g_b0, 8'h83);

    // RECALIBRATE ST0, NP2kai FDC_Recalibrate (io/fdc.c:592-628): an equipped drive with no diskette SE|NR = 0x28 (SE = 0x20 under forced-ready, :613-621); a unit whose READY is never asserted SE|IC0|NR = 0x68|unit (SE|IC0|EC = 0x70|unit under forced-ready, :604-611).
    // The BIOS drive-present probe tests the IC bits (`test byte [0x564+unit*8],0xC0` -> `or [0x55C],al`, BANK7 0xFF716).
    // The Xe10 captures' [0x55C] = 0x01 (docs/probes/itf-paired-7287bed6/*/D2{COLD,WARM}.TXT) were taken with drive 1 unpowered; powered re-capture: todo/storage/fdc-empty-drive.md.
    reset_dut();
    cmd(8'h07); get_msr; check("recal_msr_param", g_msr, 8'h90);
    param(8'h00);
    // The 0x81 want carries NP2kai's drive-busy bit (fdc.c:643-644). The Xe10 reads 0x92, RQM|CB|busy, after a SEEK
    // of its empty unit 1 (docs/probes/XE10FD-XE10-F2A.TXT `NRSEEK da=91 ... msr0=92 msr_end=82`); the model keeps CB
    // with the busy bit, 0x11, and takes no command until the answer.
    get_msr; waive("recal_msr_after", g_msr, 8'h81);
    wait_irq(3000); check("recal_irq", g_irq, 8'd1);
    get_sis;
    check("recal_sis_len", g_sislen[7:0], 8'd2);
    check("recal_st0", g_sis0, 8'h28);          // unit 0: SE|NR, IC clear
    check("recal_st1", g_sis1, 8'h00);


    reset_dut();
    cmd(8'h07); param(8'h01);
    wait_irq(3000); check("recal_unit1_irq", g_irq, 8'd1);
    get_sis;
    check("recal_unit1_st0", g_sis0, 8'h29);     // unit 1: SE|NR, IC clear

    // Unequipped unit: SE|IC0|NR = 0x68|unit (NP2kai fdc.c:602-607, qemu pc98-fdc.c:2259); the probe does not mark it present (BANK7 0xFF716).
    reset_dut();
    cmd(8'h07); param(8'h02);
    wait_irq(3000); check("recal_unequipped_irq", g_irq, 8'd1);
    get_sis;
    check("recal_unequipped_st0", g_sis0, 8'h6A);
    check("recal_unequipped_st1", g_sis1, 8'h00);

    // The BIOS probe ORs in 1<<unit only when both IC bits are clear (BANK7 0xFF70E-0xFF728).
    reset_dut();
    g_dor = 8'h00;
    cmd(8'h07); param(8'h00); wait_irq(3000); get_sis;
    check("mask_unit0_st0", g_sis0, 8'h28);
    if (g_sis0[7:6] == 2'b00) g_dor = g_dor | 8'h01;
    cmd(8'h07); param(8'h01); wait_irq(3000); get_sis;
    check("mask_unit1_st0", g_sis0, 8'h29);
    if (g_sis0[7:6] == 2'b00) g_dor = g_dor | 8'h02;
    cmd(8'h07); param(8'h02); wait_irq(3000); get_sis;
    check("mask_unit2_st0", g_sis0, 8'h6a);
    if (g_sis0[7:6] == 2'b00) g_dor = g_dor | 8'h04;
    cmd(8'h07); param(8'h03); wait_irq(3000); get_sis;
    check("mask_unit3_st0", g_sis0, 8'h6b);
    if (g_sis0[7:6] == 2'b00) g_dor = g_dor | 8'h08;
    check("present_mask_55C", g_dor, 8'h03);

    // Forced-ready strap `fdc.ctrlreg & 0x40` (NP2kai fdc.c:367): an unequipped unit answers SE|IC0|EC = 0x70|unit, an equipped one SE = 0x20.
    reset_dut();
    wr8(2'd2, 8'h40);
    cmd(8'h07); param(8'h02);
    wait_irq(3000); check("recal_forced_unequipped_irq", g_irq, 8'd1);
    get_sis;
    check("recal_forced_unequipped_st0", g_sis0, 8'h72);   // us|SE|IC0|EC
    reset_dut();
    wr8(2'd2, 8'h40);
    cmd(8'h07); param(8'h00);
    wait_irq(3000); check("recal_forced_equipped_irq", g_irq, 8'd1);
    get_sis;
    check("recal_forced_equipped_st0", g_sis0, 8'h20);     // us|SE, no NR (:613-621)


    reset_dut();
    cmd(8'h0F); param(8'h00); param(8'h28);
    get_msr; waive("seek_msr_after", g_msr, 8'h81);   // 0x81 = 0x80 | (1<<us), fdc.c:854-855, :860-861
    wait_irq(3000); check("seek_irq", g_irq, 8'd1);
    get_sis;
    // NP2kai FDC_Seek: `if (!fdd_diskready(fdc.us)) fdc.int_stat[fdc.us] |= FDCRLT_IC0 | FDCRLT_NR;`, no equip or forced-ready arm.
    check("seek_st0", g_sis0, 8'h68);
    check("seek_st1", g_sis1, 8'h00);


    reset_dut();
    cmd(8'h0F); param(8'h00); param(8'h2A);
    wait_irq(3000);
    get_sis;
    check("seek_st0_ncn2a", g_sis0, 8'h68);

    reset_dut();
    cmd(8'h0F); param(8'h01); param(8'h2A);
    wait_irq(3000);
    get_sis;
    check("seek_st0_unit1", g_sis0, 8'h69);
    // FDC_Seek has no forced-ready arm.
    reset_dut();
    wr8(2'd2, 8'h40);
    cmd(8'h0F); param(8'h00); param(8'h2A);
    wait_irq(3000);
    get_sis;
    check("seek_forced_equipped_st0", g_sis0, 8'h68);
    check("seek_forced_equipped_pcn", g_sis1, 8'h00);

    // NP2kai FDC_Seek ends the command phase at once (`fdc.status |= FDCSTAT_RQM; fdc.status &= ~FDCSTAT_CB;`); the Xe10 later.
    reset_dut();
    cmd(8'h0F); param(8'h00); param(8'h2A);
    n = 0;
    get_msr;
    // The Xe10 holds CB with RQM for 5-7 ARTIC ticks after the last parameter, then reads 81 with the interrupt
    // raised (docs/probes/XE10FD-XE10-F2A.TXT MSRSK40 `log=091@6,081@13`): the SIS follows that.
    while (((g_msr & 8'hD0) != 8'h80) && n < 5000) begin get_msr; n = n + 1; end
    cmd(8'h08);
    n = 0;
    get_msr;
    while (((g_msr & 8'h40) == 0) && n < 5000) begin get_msr; n = n + 1; end
    check("seek_then_sis_result_phase", g_msr & 8'hC0, 8'hC0);
    if ((g_msr & 8'h40) != 0) begin
      rd8(2'd1, g_sis0);
      check("seek_then_sis_st0", g_sis0, 8'h68);
      rd8(2'd1, g_sis1);
    end


    reset_dut();
    get_sis;
    check("sis_empty_len", g_sislen[7:0], 8'd1);
    check("sis_empty_byte", g_sis0, 8'h80);
    check("sis_empty_irq", irq, 8'd0);

    // NP2kai FDC_ReadData with no media: FDC_DriveCheck fails, stat = IC0|NR|hd<<2|us = 0x48, fdcsend_error7 gives a 7-byte result. The machine's MSR reads CB alone (10): docs/probes/XE10T-XE10-FDC2C.TXT:59 (`NRRD da=90 ... msr0=10 msr_end=D0 ... sis=80 dmacnt=03FF nres=7 st0=48 st1=00`).
    reset_dut();
    cmd(8'h06); get_msr; check("read_data_msr_param", g_msr, 8'h90);
    for (i = 0; i < 8; i = i + 1) param(i == 3 ? 8'h01 : (i == 4 ? 8'h02 :
                                          (i == 5 ? 8'h08 : (i == 6 ? 8'h1B :
                                          (i == 7 ? 8'hFF : 8'h00)))));
    get_msr; check("read_data_msr_after_params", g_msr, 8'h10);    // NRRD msr0=10
    wait_irq(3000); check("read_data_irq", g_irq, 8'd1);
    get_result;
    check("read_data_result_len", g_len[7:0], 8'd7);
    check("read_data_st0", g_b0, 8'h48);
    check("read_data_st1", g_b1, 8'h00);
    get_sis;
    check("read_data_sis_len", g_sislen[7:0], 8'd1);
    check("read_data_sis0", g_sis0, 8'h80);


    reset_dut();
    cmd(8'h46); get_msr; check("read_data_mf_msr_param", g_msr, 8'h90);
    for (i = 0; i < 8; i = i + 1) param(8'h00);
    wait_irq(3000); check("read_data_mf_irq", g_irq, 8'd1);

    // NP2kai FDC_ReadID: ND in ST1 bit 2, ST0 0x40. The machine answers IC0|NR = 0x48|u, ST1 = 0, MSR CB alone: docs/probes/XE10T-XE10-FDC2C.TXT:57 (`NRID da=90 ... msr0=10 msr_end=D0 ... sis=80 dmacnt=FFFF nres=7 st0=48 st1=00`).
    reset_dut();
    cmd(8'h0A); param(8'h00);
    get_msr; check("readid_msr_after_params", g_msr, 8'h10);   // NRID msr0=10
    wait_irq(3000); check("readid_irq", g_irq, 8'd1);
    get_result;
    check("readid_result_len", g_len[7:0], 8'd7);
    check("readid_st0", g_b0, 8'h48);                          // NRID st0=48 (NP2kai 0x40)
    check("readid_st1", g_b1, 8'h00);                          // NRID st1=00 (NP2kai 0x04)
    get_sis;
    check("readid_sis_len", g_sislen[7:0], 8'd1);
    check("readid_sis0", g_sis0, 8'h80);

    // NP2kai FDC_WriteID with no media: FDC_DriveCheck(true) fails, error7 result {0x48,0,0,C,H,R,N}.
    reset_dut();
    cmd(8'h0D); get_msr; check("format_msr_param", g_msr, 8'h90);
    param(8'h00); param(8'h02); param(8'h09); param(8'h00); param(8'hE5);
    get_msr; waive("format_msr_after_params", g_msr, 8'hD1);   // error7 result, fdc.c:111-113
    wait_irq(3000); check("format_irq", g_irq, 8'd1);
    get_result;
    check("format_result_len", g_len[7:0], 8'd7);
    check("format_st0", g_b0, 8'h48);
    get_sis;
    check("format_sis_len", g_sislen[7:0], 8'd1);
    check("format_sis0", g_sis0, 8'h80);


    reset_dut();
    waive("format_sector_block_bytes", 8'd0, 8'd4);
    waive("write_data_data_phase", 8'd0, 8'd1);

    // NP2kai FDC_WriteData: FDC_DriveCheck(TRUE) fails first -> IC0|NR|hd<<2|us, seven-byte result.
    for (wu = 0; wu < 2; wu = wu + 1) begin
      reset_dut();
      cmd(8'h45);
      get_msr; check("write_msr_after_opcode", g_msr, 8'h90);
      param(wu[7:0]);
      param(8'h00); param(8'h00); param(8'h01); param(8'h02);
      param(8'h08); param(8'h1B); param(8'hFF);
      wait_irq(3000); check("write_irq", g_irq, 8'd1);
      get_result;
      check("write_result_len", g_len[7:0], 8'd7);
      check("write_result_st0", g_b0, 8'h48 | wu[7:0]);
      get_sis;
      check("write_sis0", g_sis0, 8'h80);
    end


    reset_dut();
    cmd(8'h00);
    get_msr; check("invalid00_msr", g_msr, 8'hD0);
    get_result; check("invalid00_byte", g_b0, 8'h80);
    wait_irq(200); check("invalid00_irq", g_irq, 8'd0);

    // ---- DOR/0x94: NP2kai fdc_i94 computes its answer, it does not read a latch ----
    reset_dut();
    wr8(2'd2, 8'h00);
    get_dor; check("dor_after_write", g_dor, 8'h44);


    reset_dut();
    cmd(8'h07); param(8'h00);
    wait_irq(3000);
    get_sis;
    check("irq_clears_on_sis", irq, 8'd0);

    // NP2kai fdc.status carries (1 << us) from the claim point until the result drains (fdc.c:643-644, 854-855, 381-382, 111-113, 148-150; cleared :994-996); the MSR read returns it verbatim (:1123-1132).
    reset_dut();
    cmd(8'h07); param(8'h00);
    wait_irq(3000); check("busy_recal_irq", g_irq, 8'd1);
    get_msr; check("busy_msr_completed", g_msr, 8'h81);       // 0x80 | (1<<0): fdc.c:643-644, 653-654
    cmd(8'h08); get_msr; check("busy_msr_sis_result", g_msr, 8'hD1);  // the nibble survives &= 0x0f (fdc.c:664-665)
    rd8(2'd1, g_b0); rd8(2'd1, g_b1);
    get_msr; check("busy_msr_after_drain", g_msr, 8'h80);      // fdc.c:994-996

    // RECAL to unit 2 sets bit 2: fdc.c:643-644 takes fdc.us unconditionally.
    reset_dut();
    cmd(8'h07); param(8'h02);
    wait_irq(3000); check("busy_recal_u2_irq", g_irq, 8'd1);
    get_msr; check("busy_msr_recal_u2", g_msr, 8'h84);
    get_sis;
    get_msr; check("busy_msr_u2_drained", g_msr, 8'h80);

    // SENSE DRIVE STATUS claims its drive (fdc.c:381-382); the one-byte result's drain releases it (:994-996).
    reset_dut();
    cmd(8'h04); param(8'h01);
    get_msr; check("busy_msr_sds_result", g_msr, 8'hD2);       // 0xD0 | (1<<1)
    rd8(2'd1, g_b0);
    get_msr; check("busy_msr_sds_drained", g_msr, 8'h80);

    // NP2kai fdcsend_error7 sets the drive's bit (fdc.c:111-112); the machine sets none: MSR 10, then D0 (docs/probes/XE10T-XE10-FDC2C.TXT:57).
    reset_dut();
    cmd(8'h0A); param(8'h00);
    get_msr; check("busy_readid_accept_nib", {4'b0, g_msr[3:0]}, 8'h00);

    // NP2kai latches ND from SPECIFY's second parameter (fdc.c:345) and ORs FDCSTAT_NDM while a data command transfers in non-DMA mode (fdc.c:446-448, 534-536, 770-772), cleared at command/result boundaries (:350-351, 994-996); RECALIBRATE/SEEK never carry it (:643-654).
    reset_dut();
    cmd(8'h03); param(8'hAF); param(8'h02);
    cmd(8'h06); for (i = 0; i < 8; i = i + 1) param(8'h00);
    get_msr; check("ndm_read_data_nd0", {7'b0, g_msr[5]}, 8'd0);
    reset_dut();
    cmd(8'h03); param(8'hAF); param(8'h03);
    cmd(8'h06); for (i = 0; i < 8; i = i + 1) param(8'h00);
    get_msr; check("ndm_read_data_nd1", {7'b0, g_msr[5]}, 8'd1);
    reset_dut();
    cmd(8'h03); param(8'hAF); param(8'h03);
    cmd(8'h0D); param(8'h00); param(8'h02); param(8'h09); param(8'h00); param(8'hE5);
    get_msr; check("ndm_format_nd1", {7'b0, g_msr[5]}, 8'd1);
    reset_dut();
    cmd(8'h03); param(8'hAF); param(8'h03);
    cmd(8'h07); param(8'h00);
    get_msr; check("ndm_recal_absent", {7'b0, g_msr[5]}, 8'd0);

    // ==== VERDICT ====
    $display("NOTE fdc_conform: %0d cases, %0d mismatched, %0d waived",
             cases, errors, waivers);
    if (errors == 0) begin
      $display("TB_PC9821_FDC_CONFORM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_CONFORM: FAIL (%0d of %0d cases)", errors, cases);
  end
endmodule
