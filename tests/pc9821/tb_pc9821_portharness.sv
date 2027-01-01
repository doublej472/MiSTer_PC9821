`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PORTHARNESS:
// A script of port operations runs against the real I/O bus and prints one machine-readable line per access with its cycle; a failed expectation exits non-zero and an unknown op is reported rather than ignored.
//
// Script grammar (one command per line; blank lines and lines whose first non-whitespace byte is '#' are ignored):
//   w <port> <val>             8-bit hex port write
//   W <port> <val>             16-bit hex port write (port, port+1)
//   r <port>                   8-bit hex port read
//   R <port>                   16-bit hex port read (port, port+1)
//   e <port> <want>            8-bit read; fail if got != want
//   m <port> <want> <mask>     8-bit read; fail if (got & mask) != (want & mask)
//   scan <lo> <hi>             8-bit read of every port lo..hi inclusive
//   i <cycles>                 idle for <cycles> (hex) clock edges
//   reset                      pulse DUT reset
//   note <text...>             emit MEASURE="<line>" marker

module tb_pc9821_portharness;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  reg [7:0] device_io_dout = 8'hC3;
  reg       device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  reg         egc_gate = 1'b1;

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;   // 0x063C bits 1-0 (the 0xD8000 bank select); unused here

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  integer errors = 0;
  integer checks = 0;
  integer accesses = 0;
  integer clk_count = 0;

  always @(posedge clk) clk_count = clk_count + 1;

  reg rd_wait_gdc = 1'b1;
  function automatic bit is_gdc_port(input [15:0] p);
    begin
      case (p)
        16'h0060, 16'h0062, 16'h0064, 16'h0068, 16'h006A, 16'h006E,
        16'h0078, 16'h007A, 16'h007C, 16'h007E,
        16'h00A0, 16'h00A1, 16'h00A2, 16'h00A3, 16'h00A4, 16'h00A5,
        16'h00A6, 16'h00A8, 16'h00A9, 16'h00AA, 16'h00AC, 16'h00AE:
          is_gdc_port = 1'b1;
        default: is_gdc_port = 1'b0;
      endcase
    end
  endfunction
  always @(*) device_rd_wait = rd_wait_gdc && is_gdc_port(cpu_addr[15:0]);

  // ==== STIMULUS ====
  task automatic rd8(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      @(negedge clk);
    end
  endtask

  task automatic wr8(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      cpu_write = 0;
      @(negedge clk);
    end
  endtask

  task automatic rd16(input [15:0] portnum, output [15:0] data);
    reg [7:0] lo, hi;
    begin
      rd8(portnum, lo);
      rd8(portnum + 1, hi);
      data = {hi, lo};
    end
  endtask

  task automatic wr16(input [15:0] portnum, input [15:0] data);
    begin
      wr8(portnum, data[7:0]);
      wr8(portnum + 1, data[15:8]);
    end
  endtask

  task automatic emit(input [8*4-1:0] kind, input [15:0] portnum,
                      input [15:0] got, input [15:0] want, input ok);
    begin
      $display("PORT %s,%04x,%04x,%04x,%0d,%0d",
               kind, portnum, got, want, ok, clk_count);
    end
  endtask

  task automatic expect8(input [15:0] portnum, input [7:0] want, input [7:0] mask);
    reg [7:0] got;
    begin
      rd8(portnum, got);
      checks = checks + 1;
      if ((got & mask) !== (want & mask)) begin
        $display("FAIL port %04x got %02x want %02x (mask %02x) cyc=%0d",
                 portnum, got, want, mask, clk_count);
        errors = errors + 1;
        emit("m", portnum, got, want, 1'b0);
      end else begin
        emit("m", portnum, got, want, 1'b1);
      end
    end
  endtask

  integer fd, n;
  reg [8*256-1:0] line;
  reg [8*16-1:0]  op;
  reg [31:0] a, b, c;
  reg [7:0]  got8;
  reg [15:0] got16;

  function automatic bit line_is_comment(input [8*256-1:0] l);
    integer i;
    reg [7:0] ch;
    begin
      line_is_comment = 1'b0;
      for (i = 255; i >= 0; i = i - 1) begin
        ch = l[i*8 +: 8];
        if (ch != 8'h00 && ch != 8'h20 && ch != 8'h09) begin
          line_is_comment = (ch == 8'h23);
          break;
        end
      end
    end
  endfunction

  task automatic bad_line;
    begin
      $display("MEASURE bad-op line=\"%0s\" (see the grammar in tb_pc9821_portharness.sv)", line);
      errors = errors + 1;
    end
  endtask

  task automatic pulse_reset;
    begin
      reset = 1;
      repeat (8) @(negedge clk);
      reset = 0;
      repeat (8) @(negedge clk);
      $display("MEASURE=reset cyc=%0d", clk_count);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    string script_path;
    int unsigned stub;
    if (!$value$plusargs("SCRIPT=%s", script_path)) begin
      $display("MEASURE ERROR: pass +SCRIPT=<path>");
      $fatal(1);
    end

    if ($value$plusargs("STUB=%h", stub)) device_io_dout = stub[7:0];
    if ($test$plusargs("RD_WAIT_NONE")) begin
      rd_wait_gdc = 1'b0;
      $display("MEASURE=rd_wait policy=none (every read answers in the strobe cycle)");
    end else begin
      $display("MEASURE=rd_wait policy=gdc (the GDC port set takes the extra read cycle)");
    end

    reset = 1;
    repeat (16) @(negedge clk);
    reset = 0;
    repeat (16) @(negedge clk);
    $display("MEASURE=start cyc=%0d", clk_count);

    fd = $fopen(script_path, "r");
    if (fd == 0) begin
      $display("MEASURE ERROR: cannot open %0s", script_path);
      $fatal(1);
    end

    while (!$feof(fd)) begin
      n = $fgets(line, fd);
      if (n == 0) break;
      n = $sscanf(line, "%s", op);
      if (n != 1) continue;
      if (op == "w") begin
        n = $sscanf(line, "%s %h %h", op, a, b);
        if (n != 3) begin bad_line; continue; end
        wr8(a[15:0], b[7:0]);
        accesses = accesses + 1;
        emit("w", a[15:0], {8'd0, b[7:0]}, 16'd0, 1'b1);
      end else if (op == "W") begin
        n = $sscanf(line, "%s %h %h", op, a, b);
        if (n != 3) begin bad_line; continue; end
        wr16(a[15:0], b[15:0]);
        accesses = accesses + 1;
        emit("W", a[15:0], b[15:0], 16'd0, 1'b1);
      end else if (op == "r") begin
        n = $sscanf(line, "%s %h", op, a);
        if (n != 2) begin bad_line; continue; end
        rd8(a[15:0], got8);
        accesses = accesses + 1;
        emit("r", a[15:0], {8'd0, got8}, 16'd0, 1'b1);
      end else if (op == "R") begin
        n = $sscanf(line, "%s %h", op, a);
        if (n != 2) begin bad_line; continue; end
        rd16(a[15:0], got16);
        accesses = accesses + 1;
        emit("R", a[15:0], got16, 16'd0, 1'b1);
      end else if (op == "e") begin
        n = $sscanf(line, "%s %h %h", op, a, b);
        if (n != 3) begin bad_line; continue; end
        expect8(a[15:0], b[7:0], 8'hFF);
      end else if (op == "m") begin
        n = $sscanf(line, "%s %h %h %h", op, a, b, c);
        if (n != 4) begin bad_line; continue; end
        expect8(a[15:0], b[7:0], c[7:0]);
      end else if (op == "scan") begin
        n = $sscanf(line, "%s %h %h", op, a, b);
        if (n != 3) begin bad_line; continue; end
        for (c = a; c <= b; c = c + 1) begin
          rd8(c[15:0], got8);
          accesses = accesses + 1;
          emit("r", c[15:0], {8'd0, got8}, 16'd0, 1'b1);
        end
        $display("MEASURE=scan %04x..%04x done cyc=%0d", a[15:0], b[15:0], clk_count);
      end else if (op == "i") begin
        n = $sscanf(line, "%s %h", op, a);
        if (n != 2) begin bad_line; continue; end
        $display("MEASURE=idle cyc=%0d", clk_count);
        repeat (a) @(negedge clk);
      end else if (op == "reset") begin
        pulse_reset;
      end else if (op == "note") begin
        $display("MEASURE=\"%0s\" cyc=%0d", line, clk_count);
      end else if (line_is_comment(line)) begin
      end else begin
        bad_line;
      end
    end
    $fclose(fd);

    $display("MEASURE=end cyc=%0d accesses=%0d checks=%0d errors=%0d",
             clk_count, accesses, checks, errors);
  // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_PORTHARNESS: FAIL (%0d errors of %0d checks)",
                            errors, checks);
    $display("TB_PC9821_PORTHARNESS: PASS");
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PORTHARNESS: TIMEOUT");
  end

endmodule
