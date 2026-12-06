// SPAN: src/pc9821/timers/pc9821_pit.sv | reg [7:0] dout_reg; | assign dout = dout_reg;
// PLANT: default: dout_reg = read_hi[addr] ? read_w[15:8] : read_w[7:0]; => default: dout_reg = read_hi[addr] ? read_w[7:0] : read_w[7:0];
// PLANT: wire [15:0] read_w = (read_latched[addr] || read_latch_2nd[addr]) ? read_latch[addr] => wire [15:0] read_w = (read_latched[addr]) ? read_latch[addr]
// Equivalence: pc9821_pit I/O read mux against the pre-rewrite block that inferred a latch.
module m(input cs, rd, input [1:0] addr,
         input [1:0] rw0, rw1, rw2,
         input [15:0] rl0, rl1, rl2, er0, er1, er2,
         input [2:0] latched, latch2, hi, stat,
         input [7:0] st0, st1, st2,
         output mismatch);
  wire [1:0]  rw_mode        [0:2];
  wire [15:0] read_latch     [0:2];
  wire [15:0] elem_ri        [0:2];
  wire        read_latched   [0:2];
  wire        read_latch_2nd [0:2];
  wire        read_hi        [0:2];
  wire        read_stat_pend [0:2];
  wire [7:0]  read_status    [0:2];
  assign rw_mode[0] = rw0; assign rw_mode[1] = rw1; assign rw_mode[2] = rw2;
  assign read_latch[0] = rl0; assign read_latch[1] = rl1; assign read_latch[2] = rl2;
  assign elem_ri[0] = er0; assign elem_ri[1] = er1; assign elem_ri[2] = er2;
  assign read_status[0] = st0; assign read_status[1] = st1; assign read_status[2] = st2;
  genvar g;
  generate for (g = 0; g < 3; g = g + 1) begin : f
    assign read_latched[g] = latched[g]; assign read_latch_2nd[g] = latch2[g];
    assign read_hi[g] = hi[g]; assign read_stat_pend[g] = stat[g];
  end endgenerate
  wire [7:0] dout;
  // SPAN-HERE
  reg [7:0] o_dout_reg;
  reg [15:0] o_read_w;
  always @(*) begin
    if (cs && rd) begin
      if (addr == 2'd3) begin
        o_dout_reg = 8'hFF;
      end else if (read_stat_pend[addr]) begin
        o_dout_reg = read_status[addr];
      end else begin
        o_read_w = (read_latched[addr] || read_latch_2nd[addr]) ? read_latch[addr]
                : elem_ri[addr];
        case (rw_mode[addr])
          2'd1:    o_dout_reg = o_read_w[7:0];
          2'd2:    o_dout_reg = o_read_w[15:8];
          default: o_dout_reg = read_hi[addr] ? o_read_w[15:8] : o_read_w[7:0];
        endcase
      end
    end else begin
      o_dout_reg = 8'hFF;
    end
  end
  assign mismatch = o_dout_reg != dout;
endmodule
