`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DMA_ACCEPT_STEAL: a DMA request raised 1-3 clk_sys after a CPU request has been launched at the backend cannot steal that request's accept - the presenting owner is tagged from presentation to the one-cycle ack, so the CPU's byte is committed exactly once with its own payload and its read response is still returned, and the DMA's own byte is committed exactly once on its own accept; with the unlocked mux the CPU's ack is consumed as dma_ready, the in-flight payload moves under the bridge's bare crossing and the floppy byte is dropped. A DMA memory READ (the uPD71071's memory-to-port direction, a floppy WRITE DATA's bytes) is answered to the DMA with the backend's own word, alone and with a CPU read in flight beside it, each response reaching only the requester whose read it is (fdd-write: the subsystem had no DMA read response at all, so a floppy write hung on hardware).

module tb_pc9821_dma_accept_steal;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [3:0] top_bank = 4'd8;
  reg ide_rom_enable = 0;
  reg ide_ram_gate = 1;
  reg bios_ram_gate = 0;
  reg top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg gvram_access_page = 0;
  reg        egc_enable = 1'b0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h00FF;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait, rom_ready, load_error, cpu_run;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire font_we;

  localparam integer NJIS = 9;
  localparam [7:0]  jis_ku   [0:NJIS-1] = '{8'h21, 8'h24, 8'h30, 8'h40, 8'h4f, 8'h50, 8'h60, 8'h70, 8'h7c};
  localparam [7:0]  jis_ten  [0:NJIS-1] = '{8'h29, 8'h22, 8'h21, 8'h21, 8'h21, 8'h22, 8'h21, 8'h21, 8'h21};
  localparam [19:0] jis_rel  [0:NJIS-1] = '{20'h00120, 20'h02440, 20'h0b420, 20'h17420, 20'h22820,
                                            20'h23440, 20'h2f420, 20'h3b420, 20'h44420};
  localparam [15:0] jis_data [0:NJIS-1] = '{16'h0300, 16'h0200, 16'h3f00, 16'h1021, 16'h7f02,
                                            16'h7f00, 16'h107f, 16'h7c00, 16'h1408};

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  reg [3:0] cpu_be = 4'hF;
  reg [7:0] cpu_burstcount = 1;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire [13:0] tram_addr;
  wire [7:0] tram_din;
  wire tram_we;
  reg [7:0] tram_dout = 0;
  reg [7:0] tram [0:16383];
  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  reg [7:0] cg_win_dout = 0;
  wire [7:0] cg_win_din;
  wire cg_win_we;
  reg [18:0] font_req_addr = 0;
  reg font_req = 0;
  wire font_word_valid;
  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;
  wire fmem_valid, fmem_write;
  wire [3:0] fmem_be;
  wire [7:0] fmem_burstcount;
  reg fmem_ready = 1, fmem_resp_valid = 0;
  reg [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din;
  reg [31:0] mem_dout = 32'hA5A55A5A;
  reg [127:0] mem_line_dout = 128'h0123456789ABCDEFFEDCBA9876543210;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_line_read, mem_valid, mem_write;
  reg mem_ready = 0, mem_resp_valid = 0, mem_line_resp_valid = 0;
  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1, mem3_resp_valid = 0;

  // ==== DUT ====
  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        scan_enable = 0;

  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;

  wire [1:0] ems_state;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;
  reg  [31:0] dma_addr = 32'd0;
  wire [31:0] dma_snoop_addr;
  wire [31:0] dma_addr_nx = dma_addr;
  wire        dma_load    = !dma_valid;
  reg  [31:0] dma_din  = 32'd0;
  reg   [3:0] dma_be   = 4'd0;
  reg         dma_valid = 1'b0;
  reg         dma_write = 1'b0;
  wire        dma_load_write = dma_write;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
  wire        gdc_mem_valid = 1'b0;
  wire        gdc_mem_write = 1'b0;
  wire        gdc_mem_route_egc = 1'b0;
  wire        gdc_mem_route_grcg = 1'b0;
  wire        gdc_mem_page = 1'b0;
  wire  [1:0] gdc_mem_plane = 2'd0;
  wire [14:0] gdc_mem_offset = 15'd0;
  wire [31:0] gdc_mem_din = 32'd0;
  wire  [3:0] gdc_mem_be = 4'd0;
  wire        gdc_mem_ready;
  wire        gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;
  wire pegc_256 = 1'b0;
  wire pegc_256e = 1'b0;
  wire [2:0] scan_dot = 3'b0;
  wire [7:0] peg_packed_idx;
  wire peg_line_sel, peg_line_ready;
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
  wire pmem_ready = 1'b1;
  wire [31:0] pmem_dout = 32'b0;
  wire pmem_resp_valid = 1'b0;
  wire scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;
  wire scan_walk_page = 1'b0;

  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;
  wire dbg_pw_owned;

  reg  [1:0] d8_bank = 2'b00;
  reg        mode2_16color = 1'b0;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);
  // ==== THE BACKEND: the bridge's launch/ack contract, minus the hiding $fatal ====
  localparam integer ACK_LAT  = 4;
  localparam integer RESP_LAT = 2;

  localparam [1:0] B_IDLE = 2'd0, B_RUN = 2'd1, B_ACK = 2'd2;
  reg  [1:0] b_state;
  reg  [2:0] b_cnt;
  reg        b_cap_write;
  reg [31:0] b_cap_addr, b_cap_din;
  reg  [3:0] b_cap_be;
  reg [31:0] b_mem [0:4095];
  integer    b_commits;
  integer    b_payload_moves;
  reg [31:0] b_c_addr [0:7];
  reg [31:0] b_c_din  [0:7];
  reg  [3:0] b_c_be   [0:7];
  reg        b_c_wr   [0:7];
  reg        b_resp_pending;
  reg  [2:0] b_resp_delay;
  reg [31:0] b_resp_addr;
  integer    bi;

  always @(posedge clk) begin
    if (reset) begin
      b_state <= B_IDLE;
      b_cnt <= 3'd0;
      b_cap_write <= 1'b0; b_cap_addr <= 32'd0; b_cap_din <= 32'd0; b_cap_be <= 4'd0;
      b_commits <= 0;
      b_payload_moves <= 0;
      b_resp_pending <= 1'b0;
      b_resp_delay <= 3'd0;
      b_resp_addr <= 32'd0;
      mem_ready <= 1'b0;
      mem_resp_valid <= 1'b0;
    end else begin
      mem_ready <= 1'b0;
      mem_resp_valid <= 1'b0;
      case (b_state)
        B_IDLE: if (mem_valid) begin
          b_state <= B_RUN;
          b_cnt <= ACK_LAT[2:0];
          b_cap_write <= mem_write;
          b_cap_addr  <= mem_addr;
          b_cap_din   <= mem_din;
          b_cap_be    <= mem_be;
        end
        B_RUN: begin
          if ((mem_addr !== b_cap_addr) || (mem_din !== b_cap_din) ||
              (mem_be !== b_cap_be) || (mem_write !== b_cap_write))
            b_payload_moves <= b_payload_moves + 1;
          if (b_cnt != 3'd0) b_cnt <= b_cnt - 3'd1;
          else begin
            b_c_addr[b_commits[2:0]] <= b_cap_addr;
            b_c_din [b_commits[2:0]] <= b_cap_din;
            b_c_be  [b_commits[2:0]] <= b_cap_be;
            b_c_wr  [b_commits[2:0]] <= b_cap_write;
            b_commits <= b_commits + 1;
            if (b_cap_write) begin
              if (b_cap_be[0]) b_mem[b_cap_addr[13:2]][7:0]   <= b_cap_din[7:0];
              if (b_cap_be[1]) b_mem[b_cap_addr[13:2]][15:8]  <= b_cap_din[15:8];
              if (b_cap_be[2]) b_mem[b_cap_addr[13:2]][23:16] <= b_cap_din[23:16];
              if (b_cap_be[3]) b_mem[b_cap_addr[13:2]][31:24] <= b_cap_din[31:24];
            end else begin
              b_resp_pending <= 1'b1;
              b_resp_delay   <= RESP_LAT[2:0];
              b_resp_addr    <= b_cap_addr;
            end
            mem_ready <= 1'b1;
            b_state <= B_ACK;
          end
        end
        B_ACK: b_state <= B_IDLE;
        default: b_state <= B_IDLE;
      endcase
      if (b_resp_pending) begin
        if (b_resp_delay != 3'd0) b_resp_delay <= b_resp_delay - 3'd1;
        else begin
          mem_dout <= b_mem[b_resp_addr[13:2]];
          mem_resp_valid <= 1'b1;
          b_resp_pending <= 1'b0;
        end
      end
    end
  end

  // ==== STIMULUS ====
  integer errors = 0;

  function automatic commit_seen(input wr, input [31:0] addr, input [31:0] din,
                                 input [3:0] be);
    integer n, q;
    begin
      n = 0;
      for (q = 0; q < 8; q = q + 1)
        if ((q < b_commits) && (b_c_wr[q] === wr) && (b_c_addr[q] === addr) &&
            (b_c_be[q] === be) && (!wr || (b_c_din[q] === din)))
          n = n + 1;
      commit_seen = (n == 1);
    end
  endfunction

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk);
      ioctl_wr = 0;
    end
  endtask

  task automatic run_case(input [8*28-1:0] tag, input integer k,
                          input is_write, input use_dma);
    integer g, cpu_seen, dma_seen, resps, cpu_hold, dma_hold;
    reg [31:0] resp_data;
    begin
      b_commits = 0;
      b_payload_moves = 0;
      resps = 0;
      if (!is_write) b_mem[32'h0000_1000 >> 2] = 32'h5A5A_0F0F;

      cpu_addr = 32'h0000_1000;
      cpu_din  = 32'hCAFE_1000;
      cpu_be   = 4'hF;
      cpu_burstcount = 8'd1;
      cpu_line_read = 1'b0;
      cpu_write = is_write;
      if (use_dma) dma_addr = 32'h0000_2001;
      cpu_valid = 1'b1;

      g = 0;
      while (!dut.buf_mem_valid && g < 200) begin @(negedge clk); g = g + 1; end
      if (!dut.buf_mem_valid)
        $fatal(1, "%0s: the CPU request never reached the backend (map_valid=%b buf_valid=%b pres_locked=%b in_rd_block=%b rt %0d/%0d b_state=%0d cpu_ready=%b)",
               tag, dut.map_valid, dut.buf_mem_valid, dut.u_storebuf.pres_locked,
               dut.u_storebuf.in_rd_block, dut.rt_wr, dut.rt_rd, b_state, cpu_ready);

      if (use_dma) begin
        repeat (k) @(negedge clk);
        dma_din   = 32'h5C5C_5C5C;
        dma_be    = 4'b0010;
        dma_write = 1'b1;
        dma_valid = 1'b1;
      end

      cpu_seen = 0;
      dma_seen = use_dma ? 0 : 1;
      cpu_hold = 0;
      dma_hold = 0;
      g = 0;
      while (!((cpu_seen && (cpu_hold >= 2)) &&
               (!use_dma || (dma_seen && (dma_hold >= 2)))) && (g < 400)) begin
        @(negedge clk);
        if (!cpu_seen && cpu_valid && cpu_ready) cpu_seen = 1;
        if (!dma_seen && dma_valid && dma_ready) dma_seen = 1;
        if (cpu_seen) begin
          if (cpu_hold >= 1) begin cpu_valid = 1'b0; cpu_write = 1'b0; end
          cpu_hold = cpu_hold + 1;
        end
        if (use_dma && dma_seen) begin
          if (dma_hold >= 1) dma_valid = 1'b0;
          dma_hold = dma_hold + 1;
        end
        if (cpu_resp_valid) begin
          resps = resps + 1;
          resp_data = cpu_dout;
        end
        g = g + 1;
      end
      if (!cpu_seen) $fatal(1, "%0s: the CPU request was never accepted", tag);
      if (use_dma && !dma_seen) $fatal(1, "%0s: the DMA request was never accepted", tag);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      dma_valid = 1'b0;

      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (cpu_resp_valid) begin
          resps = resps + 1;
          resp_data = cpu_dout;
        end
      end

      if (b_payload_moves != 0) begin
        $display("FAIL %0s: the request mux moved the in-flight payload %0d time(s) between launch and ack", tag, b_payload_moves);
        errors = errors + 1;
      end
      if (b_commits != (use_dma ? 2 : 1)) begin
        $display("FAIL %0s: the backend committed %0d transaction(s), expected %0d - a stolen accept drops one request's byte and duplicates the other's", tag, b_commits, (use_dma ? 2 : 1));
        errors = errors + 1;
      end
      if (!commit_seen(is_write, 32'h0000_1000, 32'hCAFE_1000, 4'hF)) begin
        $display("FAIL %0s: the CPU's request was not committed exactly once with its own payload", tag);
        errors = errors + 1;
      end
      if (use_dma && !commit_seen(1'b1, 32'h0000_2001, 32'h5C5C_5C5C, 4'b0010)) begin
        $display("FAIL %0s: the DMA's byte was never committed - the floppy byte is dropped", tag);
        errors = errors + 1;
      end
      if (!is_write) begin
        if (resps != 1) begin
          $display("FAIL %0s: the CPU's read saw %0d response(s), expected exactly 1", tag, resps);
          errors = errors + 1;
        end else if (resp_data !== 32'h5A5A_0F0F) begin
          $display("FAIL %0s: the CPU's read answered %08x, want 5A5A0F0F (the backend storage's own word)", tag, resp_data);
          errors = errors + 1;
        end
      end
      repeat (4) @(negedge clk);
    end
  endtask

  task automatic run_dma_read(input [8*28-1:0] tag, input integer k, input with_cpu);
    integer g, cpu_seen, dma_seen, cpu_resps, dma_resps, cpu_hold, dma_hold;
    reg [31:0] cpu_data, dma_data;
    begin
      b_mem[32'h0000_1000 >> 2] = 32'h5A5A_0F0F;
      b_mem[32'h0000_2000 >> 2] = 32'hD4D3_D2D1;
      cpu_resps = 0; dma_resps = 0;
      cpu_seen = with_cpu ? 0 : 1;
      dma_addr = 32'h0000_2002;
      @(negedge clk);
      if (with_cpu) begin
        cpu_addr = 32'h0000_1000; cpu_be = 4'hF; cpu_burstcount = 8'd1;
        cpu_line_read = 1'b0; cpu_write = 1'b0; cpu_valid = 1'b1;
        g = 0;
        while (!dut.buf_mem_valid && g < 200) begin @(negedge clk); g = g + 1; end
        repeat (k) @(negedge clk);
      end
      dma_be = 4'b0100; dma_din = 32'd0;
      dma_write = 1'b0; dma_valid = 1'b1;
      dma_seen = 0; cpu_hold = 0; dma_hold = 0;
      g = 0;
      while (!(cpu_seen && dma_seen && (dma_hold >= 2) && (!with_cpu || cpu_hold >= 2)) && g < 400) begin
        @(negedge clk);
        if (!cpu_seen && cpu_valid && cpu_ready) cpu_seen = 1;
        if (!dma_seen && dma_valid && dma_ready) dma_seen = 1;
        if (with_cpu && cpu_seen) begin
          if (cpu_hold >= 1) cpu_valid = 1'b0;
          cpu_hold = cpu_hold + 1;
        end
        if (dma_seen) begin
          if (dma_hold >= 1) dma_valid = 1'b0;
          dma_hold = dma_hold + 1;
        end
        if (cpu_resp_valid) begin cpu_resps = cpu_resps + 1; cpu_data = cpu_dout; end
        if (dma_resp_valid) begin dma_resps = dma_resps + 1; dma_data = dma_dout; end
        g = g + 1;
      end
      cpu_valid = 1'b0; dma_valid = 1'b0;
      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (cpu_resp_valid) begin cpu_resps = cpu_resps + 1; cpu_data = cpu_dout; end
        if (dma_resp_valid) begin dma_resps = dma_resps + 1; dma_data = dma_dout; end
      end
      if (!dma_seen) begin
        $display("FAIL %0s: the DMA read was never accepted", tag); errors = errors + 1;
      end
      if (dma_resps != 1) begin
        $display("FAIL %0s: the DMA read saw %0d response(s), expected exactly 1 (the engine waits in S_RESP for it)", tag, dma_resps);
        errors = errors + 1;
      end else if (dma_data !== 32'hD4D3_D2D1) begin
        $display("FAIL %0s: the DMA read answered %08x, want D4D3D2D1", tag, dma_data);
        errors = errors + 1;
      end
      if (cpu_resps != (with_cpu ? 1 : 0)) begin
        $display("FAIL %0s: the CPU route saw %0d response(s), expected %0d (a DMA beat must not reach it)", tag, cpu_resps, with_cpu ? 1 : 0);
        errors = errors + 1;
      end else if (with_cpu && (cpu_data !== 32'h5A5A_0F0F)) begin
        $display("FAIL %0s: the CPU read answered %08x, want 5A5A0F0F", tag, cpu_data);
        errors = errors + 1;
      end
      repeat (4) @(negedge clk);
    end
  endtask

// ==== CHECKS ====

  initial begin
    #80_000_000;
    $fatal(1, "TB_PC9821_DMA_ACCEPT_STEAL: watchdog timeout (no verdict reached)");
  end

  initial begin
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    ioctl_download = 1;
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    begin : wait_rom
      integer g;
      g = 0;
      while (!rom_ready && g < 400) begin @(negedge clk); g = g + 1; end
    end
    if (!rom_ready || !cpu_run || load_error)
      $fatal(1, "the pack download did not release the CPU (rom_ready=%b cpu_run=%b err=%b)",
             rom_ready, cpu_run, load_error);

    b_mem[32'h0000_1000 >> 2] = 32'h5A5A_0F0F;

    run_case("control cpu-only write", 0, 1'b1, 1'b0);
    run_case("control cpu-only read",  0, 1'b0, 1'b0);

    run_case("write steal k=1", 1, 1'b1, 1'b1);
    run_case("write steal k=2", 2, 1'b1, 1'b1);
    run_case("write steal k=3", 3, 1'b1, 1'b1);
    run_case("read steal k=1",  1, 1'b0, 1'b1);
    run_case("read steal k=2",  2, 1'b0, 1'b1);
    run_case("read steal k=3",  3, 1'b0, 1'b1);

    run_dma_read("dma read alone", 0, 1'b0);
    run_dma_read("dma read beside cpu k=1", 1, 1'b1);
    run_dma_read("dma read beside cpu k=3", 3, 1'b1);

// ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_DMA_ACCEPT_STEAL: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_DMA_ACCEPT_STEAL: FAIL (%0d errors)", errors);
    end
  end

endmodule

`default_nettype wire
