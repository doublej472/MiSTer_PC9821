// The PEGC registers in the 0xE0000 window (layout: NP2kai mem/memvga.c). The machine's read side is cited:
//   0xE0004, 0xE0006  banks of the 0xA8000 and 0xB0000 windows: bits 5-0 are kept, 7-6 and the odd bytes read 0
//   (docs/probes/DMAROUTE-XE10.TXT case P4, KIT1-XE10-DMAROUTE.TXT:163-165). Bits 5-4 do not bank.
//   0xE0100  bit 0 selects plane mode; reads 00
//   0xE0102  bit 0 opens 0xF00000; the only bit that reads back
//   0xE0104-0xE019F  the plane engine, not built: stores dropped, reads 00 (docs/probes/XAUTO2-XE10-PEGCR.TXT:43-50,
//   :58-82)
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, active-high synchronous reset (clears mio1,
//    plane_mode_r, vram_en_r, FSM to S_IDLE, and cpu_dout/cpu_ready/cpu_resp_valid to 0); no parameters.
// 2. Handshake:
//    - Request acceptance: while idle (S_IDLE), cpu_valid latches cpu_write, cpu_line_read, and
//      dword-aligned cpu_addr & 15'h7FFC -> S_ACCEPT. On the next edge (S_ACCEPT), cpu_ready pulses
//      for 1 cycle and writes sample cpu_din and cpu_be LATE (caller MUST hold cpu_din and cpu_be
//      stable from cpu_valid through the cpu_ready edge, enforced by sim-only $fatal).
//    - S_HOLD bubble rule: every transaction ends with a 1-cycle S_HOLD turnaround before returning
//      to S_IDLE; caller must deassert cpu_valid after cpu_ready so a stale request is not re-accepted.
//    - idle is combinational (state == S_IDLE).
// 3. Latency & mode asymmetry:
//    - Write (cpu_write=1, cpu_line_read=0): cpu_ready at cycle +2, returns to S_IDLE at cycle +3;
//      no cpu_resp_valid pulse.
//    - Single read (cpu_write=0, cpu_line_read=0): cpu_ready at cycle +2, 1-cycle cpu_resp_valid
//      with cpu_dout at cycle +3, returns to S_IDLE at cycle +4.
//    - 4-beat line read (cpu_write=0, cpu_line_read=1): cpu_ready at cycle +2, 4 consecutive
//      cpu_resp_valid beats for {req_addr_q[14:4], 2'd0..2'd3, 2'b00} at cycles +4..+7, S_IDLE at +8.
// 4. Packing & valid ranges:
//    - cpu_write takes priority over cpu_line_read (when both are asserted, the transaction executes
//      as a write and ignores cpu_line_read).
//    - cpu_addr[14:0] is byte offset within the 32 KiB 0xE0000 window (aligned down via & 15'h7FFC);
//      cpu_be[3:0] are little-endian byte enables; bank_a = mio1[0][3:0], bank_b = mio1[2][3:0].

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pegc (
    input  wire        clk,
    input  wire        reset,

    input  wire        cpu_valid,
    input  wire        cpu_write,
    input  wire        cpu_line_read,
    input  wire [14:0] cpu_addr,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    output reg  [31:0] cpu_dout,
    output reg         cpu_ready,
    output reg         cpu_resp_valid,

    output wire [3:0]  bank_a,
    output wire [3:0]  bank_b,
    output wire        plane_mode,
    output wire        vram_en,
    output wire        idle
);

  reg [7:0] mio1 [0:3];
  reg       plane_mode_r, vram_en_r;
  reg [14:0] req_addr_q;

  function automatic [7:0] rd8(input [14:0] off);
    begin
      if      (off[14:2] == 13'd1) rd8 = mio1[off[1:0]];
      else                         rd8 = 8'h00;
    end
  endfunction

  function automatic [31:0] rd32(input [14:0] off);
    begin
      if      (off[14:2] == 13'd1)  rd32 = {rd8(off + 15'd3), rd8(off + 15'd2), rd8(off + 15'd1), rd8(off + 15'd0)};
      else if (off[14:2] == 13'h40) rd32 = {15'd0, vram_en_r, 16'h0000};
      else                          rd32 = 32'h0000_0000;
    end
  endfunction

  wire [31:0] rd_dword = rd32(req_addr_q);

  localparam [2:0] S_IDLE = 3'd0, S_ACCEPT = 3'd1,
                   S_RESPONSE = 3'd2, S_LINE = 3'd3, S_HOLD = 3'd4;
  reg [2:0] state;
  reg [1:0] line_beat;
  reg request_write, request_line;

  wire write_accept = (state == S_ACCEPT) && request_write;

  wire        ctl_sel = (req_addr_q[14:2] == 13'h40);

  integer lane;
  always @(posedge clk) begin
    if (reset) begin
      for (lane = 0; lane < 4; lane = lane + 1) mio1[lane] <= 8'h00;
      plane_mode_r <= 1'b0;
      vram_en_r <= 1'b0;
    end else if (write_accept) begin
      for (lane = 0; lane < 4; lane = lane + 1) begin : wr_lane
        if (cpu_be[lane] && (req_addr_q[14:2] == 13'd1) && (lane[0] == 1'b0))
          mio1[lane] <= {2'b00, cpu_din[lane*8 +: 6]};   // bits 5-0
      end
      if (ctl_sel && cpu_be[0]) plane_mode_r <= cpu_din[0];
      if (ctl_sel && cpu_be[2]) vram_en_r    <= cpu_din[16];
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      line_beat <= 2'd0;
      request_write <= 1'b0;
      request_line <= 1'b0;
      req_addr_q <= 15'd0;
      cpu_dout <= 32'h0000_0000;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      case (state)
        S_IDLE: if (cpu_valid) begin
          request_write <= cpu_write;
          request_line <= cpu_line_read;
          req_addr_q <= cpu_addr & 15'h7FFC;
          state <= S_ACCEPT;
        end
        S_ACCEPT: begin
          cpu_ready <= 1'b1;
          if (!request_write) begin
            cpu_dout <= rd_dword;
          end
          state <= request_write ? S_HOLD : S_RESPONSE;
        end
        S_RESPONSE: begin
          if (request_line) begin
            line_beat <= 2'd0;
            state     <= S_LINE;
          end else begin
            cpu_resp_valid <= 1'b1;
            state <= S_HOLD;
          end
        end
        S_LINE: begin
          cpu_resp_valid <= 1'b1;
          cpu_dout  <= rd32({req_addr_q[14:4], line_beat, 2'b00});
          line_beat <= line_beat + 2'd1;
          if (line_beat == 2'd3) state <= S_HOLD;
        end
        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  assign bank_a     = mio1[0][3:0];
  assign bank_b     = mio1[2][3:0];
  assign plane_mode = plane_mode_r;
  assign vram_en    = vram_en_r;
  assign idle       = (state == S_IDLE);

  // synthesis translate_off
  reg [31:0] chk_wr_din;
  reg  [3:0] chk_wr_be;
  always @(posedge clk) begin
    if (reset) begin
      chk_wr_din <= 32'd0;
      chk_wr_be  <= 4'd0;
    end else begin
      if ((state == S_IDLE) && cpu_valid && cpu_write) begin
        chk_wr_din <= cpu_din;
        chk_wr_be  <= cpu_be;
      end
      if (write_accept && ((cpu_din !== chk_wr_din) || (cpu_be !== chk_wr_be)))
        $fatal(1, "pc9821_pegc: cpu_din/cpu_be changed between S_IDLE accept (%08h/%h) and S_ACCEPT (%08h/%h)",
               chk_wr_din, chk_wr_be, cpu_din, cpu_be);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
