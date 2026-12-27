`timescale 1ns/1ps
module pc9821_cpu_throttle #(
    parameter int SYS_CLOCK_HZ = 0
)(
    input  logic       clk,         // ungated platform clock
    input  logic       reset_n,
    input  logic [3:0] speed_sel,   // 0 = full speed (cpu_ce constant 1); 14, 15 reserved = full
    output logic       cpu_ce       // registered: the CPU gets the edge ending this cycle
);

  function automatic int rate_khz(input logic [3:0] sel);
    case (sel)
      4'd1:    rate_khz = 33000;
      4'd2:    rate_khz = 25000;
      4'd3:    rate_khz = 16000;
      4'd4:    rate_khz = 12000;
      4'd5:    rate_khz = 8000;
      4'd6:    rate_khz = 6000;
      4'd7:    rate_khz = 4000;
      4'd8:    rate_khz = 3000;
      4'd9:    rate_khz = 2000;
      4'd10:   rate_khz = 1500;
      4'd11:   rate_khz = 1000;
      4'd12:   rate_khz = 750;
      4'd13:   rate_khz = 500;
      default: rate_khz = 0;
    endcase
  endfunction

  localparam int CLOCK_RATE_KHZ = SYS_CLOCK_HZ / 1000;
  localparam int AW = $clog2(CLOCK_RATE_KHZ + 1) + 1;

  logic [3:0]    sel_r;
  logic [AW-1:0] acc;

  wire [AW-1:0] inc     = AW'(rate_khz(sel_r));
  wire          full    = (rate_khz(sel_r) == 0) || (rate_khz(sel_r) >= CLOCK_RATE_KHZ);
  wire [AW-1:0] sum     = acc + inc;
  wire          fire    = sum >= AW'(CLOCK_RATE_KHZ);

  always_ff @(posedge clk) begin
    sel_r <= speed_sel;
    if (!reset_n || full) begin
      acc    <= '0;
      cpu_ce <= 1'b1;
    end else begin
      cpu_ce <= fire;
      acc    <= fire ? sum - AW'(CLOCK_RATE_KHZ) : sum;
    end
  end

endmodule
