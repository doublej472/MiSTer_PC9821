//============================================================================
// 	YC - Luma / Chroma Generation 
//  Copyright (C) 2022 Mike Simone
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================
/* Colorspace
Y	0.299R' + 0.587G' + 0.114B'
U	0.492(B' - Y) = 504 (X 1024)
V	0.877(R' - Y) = 898 (X 1024)
*/
//////////////////////////////////////////////////////////

module yc_out #(
	parameter bit CHROMA_LPF = 1'b0
)
(
	input         clk,
	input  [39:0] PHASE_INC,
	input         PAL_EN,
	input         CVBS,
	input  [16:0] COLORBURST_RANGE,

	input	        hsync,
	input	        vsync,
	input	        csync,
	input	        de,

	input	 [23:0] din,
	output [23:0] dout,

	output reg	  hsync_o,
	output reg	  vsync_o,
	output reg	  csync_o,
	output reg	  de_o
);

wire [7:0] red = din[23:16];
wire [7:0] green = din[15:8];
wire [7:0] blue = din[7:0];

logic [7:0] red_1, blue_1, red_2, blue_2;

logic signed [20:0] yr = 0, yb = 0, yg = 0;
logic [7:0] luma_d0;
logic [7:0] luma_d1;
logic [7:0] luma_d2;
logic [7:0] luma_d3;
logic [7:0] luma_d4;

typedef struct {
	logic signed [20:0] y;
	logic signed [20:0] c;
	logic signed [20:0] u;
	logic signed [20:0] v;
	logic        burst;
	logic        chroma_en;
} phase_t;

phase_t phase[5];
reg unsigned [7:0] Y = 8'd0, C = 8'd128;
reg [6:0] hsync_dly = '0, vsync_dly = '0, csync_dly = '0;
reg de_dly0 = 1'b0, de_dly1 = 1'b0, de_dly2 = 1'b0, de_dly3 = 1'b0;
reg de_dly4 = 1'b0, de_dly5 = 1'b0, de_dly6 = 1'b0;


reg [10:0]  cburst_phase = 11'd0; // colorburst counter
reg unsigned [7:0] vref = 'd128; // Voltage reference point (Used for Chroma)
logic signed [10:0] chroma_COS = 11'sd0; // Chroma cos carrier
logic signed [10:0] chroma_SIN = 11'sd0; // Chroma sin carrier
logic signed [10:0] chroma_BURST = 11'sd0; // Chroma colorburst carrier
logic [7:0]  chroma_LUT = 8'd0;

/*
	The following LUT table was calculated by (sin((2 * pi * t) / 255) * 255) + 0.5f where t: 0 - 255
	8 bit sine look up table, first quarter only
*/
localparam logic [7:0] chroma_SIN_LUT[64] = '{
	0,   6,   13,  19,  25,  31,  38,  44,  50,  56,  62,  68,  74,  80,  86,  92,
	98,  104, 109, 115, 121, 126, 132, 137, 142, 147, 152, 157, 162, 167, 172, 176,
	181, 185, 190, 194, 198, 202, 205, 209, 213, 216, 219, 222, 225, 228, 231, 234,
	236, 238, 241, 243, 244, 246, 248, 249, 250, 251, 252, 253, 254, 254, 255, 255
};

function automatic signed [10:0] chroma_sin;
	input [7:0] idx;
	logic signed [10:0] lut_data;
begin
	lut_data   = {3'b000, chroma_SIN_LUT[idx[6] ? ~idx[5:0] : idx[5:0]]};
	chroma_sin = idx[7] ? -lut_data : lut_data;
end
endfunction

logic [39:0] phase_accum = 40'd0;
logic PAL_FLIP = 1'd0;
logic PAL_line_count = 1'd0;

wire signed [20:0] vref_s = $signed({13'd0, vref});

/**************************************
	Output Level Formatting
***************************************/

// Completed chroma waveform for the separate C output and the CVBS mixer.
// Outside active video and burst, the pipeline holds this at the 128 neutral level.
wire [7:0] chroma = phase[4].c[7:0];

/**************************************
	Optional Chroma Anti-Aliasing Low-Pass Filter (CHROMA_LPF = 1)

	High pixel-clock modes (e.g. 640px at 12-50 MHz) contain baseband U/V energy
	near 2*f_sc (7.16 MHz NTSC / 8.87 MHz PAL). Quadrature modulation onto f_sc
	folds the difference product (f_pix - f_sc) into the chroma passband as false
	hue/rainbow banding on dense vertical detail.

	When CHROMA_LPF = 1, a 2nd-order CIC (two cascaded N-tap running-sum boxcars)
	low-pass filters U and V before modulation:
	  - Transfer function: (sin(pi*N*f/clk) / (N*sin(pi*f/clk)))^2, placing a
	    double spectral null at f = clk / N.
	  - Tap count: N = round(clk / (2*f_sc)), derived automatically from PHASE_INC
	    (which equals 2^40 * f_sc / clk) so the double null tracks 2*f_sc across
	    any video clock and both NTSC and PAL without per-core tuning.
	  - Unity DC gain: sum2 is scaled by round(2^16 / N^2) in Q0.16 fixed point.
	  - Exact Y/C and colorburst alignment: two identical N-tap boxcars form a
	    symmetric (2N-1)-tap triangular FIR with integer group delay (N - 1) plus
	    3 pipeline registers (sum1, sum2, u_filt) = N + 2 clocks. A matched MLAB
	    delay line delays luma, DE, syncs and the colorburst reset trigger (hs_cb)
	    by N + 2 clocks.
	  - Line isolation: both integrators reset on hsync and flush_cnt masks stale
	    ring-buffer reads until fresh post-hsync samples reach each stage.

	When CHROMA_LPF = 0 (default), the generate block wires signals straight
	through with zero added logic or latency (bit-identical to stock yc_out).
***************************************/
wire        hs_cb;
wire  [7:0] luma_d1_a;
wire        de_dly3_a, hs_dly3_a, vs_dly3_a, cs_dly3_a;
wire signed [10:0] u_mod, v_mod;

generate
	if (CHROMA_LPF) begin : g_chroma_lpf
		localparam int LPF_MAX_N  = 16;                    // max taps per boxcar (power of 2)
		localparam int LPF_N_W    = $clog2(LPF_MAX_N + 1); // 5 bits (holds 1..16)
		localparam int CIC_ADDR_W = $clog2(LPF_MAX_N);     // 4 bits (16-entry ring)
		localparam int DLY_ADDR_W = 5;                     // 32-entry ring (covers max delay N+2 = 18)

		localparam int P12_W      = 12;                    // PHASE_INC[39:28] = floor(2^12 * f_sc / clk)
		localparam int P12_SCALE  = 1 << P12_W;            // 4096
		localparam int GAIN_W     = 16;                    // Q0.16 reciprocal gain 1 / N^2
		localparam int GAIN_SCALE = 1 << GAIN_W;           // 65536
		localparam int GAIN_HALF  = 1 << (GAIN_W - 1);     // 32768 (round-half-up bias)

		// Signed chroma widths: RGB in [0..255] yields |U| <= 111, |V| <= 157 (fits 9b signed).
		// At N = 16: |sum1| <= 157*16 = 2512 (< 4095 in 13b), |sum2| <= 157*256 = 40192 (< 65535 in 17b).
		localparam int UV_W       = 9;
		localparam int SUM1_W     = UV_W + CIC_ADDR_W;     // 13 bits
		localparam int SUM2_W     = SUM1_W + CIC_ADDR_W;   // 17 bits
		localparam int PROD_W     = SUM2_W + GAIN_W + 1;   // 34 bits (signed sum2 * unsigned gain)
		localparam int CIC_W      = 2 * UV_W + 2 * SUM1_W; // 44 bits packed in MLAB
		localparam int DLY_W      = 1 + 8 + 4;             // hs_cb + luma_d1 + {de, hs, vs, cs}

		// Choose N = round(clk / (2*f_sc)), clamped to 1..LPF_MAX_N.
		// The boundary clk / (2*f_sc) = k + 0.5 corresponds to p12 = round(P12_SCALE / (2*k + 1)).
		wire  [P12_W-1:0]   p12 = PHASE_INC[39 -: P12_W];
		logic [LPF_N_W-1:0] n_calc;
		always_comb begin
			n_calc = LPF_N_W'(LPF_MAX_N);
			for (int k = LPF_MAX_N - 1; k >= 1; k--) begin
				if (p12 >= P12_W'((P12_SCALE + k) / (2 * k + 1)))
					n_calc = LPF_N_W'(k);
			end
			if (p12 == '0)
				n_calc = LPF_N_W'(1);
		end

		// Reciprocal DC gain round(GAIN_SCALE / N^2) for N = 2..LPF_MAX_N (N = 1 bypasses scaling).
		logic [GAIN_W-1:0]  inv_n2;
		reg   [LPF_N_W-1:0] lpf_n = LPF_N_W'(1);
		always_comb begin
			inv_n2 = GAIN_W'((GAIN_SCALE + (LPF_MAX_N * LPF_MAX_N) / 2) / (LPF_MAX_N * LPF_MAX_N));
			for (int k = 2; k < LPF_MAX_N; k++) begin
				if (lpf_n == LPF_N_W'(k))
					inv_n2 = GAIN_W'((GAIN_SCALE + (k * k) / 2) / (k * k));
			end
		end

		wire signed [UV_W-1:0]   u_in   = phase[1].u[10 + UV_W - 1 : 10];
		wire signed [UV_W-1:0]   v_in   = phase[1].v[10 + UV_W - 1 : 10];
		reg  signed [SUM1_W-1:0] sum1_u = '0, sum1_v = '0;
		reg  signed [SUM2_W-1:0] sum2_u = '0, sum2_v = '0;
		reg  signed [UV_W-1:0]   u_filt = '0, v_filt = '0;
		reg  [CIC_ADDR_W-1:0]    wptr   = '0;
		reg  [DLY_ADDR_W-1:0]    dwptr  = '0;
		reg  [LPF_N_W-1:0]       flush_cnt = '0;

		// Ring-buffer read pointers (accounting for 1-cycle registered read into cic_q / dly_q):
		//   cic_mem delay = N clocks   -> rptr  = wptr  - (N - 1)   (4-bit wrap handles N = 16)
		//   dly_mem delay = N+2 clocks -> drptr = dwptr - (N + 1)
		wire [CIC_ADDR_W-1:0] rptr  = wptr  - (lpf_n[CIC_ADDR_W-1:0] - CIC_ADDR_W'(1));
		wire [DLY_ADDR_W-1:0] drptr = dwptr - (lpf_n + DLY_ADDR_W'(1));

		(* ramstyle = "MLAB, no_rw_check" *) reg [CIC_W-1:0] cic_mem [0:LPF_MAX_N-1];
		reg [CIC_W-1:0] cic_q = '0;
		(* ramstyle = "MLAB, no_rw_check" *) reg [DLY_W-1:0] dly_mem [0:(1<<DLY_ADDR_W)-1];
		reg [DLY_W-1:0] dly_q = '0;

		wire signed [UV_W-1:0]   mem_u, mem_v;
		wire signed [SUM1_W-1:0] mem_s1u, mem_s1v;
		assign {mem_u, mem_v, mem_s1u, mem_s1v} = cic_q;

		// Mask stale samples from the previous scanline until N (stage 1) / N+1 (stage 2) cycles after hsync.
		wire signed [UV_W-1:0]   old1_u = (flush_cnt < lpf_n)                ? '0 : mem_u;
		wire signed [UV_W-1:0]   old1_v = (flush_cnt < lpf_n)                ? '0 : mem_v;
		wire signed [SUM1_W-1:0] old2_u = (flush_cnt < lpf_n + LPF_N_W'(1))  ? '0 : mem_s1u;
		wire signed [SUM1_W-1:0] old2_v = (flush_cnt < lpf_n + LPF_N_W'(1))  ? '0 : mem_s1v;

		wire signed [PROD_W-1:0] prod_u = sum2_u * $signed({1'b0, inv_n2}) + $signed(PROD_W'(GAIN_HALF));
		wire signed [PROD_W-1:0] prod_v = sum2_v * $signed({1'b0, inv_n2}) + $signed(PROD_W'(GAIN_HALF));

		always_ff @(posedge clk) begin
			cic_mem[wptr]  <= {u_in, v_in, sum1_u, sum1_v};
			cic_q          <= cic_mem[rptr];
			dly_mem[dwptr] <= {hsync, luma_d1, de_dly3, hsync_dly[3], vsync_dly[3], csync_dly[3]};
			dly_q          <= dly_mem[drptr];
			wptr  <= wptr  + CIC_ADDR_W'(1);
			dwptr <= dwptr + DLY_ADDR_W'(1);

			if (hsync) begin
				lpf_n     <= n_calc;
				sum1_u    <= '0;
				sum1_v    <= '0;
				sum2_u    <= '0;
				sum2_v    <= '0;
				u_filt    <= '0;
				v_filt    <= '0;
				flush_cnt <= '0;
			end else if (lpf_n == LPF_N_W'(1)) begin
				// N = 1 bypass: 3-stage pipeline matches dly_mem delay (N + 2 = 3 clocks).
				sum1_u    <= {{CIC_ADDR_W{u_in[UV_W-1]}}, u_in};
				sum1_v    <= {{CIC_ADDR_W{v_in[UV_W-1]}}, v_in};
				sum2_u    <= {{CIC_ADDR_W{sum1_u[SUM1_W-1]}}, sum1_u};
				sum2_v    <= {{CIC_ADDR_W{sum1_v[SUM1_W-1]}}, sum1_v};
				u_filt    <= sum2_u[UV_W-1:0];
				v_filt    <= sum2_v[UV_W-1:0];
				flush_cnt <= '1;
			end else begin
				sum1_u    <= sum1_u + {{CIC_ADDR_W{u_in[UV_W-1]}}, u_in}     - {{CIC_ADDR_W{old1_u[UV_W-1]}}, old1_u};
				sum1_v    <= sum1_v + {{CIC_ADDR_W{v_in[UV_W-1]}}, v_in}     - {{CIC_ADDR_W{old1_v[UV_W-1]}}, old1_v};
				sum2_u    <= sum2_u + {{CIC_ADDR_W{sum1_u[SUM1_W-1]}}, sum1_u} - {{CIC_ADDR_W{old2_u[SUM1_W-1]}}, old2_u};
				sum2_v    <= sum2_v + {{CIC_ADDR_W{sum1_v[SUM1_W-1]}}, sum1_v} - {{CIC_ADDR_W{old2_v[SUM1_W-1]}}, old2_v};
				u_filt    <= prod_u[GAIN_W + UV_W - 1 : GAIN_W];
				v_filt    <= prod_v[GAIN_W + UV_W - 1 : GAIN_W];
				if (flush_cnt != '1) flush_cnt <= flush_cnt + LPF_N_W'(1);
			end
		end

		assign {hs_cb, luma_d1_a, de_dly3_a, hs_dly3_a, vs_dly3_a, cs_dly3_a} = dly_q;
		assign u_mod = {{(11-UV_W){u_filt[UV_W-1]}}, u_filt};
		assign v_mod = {{(11-UV_W){v_filt[UV_W-1]}}, v_filt};
	end else begin : g_no_chroma_lpf
		assign hs_cb     = hsync;
		assign luma_d1_a = luma_d1;
		assign de_dly3_a = de_dly3;
		assign hs_dly3_a = hsync_dly[3];
		assign vs_dly3_a = vsync_dly[3];
		assign cs_dly3_a = csync_dly[3];
		assign u_mod     = $signed(phase[1].u[20:10]);
		assign v_mod     = $signed(phase[1].v[20:10]);
	end
endgenerate

// This value is read before the delay line advances in the output register,
// so it matches the C/Y sample captured by Y and C below.
wire data_de = de_dly6;

// Keep the separate Y/C luma level identical for PAL and NTSC.
wire [7:0] luma_raw = luma_d4;

// Disabled 7.5 IRE setup scaling, retained here for reference.
// wire [15:0] luma_setup_scaled =
// 	{luma_raw, 8'd0} -
// 	{4'd0, luma_raw, 4'd0} -
// 	{7'd0, luma_raw, 1'd0} -
// 	{8'd0, luma_raw};
// wire [7:0] yc_luma_setup = luma_setup_scaled[15:8] + 8'd19;

wire [7:0] yc_luma = data_de ? luma_raw : 8'd0;

// CVBS intentionally keeps the original mixer behavior from the legacy module.
// The Y/C path below still applies the newer chroma gating changes.
wire [7:0] cvbs_out = {1'b0, luma_raw[7:1]} + {1'b0, chroma[7:1]};

/**************************************
	Generate Luma and Chroma Signals
***************************************/

always_ff @(posedge clk) begin
	// delay red / blue signals to align luma with U/V calculation (Fixes colorbleeding)
	red_1 <= red;
	blue_1 <= blue;
	red_2 <= red_1;
	blue_2 <= blue_1;

	// Calculate Luma signal
	yr <= {red, 8'd0} + {red, 5'd0}+ {red, 4'd0} + {red, 1'd0};
	yg <= {green, 9'd0} + {green, 6'd0} + {green, 4'd0} + {green, 3'd0} + green;
	yb <= {blue, 6'd0} + {blue, 5'd0} + {blue, 4'd0} + {blue, 2'd0} + blue;
	phase[0].y <= yr + yg + yb;

	// Generate the LUT values using the phase accumulator reference.
	phase_accum <= phase_accum + PHASE_INC;
	chroma_LUT <= phase_accum[39:32];

	// Adjust SINE carrier reference for PAL (Also adjust for PAL Switch)
	if (PAL_EN) begin
		if (PAL_FLIP)
			chroma_BURST <= chroma_sin(chroma_LUT + 8'd160);
		else
			chroma_BURST <= chroma_sin(chroma_LUT + 8'd96);
	end else  // Adjust SINE carrier reference for NTSC
		chroma_BURST <= chroma_sin(chroma_LUT + 8'd128);

	// Prepare LUT values for sin / cos (+90 degress)
	chroma_SIN <= chroma_sin(chroma_LUT);
	chroma_COS <= chroma_sin(chroma_LUT + 8'd64);

	// Calculate for U, V - Bit Shift Multiple by u = by * 1024 x 0.492 = 504, v = ry * 1024 x 0.877 = 898
	phase[0].u <= $signed({2'b0 ,(blue_2)}) - $signed({2'b0 ,phase[0].y[17:10]});
	phase[0].v <= $signed({2'b0 , (red_2)}) - $signed({2'b0 ,phase[0].y[17:10]});
	phase[1].u <= 21'($signed({phase[0].u, 8'd0}) + $signed({phase[0].u, 7'd0}) + $signed({phase[0].u, 6'd0}) + $signed({phase[0].u, 5'd0}) + $signed({phase[0].u, 4'd0}) + $signed({phase[0].u, 3'd0}));
	phase[1].v <= 21'($signed({phase[0].v, 9'd0}) + $signed({phase[0].v, 8'd0}) + $signed({phase[0].v, 7'd0}) + $signed({phase[0].v, 1'd0}));


	if (hs_cb) begin // Reset colorburst counter, as well as the calculated cos / sin values.
		cburst_phase <= 'd0;
		phase[2].u <= 21'b0;
		phase[2].v <= 21'b0;
		phase[2].burst <= 1'b0;
		phase[2].chroma_en <= 1'b0;
		phase[4].c <= vref_s;

		if (PAL_line_count) begin
			PAL_FLIP <= ~PAL_FLIP;
			PAL_line_count <= ~PAL_line_count;
		end
	end
	else begin // Generate Colorburst for 9 cycles
		if (cburst_phase >= COLORBURST_RANGE[16:10] && cburst_phase <= COLORBURST_RANGE[9:0]) begin // Start the color burst signal at 40 samples or 0.9 us
			// COLORBURST SIGNAL GENERATION (9 CYCLES ONLY or between count 40 - 240)
			phase[2].u <= $signed({chroma_BURST,5'd0});
			phase[2].v <= 21'b0;
			phase[2].burst <= 1'b1;
			phase[2].chroma_en <= 1'b0;

			// Division to scale down the results to fit 8 bit.
			if (PAL_EN)
				phase[3].u <= $signed(phase[2].u[20:8]) + $signed(phase[2].u[20:11]) + $signed(phase[2].u[20:12]) + $signed(phase[2].u[20:14]);
			else
				phase[3].u <= $signed(phase[2].u[20:8]) + $signed(phase[2].u[20:11]) + $signed(phase[2].u[20:12]) + $signed(phase[2].u[20:13]);

			phase[3].v <= phase[2].v;
		end	else begin  // MODULATE U, V for chroma
			/*
			U,V are both multiplied by 1024 earlier to scale for the decimals in the YUV colorspace conversion.
			U and V are both divided by 2^10 which introduce chroma subsampling of 4:1:1 (25% or from 8 bit to 6 bit)
			*/
			phase[2].u <= u_mod * chroma_SIN;
			phase[2].v <= v_mod * chroma_COS;
			phase[2].burst <= 1'b0;
			phase[2].chroma_en <= de_dly3_a;

			// Divide U*sin(wt) and V*cos(wt) to fit results to 8 bit
			phase[3].u <= $signed(phase[2].u[20:9]) + $signed(phase[2].u[20:10]) + $signed(phase[2].u[20:14]);
			phase[3].v <= $signed(phase[2].v[20:9]) + $signed(phase[2].v[20:10]) + $signed(phase[2].v[20:14]);
		end

		// Stop the colorburst timer as its only needed for the initial pulse
		if (cburst_phase <= COLORBURST_RANGE[9:0])
			cburst_phase <= cburst_phase + 9'd1;

		// Build the chroma byte only during burst or active video. Outside those
		// windows, hold chroma at the 128 reference level.
		if (phase[3].burst || phase[3].chroma_en) begin
			if (PAL_EN) begin
				if (PAL_FLIP)
					phase[4].c <= vref_s + phase[3].u - phase[3].v;
				else 
					phase[4].c <= vref_s + phase[3].u + phase[3].v;
				PAL_line_count <= 1'd1;
			end else
				phase[4].c <= vref_s + phase[3].u + phase[3].v;
		end else
			phase[4].c <= vref_s;
	end

	phase[3].burst <= phase[2].burst;
	phase[3].chroma_en <= phase[2].chroma_en;

	// Seven-cycle control delay (plus N+2 when CHROMA_LPF is enabled), sampled by the output registers below.
	hsync_dly <= {hsync_dly[5:4], hs_dly3_a, hsync_dly[2:0], hsync};
	vsync_dly <= {vsync_dly[5:4], vs_dly3_a, vsync_dly[2:0], vsync};
	csync_dly <= {csync_dly[5:4], cs_dly3_a, csync_dly[2:0], csync};
	de_dly0 <= de;
	de_dly1 <= de_dly0;	de_dly2 <= de_dly1;	de_dly3 <= de_dly2;	de_dly4 <= de_dly3_a;	de_dly5 <= de_dly4;	de_dly6 <= de_dly5;
	hsync_o <= hsync_dly[6]; vsync_o <= vsync_dly[6]; csync_o <= csync_dly[6]; de_o <= de_dly6;

	luma_d0 <= phase[0].y[17:10];luma_d1 <= luma_d0; luma_d2 <= luma_d1_a;	luma_d3 <= luma_d2;	luma_d4 <= luma_d3;

	// Select separate Y/C or packed CVBS output.
	C <= CVBS ? 8'd0 : chroma;
	Y <= CVBS ? cvbs_out : yc_luma;
end

assign dout = {C, Y, 8'd0};

endmodule
