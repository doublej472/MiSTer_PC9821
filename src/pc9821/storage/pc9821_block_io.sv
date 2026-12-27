// Moves whole blocks between pc9821_ata and MiSTer's hps_io, up to 32 per handshake.

`default_nettype none

module pc9821_block_io #(
    parameter BURST_SECTORS = 8,
    parameter SERIAL_REQ = 0,
    parameter EXT_MEDIA = 0
) (
    input wire clk,
    input wire rst_n,

    input  wire        ext_mounted,
    input  wire        ext_readonly,
    input  wire [31:0] ext_capacity,

    input  wire        img_mounted,
    input  wire        img_readonly,
    input  wire [63:0] img_size,
    input  wire        win_flush,
    output reg         mounted,
    output wire        readonly,
    output reg  [31:0] capacity,

    input  wire        req_read,
    input  wire        req_write,
    input  wire [31:0] req_lba,
    input  wire        req_window,
    output reg         req_done,
    output reg         req_error,

    output wire        buf_we,
    output wire [ 7:0] buf_addr,
    output wire [15:0] buf_data,

    output wire [ 7:0] buf_rd_addr,
    input  wire [15:0] buf_rd_data,

    output reg  [31:0] sd_lba,
    output wire [ 5:0] sd_blk_cnt,
    output reg         sd_rd,
    output reg         sd_wr,
    input  wire        sd_ack,
    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,
    output wire [15:0] sd_buff_din,

    output wire busy,

    output reg [31:0] dbg_hps_cycles
);

  generate
    if (BURST_SECTORS > 8 || BURST_SECTORS < 1) begin : gen_burst_width_check
      initial
        $error("pc9821_block_io: BURST_SECTORS=%0d outside 1..8 -- the slot decode is three bits (sd_buff_addr[10:8]), so a window over 8 would alias slot k-8 onto slot k and replay ANOTHER sector's data to the guest",
               BURST_SECTORS);
    end
  endgenerate

  localparam [1:0] S_NONE = 2'd0, S_WAIT = 2'd1, S_STREAM = 2'd2, S_REPLAY = 2'd3;
  localparam [1:0] F_IDLE = 2'd0, F_REQ = 2'd1, F_ACKED = 2'd2;

  reg  [1:0]  serve_st;
  reg  [31:0] req_lba_q;
  reg         req_is_write;
  reg  [5:0]  req_blocks;
  reg  [31:0] hps_count;

  reg  [1:0]  fetch_st;
  reg         fetch_write;
  reg  [4:0]  fetch_total;
  reg  [12:0] words_received;
  reg         transfer_error;

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] cache_ram[0:BURST_SECTORS*256-1];
  reg [31:0] win_base;
  reg [4:0]  win_total;
  reg [BURST_SECTORS-1:0] win_mask;
  localparam integer WIN_ADDR_BITS = $clog2(BURST_SECTORS * 256);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [10:0] win_rd_idx_full = {rp_slot, rp_addr[7:0]};
  /* verilator lint_on UNUSEDSIGNAL */

  reg  [31:0] run_next;
  reg  [7:0]  run_len;

  reg         req_window_q;
  reg         fetch_win;

  wire fetch_active = (fetch_st != F_IDLE);
  wire req_owed     = (serve_st != S_NONE);

  wire [7:0]  run_len_next  = (req_window && (req_lba == run_next)) ? (run_len + 8'd1) : 8'd1;
  wire [4:0]  burst_want    = (req_window && (run_len_next >= 8'd3)) ? BURST_SECTORS[4:0] : 5'd1;
  wire        mounted_w  = EXT_MEDIA ? ext_mounted  : mounted;
  wire        readonly_w = EXT_MEDIA ? ext_readonly : readonly;
  wire [31:0] capacity_w = EXT_MEDIA ? ext_capacity : capacity;
  wire [32:0] room33        = {1'b0, capacity_w} - {1'b0, req_lba};
  wire [31:0] room          = room33[31:0];
  wire        req_past_end  = room33[32] || (room33[31:0] == 32'd0);
  wire [4:0]  burst_blocks  = (room < {27'd0, burst_want}) ? room[4:0] : burst_want;

  wire [31:0] win_off     = req_lba - win_base;
  /* verilator lint_off WIDTHTRUNC */
  wire        win_hit_now = req_window && (win_off < {27'd0, win_total}) &&
                            win_mask[win_off[2:0]] && !req_write;
  wire [31:0] win_off_q = req_lba_q - win_base;
  wire        win_hit_q = req_window_q && (win_off_q < {27'd0, win_total}) &&
                          win_mask[win_off_q[2:0]] && !req_is_write;
  /* verilator lint_on WIDTHTRUNC */

  wire req_reject = !mounted_w || req_past_end || (req_write && readonly_w);

  /* verilator lint_off PROCASSINIT */
  reg        hs_ack = 1'b0, hs_wr = 1'b0;
  reg [12:0] hs_addr = 13'd0;
  reg [15:0] hs_dout = 16'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    hs_ack  <= sd_ack;
    hs_wr   <= sd_buff_wr;
    hs_addr <= sd_buff_addr;
    hs_dout <= sd_buff_dout;
  end

  wire [12:0] fetch_span = {fetch_total, 8'd00};
  // An acknowledge counts only after it was seen low: one can still be high from a transfer a reset abandoned.
  reg  ack_armed;
  wire own_ack = hs_ack && ack_armed;
  wire stream_word = fetch_active && own_ack && !fetch_write && hs_wr;
  wire valid_buffer_word = stream_word && (hs_addr < fetch_span);
  wire current_buffer_error = stream_word &&
      ((hs_addr >= fetch_span) || (words_received == fetch_span));
  wire all_words_received = (words_received == fetch_span) ||
                            (valid_buffer_word && words_received == (fetch_span - 13'd1));

  reg        rp_run;
  reg  [2:0] rp_slot;
  reg  [8:0] rp_addr;
  reg        replay_out_valid;
  reg  [7:0] replay_out_addr;
  reg [15:0] cache_q;

  wire replay_last = replay_out_valid && (replay_out_addr == 8'd255);
  wire slot0_done = valid_buffer_word && (words_received == 13'd255);
  wire fetch_ack_done = fetch_active && (fetch_st == F_ACKED) && !own_ack;

  wire eject = img_mounted && (img_size < 64'd512);
  wire wr_withdraw = img_mounted && !eject && fetch_write && (fetch_st == F_REQ);

  wire serve_stream = (serve_st == S_STREAM) && !fetch_write;
  assign buf_we   = serve_stream ? stream_word : ((serve_st == S_REPLAY) && replay_out_valid);
  assign buf_addr = (serve_st == S_REPLAY) ? replay_out_addr : hs_addr[7:0];
  assign buf_data = (serve_st == S_REPLAY) ? cache_q : hs_dout;

  assign buf_rd_addr = sd_buff_addr[7:0];
  assign sd_buff_din = buf_rd_data;

  reg [5:0] sd_blk_cnt_r;
  assign sd_blk_cnt = sd_blk_cnt_r;

  assign busy = req_owed || fetch_active;
`ifdef VERILATOR
  always @(posedge clk)
    if (SERIAL_REQ && rst_n && (req_read || req_write) && busy)
      $error("pc9821_block_io: SERIAL_REQ engine got a request while busy (serve %0d, fetch %0d)",
             serve_st, fetch_st);
`endif

  // synthesis translate_off
  always @(posedge clk)
    if (rst_n) begin
      if (req_read && req_write)
        $fatal(1, "pc9821_block_io %m: req_read and req_write together");
      if ((req_read || req_write) && req_owed && !eject)
        $fatal(1, "pc9821_block_io %m: a request while one is owed (serve %0d): it would be dropped without a done", serve_st);
    end
  // synthesis translate_on

  /* verilator lint_off PROCASSINIT */
  reg readonly_r = 1'b1;
  /* verilator lint_on PROCASSINIT */
  assign readonly = readonly_r;
  initial begin
    mounted  = 1'b0;
    capacity = 32'd0;
  end

  always @(posedge clk) begin
    if (!EXT_MEDIA && img_mounted) begin
      mounted  <= (img_size >= 64'd512);
      readonly_r <= img_readonly;
      capacity <= (|img_size[63:41]) ? 32'hFFFFFFFF : img_size[40:9];
    end
  end

  task automatic start_read_fetch(input [31:0] lba, input [5:0] blocks, input use_win);
    begin
      fetch_st       <= F_REQ;
      ack_armed      <= 1'b0;
      fetch_write    <= 1'b0;
      fetch_total    <= blocks[4:0];
      fetch_win      <= use_win;
      sd_lba         <= lba;
      sd_rd          <= 1'b1;
      sd_wr          <= 1'b0;
      sd_blk_cnt_r   <= blocks - 6'd1;
      words_received <= 13'd0;
      transfer_error <= 1'b0;
      if (use_win) begin
        win_base     <= lba;
        win_total    <= blocks[4:0];
        win_mask     <= {BURST_SECTORS{1'b0}};
      end
      serve_st       <= S_STREAM;
    end
  endtask

  task automatic start_write_fetch(input [31:0] lba);
    begin
      fetch_st       <= F_REQ;
      ack_armed      <= 1'b0;
      fetch_write    <= 1'b1;
      fetch_total    <= 5'd1;
      fetch_win      <= 1'b0;
      sd_lba         <= lba;
      sd_rd          <= 1'b0;
      sd_wr          <= 1'b1;
      sd_blk_cnt_r   <= 6'd0;
      words_received <= 13'd0;
      transfer_error <= 1'b0;
      win_total      <= 5'd0;
      win_mask       <= {BURST_SECTORS{1'b0}};
      serve_st       <= S_STREAM;
    end
  endtask

  task automatic complete(input err);
    begin
      req_done        <= 1'b1;
      req_error       <= err;
      serve_st        <= S_NONE;
      dbg_hps_cycles  <= hps_count;
    end
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      serve_st     <= S_NONE;
      req_lba_q    <= 32'd0;
      req_is_write <= 1'b0;
      req_blocks   <= 6'd0;
      req_done     <= 1'b0;
      req_error    <= 1'b0;
      fetch_st     <= F_IDLE;
      ack_armed    <= 1'b0;
      fetch_write  <= 1'b0;
      fetch_total  <= 5'd1;
      // sd_lba keeps its value: the host reads it after the op
      // (sys/hps_io.sv:441 `2: io_dout <= sd_lba[sdn_r][15:0];`). Cleared, a taken write would go to sector 0.
      sd_rd        <= 1'b0;
      sd_wr        <= 1'b0;
      sd_blk_cnt_r <= 6'd0;
      words_received <= 13'd0;
      transfer_error <= 1'b0;
      win_base     <= 32'd0;
      win_total    <= 5'd0;
      win_mask     <= {BURST_SECTORS{1'b0}};
      run_next     <= 32'd0;
      run_len      <= 8'd0;
      req_window_q <= 1'b0;
      fetch_win    <= 1'b0;
      rp_run           <= 1'b0;
      rp_slot          <= 3'd0;
      rp_addr          <= 9'd0;
      replay_out_valid <= 1'b0;
      replay_out_addr  <= 8'd0;
      cache_q          <= 16'd0;
      hps_count      <= 32'd0;
      dbg_hps_cycles <= 32'd0;
    end else begin
      req_done  <= 1'b0;
      req_error <= 1'b0;

      if (eject) begin
        rp_run           <= 1'b0;
        replay_out_valid <= 1'b0;
      end else begin
        cache_q <= cache_ram[win_rd_idx_full[WIN_ADDR_BITS-1:0]];
        if (rp_run) begin
          replay_out_valid <= 1'b1;
          replay_out_addr  <= rp_addr[7:0];
          if (rp_addr == 9'd255) rp_run <= 1'b0;
          else rp_addr <= rp_addr + 9'd1;
        end else replay_out_valid <= 1'b0;
      end

      if (req_owed)
        hps_count <= (hps_count == 32'hFFFFFFFF) ? hps_count : hps_count + 32'd1;
      else
        hps_count <= 32'd0;

      if (stream_word) begin
        if ((hs_addr >= fetch_span) || (words_received == fetch_span))
          transfer_error <= 1'b1;
        else
          words_received <= words_received + 13'd1;
      end
      if (valid_buffer_word && fetch_win) begin
        cache_ram[hs_addr[WIN_ADDR_BITS-1:0]] <= hs_dout;
        /* verilator lint_off WIDTHTRUNC */
        if (hs_addr[7:0] == 8'd255)
          win_mask[hs_addr[10:8]] <= 1'b1;
        /* verilator lint_on WIDTHTRUNC */
      end

      if (win_flush) begin
        win_mask  <= {BURST_SECTORS{1'b0}};
        win_total <= 5'd0;
      end

      if (eject) begin
        fetch_st       <= F_IDLE;
        sd_rd          <= 1'b0;
        sd_wr          <= 1'b0;
        words_received <= 13'd0;
        transfer_error <= 1'b0;
        rp_run         <= 1'b0;
        if (req_owed) complete(1'b1);
        else if (req_read || req_write) complete(1'b1);
      end else begin
        case (fetch_st)
          F_IDLE: begin
            sd_rd <= 1'b0;
            sd_wr <= 1'b0;
          end
          F_REQ: begin
            if (!hs_ack) ack_armed <= 1'b1;
            if (own_ack) begin
              sd_rd <= 1'b0;
              sd_wr <= 1'b0;
              fetch_st <= F_ACKED;
            end else if (wr_withdraw) begin
              sd_wr    <= 1'b0;
              fetch_st <= F_IDLE;
              if (req_owed) complete(1'b1);
            end
          end
          default: begin
            if (!own_ack) begin
              fetch_st <= F_IDLE;
              words_received <= 13'd0;
              transfer_error <= 1'b0;
            end
          end
        endcase

        if (req_owed) begin
          if ((serve_st == S_STREAM) && (fetch_total > 5'd1) && slot0_done)
            complete(transfer_error || current_buffer_error);
          else if ((serve_st == S_STREAM) && fetch_ack_done)
            complete(fetch_write ? 1'b0 :
                     (transfer_error || current_buffer_error || !all_words_received));
          else if ((serve_st == S_REPLAY) && replay_last)
            complete(1'b0);
        end

        if (!SERIAL_REQ && (serve_st == S_WAIT)) begin
          if (win_hit_q) begin
            serve_st <= S_REPLAY;
            rp_slot  <= win_off_q[2:0];
            rp_addr  <= 9'd0;
            rp_run   <= 1'b1;
          end else if (!fetch_active) begin
            if (req_is_write) start_write_fetch(req_lba_q);
            else start_read_fetch(req_lba_q, req_blocks, req_window_q);
          end
        end

        if ((req_read || req_write) && (serve_st == S_NONE)) begin
          if (req_reject) begin
            req_done  <= 1'b1;
            req_error <= 1'b1;
          end else begin
            req_lba_q    <= req_lba;
            req_is_write <= req_write;
            req_window_q <= req_window;
            if (req_write) begin
              req_blocks <= 6'd1;
            end else begin
              req_blocks <= {1'd0, burst_blocks};
              if (req_window) begin
                run_len  <= run_len_next;
                run_next <= req_lba + 32'd1;
              end
            end
            if (win_hit_now) begin
              serve_st <= S_REPLAY;
              rp_slot  <= win_off[2:0];
              rp_addr  <= 9'd0;
              rp_run   <= 1'b1;
            end else if (SERIAL_REQ || !fetch_active) begin
              if (req_write) start_write_fetch(req_lba);
              else start_read_fetch(req_lba, {1'd0, burst_blocks}, req_window);
            end else begin
              serve_st <= S_WAIT;
            end
          end
        end
      end
    end
  end

endmodule

`default_nettype wire
