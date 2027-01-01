
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// The steady-state DOS file-read pipeline priced per cycle through the real pc9821_ata and pc9821_block_io with a parameterised HPS host model (block_io's default SERIAL_REQ=0 engine, which queues a request behind a streaming read-ahead burst; the top level builds block_share's SERIAL_REQ=1 engine, which does not), for 32-sector reads at an insw cadence (one 16-bit word per 9 clk_sys and a task-file byte per 5, the costs tb_pc9821_ata_iowait measures through the real pc9821_iobus, + loop/INT overhead) under three cadences (one READ SECTORS, one READ MULTIPLE, a per-sector-command loop) x latency {0, 50, 200, 4600} x stream cost {1, 8} clk/word: every cycle is sorted into the per-word PIO handshake, the guest's inter-sector gap, the command's block-fetch stall or the mid-stream read-ahead stall, and the run reports clk/sector and KB/s at 50 MHz. It pins that a streaming read is DRAIN-bound even at the measured 4600-clk HPS latency: at each stream cost w the READ SECTORS run must land under the midpoint between the guest's own drain floor (256 x (9 + 2) = 2816 clk/sector) and the 4600 + 256 x w clk/sector a handshake-per-512-byte adapter is bound to (4856 at w=1, 6648 at w=8, the bench's own arithmetic), and that the interrupt cadence stays NP2kai's (one per sector for READ SECTORS, one per block for READ MULTIPLE) with every word byte-exact.

module tb_pc9821_ata_throughput;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  // ==== the drive: the real task file + PIO serializer and the real block adapter ====
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  wire block_read, block_write;
  wire [31:0] block_lba;
  wire block_done, block_error, block_buf_we;
  wire [7:0] block_buf_addr;
  wire [15:0] block_buf_data;
  wire [7:0] block_rd_addr;
  wire [15:0] block_rd_data;
  wire irq;
  wire [7:0] dbg_state;
  wire [31:0] dbg_cmd;

  wire mounted, readonly;
  wire [31:0] capacity;
  wire adapter_busy;
  wire [31:0] dbg_hps_cycles;

  // ==== the HPS side of the adapter ====
  wire [31:0] sd_lba;
  wire [5:0]  sd_blk_cnt;
  wire sd_rd, sd_wr;
  wire [15:0] sd_buff_din;
  reg        sd_ack = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;

  reg img_mounted = 0, img_readonly = 0;
  reg [63:0] img_size = 64'd512 * 64'd100000;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata ata (

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(irq), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd)
  );

  pc9821_block_io block_io (
      .clk(clk), .rst_n(rst_n),
      .img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .req_read(block_read), .req_write(block_write), .req_lba(block_lba),
      .req_window(1'b1), .win_flush(img_mounted),
      .req_done(block_done), .req_error(block_error),
      .buf_we(block_buf_we), .buf_addr(block_buf_addr), .buf_data(block_buf_data),
      .buf_rd_addr(block_rd_addr), .buf_rd_data(block_rd_data),
      .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt),
      .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr),
      .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din),
      .busy(adapter_busy),
      .dbg_hps_cycles(dbg_hps_cycles)
  );

  // ==== the HPS host model ====
  integer hps_lat = 0;
  integer word_clk = 1;
  integer host_reqs = 0;
  integer host_blocks_total = 0;

  function [15:0] sector_word_for(input [31:0] lba, input [7:0] index);
    begin
      sector_word_for = {
          lba[7:0] ^ {index[6:0], 1'b1},
          lba[7:0] ^ {index[6:0], 1'b0}
      };
    end
  endfunction

  integer host_i, host_words, host_blocks;
  reg [31:0] host_lba;

  always @(negedge clk) begin
    sd_buff_wr = 0;
    if (!sd_ack) begin
      if (sd_rd) begin
        host_lba    = sd_lba;
        host_blocks = sd_blk_cnt + 1;
        host_words  = host_blocks * 256;
        host_reqs   = host_reqs + 1;
        host_blocks_total = host_blocks_total + host_blocks;
        repeat (hps_lat) @(negedge clk);
        sd_ack = 1;
        for (host_i = 0; host_i < host_words; host_i = host_i + 1) begin
          sd_buff_wr   = 1;
          sd_buff_addr = host_i[12:0];
          sd_buff_dout = sector_word_for(host_lba + (host_i >> 8), host_i[7:0]);
          @(negedge clk);
          sd_buff_wr = 0;
          repeat (word_clk - 1) @(negedge clk);
        end
        sd_ack = 0;
      end else if (sd_wr) begin
        host_reqs = host_reqs + 1;
        host_blocks_total = host_blocks_total + 1;
        repeat (hps_lat) @(negedge clk);
        sd_ack = 1;
        repeat (256) @(negedge clk);
        sd_ack = 0;
      end
    end
  end

  // ==== cycle accounting: every measured cycle lands in exactly one bucket ====
  localparam P_NONE = 3'd0, P_PIO = 3'd1, P_REP = 3'd2, P_INT = 3'd3,
             P_CMD = 3'd4, P_WAIT_CMD = 3'd5, P_WAIT_RA = 3'd6;
  reg [2:0] phase = P_NONE;
  reg measuring = 0;
  integer cyc_pio = 0, cyc_rep = 0, cyc_int = 0,
          cyc_cmd = 0, cyc_wait_cmd = 0, cyc_wait_ra = 0, cyc_unacc = 0;
  integer run_cyc = 0;
  integer overlap_cyc = 0;

  always @(posedge clk) if (rst_n && measuring) begin
    run_cyc = run_cyc + 1;
    case (phase)
      P_PIO:      cyc_pio      = cyc_pio + 1;
      P_REP:      cyc_rep      = cyc_rep + 1;
      P_INT:      cyc_int      = cyc_int + 1;
      P_CMD:      cyc_cmd      = cyc_cmd + 1;
      P_WAIT_CMD: cyc_wait_cmd = cyc_wait_cmd + 1;
      P_WAIT_RA:  cyc_wait_ra  = cyc_wait_ra + 1;
      default:    cyc_unacc    = cyc_unacc + 1;
    endcase
    if (adapter_busy && dbg_state[0]) overlap_cyc = overlap_cyc + 1;
  end

  // ==== CHECKS ====
  task clear_buckets;
    begin
      cyc_pio = 0; cyc_rep = 0; cyc_int = 0;
      cyc_cmd = 0; cyc_wait_cmd = 0; cyc_wait_ra = 0; cyc_unacc = 0;
      run_cyc = 0; overlap_cyc = 0;
    end
  endtask

  integer errors = 0;
  task fail(input [8*128-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== the guest: the DOS driver's `insw` loop over the real port bytes ====
  localparam WORD_CYCLES = 9;
  localparam TF_CYCLES   = 5;
  localparam REP_EXTRA   = 2;
  localparam INT_CYCLES  = 60;

  task lane_read(input [15:0] addr, output [7:0] data);
    begin
      io_addr = addr;
      io_rd = 1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  task tf_read(input [15:0] addr, output [7:0] data);
    begin
      io_addr = addr;
      io_rd = 1;
      #1 data = io_dout;
      @(negedge clk);
      io_rd = 0;
      repeat (TF_CYCLES - 1) @(negedge clk);
    end
  endtask

  task tf_write(input [15:0] addr, input [7:0] data);
    begin
      io_addr = addr;
      io_din = data;
      io_wr = 1;
      @(negedge clk);
      io_wr = 0;
      repeat (TF_CYCLES - 1) @(negedge clk);
    end
  endtask

  task read_pio_word(output [15:0] data);
    reg [7:0] lo, hi;
    begin
      phase = P_PIO;
      lane_read(16'h0640, lo);
      lane_read(16'h0641, hi);
      repeat (WORD_CYCLES - 2) @(negedge clk);
      data = {hi, lo};
      phase = P_REP;
      repeat (REP_EXTRA) @(negedge clk);
    end
  endtask

  task int_service;
    reg [7:0] status;
    begin
      phase = P_INT;
      repeat (INT_CYCLES) @(negedge clk);
      tf_read(16'h064E, status);
    end
  endtask

  task wait_drq(input [2:0] bucket);
    reg [7:0] status;
    integer n;
    begin
      phase = bucket;
      n = 0;
      status = 8'h00;
      while (!status[3] && n < 1000000) begin
        tf_read(16'h074C, status);
        phase = bucket;
        n = n + 1;
      end
      if (!status[3]) fail("DRQ timeout");
    end
  endtask

  task setup_command(input [7:0] count, input [31:0] lba, input [7:0] cmd);
    begin
      phase = P_CMD;
      tf_write(16'h0644, count);
      tf_write(16'h0646, lba[7:0]);
      tf_write(16'h0648, lba[15:8]);
      tf_write(16'h064A, lba[23:16]);
      tf_write(16'h064C, 8'hE0);
      tf_write(16'h064E, cmd);
    end
  endtask

  integer irq_seen = 0;
  reg irq_prev = 0;
  always @(posedge clk) begin
    irq_prev <= irq;
    if (irq && !irq_prev) irq_seen = irq_seen + 1;
  end

  task drain_sectors(input integer count, input integer irq_every,
                     input [31:0] lba, input integer first_is_cmd_wait);
    integer s, w;
    reg [15:0] word_value;
    begin
      for (s = 0; s < count; s = s + 1) begin
        wait_drq((s == 0 && first_is_cmd_wait) ? P_WAIT_CMD : P_WAIT_RA);
        if ((s % irq_every) == 0) int_service();
        for (w = 0; w < 256; w = w + 1) begin
          read_pio_word(word_value);
          if (word_value !== sector_word_for(lba + s, w[7:0]))
            fail("sector data mismatch");
        end
      end
    end
  endtask

  // ==== the runs ====
  localparam integer SECTORS = 32;
  integer irq_before, reqs_before, blocks_before;

  task start_measuring;
    begin
      irq_before = irq_seen;
      reqs_before = host_reqs;
      blocks_before = host_blocks_total;
      clear_buckets();
      measuring = 1;
    end
  endtask

  task run_stream(input [7:0] cmd, input [7:0] blk, input [31:0] lba);
    begin
      if (blk != 8'd1) begin
        phase = P_CMD;
        tf_write(16'h0644, blk);
        tf_write(16'h064E, 8'hC6);
        int_service();
      end
      start_measuring();
      setup_command(SECTORS[7:0], lba, cmd);
      drain_sectors(SECTORS, blk, lba, 1'b1);
      @(negedge clk);
      measuring = 0;
    end
  endtask

  task run_per_sector(input [31:0] lba);
    integer s;
    begin
      start_measuring();
      for (s = 0; s < SECTORS; s = s + 1) begin
        setup_command(8'd1, lba + s, 8'h20);
        drain_sectors(1, 1, lba + s, 1'b1);
      end
      @(negedge clk);
      measuring = 0;
    end
  endtask

  integer ps_bound_w1 = 0, ps_bound_w8 = 0;
  localparam integer HPS_LAT_BOUND = 4600;
  localparam integer DRAIN_FLOOR   = 256 * (WORD_CYCLES + REP_EXTRA);
  localparam integer PS_BOUND_W1   = (DRAIN_FLOOR + HPS_LAT_BOUND + 256 * 1) / 2;
  localparam integer PS_BOUND_W8   = (DRAIN_FLOOR + HPS_LAT_BOUND + 256 * 8) / 2;

  task report(input integer which, input integer lat, input integer wclk,
              input integer blk, input integer irqs);
    integer total, mbps_x100, ps_x100, ps, kbs;
    reg [8*24-1:0] name;
    begin
      total = cyc_pio + cyc_rep + cyc_int + cyc_cmd + cyc_wait_cmd + cyc_wait_ra + cyc_unacc;
      if (total != run_cyc) begin
        $display("FAIL bucket sum %0d != wall %0d (phase accounting drift)", total, run_cyc);
        errors = errors + 1;
      end
      name = (which == 0) ? "read-sectors" :
             (which == 1) ? "read-multiple" : "per-sector-cmd";
      ps = run_cyc / SECTORS;
      ps_x100 = (run_cyc * 100) / SECTORS;
      kbs = (SECTORS * 512 * 50000) / run_cyc;
      mbps_x100 = (SECTORS * 512 * 50 * 100) / run_cyc;
      $display("TPRUN %0s lat=%0d word=%0d blk=%0d: cycles=%0d per_sector=%0d.%02d KBps=%0d MBps=%0d.%02d",
               name, lat, wclk, blk, run_cyc,
               ps_x100 / 100, ps_x100 % 100, kbs,
               mbps_x100 / 100, mbps_x100 % 100);
      $display("TPBRK %0s lat=%0d word=%0d blk=%0d: pio=%0d rep=%0d int_gap=%0d cmd=%0d wait_cmd=%0d wait_ra=%0d overlap=%0d host_reqs=%0d host_blocks=%0d irq=%0d (want %0d)",
               name, lat, wclk, blk, cyc_pio, cyc_rep, cyc_int, cyc_cmd,
               cyc_wait_cmd, cyc_wait_ra, overlap_cyc,
               host_reqs - reqs_before, host_blocks_total - blocks_before,
               irq_seen - irq_before, irqs);
      if ((irq_seen - irq_before) != irqs)
        fail("interrupt count off the NP2kai cadence");
      if (which == 0 && lat == 4600) begin
        if (wclk == 1) ps_bound_w1 = ps;
        if (wclk == 8) ps_bound_w8 = ps;
      end
    end
  endtask

  task scenario(input integer which, input integer lat, input integer wclk,
                input [7:0] blk);
    begin
      hps_lat  = lat;
      word_clk = wclk;
      case (which)
        0: run_stream(8'h20, 1, 32'h1000);
        1: run_stream(8'hC4, blk, 32'h2000);
        2: run_per_sector(32'h3000);
      endcase
      report(which, lat, wclk, blk, (which == 1) ? (SECTORS / blk) : SECTORS);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    @(negedge clk);
    img_mounted = 1;
    @(negedge clk);
    img_mounted = 0;
    repeat (80) @(negedge clk);
    phase = P_CMD;
    tf_write(16'h0432, 8'h00);

    scenario(0, 0,   1, 8'd1);
    scenario(1, 0,   1, 8'd8);
    scenario(2, 0,   1, 8'd1);
    scenario(0, 50,  1, 8'd1);
    scenario(1, 50,  1, 8'd8);
    scenario(2, 50,  1, 8'd1);
    scenario(0, 200, 1, 8'd1);
    scenario(1, 200, 1, 8'd8);
    scenario(2, 200, 1, 8'd1);
    scenario(0, 4600, 1, 8'd1);
    scenario(1, 4600, 1, 8'd8);
    scenario(2, 4600, 1, 8'd1);
    scenario(0, 4600, 8, 8'd1);
    scenario(1, 4600, 8, 8'd8);
    scenario(2, 4600, 8, 8'd1);

    // ==== bounds: what this bench is about ====
    $display("BOUND read-sectors lat=4600: per_sector word=1 %0d (bound %0d) word=8 %0d (bound %0d)",
             ps_bound_w1, PS_BOUND_W1, ps_bound_w8, PS_BOUND_W8);
    if (ps_bound_w1 == 0 || ps_bound_w8 == 0) begin
      $display("FAIL the bound runs never reported");
      errors = errors + 1;
    end
    if (ps_bound_w1 > PS_BOUND_W1) begin
      $display("FAIL a streaming read at the measured HPS latency is fetch-bound (%0d clk/sector at word=1, bound %0d): the per-handshake latency is not amortised", ps_bound_w1, PS_BOUND_W1);
      errors = errors + 1;
    end
    if (ps_bound_w8 > PS_BOUND_W8) begin
      $display("FAIL a streaming read with an 8 clk/word host is fetch-bound (%0d clk/sector, bound %0d)", ps_bound_w8, PS_BOUND_W8);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_THROUGHPUT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_THROUGHPUT: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_ATA_THROUGHPUT: TIMEOUT");
  end

endmodule
