// The PEGC registers in the 0xE0000 window (layout: NP2kai mem/memvga.c). The machine's read side is cited:
//   0xE0004, 0xE0006  banks of the 0xA8000 and 0xB0000 windows: bits 5-0 are kept, 7-6 and the odd bytes read 0
//   (docs/probes/DMAROUTE-XE10.TXT case P4, KIT1-XE10-DMAROUTE.TXT:163-165). Bits 5-4 do not bank.
//   0xE0100  bit 0 selects plane mode; reads 00
//   0xE0102  bit 0 opens 0xF00000; the only bit that reads back
//   0xE0104-0xE019F  the plane engine, not built: stores dropped, reads 00 (docs/probes/XAUTO2-XE10-PEGCR.TXT:43-50,
//   :58-82)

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

  wire [14:0] req_addr = cpu_addr & 15'h7FFC;

  function automatic [7:0] rd8(input [14:0] off);
    begin
      if      (off[14:2] == 13'd1) rd8 = mio1[off[1:0]];
      else                         rd8 = 8'h00;
    end
  endfunction

  wire [31:0] rd_dword = (req_addr[14:2] == 13'd1) ? {rd8(req_addr + 15'd3), rd8(req_addr + 15'd2), rd8(req_addr + 15'd1), rd8(req_addr + 15'd0)}
                       : (req_addr[14:2] == 13'h40) ? {15'd0, vram_en_r, 16'h0000} : 32'h0000_0000;

  localparam [2:0] S_IDLE = 3'd0, S_ACCEPT = 3'd1,
                   S_RESPONSE = 3'd2, S_LINE = 3'd3, S_HOLD = 3'd4;
  reg [2:0] state;
  reg [1:0] line_beat;
  reg request_write, request_line;

  wire write_accept = (state == S_ACCEPT) && request_write;

  wire        ctl_sel = (req_addr[14:2] == 13'h40);

  integer lane;
  always @(posedge clk) begin
    if (reset) begin
      for (lane = 0; lane < 4; lane = lane + 1) mio1[lane] <= 8'h00;
      plane_mode_r <= 1'b0;
      vram_en_r <= 1'b0;
    end else if (write_accept) begin
      for (lane = 0; lane < 4; lane = lane + 1) begin : wr_lane
        if (cpu_be[lane] && (req_addr[14:2] == 13'd1) && (lane[0] == 1'b0))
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
