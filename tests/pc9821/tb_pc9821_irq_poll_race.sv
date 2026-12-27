`timescale 1ns / 1ps
`include "z486_pc98_preset.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_IRQ_POLL_RACE: a guest that polls a device with interrupts enabled, run by the REAL z486 on the REAL 8259 pair and INTA bridge, while the device raises its line at every phase of the poll loop. The status read lowers the line and the 8259 withdraws the unmasked request, so each request ends in one of three ways: the poll consumes it, the CPU takes the line's own vector with the request still there, or the CPU takes the own vector after the poll took it (late). It never turns into the spurious vector 0x0F or 0x17. On the Xe10 a slave IRQ9 withdrawn by the 0x064E poll with IF = 1 ends late in 676 and 619 of 4096 events and at 0x0F in 7 and 2 (docs/probes/KIT13-XE10-IRACE1.TXT, IRACE2.TXT, WDS rows), so a slave line here must end late at some phases. Swept for slave IRQ9 (IDE) and IRQ12 (OPNA), master IR1 (keyboard) and IR6 (MPU). FAIL-FIRST: INTR falls a few clocks after the request, and for the two slave lines the CPU took 0x0F at 72 and 78 of 96 phases.

`default_nettype none

module tb_pc9821_irq_poll_race;

  reg clk = 0;
  always #5 clk = ~clk;

  reg reset_n_sys = 1'b0;

  localparam integer MEM_SIZE = 1 << 20;
  localparam [31:0]  MEM_MASK = MEM_SIZE - 1;
  localparam [31:0]  PROG_BASE = 32'h000C_0000;
  reg [7:0] mem [0:MEM_SIZE-1];

  wire [31:2]  z_addr;
  wire  [3:0]  z_be;
  wire  [7:0]  z_burstcount;
  wire [31:0]  z_dout;
  wire         z_valid, z_write, z_io, z_line_read, z_inta;
  reg  [31:0]  z_din;
  reg  [127:0] z_line_din;
  reg          z_ready, z_resp_valid, z_line_resp_valid;
  wire         intr;

  // ==== THE I/O BUS ====
  // pc9821_iobus's shape: the device strobe in S_BYTE, the CPU's reply two cycles later.
  localparam [1:0] S_IDLE = 2'd0, S_WAIT = 2'd1, S_BYTE = 2'd2, S_REPLY = 2'd3;
  reg  [1:0] st = S_IDLE;
  reg  [3:0] hold = 4'd0;
  reg        io_ready = 1'b0, io_resp_valid = 1'b0;
  reg [15:0] port = 16'd0;
  reg  [7:0] wdata = 8'd0;
  reg        is_wr = 1'b0, io_gap = 1'b0;
  reg  [7:0] rdata = 8'd0;
  wire [1:0] lane = z_be[0] ? 2'd0 : z_be[1] ? 2'd1 : z_be[2] ? 2'd2 : 2'd3;
  wire       io_sel = z_valid && z_io && !z_inta;
  wire       strobe_wr = (st == S_BYTE) && is_wr;
  wire       strobe_rd = (st == S_BYTE) && !is_wr;
  wire       master_cs = (port == 16'h0000) || (port == 16'h0002);
  wire       slave_cs  = (port == 16'h0008) || (port == 16'h000A);
  reg        line = 1'b0;
  wire [7:0] pic_dout;

  always @(posedge clk) begin
    io_ready <= 1'b0;
    io_resp_valid <= 1'b0;
    io_gap <= 1'b0;
    if (!reset_n_sys) st <= S_IDLE;
    else case (st)
      S_IDLE: if (io_sel && !io_ready && !io_gap) begin
        port  <= {z_addr[15:2], lane};
        wdata <= z_dout[{lane, 3'b000} +: 8];
        is_wr <= z_write;
        hold  <= 4'd1;
        st    <= S_WAIT;
      end
      S_WAIT: if (hold == 4'd0) st <= S_BYTE; else hold <= hold - 4'd1;
      S_BYTE: begin
        rdata <= (master_cs || slave_cs) ? pic_dout : 8'h50;
        st    <= S_REPLY;
      end
      S_REPLY: begin
        io_ready <= 1'b1;
        io_resp_valid <= !is_wr;
        io_gap <= 1'b1;
        st <= S_IDLE;
      end
    endcase
  end

  // ==== DUT ====
  integer    which = 0;
  wire [7:0] slave_irq = {3'b000, line && (which == 1), 2'b00, line && (which == 0), 1'b0};
  wire [31:0] inta_din;
  wire        inta_ready;
  pc9821_interrupts #(.SYS_CLOCK_HZ(100_000_000)) irqblk (
      .clk(clk), .reset_n(reset_n_sys), .cpu_reset_n(1'b1),
      .io_wr(strobe_wr), .io_rd(strobe_rd), .io_addr(port), .io_din(wdata), .io_dout(pic_dout),
      .master_cs(master_cs), .slave_cs(slave_cs), .pit_cs(1'b0),
      .keyboard_irq(line && (which == 2)), .vsync_irq(1'b0),
      .master_aux_irq({line && (which == 3), 3'b000}), .slave_irq(slave_irq),
      .cpu_intr(intr), .cpu_inta(z_inta), .cpu_inta_din(inta_din), .cpu_inta_ready(inta_ready),
      .pit_out0(), .pit_out1(), .pit_out2(),
      .dbg_imr(), .dbg_irr(), .dbg_isr(), .dbg_s_imr(), .dbg_s_isr());

  // ==== THE MEMORY ====
  reg         rd_active = 1'b0;
  reg  [31:0] rd_addr = 32'd0;
  reg   [7:0] rd_left = 8'd0;
  reg         ram_ready = 1'b0, ram_resp = 1'b0;
  reg  [31:0] ram_dout = 32'd0;
  wire        ram_sel = z_valid && !z_io && !z_inta;
  function automatic [31:0] dword(input [31:0] a);
    dword = {mem[(a + 3) & MEM_MASK], mem[(a + 2) & MEM_MASK], mem[(a + 1) & MEM_MASK], mem[a & MEM_MASK]};
  endfunction
  always @(posedge clk) begin
    ram_resp <= 1'b0;
    if (!reset_n_sys) begin
      rd_active <= 1'b0;
      ram_ready <= 1'b0;
    end else begin
      ram_ready <= !rd_active;
      if (rd_active) begin
        ram_resp <= 1'b1;
        ram_dout <= dword(rd_addr);
        rd_addr  <= rd_addr + 32'd4;
        rd_left  <= rd_left - 8'd1;
        if (rd_left == 8'd1) rd_active <= 1'b0;
      end
      if (ram_sel && ram_ready && !rd_active) begin
        if (z_write) begin
          for (int k = 0; k < 4; k = k + 1)
            if (z_be[k]) mem[({z_addr, 2'b00} + k) & MEM_MASK] <= z_dout[8*k +: 8];
        end else begin
          ram_resp  <= 1'b1;
          ram_dout  <= dword({z_addr, 2'b00});
          rd_addr   <= {z_addr, 2'b00} + 32'd4;
          rd_left   <= z_burstcount - 8'd1;
          rd_active <= (z_burstcount > 8'd1);
          ram_ready <= (z_burstcount <= 8'd1);
        end
      end
    end
  end

  always_comb begin
    z_line_resp_valid = 1'b0;
    z_line_din        = 128'd0;
    if (z_inta) begin
      z_ready = inta_ready; z_resp_valid = inta_ready; z_din = inta_din;
    end else if (z_io) begin
      z_ready = io_ready; z_resp_valid = io_resp_valid; z_din = {4{rdata}};
    end else begin
      z_ready = ram_ready; z_resp_valid = ram_resp; z_din = ram_dout;
    end
  end

  z486 #(
      `Z486_PC98_MAP_PARAMS
  ) cpu (
      .clk(clk),
      .reset_n(reset_n_sys),
      .device_mmio_enable(1'b0),
      .device_mmio_base(32'h0),
      .win0_unmapped(1'b0),
      .ram_cache_top(32'hffff_ffff),
      .addr(z_addr),
      .be(z_be),
      .burstcount(z_burstcount),
      .line_read(z_line_read),
      .din(z_din),
      .line_din(z_line_din),
      .dout(z_dout),
      .valid(z_valid),
      .ready(z_ready),
      .write(z_write),
      .io(z_io),
      .resp_valid(z_resp_valid),
      .line_resp_valid(z_line_resp_valid),
      .intr(intr),
      .nmi(1'b0),
      .inta(z_inta),
      .x87_ferr(),
      .x87_ignne(1'b0),
      .snoop_addr(32'h0),
      .snoop_valid(1'b0),
      .cache_flush(1'b0),
      .cache_flush_busy(),
      .cache_flush_done(),
      .a20_enable(1'b1),
      .fast_off_req(1'b0), .cache_off_req(1'b0), .x87_off_req(1'b0),
      .single_step(1'b0),
      .dbg_CS(),
      .dbg_EIP(),
      .dbg_CS_base(),
      .dbg_pe(),
      .dbg_vm(),
      .dbg_x87_state(),
      .hw_dbg_sel(5'd0), .hw_dbg_data(),
      .hw_dbg_issue_valid(), .hw_dbg_issue_eip(), .hw_dbg_issue_cs(), .hw_dbg_uip(),
      .hw_dbg_event_valid(), .hw_dbg_event_vector(), .hw_dbg_exc_valid(), .hw_dbg_exc_vector(),
      .hw_dbg_halted(), .hw_dbg_fetch_valid(), .hw_dbg_fetch_eip(),
      .triple_fault_reset()
  );

  // ==== STIMULUS ====
  // The guest (16-bit, at C000:0000; the line's vector at :0080, 0x0F at :00A0, 0x17 at :00B0):
  //   bits 16
  //   org 0
  //   start:
  //     cli
  //     xor ax,ax
  //     mov ds,ax
  //     mov es,ax
  //     mov ss,ax
  //     mov sp,0x7000
  //     mov al,0x11
  //     out 0x00,al
  //     mov al,0x08
  //     out 0x02,al
  //     mov al,0x80
  //     out 0x02,al
  //     mov al,0x1D
  //     out 0x02,al
  //     mov al,0x11
  //     out 0x08,al
  //     mov al,0x10
  //     out 0x0A,al
  //     mov al,0x07
  //     out 0x0A,al
  //     mov al,0x09
  //     out 0x0A,al
  //     mov al,[0x500]
  //     out 0x02,al
  //     mov al,[0x501]
  //     out 0x0A,al
  //     mov dx,0x64E
  //     sti
  //   poll:
  //     in al,dx
  //     test al,0x80
  //     jnz poll
  //     jmp short poll
  //   times 0x80-($-$$) db 0x90
  //   good:             ; the line's own vector
  //     push ax
  //     in al,dx
  //     out 0xE1,al
  //     mov al,0x20
  //     cmp byte [0x502],0
  //     je .m
  //     out 0x08,al
  //   .m: out 0x00,al
  //     pop ax
  //     iret
  //   times 0xA0-($-$$) db 0x90
  //   spur_m:           ; the master's 0x0F, no ISR bit
  //     out 0xE0,al
  //     iret
  //   times 0xB0-($-$$) db 0x90
  //   spur_s:           ; the slave's 0x17 behind a master IR7
  //     push ax
  //     out 0xE2,al
  //     mov al,0x20
  //     out 0x00,al
  //     pop ax
  //     iret
  task automatic put(input [15:0] a, input [127:0] v);
    for (int k = 0; k < 16; k = k + 1) mem[PROG_BASE + {16'd0, a} + k] = v[8*k +: 8];
  endtask
  task automatic vector(input [7:0] n, input [15:0] off);
    begin
      {mem[4*n+3], mem[4*n+2], mem[4*n+1], mem[4*n]} = {16'hC000, off};
    end
  endtask

  integer errors = 0;
  integer n_own = 0, n_late = 0, n_0f = 0, n_17 = 0, n_polled = 0;
  reg     raise = 1'b0;
  reg     in_handler = 1'b0, loop_took = 1'b0;
  always @(posedge clk) begin
    if (z_inta) in_handler <= 1'b1;
    if (raise) begin
      line <= 1'b1;
      loop_took <= 1'b0;
    end else if (strobe_rd && port == 16'h064E) begin
      if (line) n_polled <= n_polled + 1;
      if (line && !in_handler) loop_took <= 1'b1;
      line <= 1'b0;
    end
    if (strobe_wr) case (port)
      16'h00E0: begin n_0f <= n_0f + 1; in_handler <= 1'b0; end
      16'h00E1: begin
        n_own <= n_own + 1;
        if (loop_took) n_late <= n_late + 1;
        in_handler <= 1'b0;
      end
      16'h00E2: begin n_17 <= n_17 + 1; in_handler <= 1'b0; end
      default: ;
    endcase
  end

  localparam integer PHASES = 96;
  task automatic sweep(input integer w, input [7:0] vec, input [7:0] m_imr, input [7:0] s_imr, input string name);
    integer p, own0, late0, f0, s0, reads;
    begin
      reset_n_sys = 1'b0;
      which = w;
      line = 1'b0;
      for (int k = 0; k < 256; k = k + 1) vector(k[7:0], 16'h00A0);
      vector(8'h17, 16'h00B0);
      vector(vec, 16'h0080);
      mem[32'h500] = m_imr;
      mem[32'h501] = s_imr;
      mem[32'h502] = (w <= 1) ? 8'd1 : 8'd0;
      repeat (10) @(negedge clk);
      reset_n_sys = 1'b1;
      reads = 0;
      for (int k = 0; k < 60000 && reads < 8; k = k + 1) begin
        @(negedge clk);
        if (strobe_rd && port == 16'h064E) reads = reads + 1;
      end
      if (reads < 8) $fatal(1, "TB_PC9821_IRQ_POLL_RACE: FAIL - the guest never reached its poll loop");
      own0 = n_own; late0 = n_late; f0 = n_0f; s0 = n_17;
      for (p = 0; p < PHASES; p = p + 1) begin
        while (!(strobe_rd && port == 16'h064E)) @(negedge clk);
        repeat (p) @(negedge clk);
        raise = 1'b1;
        @(negedge clk);
        raise = 1'b0;
        repeat (500) @(negedge clk);
      end
      $display("  %0s: %0d requests, %0d taken at their own vector (%0d of them after the poll took it), %0d polled away, %0d at 0x0F, %0d at 0x17",
               name, PHASES, n_own - own0, n_late - late0, PHASES - (n_own - own0) + (n_late - late0), n_0f - f0, n_17 - s0);
      if (n_0f != f0 || n_17 != s0) begin
        $display("FAIL %0s: a request polled away was delivered as a spurious interrupt", name);
        errors = errors + 1;
      end
      if (n_own == own0) begin
        $display("FAIL %0s: no request reached its own vector", name);
        errors = errors + 1;
      end
      if (w <= 1 && n_late == late0) begin
        $display("FAIL %0s: no request polled away reached its own vector, as the Xe10's slave IRQ9 does", name);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    for (int k = 0; k < MEM_SIZE; k = k + 1) mem[k] = 8'h90;
      put(16'h0000, 128'h00E611B07000BCD08EC08ED88EC031FA);
      put(16'h0010, 128'h08E611B002E61DB002E680B002E608B0);
      put(16'h0020, 128'hE60500A00AE609B00AE607B00AE610B0);
      put(16'h0030, 128'hEBFB7580A8ECFB064EBA0AE60501A002);
      put(16'h0040, 128'h909090909090909090909090909090F9);
      put(16'h0080, 128'hE608E602740005023E8020B0E1E6EC50);
      put(16'h0090, 128'h90909090909090909090909090CF5800);
      put(16'h00A0, 128'h90909090909090909090909090CFE0E6);
      put(16'h00B0, 128'h90909090909090CF5800E620B0E2E650);
    {mem[32'hFFFF4], mem[32'hFFFF3], mem[32'hFFFF2], mem[32'hFFFF1], mem[32'hFFFF0]} = 40'hC000_0000_EA;
    sweep(0, 8'h11, 8'h7F, 8'hFD, "slave IRQ9");
    sweep(1, 8'h14, 8'h7F, 8'hEF, "slave IRQ12");
    sweep(2, 8'h09, 8'hFD, 8'hFF, "master IR1");
    sweep(3, 8'h0E, 8'hBF, 8'hFF, "master IR6");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_IRQ_POLL_RACE: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_IRQ_POLL_RACE: PASS");
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_IRQ_POLL_RACE: FAIL - timeout");
  end
endmodule

`default_nettype wire
