// uwprobe: the unwedge core's port driver (tools/unwedge/README.md). The HPS writes a 64-bit
// command at byte 0x20300000 (its sequence number last); this module polls it through f2sdram
// port 1 (ram1, 64-bit) and, on a new sequence number, runs it on the scaler's port 0 (vbuf,
// 128-bit, word address = byte address >> 4):
//   cmd   = {seq[15:0], op[7:0], bc[7:0], n[15:0], tmo[15:0]}, word 1 [27:0] = addr
//   op 1  write: burstcount bc at byte 0x20400000 + addr*16, n beats; beat b = {32'h0F1E2D3C,
//         seq, b, 32'hBEEF0000 | b, 32'h554E5751} (low word first in memory)
//   op 2  read: burstcount bc at the same address, counts the returned beats
//   op 3  stream: back-to-back bursts of bc beats for tmo units (beat magic 32'h554E5752)
//   tmo   in units of 2^17 clk_100m cycles; a request held off that long is dropped
// Status at byte 0x20300040: {seq, op, flags (bit0 done, bit1 timed out), beats accepted},
// then {beats read, 16'h0, first read word}.
module uwprobe
(
	input              clk,
	input              reset,
	// vbuf
	output reg  [27:0] v_address,
	output reg   [7:0] v_burstcount,
	input              v_waitrequest,
	output reg [127:0] v_writedata,
	output      [15:0] v_byteenable,
	output reg         v_write,
	input      [127:0] v_readdata,
	input              v_readdatavalid,
	output reg         v_read,
	// ram1
	output reg  [28:0] r_address,
	output       [7:0] r_burstcount,
	input              r_waitrequest,
	output reg  [63:0] r_writedata,
	output       [7:0] r_byteenable,
	output reg         r_write,
	input       [63:0] r_readdata,
	input              r_readdatavalid,
	output reg         r_read,
	output      [15:0] dbg_seq
);

assign v_byteenable = 16'hFFFF;
assign r_burstcount = 8'd1;
assign r_byteenable = 8'hFF;

localparam [28:0] MBOX  = 29'h4060000;  // byte 0x20300000
localparam [28:0] MBOX1 = 29'h4060001;  // byte 0x20300008: address (vbuf words from 0x20400000)
localparam [28:0] STAT  = 29'h4060008;  // byte 0x20300040
localparam [27:0] VBASE = 28'h2040000;  // byte 0x20400000

localparam P_START=0, P_RD=1, P_RDW=2, P_RD1=3, P_RD1W=4, P_DEC=5, P_W=6, P_WGO=7, P_R=8, P_RWAIT=9,
           P_ST0=10, P_ST1=11, P_ST2=12, P_GAP=13, P_S=14;

reg  [3:0] st = P_START;
reg [27:0] dly = 0;
reg [15:0] last = 16'hFFFF;
reg [63:0] cmd;
reg [27:0] vaddr;
reg [15:0] acc, nrdv, want;
reg [31:0] rd0;
reg        tmo;
reg [31:0] tcnt, tlim;
reg [15:0] b;
reg [31:0] ttot;
reg  [7:0] bb;

assign dbg_seq = last;
wire [15:0] c_seq = cmd[63:48];
wire  [7:0] c_op  = cmd[47:40];
wire  [7:0] c_bc  = cmd[39:32];
wire [15:0] c_n   = cmd[31:16];
wire [15:0] c_tmo = cmd[15:0];

always @(posedge clk) begin
	if (reset) begin
		st <= P_START; dly <= 0; v_write <= 0; v_read <= 0; r_write <= 0; r_read <= 0;
	end
	else case (st)
	P_START: begin                                  // ~1.3 s after reset
		dly <= dly + 1'd1;
		if (dly[27]) begin dly <= 0; st <= P_RD; end
	end
	P_GAP: begin
		dly <= dly + 1'd1;
		if (dly[16]) begin dly <= 0; st <= P_RD; end
	end
	P_RD: begin
		if (!r_read) begin r_read <= 1; r_address <= MBOX; end
		else if (!r_waitrequest) begin r_read <= 0; st <= P_RDW; end
	end
	P_RDW: if (r_readdatavalid) begin cmd <= r_readdata; st <= P_RD1; end
	P_RD1: begin
		if (!r_read) begin r_read <= 1; r_address <= MBOX1; end
		else if (!r_waitrequest) begin r_read <= 0; st <= P_RD1W; end
	end
	P_RD1W: if (r_readdatavalid) begin vaddr <= VBASE + r_readdata[27:0]; st <= P_DEC; end
	P_DEC: begin
		if (c_seq == last || (c_op != 1 && c_op != 2 && c_op != 3)) st <= P_GAP;
		else begin
			last <= c_seq; acc <= 0; nrdv <= 0; rd0 <= 0; tmo <= 0; b <= 0; tcnt <= 0;
			tlim <= {c_tmo, 17'd0};                  // ~1.3 ms units at 100 MHz
			want <= c_n; ttot <= 0; bb <= 0;
			st <= (c_op == 1) ? P_W : (c_op == 2) ? P_R : P_S;
		end
	end
	P_W: begin                                      // push n beats, burstcount bc throughout
		if (acc == want) begin v_write <= 0; st <= P_ST0; end
		else begin
			if (!v_write) begin
				v_write <= 1; v_address <= vaddr; v_burstcount <= c_bc;
				v_writedata <= {32'h0F1E2D3C, c_seq, acc, 32'hBEEF0000 | acc, 32'h554E5751};
				tcnt <= 0;
			end
			else if (!v_waitrequest) begin
				acc <= acc + 1'd1; tcnt <= 0;
				v_writedata <= {32'h0F1E2D3C, c_seq, acc + 1'd1, 32'hBEEF0000 | (acc + 1'd1), 32'h554E5751};
				if (acc + 1'd1 == want) v_write <= 0;
			end
			else begin
				tcnt <= tcnt + 1'd1;
				if (tcnt == tlim) begin v_write <= 0; tmo <= 1; st <= P_ST0; end
			end
		end
	end
	P_R: begin
		if (!v_read) begin v_read <= 1; v_address <= vaddr; v_burstcount <= c_bc; tcnt <= 0; end
		else if (!v_waitrequest) begin v_read <= 0; tcnt <= 0; st <= P_RWAIT; end
		else begin
			tcnt <= tcnt + 1'd1;
			if (tcnt == tlim) begin v_read <= 0; tmo <= 1; st <= P_ST0; end
		end
	end
	P_RWAIT: begin
		tcnt <= tcnt + 1'd1;
		if (v_readdatavalid) begin
			if (nrdv == 0) rd0 <= v_readdata[31:0];
			nrdv <= nrdv + 1'd1;
			if (nrdv + 1'd1 == c_bc) st <= P_ST0;
		end
		else if (tcnt == tlim) begin tmo <= 1; st <= P_ST0; end
	end
	P_S: begin                                      // stream full bursts of bc until tmo_ms has passed
		ttot <= ttot + 1'd1;
		if (!v_write) begin
			if (ttot >= tlim) st <= P_ST0;
			else begin
				v_write <= 1; v_address <= vaddr; v_burstcount <= c_bc; bb <= 0;
				v_writedata <= {32'h0F1E2D3C, c_seq, acc, 32'hBEEF0000 | acc, 32'h554E5752};
			end
		end
		else if (!v_waitrequest) begin
			acc <= acc + 1'd1;
			v_writedata <= {32'h0F1E2D3C, c_seq, acc + 1'd1, 32'hBEEF0000 | (acc + 1'd1), 32'h554E5752};
			bb <= bb + 1'd1;
			if (bb + 1'd1 == c_bc) v_write <= 0;
		end
		else if (ttot >= {tlim, 1'b0}) begin v_write <= 0; tmo <= 1; st <= P_ST0; end
	end
	P_ST0: begin
		if (!r_write) begin
			r_write <= 1; r_address <= STAT; r_writedata <= {c_seq, c_op, 6'd0, tmo, 1'b1, 16'd0, acc};
		end
		else if (!r_waitrequest) begin
			r_address <= STAT + 1'd1; r_writedata <= {nrdv, 16'd0, rd0}; st <= P_ST1;
		end
	end
	P_ST1: if (!r_waitrequest) begin r_write <= 0; dly <= 0; st <= P_GAP; end
	default: st <= P_GAP;
	endcase
end

endmodule
