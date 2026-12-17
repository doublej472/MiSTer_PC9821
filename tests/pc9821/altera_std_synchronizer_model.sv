// The Quartus megafunction `altera_std_synchronizer` (depth-stage synchronizer) as a plain
// simulation model: `dout` is `din` delayed by `depth` clocks, cleared while `reset_n` is low.
module altera_std_synchronizer #(
	parameter integer depth = 3
) (
	input  wire clk,
	input  wire reset_n,
	input  wire din,
	output wire dout
);
	reg [depth-1:0] sync;
	integer i;
	always @(posedge clk or negedge reset_n) begin
		if (!reset_n)
			sync <= '0;
		else begin
			sync[0] <= din;
			for (i = 1; i < depth; i = i + 1)
				sync[i] <= sync[i-1];
		end
	end
	assign dout = sync[depth-1];
endmodule
