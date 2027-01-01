`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// IRQ9 is WITHDRAWN when the 0x064E status read lowers the IDE line and IRQ1 likewise on the keyboard line's falling edge (the machine measured post-ack IRR bit clear on both, docs/probes/IRQWD.TXT), IRQ15 (the calendar) is withdrawn while masked when its line falls - at a tick's short low pulse, latched again at the pulse's end, and not at a 0x128 read (docs/probes/KIT2-XE10-AUDIT2.TXT CALIRR) nor at a rate-off write, which leaves the line high (docs/probes/KIT14-XE10-CALC.TXT, cfg=82 l0=1), so the unmask then delivers the request once - and delivers one INT 17h per tick with 0x128 never read (docs/probes/XE10T-XE10-AUDIT.TXT, the CAL and CASC rows); the unmask after a withdrawn poll delivers nothing and after a surviving one exactly one INT/INTA. FAIL-FIRST: the old pure edge latch delivered a phantom IRQ9 here. The same read withdraws an UNMASKED IRQ9 the CPU has not taken (IRQWD's IRQ9 row ran with the slave IMR at FD), so STI then delivers nothing; FAIL-FIRST, the slave held it. IRQ1 is ALSO withdrawn while UNMASKED when the 0x41 read lowers the line, so a byte the guest polled while the request was latched is not dispatched a second time (the guest would read the stale data register and queue a duplicate key); the positive control still delivers it once while the line is high at the acknowledge. IRQ11 (the 1 MB FDC, the real pc9821_fdc) is WITHDRAWN while masked when its line falls: the real Xe10's XE10T /FDC run (IR11 masked throughout; RECALIBRATE, SEEKs and SENSE INTERRUPT STATUS, READ ID, READ DATA, a final SENSE INTERRUPT STATUS drain) takes NO interrupt when the slave IMR is restored (docs/probes/XE10T-XE10-FDC.TXT `I FDC irq11_taken=0`), so a RECALIBRATE completion drained by SENSE INTERRUPT STATUS while masked delivers nothing at the unmask, while one left pending delivers exactly one INT 13h. FAIL-FIRST: the pure edge latch held the drained completion and delivered a phantom INT 13h (the core's own capture read irq11_taken=1). And the cascade follows the Xe10's XE10T /AUDIT CASC rows: the master's IR7 is withdrawn when the slave's request goes away (IRQ12 masked at the slave, or its line lowered with IRQ12 open, which withdraws the slave's own unmasked IRQ12 request too), and STI then delivers nothing; FAIL-FIRST, the master held IR7 and delivered a spurious interrupt. And the master's IR6 (INT2, the MPU-PC98's line) is withdrawn while masked when its line falls, as the Xe10 with an MPU-PC98 shows (docs/probes/MPUTEST-XE10.TXT `IRQ imr=757D before=1001 pend=9841 after=9801`: the masked IR6 set by the card's ACK clears when the ACK is read), so the unmask delivers nothing while an unread request delivers one INT 0Eh; FAIL-FIRST, the master held the latch and delivered it.

module tb_pc9821_irq_withdraw;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;

  reg io_wr = 0, io_rd = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] ata_dout, irq_dout;
  reg master_cs = 0, slave_cs = 0;

  wire ata_irq;
  wire block_read, block_write;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0;
  reg block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire [7:0] ata_dbg_state;
  wire [31:0] ata_dbg_cmd, ata_dbg_lba;
  wire [15:0] ata_dbg_sec;

  reg cmd_we = 0, mode_we = 0, tick_we = 0, tick_rd = 0;
  reg [7:0] cmd_din = 0, mode_din = 0, tick_din = 0;
  wire [7:0] mode_dout, tick_dout;
  wire cal_cdat, cal_irq;

  reg keyboard_irq = 0;

  wire cpu_intr;
  reg cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire cpu_inta_ready;
  wire pit_out0, pit_out1, pit_out2;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr;

  integer intr_pulses = 0;
  integer inta_count = 0;
  reg [7:0] inta_vector = 0;
  reg intr_seen = 0;

  // ==== DUT ====
  // Withdraw per docs/probes/IRQWD.TXT; IRQ15 and IRQ12 per docs/probes/XE10T-XE10-AUDIT.TXT sections C, D, H, I.
  wire fdc_irq;
  reg opna_irq = 0;
  reg mpu_irq = 0;
  wire [7:0] slave_irq    = {cal_irq,    2'b00, opna_irq, fdc_irq, 1'b0, ata_irq,    1'b0};

  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) irqblk (
      .clk(clk), .reset_n(rst_n), .cpu_reset_n(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(irq_dout),
      .master_cs(master_cs), .slave_cs(slave_cs), .pit_cs(1'b0),
      .keyboard_irq(keyboard_irq), .vsync_irq(1'b0), .master_aux_irq({mpu_irq, 3'b000}),
      .slave_irq(slave_irq),
      .cpu_intr(cpu_intr), .cpu_inta(cpu_inta),
      .cpu_inta_din(cpu_inta_din), .cpu_inta_ready(cpu_inta_ready),
      .pit_out0(pit_out0), .pit_out1(pit_out1), .pit_out2(pit_out2),
      .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr)
  );

  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata ata (

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(ata_dout),
      .mounted(1'b1), .readonly(1'b0), .capacity(32'd100000),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(ata_irq),
      .dbg_state(ata_dbg_state), .dbg_cmd(ata_dbg_cmd),
      .dbg_lba(ata_dbg_lba), .dbg_sec(ata_dbg_sec)
  );

  pc9821_calendar #(.SYS_CLOCK_HZ(1600))  // time-scaled instance
      cal (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_rd(tick_rd), .tick_din(tick_din),
      .tick_dout(tick_dout), .cdat(cal_cdat),
      .irq(cal_irq)
  );

  wire       fdc_cs = (io_addr == 16'h0090) || (io_addr == 16'h0092) || (io_addr == 16'h0094);
  wire [2:0] fdc_a  = (io_addr == 16'h0090) ? 3'd0 : (io_addr == 16'h0092) ? 3'd1 : 3'd2;
  wire [7:0] fdc_dout;
  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) fdc (
      .clk(clk), .reset(!rst_n),
      .cs(fdc_cs), .addr(fdc_a), .wr(io_wr), .rd(io_rd), .din(io_din), .dout(fdc_dout),
      .irq(fdc_irq), .win_2dd(1'b0), .strap_2hd(),
      .media_present(4'b0000), .writeprotect(4'b0000), .media_chg(4'b0000),
      .frame_tick(1'b0),
      .media_req(), .media_req_hdr(), .media_unit(), .media_c(), .media_h(), .media_tc(),
      .media_hd(), .media_mf(), .media_2hd(), .media_rpm(), .media_r(), .media_n(),
      .media_idx(), .media_wr(), .media_din(), .media_abort(),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(1'b0), .media_err(1'b0),
      .media_dout(8'h00), .media_hr(8'h00), .media_hn(8'h00), .media_hs(8'h00),
      .media_adv(),
      .dma_drq(), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0), .dma_dout(),
      .dma_we(1'b0), .dma_din(8'h00),
      .dbg_state(), .dbg_cmd(), .dbg_result(), .dbg_chrn()
  );

  integer errors = 0;
  // ==== STIMULUS ====

  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic set_selects(input [15:0] portnum);
    begin
      master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
    end
  endtask

  task automatic write_port(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum;
      set_selects(portnum);
      io_din = data;
      io_wr = 1;
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task automatic read_port(input [15:0] portnum);
    begin
      @(negedge clk);
      io_addr = portnum;
      set_selects(portnum);
      io_rd = 1;
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  task automatic read_slave_irr(output [7:0] irr_val);
    begin
      write_port(16'h0008, 8'h0A); // OCW3: read IRR
      @(negedge clk);
      io_addr = 16'h0008;
      set_selects(16'h0008);
      io_rd = 1;
      #1 irr_val = irq_dout;
      @(negedge clk);
      io_rd = 0;
      master_cs = 0;
      slave_cs  = 0;
    end
  endtask

  task automatic write_tick(input [7:0] data);
    begin
      @(negedge clk);
      tick_din = data;
      tick_we = 1;
      @(negedge clk);
      tick_we = 0;
    end
  endtask

  task automatic read_tick;
    begin
      @(negedge clk);
      tick_rd = 1;
      @(negedge clk);
      tick_rd = 0;
    end
  endtask

  task automatic init_pic(
      input [15:0] command_port, input [15:0] data_port,
      input [7:0] vector, input [7:0] icw3, input [7:0] icw4,
      input [7:0] mask);
    begin
      write_port(command_port, 8'h11);
      write_port(data_port, vector);
      write_port(data_port, icw3);
      write_port(data_port, icw4);
      write_port(data_port, mask);
    end
  endtask

  task automatic eoi_both;
    begin
      write_port(16'h0008, 8'h20);
      write_port(16'h0000, 8'h20);
    end
  endtask

  task automatic ata_raise_via_abort;
    begin
      write_port(16'h0432, 8'h00);
      write_port(16'h064C, 8'h4F);
      write_port(16'h0644, 8'hFF);
      write_port(16'h0646, 8'hFF);
      write_port(16'h0648, 8'hFF);
      write_port(16'h064A, 8'hFF);
      write_port(16'h064E, 8'h20);
      repeat (4) @(posedge clk);
    end
  endtask

  reg intr_prev = 0;
  reg inta_busy = 0;
  reg ack_enable = 1;
  always @(negedge clk) begin
    if (!rst_n) begin
      intr_prev = 0;
    end else begin
      if (cpu_intr && !intr_prev) intr_pulses = intr_pulses + 1;
      intr_prev = cpu_intr;
      if (cpu_intr) intr_seen = 1;
      if (cpu_intr && !inta_busy && ack_enable) begin
        inta_busy = 1;
        cpu_inta = 1;
        @(negedge clk);
        while (!cpu_inta_ready) @(negedge clk);
        cpu_inta = 0;
        @(negedge clk);
        cpu_inta = 1;
        @(negedge clk);
        while (!cpu_inta_ready) @(negedge clk);
        inta_vector = cpu_inta_din[7:0];
        inta_count = inta_count + 1;
        cpu_inta = 0;
        @(negedge clk);
        inta_busy = 0;
      end
    end
  end

  task automatic open_window;
    begin
      @(negedge clk);
      intr_seen = 0;
    end
  endtask

  integer base_count;
  integer k, w;
  reg [7:0] s_irr;
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    // ICW4 values: BANK4@0x4BB1-0x4BC3.
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7F);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFF);
    write_tick(8'h02);
    repeat (4) @(posedge clk);

    write_port(16'h000A, 8'h82);
    ata_raise_via_abort;
    if (!ata_irq) fail("the abort did not raise the IDE request level");
    repeat (4) @(posedge clk);
    read_port(16'h064E);
    repeat (4) @(posedge clk);
    if (ata_irq) fail("the 0x064E read did not lower the IDE request level");
    base_count = inta_count;
    open_window;
    write_port(16'h000A, 8'h80);
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("the 0x064E read did NOT withdraw IRQ9: the machine withdraws it (IRQWD), so the unmask must deliver nothing");
    eoi_both;

    base_count = inta_count;
    open_window;
    ata_raise_via_abort;
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("an unacked IRQ9 request did not deliver exactly one interrupt");
    else if (inta_vector !== 8'h11)
      fail("IRQ9 vector not 0x11 (slave base 0x10 + 1)");
    eoi_both;
    read_port(16'h064E);

    // IRQ9 open at the slave (IMR FD), the CPU not taking it: docs/probes/IRQWD.TXT `IRQ9 ... latch_irr=12 postack_irr=10`.
    ack_enable = 0;
    write_port(16'h000A, 8'hFD);
    ata_raise_via_abort;
    repeat (8) @(posedge clk);
    read_slave_irr(s_irr);
    if (!s_irr[1]) fail("the open IRQ9 request did not latch (latch_irr 12)");
    read_port(16'h064E);
    repeat (8) @(posedge clk);
    read_slave_irr(s_irr);
    if (s_irr[1]) fail("the slave held the unmasked IRQ9 request after the 0x064E read (the Xe10 postack_irr=10)");
    if (dbg_irr[7]) fail("the master held IR7 after the 0x064E read withdrew IRQ9");
    base_count = inta_count;
    open_window;
    ack_enable = 1;
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("an IRQ9 request withdrawn while unmasked delivered an interrupt");

    // docs/probes/XE10T-XE10-AUDIT.TXT CASC_CTL `s_irr=90 ... s_irr1=00`; docs/probes/KIT2-XE10-AUDIT2.TXT:27-41 `cfg=81 mode=R ... ones=97790`.
    write_port(16'h000A, 8'h82);
    write_tick(8'h83);
    while (cal_irq) @(posedge clk);
    repeat (2) @(posedge clk);
    while (!cal_irq) @(posedge clk);
    repeat (4) @(posedge clk);
    read_slave_irr(s_irr);
    if (!s_irr[7]) fail("the masked calendar tick did not latch in the slave IRR");
    read_tick;
    repeat (4) @(posedge clk);
    if (!cal_irq) fail("the 0x128 read lowered the calendar line (the Xe10's stays high)");
    read_slave_irr(s_irr);
    if (!s_irr[7])
      fail("the 0x128 read withdrew the masked IRQ15 request (the Xe10's IRR stays set)");
    while (cal_irq) @(posedge clk);
    repeat (2) @(posedge clk);
    while (!cal_irq) @(posedge clk);
    repeat (4) @(posedge clk);
    read_slave_irr(s_irr);
    if (!s_irr[7])
      fail("the masked IRQ15 request was not latched again at the next pulse's end");
    // docs/probes/KIT14-XE10-CALC.TXT:39 `X CALC C cfg=82 d=0 to=1 l0=1 nr=0 nf=0 e= w2f=0`
    write_tick(8'h82);
    repeat (4) @(posedge clk);
    read_slave_irr(s_irr);
    if (!cal_irq || !s_irr[7])
      fail("the rate-off write lowered the calendar line or withdrew the masked IRQ15 request");
    base_count = inta_count;
    open_window;
    write_port(16'h000A, 8'h02);
    repeat (200) @(posedge clk);
    if (inta_count != base_count + 1)
      fail("the IRQ15 request kept through the rate-off write did not deliver once at the unmask");
    eoi_both;
    write_port(16'h000A, 8'h82);

    // docs/probes/XE10T-XE10-AUDIT.TXT `X AUDIT CAL cfg=81 mode=N n=16`, `cfg=83 mode=N n=8`.
    write_port(16'h000A, 8'h02);
    base_count = inta_count;
    write_tick(8'h83);
    for (k = 1; k <= 4; k = k + 1) begin
      for (w = 0; (w < 400) && (inta_count < base_count + k); w = w + 1) @(posedge clk);
      if (inta_count != base_count + k)
        fail("a calendar tick delivered no INT 17h with 0x128 unread (one per tick on the Xe10)");
      else if (inta_vector !== 8'h17)
        fail("IRQ15 vector not 0x17 (slave base 0x10 + 7)");
      eoi_both;
    end
    write_tick(8'h82);
    write_port(16'h000A, 8'h82);

    write_port(16'h0002, 8'h7F);
    keyboard_irq = 1'b1;
    repeat (4) @(posedge clk);
    keyboard_irq = 1'b0;
    repeat (4) @(posedge clk);
    base_count = inta_count;
    open_window;
    write_port(16'h0002, 8'h7D);
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("the falling edge did NOT withdraw the masked IRQ1 request (the machine withdraws it)");
    write_port(16'h0002, 8'h7F);
    keyboard_irq = 1'b1;
    base_count = inta_count;
    open_window;
    write_port(16'h0002, 8'h7D);
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("an unacked IRQ1 request did not deliver exactly one interrupt");
    else if (inta_vector !== 8'h09)
      fail("IRQ1 vector not 0x09 (master base 0x08 + 1)");
    keyboard_irq = 1'b0;
    write_port(16'h0002, 8'h7F);
    eoi_both;

    write_port(16'h0002, 8'h7D);
    ack_enable = 0;
    keyboard_irq = 1'b1;
    repeat (8) @(posedge clk);
    if (!dbg_irr[1]) fail("the unmasked IRQ1 raise did not latch in the IRR");
    keyboard_irq = 1'b0;
    repeat (8) @(posedge clk);
    base_count = inta_count;
    open_window;
    ack_enable = 1;
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("an UNMASKED IRQ1 whose acking 0x41 read lowered the line still delivered: the consumed byte is dispatched again");
    base_count = inta_count;
    open_window;
    keyboard_irq = 1'b1;
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("an unacked unmasked IRQ1 did not deliver exactly one interrupt");
    else if (inta_vector !== 8'h09)
      fail("IRQ1 vector not 0x09 (master base 0x08 + 1)");
    keyboard_irq = 1'b0;
    write_port(16'h0002, 8'h7F);
    eoi_both;

    // docs/probes/XE10T-XE10-FDC.TXT `I FDC irq11_taken=0`; sequence: tools/hwprobe/xe10t/sec_storage.inc sec_fdc .. fdc_exit.
    write_port(16'h000A, 8'h8A);
    write_port(16'h0092, 8'h07);
    write_port(16'h0092, 8'h00);
    while (!fdc_irq) @(posedge clk);
    repeat (4) @(posedge clk);
    read_slave_irr(s_irr);
    if (!s_irr[3])
      fail("the masked FDC completion did not latch in the slave IRR");
    write_port(16'h0092, 8'h08);
    read_port(16'h0092);
    read_port(16'h0092);
    repeat (4) @(posedge clk);
    if (fdc_irq) fail("SENSE INTERRUPT STATUS did not lower the FDC request line");
    base_count = inta_count;
    open_window;
    write_port(16'h000A, 8'h82);
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("a drained, masked IRQ11 delivered at the unmask: the machine takes none (XE10T-XE10-FDC irq11_taken=0)");
    eoi_both;
    write_port(16'h000A, 8'h8A);
    write_port(16'h0092, 8'h07);
    write_port(16'h0092, 8'h00);
    while (!fdc_irq) @(posedge clk);
    repeat (4) @(posedge clk);
    base_count = inta_count;
    open_window;
    write_port(16'h000A, 8'h82);
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("a pending FDC completion did not deliver exactly one interrupt at the unmask");
    else if (inta_vector !== 8'h13)
      fail("IRQ11 vector not 0x13 (slave base 0x10 + 3)");
    eoi_both;
    write_port(16'h0092, 8'h08);
    read_port(16'h0092);
    read_port(16'h0092);

    // docs/probes/XE10T-XE10-AUDIT.TXT CASC: `m_on=80`, `m_off=00 m_off2=00`, `n17=0 n0f=0`, control `n14=1`; core rc6: docs/probes/core/XE10T-CORE-rc6-s3-AUDIT2.TXT `m_off=81`.
    write_port(16'h0002, 8'h7F);
    write_port(16'h000A, 8'hFF);
    ack_enable = 0;
    write_port(16'h000A, 8'hEF);
    opna_irq = 1'b1;
    repeat (8) @(posedge clk);
    if (!dbg_irr[7]) fail("the slave's IRQ12 request did not reach the master's IR7 (m_on=80)");
    write_port(16'h000A, 8'hFF);
    repeat (8) @(posedge clk);
    if (dbg_irr[7]) fail("the master held IR7 after the slave's request went away (the Xe10 m_off=00)");
    base_count = inta_count;
    open_window;
    ack_enable = 1;
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("a withdrawn cascade request delivered an interrupt (the Xe10 n17=0 n0f=0)");
    base_count = inta_count;
    open_window;
    write_port(16'h000A, 8'hEF);
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("the re-opened IRQ12 request did not deliver exactly one interrupt (the Xe10 n14=1)");
    else if (inta_vector !== 8'h14)
      fail("IRQ12 vector not 0x14 (slave base 0x10 + 4)");
    opna_irq = 1'b0;
    eoi_both;
    write_port(16'h000A, 8'hFF);

    ack_enable = 0;
    write_port(16'h000A, 8'hEF);
    opna_irq = 1'b1;
    repeat (8) @(posedge clk);
    read_slave_irr(s_irr);
    if (!s_irr[4] || !dbg_irr[7]) fail("the IRQ12 request did not latch (s_irr 10, m_on 80)");
    opna_irq = 1'b0;
    repeat (8) @(posedge clk);
    read_slave_irr(s_irr);
    if (s_irr[4]) fail("the slave held the unmasked IRQ12 request after its line fell (the Xe10 s_irr1=80)");
    if (dbg_irr[7]) fail("the master held IR7 after the slave's request went away (CASC_DEV m_off=00)");
    base_count = inta_count;
    open_window;
    ack_enable = 1;
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("a withdrawn IRQ12 request delivered an interrupt (the Xe10 n14=0)");
    write_port(16'h000A, 8'hFF);

    // docs/probes/MPUTEST-XE10.TXT `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE`.
    write_port(16'h0002, 8'h7D);
    mpu_irq = 1'b1;
    repeat (8) @(posedge clk);
    if (!dbg_irr[6]) fail("the masked IR6 request did not latch (the capture's pend=..41)");
    mpu_irq = 1'b0;
    repeat (8) @(posedge clk);
    if (dbg_irr[6]) fail("the master held the masked IR6 request after its line fell (the Xe10 after=..01)");
    base_count = inta_count;
    open_window;
    write_port(16'h0002, 8'h3D);
    repeat (200) @(posedge clk);
    if (intr_seen || inta_count != base_count)
      fail("a withdrawn IR6 request delivered at the unmask");
    write_port(16'h0002, 8'h7D);
    mpu_irq = 1'b1;
    repeat (8) @(posedge clk);
    base_count = inta_count;
    open_window;
    write_port(16'h0002, 8'h3D);
    repeat (200) @(posedge clk);
    if (!intr_seen || inta_count != base_count + 1)
      fail("an unread IR6 request did not deliver exactly one interrupt");
    else if (inta_vector !== 8'h0E)
      fail("IR6 vector not 0x0E (master base 0x08 + 6)");
    mpu_irq = 1'b0;
    write_port(16'h0002, 8'h7F);
    eoi_both;

    repeat (4) @(posedge clk);
    // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_IRQ_WITHDRAW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_IRQ_WITHDRAW: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_IRQ_WITHDRAW: TIMEOUT");
  end

endmodule
