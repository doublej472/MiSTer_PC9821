// SPAN: src/pcm86/pc9821_pcm86.sv | localparam [15:0] P_SPARE0 | localparam [15:0] P_SPARE2
// SPAN: src/pcm86/pc9821_pcm86.sv | wire wr_vol  = | wire wr_data =
// SPAN: src/pcm86/pc9821_pcm86.sv | case (io_addr[3:1]) | endcase
// PLANT: wire wr_dac  = io_wr && (io_addr[3:1] == P_DAC[3:1]); => wire wr_dac  = io_wr && (io_addr[3:1] == P_FIFO[3:1]);
// PLANT: P_DATA[3:1]:   io_dout = 8'hEE; => P_DATA[3:1]:   io_dout = 8'hFF;
// PLANT: P_FIFO[3:1]:   io_dout = => P_SPARE1[3:1]:   io_dout =
// PLANT: assume_cs = pcm_cs; => assume_cs = 1'b1;
// Equivalence: pc9821_pcm86 port decode on io_addr[3:1] against the full 16-bit decode, within pcm_cs.
module m(input [15:0] io_addr, input io_wr, input buf_full, buf_empty, ovf_seen, phase_bit,
         input irq_query, input [7:0] fifo, input [6:0] dactrl, output mismatch);
  // SPAN-HERE
  // SPAN-HERE
  reg [7:0] io_dout;
  always @* begin
    // SPAN-HERE
  end
  wire o_wr_vol  = io_wr && (io_addr == P_VOLUME);
  wire o_wr_fifo = io_wr && (io_addr == P_FIFO);
  wire o_wr_dac  = io_wr && (io_addr == P_DAC);
  wire o_wr_data = io_wr && (io_addr == P_DATA);
  reg [7:0] o_dout;
  always @* begin
    case (io_addr)
      P_VOLUME: o_dout = {buf_full, buf_empty, ovf_seen, 4'b0000, phase_bit};
      P_FIFO:   o_dout = {fifo[7:5], irq_query, fifo[3:0]};
      P_DAC:    o_dout = {1'b1, dactrl};
      P_SPARE0, P_SPARE1, P_SPARE2: o_dout = 8'hFF;
      P_DATA:   o_dout = 8'hEE;
      default:  o_dout = 8'hFF;
    endcase
  end
  wire pcm_cs = (io_addr == 16'h0A462) || (io_addr == 16'h0A464) ||
                (io_addr == 16'h0A466) || (io_addr == 16'h0A468) ||
                (io_addr == 16'h0A46A) || (io_addr == 16'h0A46C) ||
                (io_addr == 16'h0A46E);
  wire assume_cs;
  assign assume_cs = pcm_cs;
  assign mismatch = assume_cs && ({wr_vol, wr_fifo, wr_dac, wr_data, io_dout}
                                  != {o_wr_vol, o_wr_fifo, o_wr_dac, o_wr_data, o_dout});
endmodule
