// TEST REFERENCE: a frozen copy of src/pc9821/video/pc9821_pegc.sv before its area rewrite, kept as the equivalence reference of tb_pc9821_pegc_equiv; not maintained, except that the bank registers' read-back (bits 5-0, 0xE0005/0xE0007 read 0) and the 0xE0100-0xE019F read side (0xE0102 bit 0 only, docs/probes/XAUTO2-XE10-PEGCR.TXT:43-50) are mirrored from the shipped module so the pair stays comparable.
// PEGC register file, 0xE0000 window: NP2kai memvgaio (mem/memvga.c), installed when VOPBIT_VGA is set (i386c/cpumem.c); MAME pegc_mmio_map (pc9821.cpp).
// Bank A 0xE0004 and bank B 0xE0006 (docs/probes/PEGC.TXT PPM rows); 0xE0100 stores bit 0 only (memvgaio_wr8 `value &= 0x1`); 0xE0102 stores the whole byte (memvgaf_rd8/wr8).
// MAME maps 0xE0100/0xE0102 write-only, diverging from NP2kai's read-back (capture-pending); on the palette ports NP2kai reads back the bytes, MAME 0.
// Other offsets read 0x00 and stores drop (NP2kai memvgaio_rd8 `return 0x00`).

`default_nettype none

module pc9821_pegc_ref (
    input  wire        clk,
    input  wire        reset,

    input  wire        cpu_valid,
    input  wire        cpu_write,
    input  wire        cpu_line_read,
    input  wire [14:0] cpu_addr,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    output reg  [31:0] cpu_dout,
    output wire [127:0] cpu_line_dout,
    output reg         cpu_ready,
    output reg         cpu_resp_valid,
    output reg         cpu_line_resp_valid,

    output wire [3:0]  bank_a,
    output wire [3:0]  bank_b,
    output wire        plane_mode,
    output wire        vram_en
);

  // NP2kai vramop.mio1[4], vramop.mio2[0x100]: plain bytes, 0xE0100 masked to bit 0 (memvgaio_wr8).
  reg [7:0] mio1 [0:3];
  reg [7:0] mio2 [0:31];

  wire [14:0] req_addr = cpu_addr & 15'h7FFC;

  // ---- the byte read function: NP2kai memvgaio_rd8's answer per byte offset ----
  // 0xE0004-0xE0007 is `off[14:2] == 1`; 0xE0100-0xE011F is `off[14:5] == 8`.
  function automatic [7:0] rd8(input [14:0] off);
    begin
      if      (off[14:2] == 13'd1) rd8 = mio1[off[1:0]];
      else if (off[14:5] == 10'd8) rd8 = (off[4:0] == 5'd2) ? {7'h00, mio2[2][0]} : 8'h00;   // mirrored: XAUTO2-XE10-PEGCR.TXT:43-50
      else                         rd8 = 8'h00;
    end
  endfunction

  localparam S_IDLE = 2'd0, S_ACCEPT = 2'd1,
             S_RESPONSE = 2'd2, S_HOLD = 2'd3;
  reg [1:0] state;
  reg request_write, request_line;

  wire write_accept = (state == S_ACCEPT) && request_write;

  // ---- the byte write: NP2kai memvgaio_wr8's store per byte lane ----
  integer lane;
  always @(posedge clk) begin
    if (reset) begin
      for (lane = 0; lane < 4; lane = lane + 1) mio1[lane] <= 8'h00;
      for (lane = 0; lane < 32; lane = lane + 1) mio2[lane] <= 8'h00;
    end else if (write_accept) begin
      for (lane = 0; lane < 4; lane = lane + 1) begin : wr_lane
        reg [14:0] lane_off;
        lane_off = req_addr + lane[14:0];
        if (cpu_be[lane]) begin
          if (lane_off[14:2] == 13'd1) begin
            if (!lane_off[0]) mio1[lane_off[1:0]] <= {2'b00, cpu_din[lane*8 +: 6]};
          end else if (lane_off[14:5] == 10'd8) begin
            // 0xE0100 keeps bit 0 only (NP2kai: `value &= 0x1` under SUPPORT_PEGC).
            if (lane_off[4:0] == 5'd0) mio2[5'd0] <= {7'h00, cpu_din[lane*8]};
            else                       mio2[lane_off[4:0]] <= cpu_din[lane*8 +: 8];
          end
        end
      end
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      request_write <= 1'b0;
      request_line <= 1'b0;
      cpu_dout <= 32'h0000_0000;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_line_resp_valid <= 1'b0;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_line_resp_valid <= 1'b0;
      case (state)
        S_IDLE: if (cpu_valid) begin
          request_write <= cpu_write;
          request_line <= cpu_line_read;
          state <= S_ACCEPT;
        end
        S_ACCEPT: begin
          cpu_ready <= 1'b1;
          if (!request_write) begin
            cpu_dout <= {rd8(req_addr + 15'd3), rd8(req_addr + 15'd2),
                         rd8(req_addr + 15'd1), rd8(req_addr + 15'd0)};
          end
          state <= request_write ? S_HOLD : S_RESPONSE;
        end
        S_RESPONSE: begin
          cpu_resp_valid <= !request_line;
          cpu_line_resp_valid <= request_line;
          state <= S_HOLD;
        end
        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  function automatic [31:0] rd32(input [14:0] off);
    rd32 = {rd8(off + 15'd3), rd8(off + 15'd2), rd8(off + 15'd1), rd8(off + 15'd0)};
  endfunction

  assign cpu_line_dout = {rd32({req_addr[14:4], 4'hC}), rd32({req_addr[14:4], 4'h8}),
                          rd32({req_addr[14:4], 4'h4}), rd32({req_addr[14:4], 4'h0})};

  assign bank_a     = mio1[0][3:0];
  assign bank_b     = mio1[2][3:0];
  assign plane_mode = mio2[0][0];
  assign vram_en    = mio2[2][0];

endmodule

`default_nettype wire
