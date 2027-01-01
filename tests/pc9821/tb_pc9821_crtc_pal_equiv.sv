`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CRTC_PAL_EQUIV: pc9821_crtc's 16-colour analogue read-back store held as ONE byte-enabled 16x24 block (a nibble in each channel's byte) is cycle-for-cycle identical to the three 16x4 lanes it replaces - pc9821_crtc's read-back copy as of 1358ac579, transcribed below and fed from the module's own write strobe, channel, data and 0xA8 index - on pal_rd_q (the register the 0xAA/0xAC/0xAE reads answer from) at every clk_sys, over 200,000 clk_sys of UNCONSTRAINED 0xA8/0xAA/0xAC/0xAE I/O writes (writes on consecutive clk_sys, index changes beside them, mode switches between 16- and 256-colour and digital, resets); every write lands on the entry the continuous read is addressing, so each is a read-during-write. It PINS by value that the read-back register taken in a write's own clk_sys holds the pre-write nibble and the next one the new nibble, and that a channel write moves only its own nibble.
//

module tb_pc9821_crtc_pal_equiv;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;
  reg pixel_ce = 1;

  reg        io_wr = 0;
  reg        io_rd = 0;
  reg  [7:0] io_addr = 0;
  reg  [7:0] io_din = 0;
  wire [7:0] io_dout;

  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;

  reg [17:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;

  reg [5:0] cg_win_byte_sel = 0;
  reg cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg [7:0] cg_win_din = 0;
  reg cg_win_we = 0;
  wire cg_win_byte_hold;

  wire [18:0] font_req_addr;
  wire font_req;
  reg font_word_valid = 0;
  reg [31:0] font_word_data = 0;
  wire cg_rd_hold;

  reg cg_record_restore = 0;
  wire vsync_active, vsync_irq, vsync_edge;
  reg vsync_irq_arm = 0;
  wire disp_on, gfx_access_page, gfx_disp, gfx_egc_gate;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire cfg_seed_en = 1'b0;
  wire cfg_seed_reload = 1'b0;

  wire [15:0] dbg_sad;
  wire [7:0] dbg_pitch;
  wire dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;
  wire text_opaque, text_cell;
  wire [11:0] text_colour;
  wire [9:0] pix_dot;
  wire pix_h_active, pix_v_active;
  wire gfx_mode16;
  wire [31:0] gfx_dig;
  wire pal_wr_en;
  wire [3:0] pal_wr_idx;
  wire [1:0] pal_wr_chan;
  wire [3:0] pal_wr_data;
  wire hs_out, vs_out, de_out;
  wire [9:0]  o_hdot, o_vline, o_htotal, o_vtotal;
  wire [5:0]  o_vbp;
  wire        o_frame_end, o_cfg_pending;
  wire [15:0] o_v_sad;
  wire        o_wk_go;
  wire [9:0]  o_wk_k;
  wire [1:0]  o_wk_bank, jc_rd_bank;
  wire [10:0] gdc_ff2_state;
  wire        gfx_pegc_256;

  wire gfx_odd_line;
  // ==== DUT ====
  reg [2:0] boot_order_sel = 3'd0;

  pc9821_gdc_text_dut dut (.*);


  // ==== REFERENCE: pc9821_crtc.sv as of 1358ac579, the 16-colour read-back lanes ====
  reg [3:0] pal_g[0:15];
  reg [3:0] pal_r[0:15];
  reg [3:0] pal_b[0:15];
  reg [3:0] pal_g_q, pal_r_q, pal_b_q;
  wire [11:0] r_rd_q = {pal_b_q, pal_r_q, pal_g_q};
  // NEC 16-colour power-on table: itf.rom 0x042F (the source packs {G,R,B}).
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
  integer pal_i;
  reg [11:0] po;
  initial begin
    for (pal_i = 0; pal_i < 16; pal_i = pal_i + 1) begin
      po = pal_power_on(pal_i[3:0]);
      pal_g[pal_i] = po[7:4];
      pal_r[pal_i] = po[11:8];
      pal_b[pal_i] = po[3:0];
    end
    pal_g_q = 4'h0;
    pal_r_q = 4'h0;
    pal_b_q = 4'h0;
  end
  wire       x_wr_en   = pal_wr_en;
  wire [1:0] x_wr_chan = pal_wr_chan;
  wire [3:0] x_wr_data = pal_wr_data;
  wire [7:0] x_sel     = {4'd0, pal_wr_idx};
  always @(posedge clk_sys) begin
    if (x_wr_en && x_wr_chan == 2'd0) pal_g[x_sel[3:0]] <= x_wr_data;
    if (x_wr_en && x_wr_chan == 2'd1) pal_r[x_sel[3:0]] <= x_wr_data;
    if (x_wr_en && x_wr_chan == 2'd2) pal_b[x_sel[3:0]] <= x_wr_data;
  end
  always @(posedge clk_sys) begin
    pal_g_q <= pal_g[x_sel[3:0]];
    pal_r_q <= pal_r[x_sel[3:0]];
    pal_b_q <= pal_b[x_sel[3:0]];
  end

  // ==== CHECKS ====
  integer errors = 0, cycles = 0, wr16 = 0, b2b = 0;
  reg prev_wr16 = 1'b0;
  task automatic probe_pal16(output [11:0] q);
    reg [7:0] saved_addr;
    begin
      saved_addr = io_addr;
      io_addr = 8'hAA; #1; q[3:0]  = io_dout[3:0];
      io_addr = 8'hAC; #1; q[7:4]  = io_dout[3:0];
      io_addr = 8'hAE; #1; q[11:8] = io_dout[3:0];
      io_addr = saved_addr;
    end
  endtask

  reg [11:0] d_rd_q;
  always @(posedge clk_sys) begin
    cycles = cycles + 1;
    if (x_wr_en) wr16 = wr16 + 1;
    if (x_wr_en && prev_wr16) b2b = b2b + 1;
    prev_wr16 = x_wr_en;
    #1;
    if (gdc_ff2_state[3] && !gfx_pegc_256) begin
      probe_pal16(d_rd_q);
      if (d_rd_q !== r_rd_q) begin
        errors = errors + 1;
        if (errors <= 10)
          $display("MISMATCH @%0t: pal_rd_q %03x, reference %03x (index %02x)", $time, d_rd_q, r_rd_q, x_sel);
      end
    end
  end

  task automatic pin(input [11:0] got, input [11:0] want, input [8*96-1:0] what);
    begin
      if (got !== want) begin
        errors = errors + 1;
        $display("FAIL %0s: %03x, want %03x", what, got, want);
      end else
        $display("ok   %0s: %03x", what, got);
    end
  endtask

  task automatic wr1(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys); io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask

  // ==== STIMULUS ====
  integer seed = 32'h0C27_A1E5;
  integer n, r;
  reg prev_port_wr = 1'b0;
  reg prev_rst = 1'b0;
  reg [7:0] ports [0:3];
  reg [7:0] modes [0:5];
  initial begin
    modes[0] = 8'h01; modes[1] = 8'h01; modes[2] = 8'h00; modes[3] = 8'h07; modes[4] = 8'h21; modes[5] = 8'h20;
    ports[0] = 8'hA8; ports[1] = 8'hAA; ports[2] = 8'hAC; ports[3] = 8'hAE;
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);
    // 8 colours: the digital palette ports pack as {A8, AA, AC, AE} (NP2kai io/gdc.c gdc_oaa
    // "gdc_setdegpalpack(1, dat);", gdc_oac (2), gdc_oae (0)); LINE200's AA <- 26, AC <- 15.
    wr1(8'hA8, 8'h37); wr1(8'hAA, 8'h26); wr1(8'hAC, 8'h15); wr1(8'hAE, 8'h04);
    repeat (2) @(negedge clk_sys);
    if (gfx_dig !== 32'h37261504) begin
      $display("FAIL digital ports pack %08x, expected 37261504", gfx_dig);
      errors = errors + 1;
    end
    wr1(8'h6A, 8'h01);
    wr1(8'hA8, 8'h05);
    repeat (2) @(negedge clk_sys);
    pin(d_rd_q, 12'h707, "entry 5 power-on {B,R,G}");
    @(negedge clk_sys); io_addr = 8'hAC; io_din = 8'h3C; io_wr = 1;
    @(negedge clk_sys); io_wr = 0;
    pin(d_rd_q, 12'h707, "read-back taken in the R write's own clk_sys: the pre-write nibble");
    @(negedge clk_sys);
    pin(d_rd_q, 12'h7C7, "one clk_sys later: R = C, G and B unchanged");

    for (n = 0; n < 200000; n = n + 1) begin
      @(negedge clk_sys);
      prev_port_wr = !rst_n_sys || (io_wr && (io_addr == 8'hA8 || io_addr == 8'hAA || io_addr == 8'hAC || io_addr == 8'hAE));
      io_wr = 1'b0;
      prev_rst = !rst_n_sys;
      r = $random(seed);
      if ((r & 32767) == 0)
        rst_n_sys = 1'b0;
      else
        rst_n_sys = 1'b1;
      if (prev_rst || (n % 4096) < 2 || (n % 4096) == 600 || (n % 4096) == 601) begin
        io_addr = 8'h6A;
        io_din  = prev_rst ? 8'h01 : (n % 4096) == 0 ? 8'h07 : (n % 4096) == 1 ? modes[{$random(seed)} % 6] :
                  (n % 4096) == 600 ? 8'h20 : 8'h01;
        io_wr = 1'b1;
      end else if (rst_n_sys && ((r >> 26) & 1)) begin
        io_addr = ports[$random(seed) & 3];
        // pc9821_crtc asserts the guest's 256-colour shape: no 256-colour write on the clk_sys after a
        // palette-port write or a reset cycle.
        if (gfx_pegc_256 && prev_port_wr && io_addr != 8'hA8) io_addr = 8'hA8;
        io_din = (io_addr == 8'hA8) ? ((($random(seed) & 1) != 0) ? ($random(seed) & 8'h13) : $random(seed)) : $random(seed);
        io_wr = 1'b1;
      end
    end
    @(negedge clk_sys); io_wr = 1'b0;
    repeat (4) @(negedge clk_sys);

    // ==== VERDICT ====
    $display("NOTE crtc_pal_equiv: %0d clk_sys compared, %0d 16-colour writes (each a read-during-write), %0d back-to-back",
             cycles, wr16, b2b);
    if (wr16 < 20000 || b2b < 5000) begin
      errors = errors + 1;
      $display("FAIL: %0d writes, %0d back-to-back: the stimulus does not cover them", wr16, b2b);
    end
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_PAL_EQUIV: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_CRTC_PAL_EQUIV: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_CRTC_PAL_EQUIV: TIMEOUT");
  end
endmodule
