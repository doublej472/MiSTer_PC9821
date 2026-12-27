`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// One uPD765 sits behind TWO port windows: the 0x00BE strap (bit 0) selects whether 0x90/0x92/0x94 or 0xC8/0xCA/0xCC answers, and the same bit routes the controller's completion to IRQ11 (slave_irq[3]) or IRQ10 (slave_irq[2]) and its DMA handshake to channel 2 or channel 3; the unselected window answers the open bus 0xFF and drops writes (NP2kai's gate), the register index is the same in both banks, the 2DD window's control port answers the Xe10's 640K-mode 0x64 (docs/probes/FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT) away from a command and 0x74 (bit 4, the selected drive's RDY) straight after a SENSE DRIVE STATUS of a drive with media, as the BIOS's 640K read path reads it (BANK7@0x7E67-0x7E7E), where the 2HD one answers the machine's 0x44, 0x04BE reads EE with the strap at 0 and FE with it at 1 (bit 4, 1.44 MB access, clear in the 640K I/F mode, the same captures and FDM0), and a floppy READ issued on the 2DD window moves the sector over DMA channel 3 while the same command on the 2HD window still uses channel 2. The Floppy mode field's fixed/auto bit reads back as 0x00BE bit 2 - 1M FF, Auto (1M) FB (FA after writing 0x02), 0x00BF reading FF as the Xe10's does (docs/probes/FDMODE-XE10-FDMF3.TXT) - and the read follows the field only across a reset (POST samples it).
//
// Where each case's expectation comes from: docs/dev/fdc.md (2DD bank references).
// ==== DUT ====

module tb_pc9821_fdc_2dd_bank;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;


  reg  [31:0] cpu_addr = 0, cpu_din = 0;
  reg  [3:0]  cpu_be = 0;
  reg         cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;


  reg  [7:0]  debug_status = 8'hA5;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  reg   [7:0] device_io_dout = 8'hC3;
  reg         device_rd_wait = 1'b0;
  reg         device_rd_hold = 1'b0;
  reg         device_wr_wait = 1'b0;



  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;

  reg  [1:0] floppy_mode = 2'd1;
  wire [23:0] setup_cfg;
  reg         triple_fault_reset = 1'b0;
  reg         cal_cdat = 0;
  reg  [6:0]  cfg_ram_mib = 7'd0;
  reg         cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg         egc_gate = 1'b0;
  reg  [10:0] gdc_ff2_state = 11'd0;
  reg  [24:0] ps2_mouse = 25'd0;


  wire [3:0]  top_bank;
  wire [1:0]  ems_state;
  wire        sound_extend, beep_mute;
  wire [1:0]  beep_vol;
  wire        fdc_irq;
  wire        fdc_irq10;
  wire        mouse_irq;
  wire [7:0]  win0_sel;
  wire       win0_sel_moved;
  wire        sys16m_en, ide_rom_enable, top_shadow_en, bios_ram_gate;
  wire soft_reboot;
  wire ide_ram_gate;
  wire        a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire  [7:0] post_code;
  wire        post_write;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  wire  [3:0] dbg_gate;
  wire  [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi, dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd, dbg_last_io_wr;
  wire        dbg_last_io_stb;

  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;

  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;


  wire [3:0]  fdd_present;

  wire [3:0]  fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire  [7:0] fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready, fdd_rdy, fdd_hdrv, fdd_err;
  wire  [7:0] fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;


  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire  [3:0] dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  reg         dma_mem_ready = 1'b0;
  reg  [31:0] dma_mem_dout = 32'd0;
  reg         dma_mem_resp_valid = 1'b0;

  wire [1:0] d8_bank;


  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;

  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== STIMULUS ====

  localparam [15:0] P_MSR_2HD  = 16'h0090,
                    P_DATA_2HD = 16'h0092,
                    P_DOR_2HD  = 16'h0094,
                    P_MSR_2DD  = 16'h00C8,
                    P_DATA_2DD = 16'h00CA,
                    P_DOR_2DD  = 16'h00CC,
                    P_STRAP    = 16'h00BE,
                    P_REG144   = 16'h04BE,
                    P_DMA_STAT = 16'h0011,
                    P_DMA_MASK = 16'h0015,
                    P_DMA_MODE = 16'h0017,
                    P_DMA_CLRFF= 16'h0019,
                    P_DMA_MASTER = 16'h001B;


  reg        m_xfer, m_hdrv, m_err;
  reg [15:0] m_ptr;
  reg  [7:0] m_last_r, m_last_c, m_last_n;
  reg [15:0] m_reqs;

  wire [15:0] m_secbytes = (m_last_n[7:4] != 4'd0) ? 16'd32768 : (16'd128 << m_last_n[3:0]);

  assign fdd_present = 4'b0001;
  assign fdd_ready = !m_xfer;
  assign fdd_rdy   = m_xfer;
  assign fdd_err   = m_err;
  assign fdd_hdrv  = m_hdrv;
  assign fdd_dout  = m_xfer ? (m_last_r ^ m_ptr[7:0]) : 8'h00;
  assign fdd_hr    = fdd_idx + 8'd1;
  assign fdd_hn    = 8'd3;
  assign fdd_hs    = 8'd2;

  always @(posedge clk) begin
    if (reset) begin
      m_xfer <= 1'b0; m_hdrv <= 1'b0; m_err <= 1'b0;
      m_ptr <= 16'd0; m_last_r <= 8'h00; m_last_c <= 8'h00; m_last_n <= 8'h00;
      m_reqs <= 16'd0;
    end else begin
      if (fdd_req) begin
        m_err  <= 1'b0;
        m_hdrv <= 1'b0;
        m_reqs <= m_reqs + 16'd1;
        if (fdd_req_hdr) m_hdrv <= 1'b1;
        else begin
          m_xfer   <= 1'b1;
          m_ptr    <= 16'd0;
          m_last_r <= fdd_r;
          m_last_c <= fdd_c;
          m_last_n <= fdd_n;
        end
      end
      if (m_xfer && fdd_adv) begin
        if (m_ptr + 16'd1 >= m_secbytes) m_xfer <= 1'b0;
        m_ptr <= m_ptr + 16'd1;
      end
    end
  end


  reg  [7:0] mem_bytes [0:65535];
  integer    mem_writes = 0;
  reg [31:0] mem_first_addr, mem_last_addr;
  reg  [7:0] mem_first_byte, mem_prev_byte;
  reg  [3:0] mem_bad_be = 4'h0;

  wire [7:0] mem_lane_byte = (dma_mem_addr[1:0] == 2'd0) ? dma_mem_din[7:0]   :
                             (dma_mem_addr[1:0] == 2'd1) ? dma_mem_din[15:8]  :
                             (dma_mem_addr[1:0] == 2'd2) ? dma_mem_din[23:16] :
                                                           dma_mem_din[31:24];

  always @(posedge clk) begin
    dma_mem_ready <= 1'b1;
    if (!reset && dma_mem_req && dma_mem_we) begin
      mem_bytes[dma_mem_addr[15:0]] <= mem_lane_byte;
      if (mem_writes == 0) mem_first_addr <= dma_mem_addr;
      mem_last_addr <= dma_mem_addr;
      mem_first_byte <= (mem_writes == 0) ? mem_lane_byte : mem_first_byte;
      mem_prev_byte  <= mem_lane_byte;
      if (dma_mem_be !== (4'b0001 << dma_mem_addr[1:0])) mem_bad_be <= mem_bad_be | 4'h1;
      mem_writes = mem_writes + 1;
    end
  end

  task automatic clear_mem;
    integer q;
    begin
      for (q = 0; q < 65536; q = q + 1) mem_bytes[q] = 8'h00;
      mem_writes = 0;
      mem_bad_be = 4'h0;
    end
  endtask


  task automatic port_wr(input [15:0] p, input [7:0] d);
    reg [1:0] lane;
    begin
      lane = p[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, p[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, d} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  reg [7:0] rd_val;
  task automatic port_rd(input [15:0] p);
    reg [1:0] lane;
    begin
      lane = p[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, p[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1 rd_val = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask


  localparam integer WAIT_CAP = 20000;
  localparam integer W_IRQ11 = 0, W_IRQ10 = 1, W_DRQ = 2;
  integer cyc;

  task automatic wait_level(input integer which, output integer waited);
    integer reached;
    begin
      waited  = 0;
      reached = 0;
      while (!reached && (waited < WAIT_CAP)) begin
        case (which)
          W_IRQ11: reached = (dut.fdc_irq   === 1'b1);
          W_IRQ10: reached = (dut.fdc_irq10 === 1'b1);
          default: reached = (dut.fdc_drq   === 1'b1);
        endcase
        if (!reached) begin
          @(negedge clk);
          waited = waited + 1;
        end
      end
    end
  endtask

  // uPD71071 bank port: NP2kai `((port >> 1) + 1) & 3` (0x23 is channel 2, 0x25 channel 3).
  task automatic dmac_arm(input [1:0] ch, input [23:0] addr, input [15:0] count);
    begin
      port_wr(P_DMA_MASTER, 8'h00);
      port_wr(16'h0011, 8'h40);   // the BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`)
      port_wr(P_DMA_CLRFF,  8'h00);
      port_wr(16'h0001 + {12'd0, ch, 2'b00}, addr[7:0]);
      port_wr(16'h0001 + {12'd0, ch, 2'b00}, addr[15:8]);
      port_wr(16'h0021 + {13'd0, ((ch - 2'd1) & 2'd3), 1'b0}, addr[23:16]);
      port_wr(16'h0003 + {12'd0, ch, 2'b00}, count[7:0]);
      port_wr(16'h0003 + {12'd0, ch, 2'b00}, count[15:8]);
      port_wr(P_DMA_MODE, {4'b0000, 2'b01, ch});
      port_wr(P_DMA_MASK, {6'b000000, ch});
    end
  endtask

  // NP2kai FDC_ReadData, io/fdc.c:542-553.
  task automatic read_data_cmd(input [15:0] data_port, input [7:0] unit_head,
                               input [7:0] c, input [7:0] h, input [7:0] r,
                               input [7:0] n, input [7:0] eot);
    begin
      port_wr(data_port, 8'h06);
      port_wr(data_port, unit_head);
      port_wr(data_port, c);
      port_wr(data_port, h);
      port_wr(data_port, r);
      port_wr(data_port, n);
      port_wr(data_port, eot);
      port_wr(data_port, 8'h00);
      port_wr(data_port, 8'h00);
    end
  endtask

  // NP2kai fdc_dataread forces R on the terminal count (io/fdc.c:1016-1028).
  task automatic check_result_tc(input [15:0] data_port, input [8*40-1:0] case_name);
    begin
      port_rd(data_port);
      if (rd_val !== 8'h00)
        $fatal(1, "%0s: result ST0 = %02x, expected 00 (unit 0, head 0, success)",
               case_name, rd_val);
      port_rd(data_port);
      port_rd(data_port);
      port_rd(data_port);
      port_rd(data_port);
      port_rd(data_port);
      if (rd_val !== 8'h01)
        $fatal(1, "%0s: result R = %02x, expected 01 (the DMA terminal count forces R=1, NP2kai fdc_dataread :1016-1028)",
               case_name, rd_val);
      port_rd(data_port);
    end
  endtask

// ==== CHECKS ====

  initial begin
    #80_000_000;
    $fatal(1, "TB_PC9821_FDC_2DD_BANK: watchdog timeout (no verdict reached)");
  end

  initial begin
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    clear_mem;

    // NP2kai fdc_reset `fdc.chgreg = 3` (io/fdc.c:1250): the ITF's 0xC8 probes (BANK4 0x66A6/0x66CA/0x66F5) take the 0x90 branch.
    port_rd(P_STRAP);
    // The read: bits 7:2 docs/probes/FDMODE-XE10.TXT `PORT 00BE=FF` - they read 1 (bit 2 is the
    // fixed-mode DIP; NP2kai's fdc_ibe answers 0xF8|chgreg, bit 2 clear - outranked). Bits 1:0 are
    // chgreg, NP2kai's reset value; no capture reads 0x00BE at reset (the DOS-prompt reads are BIOS
    // state: FD before an INT 1Bh SENSE, FF after it, docs/probes/FDMODE-XE10-FDM0.TXT:6, :30).
    if (rd_val !== 8'hFF)
      $fatal(1, "boot_golden_precondition: 0x00BE reads %02x at reset, expected FF = 0xFC|3 (bits 7:2 docs/probes/FDMODE-XE10.TXT PORT 00BE=FF; bits 1:0 chgreg 3 per NP2kai fdc_reset :1250)",
             rd_val);
    port_rd(P_MSR_2HD);
    if (rd_val !== 8'h80)
      $fatal(1, "boot_golden_precondition: 0x90 reads %02x at reset, expected 80 (RQM, idle)",
             rd_val);
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'hFF)
      $fatal(1, "boot_golden_precondition: 0xC8 reads %02x at reset, expected FF - the 2DD window must be gated out with chgreg=3, or the boot path moves",
             rd_val);


    port_wr(P_STRAP, 8'h02);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFE)
      $fatal(1, "strap_readback: after `out 0x00BE,0x02` the read gives %02x, expected FE = 0xFC|2 (bits 1:0 as written, NP2kai fdc_ibe; bits 7:2 one, docs/probes/FDMODE-XE10.TXT)",
             rd_val);
    if (dut.fdc_strap_2hd !== 1'b0)
      $fatal(1, "strap_readback: the exported strap is %b after 0x00BE <- 0x02, expected 0", dut.fdc_strap_2hd);

    // NP2kai fdc_i90 returns fdc.status; the handler table is bound at 0x0090 and 0x00C8 with mask 0x00f9.
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'h80)
      $fatal(1, "msr_2dd_window: with the strap at 0x02, 0xC8 reads %02x, expected the controller's own idle MSR 0x80 (NP2kai fdc_i90 :1123-1132)",
             rd_val);

    // RECALIBRATE through the 2DD window: CB alone after the last parameter, as the Xe10 shows it at its 2HD window
    // (docs/probes/XE10FD-XE10-F2A.TXT `MSRRCL da=90 msr0=10`).
    port_wr(P_DATA_2DD, 8'h07);
    port_wr(P_DATA_2DD, 8'h00);
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'h10)
      $fatal(1, "command_2dd_window: MSR after RECALIBRATE on 0xCA reads %02x, expected CB alone (10)",
             rd_val);
    wait_level(W_IRQ10, cyc);
    if (cyc >= WAIT_CAP)
      $fatal(1, "command_2dd_window: the 2DD-window RECALIBRATE never completed (no IRQ10 within %0d cycles)", WAIT_CAP);

    // NP2kai fdc_intwait `if (fdc.chgreg & 1) pic_setirq(0x0b) else pic_setirq(0x0a)` (io/fdc.c:43-56).
    if (fdc_irq !== 1'b0)
      $fatal(1, "irq_dest_2dd: fdc_irq (IRQ11) is high with the strap selecting the 2DD window - the mux is not applied");
    if (fdc_irq10 !== 1'b1)
      $fatal(1, "irq_dest_2dd: fdc_irq10 (IRQ10) is low with the strap selecting the 2DD window");
    // ST0 after RECALIBRATE of a ready drive: NP2kai FDC_Recalibrate int_stat = us | SE = 0x20 (io/fdc.c:600-644); no-medium drives answer SE|NR = 0x28 and SE|IC0|NR = 0x68 (tb_pc9821_fdc_conform).
    port_wr(P_DATA_2DD, 8'h08);
    port_rd(P_DATA_2DD);
    if (rd_val !== 8'h20)
      $fatal(1, "irq_dest_2dd: SENSE INTERRUPT STATUS on 0xCA answered ST0 %02x, expected 20 (SE|us, RECALIBRATE on a ready drive)", rd_val);
    port_rd(P_DATA_2DD);
    @(negedge clk); @(negedge clk);
    if (fdc_irq10 !== 1'b0)
      $fatal(1, "irq_dest_2dd: IRQ10 stayed high after SENSE INTERRUPT STATUS drained the completion");


    port_wr(P_STRAP, 8'h03);
    port_wr(P_DATA_2HD, 8'h07);
    port_wr(P_DATA_2HD, 8'h00);
    wait_level(W_IRQ11, cyc);
    if (cyc >= WAIT_CAP)
      $fatal(1, "irq_dest_2hd: the 2HD-window RECALIBRATE never completed (no IRQ11 within %0d cycles)", WAIT_CAP);
    if (fdc_irq10 !== 1'b0)
      $fatal(1, "irq_dest_2hd: IRQ10 is high with the strap back at 0x03 - the strap does not select the interrupt");
    port_wr(P_DATA_2HD, 8'h08);
    port_rd(P_DATA_2HD);
    if (rd_val !== 8'h20)
      $fatal(1, "irq_dest_2hd: SENSE INTERRUPT STATUS on 0x92 answered ST0 %02x, expected 20 (SE|us, ready-drive RECALIBRATE)", rd_val);
    port_rd(P_DATA_2HD);
    @(negedge clk); @(negedge clk);


    port_wr(P_STRAP, 8'h02);
    clear_mem;
    dmac_arm(2'd3, 24'h002000, 16'd127);
    read_data_cmd(P_DATA_2DD, 8'h00, 8'h00, 8'h00, 8'h01, 8'h00, 8'h01);
    wait_level(W_IRQ10, cyc);
    if (cyc >= WAIT_CAP)
      $fatal(1, "dma_ch3_2dd: the 2DD-window READ DATA never completed within %0d cycles (DRQ on channel 3 never moved a byte?)", WAIT_CAP);

    repeat (16) @(negedge clk);
    if (mem_writes != 128)
      $fatal(1, "dma_ch3_2dd: %0d bytes reached memory, expected 128 (one 128<<0 byte sector)", mem_writes);
    if (mem_bytes[16'h2000] !== 8'h01 || mem_bytes[16'h2001] !== 8'h00)
      $fatal(1, "dma_ch3_2dd: the sector's first bytes are %02x %02x, expected 01 00 (media byte = R^k with R=1)",
             mem_bytes[16'h2000], mem_bytes[16'h2001]);
    if (mem_bytes[16'h207F] !== 8'h7E)
      $fatal(1, "dma_ch3_2dd: the sector's last byte is %02x, expected 7E (R^127)", mem_bytes[16'h207F]);
    if (mem_bad_be != 4'h0)
      $fatal(1, "dma_ch3_2dd: mem_be disagreed with the address's lane on at least one byte");
    port_rd(P_DMA_STAT);
    if (rd_val !== 8'h08)
      $fatal(1, "dma_ch3_2dd: the DMA status port reads %02x, expected 08 - channel 3's terminal count (bit 2 = ch2, bit 3 = ch3). The sector moved on the WRONG channel",
             rd_val);
    check_result_tc(P_DATA_2DD, "dma_ch3_2dd");


    port_wr(P_STRAP, 8'h03);
    clear_mem;
    dmac_arm(2'd2, 24'h003000, 16'd127);
    read_data_cmd(P_DATA_2HD, 8'h00, 8'h00, 8'h00, 8'h01, 8'h00, 8'h01);
    wait_level(W_IRQ11, cyc);
    if (cyc >= WAIT_CAP)
      $fatal(1, "dma_ch2_2hd: the 2HD-window READ DATA never completed within %0d cycles", WAIT_CAP);

    repeat (16) @(negedge clk);
    if (mem_writes != 128)
      $fatal(1, "dma_ch2_2hd: %0d bytes reached memory, expected 128", mem_writes);
    if (mem_bytes[16'h3000] !== 8'h01 || mem_bytes[16'h307F] !== 8'h7E)
      $fatal(1, "dma_ch2_2hd: the sector bytes are %02x..%02x, expected 01..7E",
             mem_bytes[16'h3000], mem_bytes[16'h307F]);
    port_rd(P_DMA_STAT);
    if (rd_val !== 8'h04)
      $fatal(1, "dma_ch2_2hd: the DMA status port reads %02x, expected 04 - channel 2's terminal count", rd_val);
    check_result_tc(P_DATA_2HD, "dma_ch2_2hd");


    port_wr(P_STRAP, 8'h02);
    clear_mem;
    dmac_arm(2'd2, 24'h004000, 16'd127);
    read_data_cmd(P_DATA_2DD, 8'h00, 8'h00, 8'h00, 8'h01, 8'h00, 8'h01);
    wait_level(W_DRQ, cyc);
    if (cyc >= WAIT_CAP)
      $fatal(1, "dma_chann_qualifier: the FDC never raised DRQ at all");
    repeat (2000) @(negedge clk);
    if (mem_writes != 0)
      $fatal(1, "dma_chann_qualifier: %0d bytes moved over channel 2 while the strap selects channel 3 - the strobe is not qualified by the channel",
             mem_writes);
    if (dut.fdc_drq_ch2 !== 1'b0)
      $fatal(1, "dma_chann_qualifier: the controller's channel-2 DRQ is high with the strap selecting the 2DD window");
    if (dut.fdc_drq_ch3 !== dut.fdc_drq)
      $fatal(1, "dma_chann_qualifier: the controller's channel-3 DRQ does not follow its own DRQ");

    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // Reads: docs/probes/FDMODE-XE10-FDMF0.TXT, -FDMF1.TXT (0x90=FF, 0x94=FF beside 0xC8=80 at strap 0) and -FDMF3.TXT (0xC8=FF, 0xCC=FF at strap 1). NP2kai gates `((port >> 4) ^ fdc.chgreg) & 1` (io/fdc.c:1128/1138/1156) and drops writes (:1063/:1084); no capture writes the dead window. qemu-pc98 and MAME alias (hw/block/pc98-fdc.c:2808-2818, pc9801.cpp:567-569).
    port_wr(P_STRAP, 8'h02);
    port_rd(P_MSR_2HD);
    if (rd_val !== 8'hFF)
      $fatal(1, "hd_window_dead_under_2dd_strap (NP2KAI; qemu/MAME alias): with the strap at 0x02, 0x90 reads %02x, expected FF",
             rd_val);

    port_wr(P_DATA_2HD, 8'h07);
    port_wr(P_DATA_2HD, 8'h01);
    repeat (2000) @(negedge clk);
    if (fdc_irq10 !== 1'b0 || fdc_irq !== 1'b0)
      $fatal(1, "hd_window_dead_under_2dd_strap (NP2KAI; qemu/MAME alias): a command written to 0x92 with the strap at 0x02 reached the controller (an IRQ appeared)");
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'h80)
      $fatal(1, "hd_window_dead_under_2dd_strap (NP2KAI; qemu/MAME alias): the controller's MSR at 0xC8 is %02x after a write to the dead 0x92 window, expected the idle 0x80",
             rd_val);

    port_wr(P_STRAP, 8'h03);
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'hFF)
      $fatal(1, "hd_window_dead_under_2dd_strap (NP2KAI; qemu/MAME alias): with the strap at 0x03, 0xC8 reads %02x, expected FF", rd_val);

    // docs/probes/FDMODE-XE10.TXT `PORT 0094=44` (1M); FDMODE-XE10-FDMF0/FDMF1.TXT `PORT 00CC=64` (640K). undoc98 io_fdd.txt: bit 5 DMACH fixed 1 in 640K mode, bits 3:2 TYP = 01, bit 4 the drive's RDY. NP2kai fdc_i94 sets bit 4 at 0xCC (0x74, io/fdc.c:1152-1179); MAME ORs a live ready (pc9801.cpp:580).
    port_rd(P_DOR_2HD);
    if (rd_val !== 8'h44)
      $fatal(1, "control_port_byte_2dd (FDMODE-XE10: 0x94=44 in 1M mode, 0xCC=64 in 640K mode): 0x94 reads %02x, expected the machine's 44",
             rd_val);
    port_wr(P_STRAP, 8'h02);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h64)
      $fatal(1, "control_port_byte_2dd (FDMODE-XE10: 0x94=44 in 1M mode, 0xCC=64 in 640K mode): 0xCC reads %02x, expected the machine's 64 (0x40 | DMACH 0x20 | TYP 0x04, RDY 0)",
             rd_val);
    port_wr(P_STRAP, 8'h00);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h64)
      $fatal(1, "control_port_byte_2dd (FDMODE-XE10: 0x94=44 in 1M mode, 0xCC=64 in 640K mode): with the strap at 0x00 0xCC reads %02x, expected 64",
             rd_val);
    // 0x04BE bit 4 (undoc98 io_fdd.txt) reads 0 in 640KB mode: EE with 00BE bits 1:0 = 00 (FDMF0 F4, FDMF1 F0), FE with 11 (FDMODE-XE10.TXT FF, FDMF3 FB) and 01 (FDM0 FD); NP2kai fdc_i4be is the constant FE.
    port_wr(P_STRAP, 8'h00);
    port_rd(P_REG144);
    if (rd_val !== 8'hEE)
      $fatal(1, "reg144_640k (FDMODE-XE10-FDMF0/FDMF1: 04BE=EE at strap 0, FE at strap 1): with 0xBE bits 1:0 = 00 0x04BE reads %02x, expected EE", rd_val);
    port_wr(P_STRAP, 8'h02);
    port_rd(P_REG144);
    if (rd_val !== 8'hEE)
      $fatal(1, "reg144_640k (FDMODE-XE10-FDMF0/FDMF1: 04BE=EE at strap 0, FE at strap 1): with 0xBE bits 1:0 = 10 0x04BE reads %02x, expected EE", rd_val);
    port_wr(P_STRAP, 8'h01);
    port_rd(P_REG144);
    if (rd_val !== 8'hFE)
      $fatal(1, "reg144_640k (FDMODE-XE10-FDMF0/FDMF1: 04BE=EE at strap 0, FE at strap 1): with 0xBE bits 1:0 = 01 (FDM0) 0x04BE reads %02x, expected FE", rd_val);
    port_wr(P_STRAP, 8'h03);
    port_rd(P_REG144);
    if (rd_val !== 8'hFE)
      $fatal(1, "reg144_640k (FDMODE-XE10-FDMF0/FDMF1: 04BE=EE at strap 0, FE at strap 1): with 0xBE bits 1:0 = 11 0x04BE reads %02x, expected FE", rd_val);
    port_wr(P_STRAP, 8'h02);

    // 0xCC bit 4 is the selected drive's RDY (undoc98 io_fdd.txt), read after SENSE DRIVE STATUS (BANK7@0x7E67-0x7E7E); a clear bit answers AH=60h (BANK7@0x7525-0x7535). One uPD765A poll later (1.024 ms) it reads the capture's 0.
    port_wr(P_DATA_2DD, 8'h04);
    port_wr(P_DATA_2DD, 8'h00);
    port_rd(P_DATA_2DD);
    if ((rd_val & 8'h20) !== 8'h20)
      $fatal(1, "selected_rdy (undoc98 io_fdd.txt bit 4 RDY; BANK7@0x7E67-0x7E7E): ST3 of unit 0 reads %02x, expected RDY 0x20 set", rd_val);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h74)
      $fatal(1, "selected_rdy (undoc98 io_fdd.txt bit 4 RDY; BANK7@0x7E67-0x7E7E): 0xCC reads %02x straight after SENSE DRIVE STATUS of unit 0 with media, expected 74 (RDY set) - with it clear the BIOS answers a 640K read AH=60h at Floppy mode Auto",
             rd_val);
    repeat (110000) @(negedge clk);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h64)
      $fatal(1, "selected_rdy (FDMODE-XE10-FDMF0/FDMF1 PORT 00CC=64): 0xCC reads %02x one drive poll after the command, expected the captured 64",
             rd_val);
    port_wr(P_DATA_2DD, 8'h04);
    port_wr(P_DATA_2DD, 8'h01);
    port_rd(P_DATA_2DD);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h64)
      $fatal(1, "selected_rdy (undoc98 io_fdd.txt bit 4 RDY): 0xCC reads %02x after SENSE DRIVE STATUS of the EMPTY unit 1, expected 64 - the pin is the selected drive's", rd_val);
    port_wr(P_DATA_2DD, 8'h04);
    port_wr(P_DATA_2DD, 8'h00);
    port_rd(P_DATA_2DD);
    port_wr(P_DOR_2DD, 8'h80);
    port_rd(P_DOR_2DD);
    if (rd_val !== 8'h64)
      $fatal(1, "selected_rdy (uPD765A RESET): 0xCC reads %02x after a controller reset following SENSE DRIVE STATUS of unit 0, expected 64", rd_val);
    port_wr(P_DOR_2DD, 8'h08);
    port_rd(P_DOR_2HD);
    if (rd_val !== 8'hFF)
      $fatal(1, "selected_rdy: 0x94 reads %02x with the strap at 0x02, expected the dead window's FF", rd_val);


    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFF)
      $fatal(1, "boot_golden_precondition: 0x00BE reads %02x after a reset, expected FF (docs/probes/FDMODE-XE10.TXT)", rd_val);
    port_rd(P_MSR_2DD);
    if (rd_val !== 8'hFF)
      $fatal(1, "boot_golden_precondition: 0xC8 reads %02x after a reset, expected FF", rd_val);

    // MAME pc9801.cpp fdc_mode_r `(m_dsw3->read() & 3) << 2`; 1M reads FF (docs/probes/FDMODE-XE10.TXT), Auto (1M) FB (FDMODE-XE10-FDMF3.TXT; NP2kai fdc_ibe `(fdc.chgreg & 3) | 8 | 0xf0`).
    floppy_mode = 2'd0;
    repeat (4) @(negedge clk);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFF)
      $fatal(1, "fdd_mode_switch: 0x00BE reads %02x after Floppy mode moved to Auto (1M) WITHOUT a reset, expected FF (sampled at reset only)", rd_val);
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (40) @(negedge clk);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFB)
      $fatal(1, "fdd_mode_switch: 0x00BE reads %02x at Auto (1M) after a reset, expected FB (docs/probes/FDMODE-XE10-FDMF3.TXT)", rd_val);
    // 0x00BF is not the register's second door on a read: the Xe10 reads FF there while 0x00BE
    // reads FB / F0 / F4 (docs/probes/FDMODE-XE10-FDMF3/FDMF1/FDMF0.TXT `PORT 00BF=FF`).
    port_rd(16'h00BF);
    if (rd_val !== 8'hFF)
      $fatal(1, "fdd_mode_switch: 0x00BF reads %02x at Auto (1M), expected FF (docs/probes/FDMODE-XE10-FDMF3.TXT)", rd_val);
    port_wr(P_STRAP, 8'h02);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFA)
      $fatal(1, "fdd_mode_switch: 0x00BE reads %02x at Auto (1M) after `out 0x00BE,0x02`, expected FA", rd_val);
    floppy_mode = 2'd1;
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (40) @(negedge clk);
    port_rd(P_STRAP);
    if (rd_val !== 8'hFF)
      $fatal(1, "fdd_mode_switch: 0x00BE reads %02x back at 1M after a reset, expected FF", rd_val);

// ==== VERDICT ====
    $display("TB_PC9821_FDC_2DD_BANK: PASS");
    $finish;
  end
endmodule
