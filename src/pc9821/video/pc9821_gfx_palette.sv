// PC-9821 graphics palette: palette index and colour mode -> {R,G,B} nibbles.
// A palette write reaches the next dot, mid-line: the real Xe10 DAC takes a write at once
// (docs/probes/XE10T-XE10-RASTER.TXT:27 `P RASTER TOGGLE`, :28 `P RASTER DTOGGLE`); NP2kai draws it from
// the next line pair (vram/scrndraw.c rasterdraw) and MAME from the next line (pc9801.cpp pc9801rs_a0_w).

`default_nettype none

module pc9821_gfx_palette (
    input  wire        clk,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [7:0]  idx,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        mode16,
    input  wire [31:0] dig,
    // widx is palnum & 15 (NP2kai io/gdc.c:862 gdc_setanalogpal(gdc.palnum & 15)).
    input  wire        we,
    input  wire [3:0]  widx,
    input  wire [1:0]  wchan,
    input  wire [3:0]  wdata,
    output wire [11:0] colour,

    // The 256-colour table is separate from the 16-colour one in the references (MAME m_pegc.r/g/b[256]; NP2kai
    // anareg[16*3 + palnum*4 + c]) and holds full bytes (NP2kai vram/palettes.c pal_make9821 `p[i].p.g = pal[i*4+0]`).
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
    // NP2kai gdc_reset zeroes the store.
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
    else      p256_q_g <= pal256_g[p256_widx];
  end
  always @(posedge clk) begin
    if (we_r) pal256_r[p256_widx] <= p256_wdata;
    else      p256_q_r <= pal256_r[p256_widx];
  end
  always @(posedge clk) begin
    if (we_b) pal256_b[p256_widx] <= p256_wdata;
    else      p256_q_b <= pal256_b[p256_widx];
  end

  always @(posedge clk) begin
    colour256_q <= {pal256_r[idx256], pal256_g[idx256], pal256_b[idx256]};
  end
`else
  // Quartus 17.0 infers this read-enable hold beside a mixed-port OLD_DATA read only as two simple
  // dual-port copies per lane; the instance is one true dual-port block. altera_mf.v altsyncram: with
  // rden_a low the port-A output keeps its last read (i_rden_reg_a), and it has no OLD_DATA /
  // NEW_DATA_WITH_NBE_READ for same-port read during write.
  wire [2:0] lane_we = {we_b, we_r, we_g};
  wire [7:0] lane_qa [0:2];
  wire [7:0] lane_qb [0:2];
  genvar l;
  generate
    for (l = 0; l < 3; l = l + 1) begin : g_lane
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
      ) u_lane (
          .clock0(clk), .clock1(1'b1),
          .address_a(p256_widx), .data_a(p256_wdata), .wren_a(lane_we[l]), .rden_a(!lane_we[l]),
          .q_a(lane_qa[l]),
          .address_b(idx256), .data_b(8'h00), .wren_b(1'b0), .rden_b(1'b1), .q_b(lane_qb[l]),
          .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0),
          .byteena_a(1'b1), .byteena_b(1'b1),
          .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .eccstatus()
      );
    end
  endgenerate
  assign p256_rdata = {lane_qa[2], lane_qa[1], lane_qa[0]};
  assign colour256  = {lane_qb[1], lane_qb[0], lane_qb[2]};
`endif

  // An MLAB read of the entry written at the last edge is undefined for that clk (no_rw_check:
  // read-during-write DONT_CARE); the *_d registers return the written nibble for it.
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_g [0:15];
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_r [0:15];
  (* ramstyle = "MLAB, no_rw_check" *) reg [3:0] lane_b [0:15];
  reg        we_d;
  reg [3:0]  widx_d;
  reg [1:0]  wchan_d;
  reg [3:0]  wdata_d;

  // NEC 16-colour power-on table: itf.rom 0x042F (the source packs {G,R,B}).
  // A case function: Quartus 17.0.2 rejects an aggregate parameter.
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
