// One HPS block engine shared by the hard disks and both floppy drives (docs/dev/trade-candidates.md T9). The real
// machine overlaps FDC and IDE transfers (NP2kai io/fdc.c:88, cbus/ideio.c:306-321).

`default_nettype none

module pc9821_block_share (
    input wire clk,
    input wire rst_n,

    input  wire        a_img_mounted,
    input  wire        a_img_readonly,
    input  wire [63:0] a_img_size,
    output reg         a_mounted,
    output wire        a_readonly,
    output reg  [31:0] a_capacity,

    input  wire        a_req_read,
    input  wire        a_req_write,
    // a_req_lba and a_req_unit hold from a request until its a_req_done (checked below).
    input  wire [31:0] a_req_lba,
    input  wire        a_req_window,
    input  wire        a_req_unit,
    output wire        a_req_done,
    output wire        a_req_error,
    output wire        a_busy,
    output wire        a_buf_we,
    output wire [ 7:0] a_buf_addr,
    output wire [15:0] a_buf_data,
    output wire [ 7:0] a_buf_rd_addr,
    input  wire [15:0] a_buf_rd_data,

    output wire [31:0] a_sd_lba,
    output wire [ 5:0] a_sd_blk_cnt,
    output wire        a_sd_rd,
    output wire        a_sd_wr,
    input  wire        a_sd_ack,
    output wire [15:0] a_sd_buff_din,

    input  wire        d_img_mounted,
    input  wire        d_img_readonly,
    input  wire [63:0] d_img_size,
    output wire [31:0] d_sd_lba,
    output wire [ 5:0] d_sd_blk_cnt,
    output wire        d_sd_rd,
    output wire        d_sd_wr,
    input  wire        d_sd_ack,
    output wire [15:0] d_sd_buff_din,

    input  wire        b_img_mounted,
    input  wire        b_img_readonly,
    input  wire [63:0] b_img_size,

    input  wire        b_req_read,
    input  wire        b_req_write,
    input  wire [15:0] b_req_lba,
    input  wire        b_req_slot,
    output wire        b_req_done,
    output wire        b_req_error,
    output wire        b_busy,
    output wire        b_buf_we,
    output wire [ 7:0] b_buf_addr,
    output wire [15:0] b_buf_data,
    output wire [ 7:0] b_buf_rd_addr,
    input  wire [15:0] b_buf_rd_data,

    output wire [31:0] b_sd_lba,
    output wire [ 5:0] b_sd_blk_cnt,
    output wire        b_sd_rd,
    output wire        b_sd_wr,
    input  wire        b_sd_ack,
    output wire [15:0] b_sd_buff_din,

    input  wire        c_img_mounted,
    input  wire        c_img_readonly,
    input  wire [63:0] c_img_size,

    output wire [31:0] c_sd_lba,
    output wire [ 5:0] c_sd_blk_cnt,
    output wire        c_sd_rd,
    output wire        c_sd_wr,
    input  wire        c_sd_ack,
    output wire [15:0] c_sd_buff_din,

    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,

    output wire [31:0] dbg_hps_cycles
);

  localparam [16:0] CAP_SAT = 17'h10000;
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic [16:0] cap_sat(input [63:0] size);
    begin
      if (|size[63:41])        cap_sat = CAP_SAT;
      else if (|size[40:25])   cap_sat = CAP_SAT;
      else if (size[24:9] == 16'd0) cap_sat = 17'd0;
      else                     cap_sat = {1'b0, size[24:9]} + {16'd0, |size[8:0]};
    end
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  reg        b_readonly;
  reg [16:0] b_capacity;
  reg        c_readonly;
  reg [16:0] c_capacity;

  /* verilator lint_off PROCASSINIT */
  reg a_readonly_r = 1'b1;
  reg d_readonly   = 1'b1;
  /* verilator lint_on PROCASSINIT */
  reg [31:0] d_capacity;
  assign a_readonly = a_readonly_r;
  initial begin
    a_mounted  = 1'b0;
    a_capacity = 32'd0;
    d_capacity = 32'd0;
    b_readonly = 1'b1;
    b_capacity = 17'd0;
    c_readonly = 1'b1;
    c_capacity = 17'd0;
  end

  wire [16:0] b_cap_d = cap_sat(b_img_size);
  wire [16:0] c_cap_d = cap_sat(c_img_size);

  always @(posedge clk) begin
    if (a_img_mounted) begin
      a_mounted  <= (a_img_size >= 64'd512);
      a_readonly_r <= a_img_readonly;
      a_capacity <= (|a_img_size[63:41]) ? 32'hFFFFFFFF : a_img_size[40:9];
    end
    if (d_img_mounted) begin
      d_readonly <= d_img_readonly;
      d_capacity <= (|d_img_size[63:41]) ? 32'hFFFFFFFF : d_img_size[40:9];
    end
    if (b_img_mounted) begin
      b_readonly <= b_img_readonly;
      b_capacity <= b_cap_d;
    end
    if (c_img_mounted) begin
      c_readonly <= c_img_readonly;
      c_capacity <= c_cap_d;
    end
  end

  localparam [1:0] ARB_IDLE = 2'd0,
                   ARB_META = 2'd1,
                   ARB_REQ  = 2'd2,
                   ARB_HELD = 2'd3;

  reg [1:0]  arb;
  reg        owner;
  reg        owner_slot;
  reg        last_owner;
  reg        eng_owner;
  reg        eng_slot;
  reg        eng_loaded;

  wire [1:0] eng_sel   = {eng_owner, eng_slot};
  wire [1:0] owner_sel = (arb == ARB_META) ? {owner, owner_slot} : eng_sel;
  wire [1:0] grant_sel = grant_b_now ? {1'b1, b_pend_slot} : {1'b0, a_req_unit};

  reg        a_pend;
  reg        a_pend_write;
  reg        b_pend;
  reg        b_pend_write;
  reg [15:0] b_pend_lba;
  reg        b_pend_slot;

  reg        w_kill;
  reg        w_kill_done;
  wire       b_mnt_take  = b_req_slot  ? c_img_mounted : b_img_mounted;
  wire       b_mnt_pend  = b_pend_slot ? c_img_mounted : b_img_mounted;
  reg        a_kill;
  reg        a_kill_done;
  wire       a_mnt_take  = a_req_unit  ? d_img_mounted : a_img_mounted;

  reg [31:0] grant_lba;
  reg        grant_write;

  wire a_want = a_pend;
  wire b_want = b_pend;
  wire grant_a_now = a_want && (!b_want || !last_owner);
  wire grant_b_now = b_want && (!a_want ||  last_owner);
  wire granting    = (arb == ARB_IDLE) && (a_want || b_want);
  wire grant_a     = granting && grant_a_now;
  wire grant_b     = granting && grant_b_now;

  wire        md_mount    = owner_sel[1] ? (owner_sel[0] ? c_img_mounted  : b_img_mounted)
                                         : (owner_sel[0] ? d_img_mounted  : a_img_mounted);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [63:0] md_size     = owner_sel[1] ? (owner_sel[0] ? c_img_size     : b_img_size)
                                         : (owner_sel[0] ? d_img_size     : a_img_size);
  /* verilator lint_on UNUSEDSIGNAL */
  wire        md_readonly = owner_sel[1] ? (owner_sel[0] ? c_img_readonly : b_img_readonly)
                                         : (owner_sel[0] ? d_img_readonly : a_img_readonly);
  wire [31:0] md_capacity = owner_sel[1] ? (owner_sel[0] ? {15'd0, c_capacity} : {15'd0, b_capacity})
                                         : (owner_sel[0] ? d_capacity : a_capacity);
  wire        md_latch_ro = owner_sel[1] ? (owner_sel[0] ? c_readonly     : b_readonly)
                                         : (owner_sel[0] ? d_readonly     : a_readonly);
  wire        md_inplace  = md_mount;

  wire bio_img_mounted;
  wire [63:0] bio_img_size;
  wire bio_img_readonly;
  wire bio_req_read;
  wire bio_req_write;
  wire [31:0] bio_req_lba;
  wire bio_sd_ack;

  wire bio_req_window = !eng_owner && a_req_window;

  reg  win_unit;
  wire win_unit_change = (arb == ARB_META) && !owner && (owner_slot != win_unit);
  wire bio_win_flush  = (a_img_mounted && !win_unit) || (d_img_mounted && win_unit) ||
                        win_unit_change;

  assign bio_img_mounted  = md_inplace;
  wire        md_cap_zero = owner_sel[1] ? (owner_sel[0] ? (c_cap_d == 17'd0) : (b_cap_d == 17'd0))
                                         : (md_size[63:9] == 55'd0);
  assign bio_img_size     = md_cap_zero ? 64'd0 : 64'd512;
  assign bio_img_readonly = md_readonly;

  wire b_mnt_grant = owner_slot ? c_img_mounted : b_img_mounted;
  wire kill_now    = (arb == ARB_REQ) && owner && grant_write && (w_kill || b_mnt_grant);
  wire a_mnt_grant = owner_slot ? d_img_mounted : a_img_mounted;
  wire a_kill_now  = (arb == ARB_REQ) && !owner && grant_write && (a_kill || a_mnt_grant);
  assign bio_req_read  = (arb == ARB_REQ) && !grant_write;
  assign bio_req_write = (arb == ARB_REQ) &&  grant_write && !kill_now && !a_kill_now;
  assign bio_req_lba   = grant_lba;

  wire        bio_busy;
  wire        bio_req_done;
  wire        bio_req_error;
  wire        bio_buf_we;
  wire [ 7:0] bio_buf_addr;
  wire [15:0] bio_buf_data;
  wire [ 7:0] bio_buf_rd_addr;
  wire [31:0] bio_sd_lba;
  wire [ 5:0] bio_sd_blk_cnt;
  wire        bio_sd_rd;
  wire        bio_sd_wr;
  wire [15:0] bio_sd_buff_din;

  // hps_io reads a write's words from the slot it acknowledges
  // (sys/hps_io.sv:362 `'h0X18: begin sd_ack <= disk[VD:0]; sdn_ack <= io_din[11:8]; end`), which a reset here does
  // not end.
  wire fdd_rd_sel = b_sd_ack | c_sd_ack;

  pc9821_block_io #(.SERIAL_REQ(1), .EXT_MEDIA(1)) engine (
      .clk(clk), .rst_n(rst_n),
      .ext_mounted(1'b1), .ext_readonly(md_latch_ro), .ext_capacity(md_capacity),
      .img_mounted(bio_img_mounted), .img_readonly(bio_img_readonly), .img_size(bio_img_size),
      /* verilator lint_off PINCONNECTEMPTY */
      .mounted(), .readonly(), .capacity(),
      /* verilator lint_on PINCONNECTEMPTY */
      .req_read(bio_req_read), .req_write(bio_req_write), .req_lba(bio_req_lba),
      .req_window(bio_req_window), .win_flush(bio_win_flush),
      .req_done(bio_req_done), .req_error(bio_req_error),
      .buf_we(bio_buf_we), .buf_addr(bio_buf_addr), .buf_data(bio_buf_data),
      .buf_rd_addr(bio_buf_rd_addr), .buf_rd_data(fdd_rd_sel ? b_buf_rd_data : a_buf_rd_data),
      .sd_lba(bio_sd_lba), .sd_blk_cnt(bio_sd_blk_cnt), .sd_rd(bio_sd_rd), .sd_wr(bio_sd_wr),
      .sd_ack(bio_sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .sd_buff_din(bio_sd_buff_din),
      .busy(bio_busy), .dbg_hps_cycles(dbg_hps_cycles)
  );

  // Not gated by a live request: tools/equiv/block_share_blk_cnt.sv proves no sampled value differs.
  assign a_sd_lba     = bio_sd_lba;
  assign a_sd_blk_cnt = bio_sd_blk_cnt;
  assign a_sd_rd      = (!eng_owner && !eng_slot) ? bio_sd_rd      : 1'b0;
  assign a_sd_wr      = (!eng_owner && !eng_slot) ? bio_sd_wr      : 1'b0;
  assign d_sd_lba     = bio_sd_lba;
  assign d_sd_blk_cnt = bio_sd_blk_cnt;
  assign d_sd_rd      = (!eng_owner &&  eng_slot) ? bio_sd_rd      : 1'b0;
  assign d_sd_wr      = (!eng_owner &&  eng_slot) ? bio_sd_wr      : 1'b0;
  assign b_sd_lba     = bio_sd_lba;
  assign b_sd_blk_cnt = bio_sd_blk_cnt;
  assign b_sd_rd      = (eng_owner && !eng_slot) ? bio_sd_rd      : 1'b0;
  assign b_sd_wr      = (eng_owner && !eng_slot) ? bio_sd_wr      : 1'b0;
  assign c_sd_lba     = bio_sd_lba;
  assign c_sd_blk_cnt = bio_sd_blk_cnt;
  assign c_sd_rd      = (eng_owner &&  eng_slot) ? bio_sd_rd      : 1'b0;
  assign c_sd_wr      = (eng_owner &&  eng_slot) ? bio_sd_wr      : 1'b0;
  assign bio_sd_ack   = eng_owner ? (eng_slot ? c_sd_ack : b_sd_ack) : (eng_slot ? d_sd_ack : a_sd_ack);
  assign a_sd_buff_din = bio_sd_buff_din;
  assign b_sd_buff_din = bio_sd_buff_din;
  assign c_sd_buff_din = bio_sd_buff_din;
  assign d_sd_buff_din = bio_sd_buff_din;

  assign a_buf_rd_addr = bio_buf_rd_addr;
  assign b_buf_rd_addr = bio_buf_rd_addr;

  assign a_buf_we   = bio_buf_we && !eng_owner;
  assign b_buf_we   = bio_buf_we &&  eng_owner;
  assign a_buf_addr = bio_buf_addr;
  assign a_buf_data = bio_buf_data;
  assign b_buf_addr = bio_buf_addr;
  assign b_buf_data = bio_buf_data;

  assign a_req_done  = (bio_req_done  && !eng_owner) || a_kill_done;
  assign a_req_error = (bio_req_error && !eng_owner) || a_kill_done;
  assign b_req_done  = (bio_req_done  &&  eng_owner) || w_kill_done;
  assign b_req_error = (bio_req_error &&  eng_owner) || w_kill_done;

  assign b_busy = b_pend || (owner && (arb != ARB_IDLE));
  assign a_busy = a_pend || (!owner && (arb != ARB_IDLE));

  always @(posedge clk) begin
    if (!rst_n) begin
      arb          <= ARB_IDLE;
      owner        <= 1'b0;
      owner_slot   <= 1'b0;
      last_owner   <= 1'b0;
      eng_owner    <= 1'b0;
      eng_slot     <= 1'b0;
      eng_loaded   <= 1'b0;
      a_pend       <= 1'b0;
      a_pend_write <= 1'b0;
      win_unit     <= 1'b0;
      b_pend       <= 1'b0;
      b_pend_write <= 1'b0;
      b_pend_lba   <= 16'd0;
      b_pend_slot  <= 1'b0;
      w_kill       <= 1'b0;
      w_kill_done  <= 1'b0;
      a_kill       <= 1'b0;
      a_kill_done  <= 1'b0;
      grant_lba    <= 32'd0;
      grant_write  <= 1'b0;
    end else begin
      if ((a_req_read || a_req_write) && !a_pend) begin
        a_pend       <= 1'b1;
        a_pend_write <= a_req_write;
      end
      if (b_req_read && !b_pend) begin
        b_pend       <= 1'b1;
        b_pend_write <= b_req_write;
        b_pend_lba   <= b_req_lba;
        b_pend_slot  <= b_req_slot;
      end
      w_kill_done <= kill_now;
      if (kill_now)
        w_kill <= 1'b0;
      else if ((b_req_read && !b_pend && b_req_write && b_mnt_take) ||
               (b_pend && b_pend_write && b_mnt_pend) ||
               (owner && grant_write && (arb == ARB_META) && b_mnt_grant))
        w_kill <= 1'b1;
      a_kill_done <= a_kill_now;
      if (a_kill_now)
        a_kill <= 1'b0;
      else if ((a_req_write && !a_pend && a_mnt_take) ||
               (a_pend && a_pend_write && a_mnt_take) ||
               (!owner && grant_write && (arb == ARB_META) && a_mnt_grant))
        a_kill <= 1'b1;

      case (arb)
        ARB_IDLE: if (a_want || b_want) begin
          owner       <= grant_b_now;
          owner_slot  <= grant_b_now ? b_pend_slot : a_req_unit;
          last_owner  <= grant_b_now;
          grant_lba   <= grant_b_now ? {16'd0, b_pend_lba} : a_req_lba;
          grant_write <= grant_b_now ? b_pend_write : a_pend_write;
          arb <= (eng_loaded && (grant_sel == eng_sel)) ? ARB_REQ : ARB_META;
        end

        ARB_META: begin
          eng_owner  <= owner;
          eng_slot   <= owner_slot;
          eng_loaded <= 1'b1;
          if (!owner) win_unit <= owner_slot;
          arb        <= ARB_REQ;
        end

        ARB_REQ: arb <= (kill_now || a_kill_now) ? ARB_IDLE : ARB_HELD;

        default: if (!bio_busy) arb <= ARB_IDLE;
      endcase

      if (grant_a) a_pend <= 1'b0;
      if (grant_b) b_pend <= 1'b0;
    end
  end

`ifdef VERILATOR
  reg [32:0] a_hold_q;
  always @(posedge clk) begin
    if (rst_n && a_pend && ({a_req_unit, a_req_lba} != a_hold_q))
      $error("pc9821_block_share: a_req_lba/a_req_unit moved while a request was pending");
    if ((a_req_read || a_req_write) && !a_pend) a_hold_q <= {a_req_unit, a_req_lba};
  end
`endif

endmodule

`default_nettype wire
