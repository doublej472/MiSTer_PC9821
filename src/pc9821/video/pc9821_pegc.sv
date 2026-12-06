// PC-9821 PEGC register file: the 0xE0000 MMIO window, visible while the PEGC MMIO view is up
// (NP2kai i386c/cpumem.c installs memvgaio at 0xE0000 on VOPBIT_VGA; MAME pc9821.cpp pc9821_video_ff_w).
// Layout follows NP2kai mem/memvga.c memvgaio_rd8/wr8:
//   0xE0004-7  mio1: bank A 0xE0004 (0xA8000 window), bank B 0xE0006 (0xB0000); the machine keeps bits 5-0
//              of the written byte, bits 7-6 read 0, and 0xE0005/7 read 0x00: docs/probes/DMAROUTE-XE10.TXT
//              case P4 (`ORIG=05000600`, `PRE=31001A00`, `POST=2B000000`); docs/probes/PEGC.TXT PPM rows.
//              Bits 5-4 are kept but do not bank (NP2kai VGARD8 `& 15`).
//   0xE0100    mode, bit 0 only (`value &= 0x1`); 0xE0102 VRAM enable, bit 0 gates 0xF00000 (memvgaf_rd8/wr8)
//   0xE0104-11F plane-engine registers, stored and read back, not consumed
// Not modelled: the pattern block 0xE0120-0xE019F (NP2kai io/pegc.c:11-12 self-disclaims it) and the engine;
// other offsets read 0x00 as NP2kai memvgaio_rd8's default. MAME maps 0xE0100/0xE0102 write-only
// (pc9821.cpp pegc_mmio_map): a read there diverges, capture-pending.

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

  (* ramstyle = "M10K, no_rw_check" *) reg [31:0] mio2_ram [0:7];
  reg [7:0]  mio2_dirty;
  reg [31:0] mio2_q;
  reg        plane_mode_r, vram_en_r;
  always @(posedge clk) mio2_q <= mio2_ram[cpu_addr[4:2]];

  wire [14:0] req_addr = cpu_addr & 15'h7FFC;

  function automatic [7:0] rd8(input [14:0] off);
    begin
      if      (off[14:2] == 13'd1) rd8 = mio1[off[1:0]];
      else                         rd8 = 8'h00;
    end
  endfunction

  wire [31:0] mio2_dw = mio2_dirty[req_addr[4:2]] ? mio2_q : 32'h0000_0000;
  wire [31:0] rd_dword = (req_addr[14:2] == 13'd1) ? {rd8(req_addr + 15'd3), rd8(req_addr + 15'd2), rd8(req_addr + 15'd1), rd8(req_addr + 15'd0)}
                       : (req_addr[14:5] == 10'd8) ? mio2_dw : 32'h0000_0000;

  localparam [2:0] S_IDLE = 3'd0, S_ACCEPT = 3'd1,
                   S_RESPONSE = 3'd2, S_LINE = 3'd3, S_HOLD = 3'd4;
  reg [2:0] state;
  reg [1:0] line_beat;
  reg request_write, request_line;

  wire write_accept = (state == S_ACCEPT) && request_write;

  wire        mio2_sel = (req_addr[14:5] == 10'd8);
  wire [2:0]  mio2_idx = req_addr[4:2];
  // 0xE0100 keeps bit 0 only (NP2kai: `value &= 0x1` under SUPPORT_PEGC).
  wire [31:0] mio2_din = {cpu_din[31:8], cpu_din[7:1] & {7{(mio2_idx != 3'd0)}}, cpu_din[0]};
  wire [3:0]  mio2_be  = cpu_be & {4{mio2_sel}};
  wire        mio2_wr  = write_accept && (|mio2_be);
  wire [31:0] mio2_old = mio2_dirty[mio2_idx] ? mio2_q : 32'h0000_0000;
  wire [31:0] mio2_new = {mio2_be[3] ? mio2_din[31:24] : mio2_old[31:24],
                          mio2_be[2] ? mio2_din[23:16] : mio2_old[23:16],
                          mio2_be[1] ? mio2_din[15:8]  : mio2_old[15:8],
                          mio2_be[0] ? mio2_din[7:0]   : mio2_old[7:0]};
  always @(posedge clk) if (mio2_wr) mio2_ram[mio2_idx] <= mio2_new;

  integer lane;
  always @(posedge clk) begin
    if (reset) begin
      for (lane = 0; lane < 4; lane = lane + 1) mio1[lane] <= 8'h00;
      mio2_dirty <= 8'h00;
      plane_mode_r <= 1'b0;
      vram_en_r <= 1'b0;
    end else if (write_accept) begin
      for (lane = 0; lane < 4; lane = lane + 1) begin : wr_lane
        if (cpu_be[lane] && (req_addr[14:2] == 13'd1) && (lane[0] == 1'b0))
          mio1[lane] <= {2'b00, cpu_din[lane*8 +: 6]};   // bits 5-0: DMAROUTE-XE10 P4
      end
      if (mio2_wr) begin
        mio2_dirty[mio2_idx] <= 1'b1;
        if (mio2_idx == 3'd0 && mio2_be[0]) plane_mode_r <= cpu_din[0];
        if (mio2_idx == 3'd0 && mio2_be[2]) vram_en_r    <= cpu_din[16];
      end
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      line_beat <= 2'd0;
      request_write <= 1'b0;
      request_line <= 1'b0;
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
            state <= S_LINE;
          end else begin
            cpu_resp_valid <= 1'b1;
            state <= S_HOLD;
          end
        end
        S_LINE: begin
          cpu_resp_valid <= 1'b1;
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

endmodule

`default_nettype wire
