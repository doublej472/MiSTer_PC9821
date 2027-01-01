// The graphics palettes: index and colour mode to RGB. A write shows on the next dot, as on the Xe10
// (docs/probes/XE10T-XE10-RASTER.TXT:27, :28); NP2kai and MAME wait for the next line.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, no reset port, no parameters. Power-up state:
//    16-colour MLAB initializes to NEC's itf.rom 0x042F table; 256-colour M10K and read/forward
//    registers power up to 0. Structural `ifdef VERILATOR branch models the Cyclone V altsyncram
//    TDP M10K blocks used for synthesis.
// 2. Handshake: no backpressure; synchronous 1-cycle write strobes we (16-col) and p256_we (256-col)
//    on posedge clk; continuous lookup on idx, idx256, and p256_widx.
// 3. Latency & mode asymmetry:
//    - 16-colour / 8-colour digital (idx, mode16, dig -> colour): 0-clock combinational lookup;
//      1-cycle write-to-read MLAB hazard is bypassed via *_d forwarding so writes appear next clock.
//    - 256-colour display lookup (idx256 -> colour256): 1-clock registered read (OLD_DATA mixed-port).
//    - 256-colour CPU read-back (p256_widx -> p256_rdata): 1-clock registered read with coupled {R,G}
//      read-enable hold (writing G or R holds both R and G lanes of p256_rdata via shared 256x16 M10K
//      rden_a = !(we_g || we_r); writing B holds only the B lane via rden_a = !we_b).
// 4. Packing & valid ranges:
//    - idx[7:0]: upper nibble idx[7:4] is ignored; mode16=1 uses idx[3:0], mode16=0 uses idx[2:0].
//    - colour[11:0]    = {R[3:0], G[3:0], B[3:0]}.
//    - colour256[23:0] = {R[7:0], G[7:0], B[7:0]}.
//    - p256_rdata[23:0]= {B[7:0], R[7:0], G[7:0]} (distinct from colour256 channel order).
//    - wchan / p256_wchan: 2'd0 = G, 2'd1 = R, 2'd2 or 2'd3 = B.
//    - dig[31:0]: swizzled bytes d0=dig[7:0] (idx 0,4), d1=dig[23:16] (idx 1,5), d2=dig[15:8]
//      (idx 2,6), d3=dig[31:24] (idx 3,7); high nibble [6:4]={G,R,B} -> idx 0..3, low [2:0] -> 4..7.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gfx_palette (
    input  wire        clk,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [7:0]  idx,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        mode16,
    input  wire [31:0] dig,
    // palnum & 15 (NP2kai io/gdc.c:862)
    input  wire        we,
    input  wire [3:0]  widx,
    input  wire [1:0]  wchan,
    input  wire [3:0]  wdata,
    output wire [11:0] colour,

    // The 256-colour table is separate and holds full bytes (NP2kai vram/palettes.c pal_make9821; MAME m_pegc).
    input  wire        p256_we,
    input  wire [7:0]  p256_widx,
    input  wire [1:0]  p256_wchan,
    input  wire [7:0]  p256_wdata,
    input  wire [7:0]  idx256,
    output wire [23:0] colour256,
    output wire [23:0] p256_rdata
);

  wire we_g = p256_we && (p256_wchan == 2'd0);
  wire we_r = p256_we && (p256_wchan == 2'd1);
  wire we_b = p256_we && !(p256_wchan == 2'd0) && !(p256_wchan == 2'd1);

`ifdef VERILATOR
  reg [7:0] pal256_g [0:255];
  reg [7:0] pal256_r [0:255];
  reg [7:0] pal256_b [0:255];
  reg [7:0] p256_q_g, p256_q_r, p256_q_b;
  reg [23:0] colour256_q;
  assign p256_rdata = {p256_q_b, p256_q_r, p256_q_g};
  assign colour256  = colour256_q;

  integer p256_i;
  initial begin
    // NP2kai gdc_reset zeroes it.
    for (p256_i = 0; p256_i < 256; p256_i = p256_i + 1) begin
      pal256_g[p256_i] = 8'h00;
      pal256_r[p256_i] = 8'h00;
      pal256_b[p256_i] = 8'h00;
    end
    colour256_q = 24'h000000;
    p256_q_g = 8'h00;
    p256_q_r = 8'h00;
    p256_q_b = 8'h00;
  end

  always @(posedge clk) begin
    if (we_g) pal256_g[p256_widx] <= p256_wdata;
    if (we_r) pal256_r[p256_widx] <= p256_wdata;
    if (!(we_g || we_r)) begin
      p256_q_g <= pal256_g[p256_widx];
      p256_q_r <= pal256_r[p256_widx];
    end
  end
  always @(posedge clk) begin
    if (we_b) pal256_b[p256_widx] <= p256_wdata;
    else      p256_q_b <= pal256_b[p256_widx];
  end

  always @(posedge clk) begin
    colour256_q <= {pal256_r[idx256], pal256_g[idx256], pal256_b[idx256]};
  end
`else
  // Instantiated: Quartus 17.0 infers this read-enable hold beside a mixed-port OLD_DATA read only as two copies per
  // lane. Packing {R, G} into one 256x16 TDP M10K with byte enables uses 2 M10Ks instead of 3.
  wire        we_rg = we_r || we_g;
  wire [15:0] rg_qa, rg_qb;
  wire  [7:0] b_qa, b_qb;

  altsyncram #(
      .operation_mode("BIDIR_DUAL_PORT"),
      .intended_device_family("Cyclone V"),
      .lpm_type("altsyncram"),
      .ram_block_type("M10K"),
      .numwords_a(256), .widthad_a(8), .width_a(16), .width_byteena_a(2),
      .numwords_b(256), .widthad_b(8), .width_b(16), .width_byteena_b(1),
      .outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"),
      .address_reg_b("CLOCK0"), .indata_reg_b("CLOCK0"), .wrcontrol_wraddress_reg_b("CLOCK0"),
      .read_during_write_mode_mixed_ports("OLD_DATA"),
      .read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"),
      .read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
      .power_up_uninitialized("FALSE"),
      .outdata_aclr_a("NONE"), .outdata_aclr_b("NONE"),
      .clock_enable_input_a("BYPASS"), .clock_enable_input_b("BYPASS"),
      .clock_enable_output_a("BYPASS"), .clock_enable_output_b("BYPASS")
  ) u_rg (
      .clock0(clk), .clock1(1'b1),
      .address_a(p256_widx), .data_a({p256_wdata, p256_wdata}), .wren_a(we_rg), .rden_a(!we_rg),
      .q_a(rg_qa),
      .address_b(idx256), .data_b(16'h0000), .wren_b(1'b0), .rden_b(1'b1), .q_b(rg_qb),
      .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0),
      .byteena_a({we_r, we_g}), .byteena_b(1'b1),
      .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .eccstatus()
  );

  altsyncram #(
      .operation_mode("BIDIR_DUAL_PORT"),
      .intended_device_family("Cyclone V"),
      .lpm_type("altsyncram"),
      .ram_block_type("M10K"),
      .numwords_a(256), .widthad_a(8), .width_a(8), .width_byteena_a(1),
      .numwords_b(256), .widthad_b(8), .width_b(8), .width_byteena_b(1),
      .outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"),
      .address_reg_b("CLOCK0"), .indata_reg_b("CLOCK0"), .wrcontrol_wraddress_reg_b("CLOCK0"),
      .read_during_write_mode_mixed_ports("OLD_DATA"),
      .read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"),
      .read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
      .power_up_uninitialized("FALSE"),
      .outdata_aclr_a("NONE"), .outdata_aclr_b("NONE"),
      .clock_enable_input_a("BYPASS"), .clock_enable_input_b("BYPASS"),
      .clock_enable_output_a("BYPASS"), .clock_enable_output_b("BYPASS")
  ) u_b (
      .clock0(clk), .clock1(1'b1),
      .address_a(p256_widx), .data_a(p256_wdata), .wren_a(we_b), .rden_a(!we_b),
      .q_a(b_qa),
      .address_b(idx256), .data_b(8'h00), .wren_b(1'b0), .rden_b(1'b1), .q_b(b_qb),
      .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0),
      .byteena_a(1'b1), .byteena_b(1'b1),
      .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .eccstatus()
  );

  assign p256_rdata = {b_qa, rg_qa[15:8], rg_qa[7:0]};
  assign colour256  = {rg_qb[15:8], rg_qb[7:0], b_qb};
`endif

  // An MLAB read of an entry written at the last edge is undefined for that clock, so the *_d registers answer it.
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_g [0:15];
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_r [0:15];
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_b [0:15];
  reg        we_d;
  reg [3:0]  widx_d;
  reg [1:0]  wchan_d;
  reg [3:0]  wdata_d;

  // NEC's 16-colour power-on table, itf.rom 0x042F, packed {R,G,B}. A function, because Quartus 17.0.2 rejects an
  // aggregate parameter.
  function [11:0] pal_power_on(input [3:0] e);
    case (e)
      4'd0:  pal_power_on = 12'h000;
      4'd1:  pal_power_on = 12'h007;
      4'd2:  pal_power_on = 12'h700;
      4'd3:  pal_power_on = 12'h707;
      4'd4:  pal_power_on = 12'h070;
      4'd5:  pal_power_on = 12'h077;
      4'd6:  pal_power_on = 12'h770;
      4'd7:  pal_power_on = 12'h777;
      4'd8:  pal_power_on = 12'h444;
      4'd9:  pal_power_on = 12'h00F;
      4'd10: pal_power_on = 12'hF00;
      4'd11: pal_power_on = 12'hF0F;
      4'd12: pal_power_on = 12'h0F0;
      4'd13: pal_power_on = 12'h0FF;
      4'd14: pal_power_on = 12'hFF0;
      default: pal_power_on = 12'hFFF;
    endcase
  endfunction

  integer i;
  reg [11:0] po;
  initial begin
    for (i = 0; i < 16; i = i + 1) begin
      po = pal_power_on(i[3:0]);
      lane_g[i] = po[7:4];
      lane_r[i] = po[11:8];
      lane_b[i] = po[3:0];
    end
    we_d    = 1'b0;
    widx_d  = 4'd0;
    wchan_d = 2'd0;
    wdata_d = 4'd0;
  end

  always @(posedge clk) begin
    if (we && wchan == 2'd0) lane_g[widx] <= wdata;
    if (we && wchan == 2'd1) lane_r[widx] <= wdata;
    if (we && wchan[1])      lane_b[widx] <= wdata;
  end

  always @(posedge clk) begin
    we_d    <= we;
    widx_d  <= widx;
    wchan_d <= wchan;
    wdata_d <= wdata;
  end

  wire [3:0]  rd_g  = lane_g[idx[3:0]];
  wire [3:0]  rd_r  = lane_r[idx[3:0]];
  wire [3:0]  rd_b  = lane_b[idx[3:0]];
  wire        hit_d = we_d && (idx[3:0] == widx_d);
  wire [11:0] disp_q = {(hit_d && wchan_d == 2'd1) ? wdata_d : rd_r,
                        (hit_d && wchan_d == 2'd0) ? wdata_d : rd_g,
                        (hit_d && wchan_d[1])      ? wdata_d : rd_b};

  wire [7:0] d0 = dig[7:0];
  wire [7:0] d1 = dig[23:16];
  wire [7:0] d2 = dig[15:8];
  wire [7:0] d3 = dig[31:24];
  /* verilator lint_off WIDTHTRUNC */
  wire [11:0] digpal [0:7];
  assign digpal[0] = { (d0 & 8'h20) ? 4'hF : 4'h0,
                       (d0 & 8'h40) ? 4'hF : 4'h0,
                       (d0 & 8'h10) ? 4'hF : 4'h0 };
  assign digpal[1] = { (d1 & 8'h20) ? 4'hF : 4'h0,
                       (d1 & 8'h40) ? 4'hF : 4'h0,
                       (d1 & 8'h10) ? 4'hF : 4'h0 };
  assign digpal[2] = { (d2 & 8'h20) ? 4'hF : 4'h0,
                       (d2 & 8'h40) ? 4'hF : 4'h0,
                       (d2 & 8'h10) ? 4'hF : 4'h0 };
  assign digpal[3] = { (d3 & 8'h20) ? 4'hF : 4'h0,
                       (d3 & 8'h40) ? 4'hF : 4'h0,
                       (d3 & 8'h10) ? 4'hF : 4'h0 };
  assign digpal[4] = { (d0 & 8'h02) ? 4'hF : 4'h0,
                       (d0 & 8'h04) ? 4'hF : 4'h0,
                       (d0 & 8'h01) ? 4'hF : 4'h0 };
  assign digpal[5] = { (d1 & 8'h02) ? 4'hF : 4'h0,
                       (d1 & 8'h04) ? 4'hF : 4'h0,
                       (d1 & 8'h01) ? 4'hF : 4'h0 };
  assign digpal[6] = { (d2 & 8'h02) ? 4'hF : 4'h0,
                       (d2 & 8'h04) ? 4'hF : 4'h0,
                       (d2 & 8'h01) ? 4'hF : 4'h0 };
  assign digpal[7] = { (d3 & 8'h02) ? 4'hF : 4'h0,
                       (d3 & 8'h04) ? 4'hF : 4'h0,
                       (d3 & 8'h01) ? 4'hF : 4'h0 };
  /* verilator lint_on WIDTHTRUNC */

  assign colour = mode16 ? disp_q : digpal[idx[2:0]];

endmodule

`default_nettype wire
