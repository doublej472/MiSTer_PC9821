// CPU instruction trace: one ring-buffer record per CS:EIP transition, dumped as ASCII hex.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` clears all capture, trigger, stall, pointer, and dump-FSM state; ring DPRAM
//      contents are not cleared (only entries written after reset up to `records` are dumped).
// 2. Handshake Type:
//    - Capture taps (`cs`, `eip`): sampled on `posedge clk` while `!dumping && !fire_pend`
//      (ignored while dumping); `ctx_*` are latched once on the `fire` edge.
//    - Trigger (`trig`): level-sensitive while armed (`!trig_hold && records >= ARM_RECORDS`).
//      Latches `trig_hold` when accepted and re-arms once `trig` returns low (`!trig`). By
//      contrast, the internal stall detector is one-shot (`dumped` stays set after a stall
//      dump until `reset`); a triggered dump leaves `dumped` clear so stall detection remains
//      armed, and retains `stall_cnt` across the dump (resetting only if `cs`/`eip` moves).
//    - Output stream (`out_we`, `out_byte`, `out_ready`): valid/ready handshake. `out_we`
//      equals `dumping` (independent of `out_ready`) and `out_byte` holds steady until
//      `out_ready` is sampled high on `posedge clk`.
// 3. Latency / Mode Asymmetry:
//    - Capture writes one 64-bit entry per `cs`/`eip` transition after the initial `started`
//      cycle, plus one final entry on `fire` (stall writes `dwell = 16'hFFFF`; `trig` writes
//      live `dwell`, or `{cs, eip, 16'd0}` on a first-cycle `!started` trigger when
//      `ARM_RECORDS == 0`). On coincident `moved && fire`, the old PC's dwell commits on
//      the trigger cycle and dump start defers by 1 cycle (`fire_pend`) to commit the
//      trigger-cycle `{cs, eip, 16'd0}` before `S_HDR`. Capture pauses during `dumping`.
//    - `STALL_CYCLES` is measured in raw `clk` cycles (not scaled by `SYS_CLOCK_HZ`).
//    - Dump prefetch assumes `pc9821_dpram` 1-cycle synchronous read latency on port B
//      (`dump_rd_en` pulses on `hdr_idx == 8`, `ctx_idx == 35`, and `line_idx == 19` so
//      `rd_data` is valid on byte 0 of the next record at full `out_ready == 1` throughput).
// 4. Packing / Valid Ranges:
//    - Parameters: `AW >= 1`, `STALL_CYCLES >= 1`, `0 <= ARM_RECORDS <= (1 << AW)`
//      (elaboration-guarded; prevents `enough` from staying permanently 0).
//    - `ctx_*` snapshot printed on the 36-byte `CTX` line: `A=<ctx_addr[31:0]>` (8 hex),
//      `W=<ctx_write>`, `V=<ctx_valid>`, `R=<ctx_ready>`, `S=<ctx_resp_valid>`,
//      `F=<ctx_fmem_valid>` (1 hex digit each).
//    - CRLF output format (`0x0D 0x0A` line endings):
//      9-byte header `\r\nTRACE\r\n`,
//      36-byte context `CTX A=xxxxxxxx W=x V=x R=x S=x F=x\r\n`,
//      `rd_left` 20-byte records oldest-first `<CS:4>:<EIP:8>,<DWELL:4>\r\n` (dwell saturates
//      at `0xFFFF`),
//      13-byte footer `\r\nTRACE END\r\n`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_trace #(
    parameter integer AW           = 13,
    parameter integer STALL_CYCLES = 10_000_000,
    parameter integer ARM_RECORDS  = 64
) (
    input  wire        clk,
    input  wire        reset,
    input  wire [15:0] cs,
    input  wire [31:0] eip,
    input  wire [31:0] ctx_addr,
    input  wire        ctx_write,
    input  wire        ctx_valid,
    input  wire        ctx_ready,
    input  wire        ctx_resp_valid,
    input  wire        ctx_fmem_valid,
    input  wire        trig,
    input  wire        out_ready,
    output wire [7:0]  out_byte,
    output wire        out_we
);

  localparam integer        RECORDS = 1 << AW;
  localparam integer        REC_BITS = $clog2(RECORDS + 1);
  localparam integer        STALL_BITS = ($clog2(STALL_CYCLES + 1) < 1) ? 1 : $clog2(STALL_CYCLES + 1);

  generate if (AW < 1) begin : g_bad_aw
    pc9821_trace_requires_aw_ge_1 bad_aw ();
  end endgenerate
  generate if (ARM_RECORDS < 0 || ARM_RECORDS > RECORDS) begin : g_bad_arm_records
    pc9821_trace_requires_arm_records_le_depth bad_arm_records ();
  end endgenerate
  generate if (STALL_CYCLES < 1) begin : g_bad_stall_cycles
    pc9821_trace_requires_stall_cycles_ge_1 bad_stall_cycles ();
  end endgenerate

  reg [15:0]   cur_cs;
  reg [31:0]   cur_eip;
  reg [15:0]   dwell;
  reg          started;

  reg [31:0]   ctx_addr_q;
  reg          ctx_write_q, ctx_valid_q, ctx_ready_q, ctx_resp_q, ctx_fmem_q;
  reg [AW-1:0] wr_ptr;
  reg [REC_BITS-1:0]   records;
  reg [STALL_BITS-1:0] stall_cnt;
  reg          dumped;
  reg          stall_dump;
  reg          dumping;
  reg          fire_pend;

  wire        moved     = started && ((cs != cur_cs) || (eip != cur_eip));
  wire        dwell_sat = (dwell == 16'hFFFF);
  wire [63:0] rec_data  = {cur_cs, cur_eip, dwell_sat ? 16'hFFFF : dwell};

  reg trig_hold;
  wire enough      = (records >= ARM_RECORDS);
  wire armed_stall = !dumped && enough;
  wire armed_trig  = !trig_hold && enough;
  wire stall = armed_stall && !moved && (stall_cnt >= STALL_CYCLES);

  wire [AW-1:0] wr_next  = wr_ptr + {{(AW - 1) {1'b0}}, 1'b1};
  wire [REC_BITS-1:0] rec_after = (records == RECORDS) ? records : (records + 1'b1);
  wire [63:0]   stall_rec = {cur_cs, cur_eip, 16'hFFFF};

  wire          fire    = stall || (armed_trig && trig);
  wire          ring_wr = !dumping && (fire_pend || moved || fire);
  wire [63:0]   ring_d  = fire_pend         ? {cur_cs, cur_eip, 16'd0} :
                          stall             ? stall_rec :
                          (!started && fire) ? {cs, eip, 16'd0} :
                          rec_data;

  localparam [2:0] S_IDLE = 3'd0, S_HDR = 3'd1, S_REC = 3'd2, S_FOOT = 3'd3, S_DONE = 3'd4,
                   S_CTX = 3'd5;

  reg [2:0]    state;
  reg [4:0]    line_idx;
  reg [4:0]    hdr_idx;
  reg [5:0]    ctx_idx;
  reg [AW-1:0] rd_ptr;
  reg [REC_BITS-1:0] rd_left;
  reg [63:0]   rd_data;

  wire          prefetch_hdr = (state == S_HDR) && (hdr_idx == 5'd8);
  wire          prefetch_ctx = (state == S_CTX) && (ctx_idx == 6'd35);
  wire          prefetch_rec = (state == S_REC) && (line_idx == 5'd19);
  wire [AW-1:0] wr_next_ptr  = rd_ptr + {{(AW - 1) {1'b0}}, 1'b1};
  wire [AW-1:0] dump_rd_addr = prefetch_rec ? wr_next_ptr : rd_ptr;
  wire          dump_rd_en   = prefetch_hdr || prefetch_ctx || prefetch_rec;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_dpram #(.AW(AW), .DW(64)) u_ring (
      .clock_a(clk), .address_a(wr_ptr), .data_a(ring_d), .wren_a(ring_wr), .q_a(),
      .clock_b(clk), .en_b(dump_rd_en), .address_b(dump_rd_addr), .data_b(64'd0), .wren_b(1'b0),
      .q_b(rd_data)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  function [7:0] hdr_char(input [4:0] i);
    case (i)
      5'd0: hdr_char = 8'h0D; 5'd1: hdr_char = 8'h0A;
      5'd2: hdr_char = "T";   5'd3: hdr_char = "R";   5'd4: hdr_char = "A";
      5'd5: hdr_char = "C";   5'd6: hdr_char = "E";   5'd7: hdr_char = 8'h0D;
      default: hdr_char = 8'h0A;
    endcase
  endfunction

  function [7:0] ftr_char(input [4:0] i);
    case (i)
      5'd0: ftr_char = 8'h0D; 5'd1: ftr_char = 8'h0A;
      5'd2: ftr_char = "T";   5'd3: ftr_char = "R";   5'd4: ftr_char = "A";
      5'd5: ftr_char = "C";   5'd6: ftr_char = "E";   5'd7: ftr_char = " ";
      5'd8: ftr_char = "E";   5'd9: ftr_char = "N";   5'd10: ftr_char = "D";
      5'd11: ftr_char = 8'h0D;
      default: ftr_char = 8'h0A;
    endcase
  endfunction

  function [7:0] hexchar(input [3:0] v);
    hexchar = (v < 4'd10) ? (8'h30 + {4'd0, v}) : (8'h41 + {4'd0, v} - 8'd10);
  endfunction

  function [7:0] rec_char(input [4:0] i, input [63:0] r);
    reg [3:0] nib;
    begin
      case (i)
        5'd4:    rec_char = ":";
        5'd13:   rec_char = ",";
        5'd18:   rec_char = 8'h0D;
        5'd19:   rec_char = 8'h0A;
        default: begin
          if (i < 5'd4)       nib = r[63 - {i, 2'b00} -: 4];
          else if (i < 5'd13) nib = r[47 - {(i - 5'd5), 2'b00} -: 4];
          else                nib = r[15 - {(i - 5'd14), 2'b00} -: 4];
          rec_char = hexchar(nib);
        end
      endcase
    end
  endfunction

  function [7:0] ctx_char(input [5:0] i);
    reg [3:0] nib;
    begin
      case (i)
        6'd0:  ctx_char = "C";   6'd1:  ctx_char = "T";   6'd2:  ctx_char = "X";
        6'd3:  ctx_char = " ";   6'd4:  ctx_char = "A";   6'd5:  ctx_char = "=";
        6'd14: ctx_char = " ";   6'd15: ctx_char = "W";   6'd16: ctx_char = "=";
        6'd18: ctx_char = " ";   6'd19: ctx_char = "V";   6'd20: ctx_char = "=";
        6'd22: ctx_char = " ";   6'd23: ctx_char = "R";   6'd24: ctx_char = "=";
        6'd26: ctx_char = " ";   6'd27: ctx_char = "S";   6'd28: ctx_char = "=";
        6'd30: ctx_char = " ";   6'd31: ctx_char = "F";   6'd32: ctx_char = "=";
        6'd34: ctx_char = 8'h0D; 6'd35: ctx_char = 8'h0A;
        default: begin
          nib = (i < 6'd6)  ? 4'd0 :
                (i < 6'd14) ? ctx_addr_q[31 - {(i - 6'd6), 2'b00} -: 4] :
                (i == 6'd17) ? {3'd0, ctx_write_q} :
                (i == 6'd21) ? {3'd0, ctx_valid_q} :
                (i == 6'd25) ? {3'd0, ctx_ready_q} :
                (i == 6'd29) ? {3'd0, ctx_resp_q} :
                               {3'd0, ctx_fmem_q};
          ctx_char = hexchar(nib);
        end
      endcase
    end
  endfunction

  wire [7:0] cur_char =
      (state == S_HDR)  ? hdr_char(hdr_idx) :
      (state == S_CTX)  ? ctx_char(ctx_idx) :
      (state == S_REC)  ? rec_char(line_idx, rd_data) :
      (state == S_FOOT) ? ftr_char(hdr_idx) : 8'd0;

  assign out_byte = cur_char;
  assign out_we   = dumping;

  always @(posedge clk) begin
    if (reset) begin
      cur_cs <= 16'd0; cur_eip <= 32'd0; dwell <= 16'd0; started <= 1'b0;
      wr_ptr <= {AW{1'b0}}; records <= {REC_BITS{1'b0}}; stall_cnt <= {STALL_BITS{1'b0}};
      dumped <= 1'b0; stall_dump <= 1'b0; dumping <= 1'b0; fire_pend <= 1'b0; state <= S_IDLE; trig_hold <= 1'b0;
      line_idx <= 5'd0; hdr_idx <= 5'd0; ctx_idx <= 5'd0; rd_ptr <= {AW{1'b0}};
      rd_left <= {REC_BITS{1'b0}};
      ctx_addr_q <= 32'd0; ctx_write_q <= 1'b0; ctx_valid_q <= 1'b0;
      ctx_ready_q <= 1'b0; ctx_resp_q <= 1'b0; ctx_fmem_q <= 1'b0;
    end else begin
      if (!dumping) begin
        if (fire_pend) begin
          // Second cycle of coincident {moved, fire}: commit the trigger-cycle PC and enter S_HDR.
          wr_ptr    <= wr_next;
          records   <= rec_after;
          fire_pend <= 1'b0;
          dumping   <= 1'b1;
          state     <= S_HDR;
          hdr_idx   <= 5'd0;
          ctx_idx   <= 5'd0;
          line_idx  <= 5'd0;
          rd_left   <= rec_after;
          rd_ptr    <= (rec_after >= RECORDS) ? wr_next : {AW{1'b0}};
        end else begin
          trig_hold <= (fire && armed_trig && trig) ? 1'b1 : (!trig ? 1'b0 : trig_hold);
          if (!started) begin
            started <= 1'b1; cur_cs <= cs; cur_eip <= eip; dwell <= 16'd0;
          end else if (moved) begin
            cur_cs <= cs; cur_eip <= eip; dwell <= 16'd0;
          end else if (!dwell_sat) begin
            dwell <= dwell + 16'd1;
          end

          if (moved) stall_cnt <= {STALL_BITS{1'b0}};
          else if (stall_cnt != STALL_CYCLES) stall_cnt <= stall_cnt + 1'b1;

          case ({moved, fire})
            2'b10: begin
              wr_ptr  <= wr_next;
              records <= rec_after;
            end
            2'b01: begin
              wr_ptr      <= wr_next;
              records     <= rec_after;
              dumping     <= 1'b1;
              stall_dump  <= stall;
              state       <= S_HDR;
              hdr_idx     <= 5'd0;
              ctx_idx     <= 5'd0;
              line_idx    <= 5'd0;
              ctx_addr_q  <= ctx_addr;
              ctx_write_q <= ctx_write;
              ctx_valid_q <= ctx_valid;
              ctx_ready_q <= ctx_ready;
              ctx_resp_q  <= ctx_resp_valid;
              ctx_fmem_q  <= ctx_fmem_valid;
              rd_left     <= rec_after;
              rd_ptr      <= (rec_after >= RECORDS) ? wr_next : {AW{1'b0}};
            end
            2'b11: begin
              // R4: commit old PC's dwell now, defer dump start 1 cycle to commit trigger-cycle PC.
              wr_ptr      <= wr_next;
              records     <= rec_after;
              fire_pend   <= 1'b1;
              stall_dump  <= 1'b0;
              ctx_addr_q  <= ctx_addr;
              ctx_write_q <= ctx_write;
              ctx_valid_q <= ctx_valid;
              ctx_ready_q <= ctx_ready;
              ctx_resp_q  <= ctx_resp_valid;
              ctx_fmem_q  <= ctx_fmem_valid;
            end
            default: ;
          endcase
        end
      end else if (out_ready) begin
        case (state)
          S_HDR: begin
            if (hdr_idx == 5'd8) begin
              hdr_idx <= 5'd0;
              state   <= S_CTX;
              ctx_idx <= 5'd0;
            end else begin
              hdr_idx <= hdr_idx + 5'd1;
            end
          end
          S_CTX: begin
            if (ctx_idx == 6'd35) begin
              ctx_idx <= 5'd0;
              state <= (rd_left == {REC_BITS{1'b0}}) ? S_FOOT : S_REC;
            end else begin
              ctx_idx <= ctx_idx + 5'd1;
            end
          end
          S_REC: begin
            if (line_idx == 5'd19) begin
              line_idx <= 5'd0;
              rd_ptr <= wr_next_ptr;
              rd_left <= rd_left - 1'b1;
              if (rd_left == {{(REC_BITS-1){1'b0}}, 1'b1}) state <= S_FOOT;
            end else begin
              line_idx <= line_idx + 5'd1;
            end
          end
          S_FOOT: begin
            if (hdr_idx == 5'd12) begin
              state <= S_DONE;
              // A triggered dump leaves the stall detector armed.
              if (stall_dump) dumped <= 1'b1;
              dumping <= 1'b0;
            end else begin
              hdr_idx <= hdr_idx + 5'd1;
            end
          end
          default: state <= S_DONE;
        endcase
      end
    end
  end

endmodule

`default_nettype wire
