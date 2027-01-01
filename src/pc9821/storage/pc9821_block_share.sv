// One shared host block engine arbitrated across four media slots (two hard disks, two floppy drives).
// The real machine overlaps FDC and IDE transfers (NP2kai io/fdc.c:88, cbus/ideio.c:306-321).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; no module parameters.
//    - Active-low synchronous `rst_n` resets the arbiter, pending requests, and kill flags while preserving
//      all four slots' latched media metadata (`a/d/b/c` mounted/readonly/capacity); `*_img_mounted` strobes
//      are sampled even while `!rst_n`.
// 2. Handshake:
//    - Four-slot ownership: port A serves HDD slots `a` (HDD0, `a_req_unit = 0`) and `d` (HDD1, `a_req_unit = 1`);
//      port B serves FDD slots `b` (FDD0, `b_req_slot = 0`) and `c` (FDD1, `b_req_slot = 1`).
//    - Port A (`a_req_read`, `a_req_write`, `a_req_lba[31:0]`, `a_req_window`, `a_req_unit`, `a_req_done`,
//      `a_req_error`, `a_busy`, `a_buf_*`): mutually exclusive 1-cycle request pulses, never asserted while
//      `a_pend` is already high (both sim-only `$fatal`); `a_req_lba` and `a_req_unit` MUST hold while
//      pending (`a_pend`, until granted in `ARB_IDLE`), and `a_req_window` MUST hold from accept through
//      engine issue (`ARB_REQ`) (both sim-only `$fatal`).
//    - Port B (`b_req_read`, `b_req_write`, `b_req_lba[15:0]`, `b_req_slot`, `b_req_done`, `b_req_error`,
//      `b_busy`, `b_buf_*`): `b_req_lba` and `b_req_slot` are latched on accept (`!b_pend`). `b_req_write` is
//      accepted either standalone (`b_req_read = 0`) or combined with `b_req_read = 1` (held write-qualifier
//      encoding). The caller MUST release `b_req_read`/`b_req_write` once `b_busy` asserts; leaving them high
//      after `grant_b` clears `b_pend` re-latches a duplicate request.
//    - Media mounts (`a/d/b/c_img_mounted`, `*_img_readonly`, `*_img_size[63:0]`): 1-cycle mount/eject pulses;
//      mounting a slot while a write for that slot is pending or in `ARB_META` kills the write (`*_req_done=1`,
//      `*_req_error=1`, no host `sd_wr`).
//    - Host SD slots (`a/d/b/c_sd_*`, shared `sd_buff_wr`, `sd_buff_addr[12:0]`, `sd_buff_dout[15:0]`):
//      `a/d/b/c_sd_ack` MUST be at-most-one-hot (`$onehot0`, sim-only `$fatal`).
//    - Debug (`dbg_hps_cycles[31:0]`): forwarded from the internal `pc9821_block_io` engine.
// 3. Latency & Mode Asymmetry:
//    - Round-robin arbitration between port A and port B (`last_owner`); switching the owning slot incurs one
//      `ARB_META` cycle (`ARB_IDLE -> ARB_META -> ARB_REQ -> ARB_HELD`), while back-to-back requests to the
//      same slot skip `ARB_META` (`ARB_IDLE -> ARB_REQ`).
//    - Read-ahead caching (`req_window`) is enabled for port A only (`!eng_owner && a_req_window`) and flushed
//      automatically on HDD unit change (`win_unit_change`) or remount of the cached HDD unit.
//    - Broadcast `sd_*` rule: `*_sd_lba`, `*_sd_blk_cnt`, and `*_sd_buff_din` are broadcast identically to all
//      four slots; `*_sd_rd` and `*_sd_wr` are one-hot gated to the active slot. Write-back read data selects
//      `b_buf_rd_data` vs `a_buf_rd_data` directly from `b_sd_ack | c_sd_ack` so pre-reset in-flight host
//      writes still read the acknowledged group's buffer.
// 4. Packing & Valid Ranges:
//    - HDD capacity (`a`, `d`): truncates `*_img_size` to whole 512-byte sectors (`< 512` = 0/unmounted,
//      `>= 2^41` saturates to `32'hFFFF_FFFF`, else `size[40:9]`).
//    - FDD capacity (`b`, `c`): rounds partial trailing bytes up to a full sector (`+ |size[8:0]`) and
//      saturates to `17'h10000` (`65536` sectors = 32 MiB) via `cap_sat`; `< 512` bytes yields `17'd0`.
//    - `a_req_lba[31:0]` is 32-bit LBA; `b_req_lba[15:0]` is zero-extended to 32 bits (`0..65535`).
//    - `dbg_hps_cycles[31:0]`: saturating `clk` cycle count from engine request accept to `req_done`,
//      latched on each completed engine transfer.

`timescale 1ns / 1ps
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
    // a_req_lba/a_req_unit hold while pending (until grant); a_req_window holds through ARB_REQ (checked below).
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

    // b_req_write is accepted either standalone (b_req_read=0) or combined with
    // b_req_read=1 (held write-qualifier encoding); b_req_lba and
    // b_req_slot are latched on accept.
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
  // last_owner: 0 = A last, 1 = B last; favor !last_owner so simultaneous demand alternates.
  wire grant_a_now = a_want && (!b_want ||  last_owner);
  wire grant_b_now = b_want && (!a_want || !last_owner);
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
  wire [31:0] md_cap_now  = owner_sel[1] ? {15'd0, (owner_sel[0] ? c_cap_d : b_cap_d)}
                                         : ((|md_size[63:41]) ? 32'hFFFFFFFF : md_size[40:9]);
  wire [31:0] md_eff_cap  = md_inplace ? md_cap_now  : md_capacity;
  wire        md_eff_ro   = md_inplace ? md_readonly : md_latch_ro;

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
      .ext_mounted(1'b1), .ext_readonly(md_eff_ro), .ext_capacity(md_eff_cap),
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

  wire w_kill_set = (b_req_write && !b_pend && b_mnt_take) ||
                    (b_pend && b_pend_write && b_mnt_pend) ||
                    (owner && grant_write && (arb == ARB_META) && b_mnt_grant);
  wire a_kill_set = (a_req_write && !a_pend && a_mnt_take) ||
                    (a_pend && a_pend_write && a_mnt_take) ||
                    (!owner && grant_write && (arb == ARB_META) && a_mnt_grant);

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
      if ((b_req_read || b_req_write) && !b_pend) begin
        b_pend       <= 1'b1;
        b_pend_write <= b_req_write;
        b_pend_lba   <= b_req_lba;
        b_pend_slot  <= b_req_slot;
      end
      w_kill_done <= kill_now;
      w_kill      <= (w_kill && !kill_now) || w_kill_set;
      a_kill_done <= a_kill_now;
      a_kill      <= (a_kill && !a_kill_now) || a_kill_set;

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

  // synthesis translate_off
  reg [32:0] a_hold_q;
  reg        a_win_q;
  wire       a_win_hold = a_pend || (!owner && ((arb == ARB_META) || (arb == ARB_REQ)));
  always @(posedge clk) begin
    if (!rst_n) begin
      a_hold_q <= 33'd0;
      a_win_q  <= 1'b0;
    end else begin
      if (a_req_read && a_req_write)
        $fatal(1, "pc9821_block_share %m: a_req_read and a_req_write asserted together");
      if ((a_req_read || a_req_write) && a_pend)
        $fatal(1, "pc9821_block_share %m: port A request asserted while a_pend is already high");
      if (a_pend && ({a_req_unit, a_req_lba} != a_hold_q))
        $fatal(1, "pc9821_block_share %m: a_req_lba/a_req_unit moved while a request was pending");
      if (a_win_hold && (a_req_window != a_win_q))
        $fatal(1, "pc9821_block_share %m: a_req_window moved before engine accept (ARB_REQ)");
      if ((a_req_read || a_req_write) && !a_pend) begin
        a_hold_q <= {a_req_unit, a_req_lba};
        a_win_q  <= a_req_window;
      end
      if (!$onehot0({d_sd_ack, c_sd_ack, b_sd_ack, a_sd_ack}))
        $fatal(1, "pc9821_block_share: multiple sd_ack asserted concurrently: %b",
               {d_sd_ack, c_sd_ack, b_sd_ack, a_sd_ack});
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
