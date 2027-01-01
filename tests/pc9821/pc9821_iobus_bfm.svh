// Public-port-only I/O bus master tasks for standalone pc9821_iobus testbenches.
// Include inside a bench module that declares:
//   clk, cpu_addr[31:0], cpu_din[31:0], cpu_be[3:0], cpu_valid, cpu_write,
//   cpu_dout[31:0], cpu_ready, cpu_resp_valid
//
// Handshakes strictly on cpu_valid / cpu_ready / cpu_resp_valid (zero internal
// `dut.state` peeks). After each transaction completes, drops cpu_valid for one
// negedge so pc9821_iobus exits S_HOLD cleanly before the next request.

task automatic iobus_wr32(
    input [15:0] port,
    input [3:0]  be,
    input [31:0] data
);
  integer guard;
  begin
    @(negedge clk);
    cpu_addr  = {16'h0000, port[15:2], 2'b00};
    cpu_din   = data;
    cpu_be    = be;
    cpu_write = 1'b1;
    cpu_valid = 1'b1;
    guard = 0;
    @(posedge clk);
    while (!cpu_ready && guard < 100000) begin
      @(posedge clk);
      guard = guard + 1;
    end
    if (!cpu_ready) $fatal(1, "iobus_wr32: timeout waiting for cpu_ready on port %04x", port);
    @(negedge clk);
    cpu_valid = 1'b0;
    cpu_write = 1'b0;
    cpu_be    = 4'h0;
    @(posedge clk);
  end
endtask

task automatic iobus_rd32(
    input  [15:0] port,
    input  [3:0]  be,
    output [31:0] data
);
  integer guard;
  reg got_resp;
  begin
    @(negedge clk);
    cpu_addr  = {16'h0000, port[15:2], 2'b00};
    cpu_din   = 32'd0;
    cpu_be    = be;
    cpu_write = 1'b0;
    cpu_valid = 1'b1;
    got_resp  = 1'b0;
    guard = 0;
    @(posedge clk);
    while (!cpu_ready && guard < 100000) begin
      @(posedge clk);
      guard = guard + 1;
    end
    if (!cpu_ready) $fatal(1, "iobus_rd32: timeout waiting for cpu_ready on port %04x", port);
    if (cpu_resp_valid) begin
      data     = cpu_dout;
      got_resp = 1'b1;
    end
    @(negedge clk);
    cpu_valid = 1'b0;
    cpu_be    = 4'h0;
    while (!got_resp && guard < 100000) begin
      @(posedge clk);
      if (cpu_resp_valid) begin
        data     = cpu_dout;
        got_resp = 1'b1;
      end
      guard = guard + 1;
    end
    if (!got_resp) $fatal(1, "iobus_rd32: timeout waiting for cpu_resp_valid on port %04x", port);
    @(posedge clk);
  end
endtask

task automatic iobus_wr8(input [15:0] port, input [7:0] val);
  begin
    iobus_wr32(port, 4'b0001 << port[1:0], {4{val}});
  end
endtask

task automatic iobus_rd8(input [15:0] port, output [7:0] val);
  reg [31:0] w;
  begin
    iobus_rd32(port, 4'b0001 << port[1:0], w);
    val = w[{port[1:0], 3'b000} +: 8];
  end
endtask

task automatic iobus_wr16(input [15:0] port, input [15:0] val);
  begin
    iobus_wr32(port, port[1] ? 4'b1100 : 4'b0011, {2{val}});
  end
endtask

task automatic iobus_rd16(input [15:0] port, output [15:0] val);
  reg [31:0] w;
  begin
    iobus_rd32(port, port[1] ? 4'b1100 : 4'b0011, w);
    val = port[1] ? w[31:16] : w[15:0];
  end
endtask
