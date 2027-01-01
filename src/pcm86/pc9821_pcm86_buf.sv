// PC-9801-86 32 KiB PCM sample buffer controller: 4-entry posted write FIFO, write-before-read ordering,
// and in-flight read flush over a byte-addressed memory port.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; synchronous active-high `reset` and
//      `soft_reset`. `reset` clears all control/FSM state (including `mem_valid`) immediately;
//      the 4x23-bit `fifo` RAM is unreset and logically emptied via `wcnt=0`/`fhead=0`.
//      `soft_reset` discards queued writes not yet issued on `mem_valid` and marks/cancels reads
//      while keeping any active external memory handshake (`B_WR`/`B_RD`/`B_RWAIT`) intact until
//      completion. No parameters (fixed 4-entry posted write FIFO, 15-bit byte address).
//   2. Handshake:
//      - Write side (`wr_en`, `wr_addr`, `wr_data`, `wr_wait`): single-cycle strobe `wr_en`. If
//        `wr_en` is asserted while `wr_wait` (FIFO full, 4 entries) or `soft_reset` is high, the
//        write is silently dropped; caller must gate `wr_en` on `!wr_wait`.
//      - Read side (`rd_req`, `rd_flush`, `rd_addr`, `rd_data`, `rd_valid`, `rd_busy`):
//        single-cycle strobe `rd_req` latches `rd_addr` when `!rd_busy && !rd_flush && !soft_reset`;
//        assertions while `rd_busy`, `rd_flush`, or `soft_reset` is high are silently dropped.
//        `rd_valid` pulses for 1 `clk` with `rd_data` valid when the read finishes un-flushed.
//        `rd_flush` cancels any pending unissued read immediately and suppresses `rd_valid` for
//        an already-issued read (holding `rd_busy` until `mem_resp_valid` drains it); `soft_reset`
//        likewise holds `rd_busy` while an already-issued read drains. `rd_flush` does NOT discard
//        posted writes.
//      - External memory port (`mem_valid`, `mem_ready`, `mem_write`, `mem_addr`, `mem_wdata`,
//        `mem_rdata`, `mem_resp_valid`): `mem_valid` holds with stable `mem_write`/`mem_addr`/
//        `mem_wdata` until `mem_ready`. Strict single-read-in-flight protocol: `mem_resp_valid`
//        may assert on the `mem_ready` cycle itself (0-cycle) or any later cycle while a read is
//        outstanding; spurious `mem_resp_valid` triggers sim-only `$fatal`.
//   3. Latency / mode asymmetry: accepting `rd_req` snapshots the count of posted writes already
//      queued (including any same-cycle write, up to 4) into `rd_waits_wr`; those writes drain
//      ahead of the read to guarantee same-address write-before-read ordering, after which
//      `rd_pending` takes priority over newly arrived writes in `B_IDLE` so sustained writes
//      cannot starve reads. Minimum write-to-memory issue is 1 `clk`; minimum read latency is
//      2 `clk` (0-cycle `mem_resp_valid`) plus at most 4 pre-existing writes and memory wait.
//   4. Packing / valid ranges: `wr_addr[14:0]`, `rd_addr[14:0]`, and `mem_addr[14:0]` are full-
//      range 15-bit byte addresses (32 KiB window); `wr_data`, `rd_data`, `mem_wdata`, `mem_rdata`
//      are opaque 8-bit bytes.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pcm86_buf (
    input  wire        clk,
    input  wire        reset,
    // Soft reboot reset: discards queued writes and drops any in-flight read while keeping active external memory handshakes intact.
    input  wire        soft_reset,

    input  wire        wr_en,
    input  wire [14:0] wr_addr,
    input  wire  [7:0] wr_data,
    output wire        wr_wait,

    input  wire        rd_req,
    input  wire        rd_flush,
    input  wire [14:0] rd_addr,
    output reg   [7:0] rd_data,
    output reg         rd_valid,
    output wire        rd_busy,

    output reg         mem_valid,
    input  wire        mem_ready,
    output reg         mem_write,
    output reg  [14:0] mem_addr,
    output reg   [7:0] mem_wdata,
    input  wire  [7:0] mem_rdata,
    input  wire        mem_resp_valid
);

  localparam integer FW = 4;

  (* ramstyle = "MLAB, no_rw_check" *) reg [22:0] fifo [0:FW-1];
  reg  [1:0]  fhead;
  reg  [2:0]  wcnt;

  wire        fifo_full  = (wcnt == 3'(FW));
  wire [22:0] fifo_head  = fifo[fhead];
  wire        fifo_empty = (wcnt == 3'd0);
  wire [1:0]  fifo_tail  = fhead + wcnt[1:0];

  wire        fifo_push = wr_en && !fifo_full && !soft_reset;
  wire        fifo_pop  = (bstate == B_WR) && mem_ready;
  wire [2:0]  wcnt_next = soft_reset ? ((bstate == B_WR && !mem_ready) ? 3'd1 : 3'd0)
                                     : (wcnt + (fifo_push ? 3'd1 : 3'd0) - (fifo_pop ? 3'd1 : 3'd0));
  assign      wr_wait = fifo_full;

  localparam [1:0] B_IDLE  = 2'd0,
                   B_WR    = 2'd1,
                   B_RD    = 2'd2,
                   B_RWAIT = 2'd3;

  reg  [1:0]  bstate;
  reg         rd_pending;
  reg         rd_drop;
  reg  [14:0] rd_lat;
  reg  [2:0]  rd_waits_wr;

  wire        eff_rd_flush = rd_flush || soft_reset;
  wire        rd_accept    = rd_req && !rd_pending && !eff_rd_flush;
  wire        rd_finish    = ((bstate == B_RWAIT) && mem_resp_valid) ||
                             ((bstate == B_RD) && mem_ready && mem_resp_valid);
  // Bounded fairness + WBR ordering (R2/R4): snapshot writes ahead of rd_req (including a
  // same-cycle push, net of any same-cycle pop) so they commit first, then prioritize B_RD.
  wire [2:0]  rd_waits_wr_next =
      eff_rd_flush ? 3'd0 :
      rd_accept    ? wcnt_next :
      (fifo_pop && (rd_waits_wr != 3'd0)) ? (rd_waits_wr - 3'd1) :
      rd_waits_wr;

  assign rd_busy = rd_pending;

  always @(posedge clk) begin
    if (reset) begin
      wcnt        <= 3'd0;
      bstate      <= B_IDLE;
      rd_pending  <= 1'b0;
      rd_drop     <= 1'b0;
      rd_lat      <= 15'd0;
      rd_waits_wr <= 3'd0;
      fhead       <= 2'd0;
      rd_data     <= 8'd0;
      rd_valid    <= 1'b0;
      mem_valid   <= 1'b0;
      mem_write   <= 1'b0;
      mem_addr    <= 15'd0;
      mem_wdata   <= 8'd0;
    end else begin
      rd_valid <= 1'b0;

      if (fifo_push) begin
        fifo[fifo_tail] <= {wr_addr, wr_data};
      end
      wcnt        <= wcnt_next;
      rd_waits_wr <= rd_waits_wr_next;

      // Single next-state update for rd_drop and rd_pending (R2/R4): a completing read clears both even if flush/soft_reset coincides.
      if (rd_accept) rd_lat <= rd_addr;
      rd_drop    <= rd_finish ? 1'b0 :
                    (eff_rd_flush && (bstate == B_RD || bstate == B_RWAIT)) ? 1'b1 : rd_drop;
      rd_pending <= rd_finish ? 1'b0 :
                    eff_rd_flush ? ((bstate == B_RD || bstate == B_RWAIT) ? rd_pending : 1'b0) :
                    (rd_req && !rd_pending) ? 1'b1 : rd_pending;

      case (bstate)
        B_IDLE: begin
          mem_valid <= 1'b0;
          if (soft_reset) begin
            fhead <= 2'd0;
          end else if (rd_pending && !rd_flush && (rd_waits_wr == 3'd0)) begin
            mem_valid <= 1'b1;
            mem_write <= 1'b0;
            mem_addr  <= rd_lat;
            bstate    <= B_RD;
          end else if (!fifo_empty) begin
            mem_valid <= 1'b1;
            mem_write <= 1'b1;
            mem_addr  <= fifo_head[22:8];
            mem_wdata <= fifo_head[7:0];
            bstate    <= B_WR;
          end
        end

        B_WR: begin
          if (mem_ready) begin
            mem_valid <= 1'b0;
            fhead     <= soft_reset ? 2'd0 : (fhead + 2'd1);
            bstate    <= B_IDLE;
          end
        end

        B_RD: begin
          if (soft_reset) fhead <= 2'd0;
          if (mem_ready) begin
            mem_valid <= 1'b0;
            if (mem_resp_valid) begin
              if (!rd_drop && !eff_rd_flush) begin
                rd_data  <= mem_rdata;
                rd_valid <= 1'b1;
              end
              bstate <= B_IDLE;
            end else begin
              bstate <= B_RWAIT;
            end
          end
        end

        B_RWAIT: begin
          if (soft_reset) fhead <= 2'd0;
          if (mem_resp_valid) begin
            if (!rd_drop && !eff_rd_flush) begin
              rd_data  <= mem_rdata;
              rd_valid <= 1'b1;
            end
            bstate <= B_IDLE;
          end
        end

        default: bstate <= B_IDLE;
      endcase
    end
  end

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && mem_resp_valid && (bstate != B_RWAIT) && !((bstate == B_RD) && mem_ready))
      $fatal(1, "pc9821_pcm86_buf: unexpected mem_resp_valid in bstate %0d", bstate);
    if (!reset && rd_pending && (rd_waits_wr > wcnt))
      $fatal(1, "pc9821_pcm86_buf: rd_waits_wr %0d exceeds wcnt %0d", rd_waits_wr, wcnt);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
