`default_nettype none

// Reference model after NP2kai mem/memvram.c, memegc.c; bench tb_pc9821_grcg_ops.sv.

/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */

module pc9821_grcg_ref #(
    parameter [31:0] GVRAM_BASE = 32'h0300_0000
);

  reg [7:0] mem [0:1][0:3][0:32767];

  reg [7:0] r_mode;
  reg [7:0] r_tile [0:3];
  reg [1:0] r_cnt;

  function [7:0] grcg_pat(input [31:0] a);
    grcg_pat = a[7:0] ^ {2'b0, a[13:8]} ^ {4'b0, a[19:16]} ^ 8'hA5;
  endfunction

  task automatic rst();
    integer p, pl, o;
    begin
      r_mode = 8'h00;
      r_cnt  = 2'd0;
      for (p = 0; p < 4; p = p + 1) r_tile[p] = 8'h00;
      for (p = 0; p < 2; p = p + 1)
        for (pl = 0; pl < 4; pl = pl + 1)
          for (o = 0; o < 32768; o = o + 1)
            mem[p][pl][o] = grcg_pat(GVRAM_BASE + 4 * (p * 32768 + o) + pl);
    end
  endtask

  task automatic set_mode(input [7:0] v);
    begin
      r_mode = v;
      r_cnt  = 2'd0;
    end
  endtask

  task automatic w_tile(input [7:0] v);
    begin
      r_tile[r_cnt] = v;
      r_cnt = r_cnt + 2'd1;
    end
  endtask

  task automatic op(input pg, input [1:0] plane, input [14:0] off,
                    input [31:0] din, input [3:0] be, input wr,
                    output [31:0] dout);
    integer k, p;
    reg [7:0] d;
    begin
      dout = 32'hFFFF_FFFF;
      if (!wr) begin
        for (k = 0; k < 4; k = k + 1)
          dout[8 * k +: 8] = be[k] ? mem[pg][plane][off + k] : 8'h00;
      end else begin
        if (r_mode[7] && r_mode[6]) begin
          for (k = 0; k < 4; k = k + 1)
            if (be[k]) begin
              d = din[8 * k +: 8];
              for (p = 0; p < 4; p = p + 1)
                if (!(r_mode & (8'h01 << p)))
                  mem[pg][p][off + k] = (mem[pg][p][off + k] & ~d) | (r_tile[p] & d);
            end
        end else if (r_mode[7]) begin
          for (k = 0; k < 4; k = k + 1)
            if (be[k])
              for (p = 0; p < 4; p = p + 1)
                if (!(r_mode & (8'h01 << p)))
                  mem[pg][p][off + k] = r_tile[p];
        end else begin
          for (k = 0; k < 4; k = k + 1)
            if (be[k]) mem[pg][plane][off + k] = din[8 * k +: 8];
        end
      end
    end
  endtask

  function [7:0] peek(input pg, input [1:0] plane, input [14:0] off);
    peek = mem[pg][plane][off];
  endfunction

  // Measured override, asserted against the capture in tb_pc9821_grcg_ops (not through this model): a read
  // compares whenever 0x7C bit 7 is set on the Xe10 (docs/probes/KIT13-XE10-GDCMH.TXT:49 `X GDCM TCR m=C0 b=60`),
  // where NP2kai's vacctbl sends bits 7:6 = 11 to the plain read.
  // NP2kai memtcr0_rd8/16/32; rd32 is two rd16 halves (mem/memvram.c:240-243).
  task automatic tcr_read(input pg, input [1:0] plane, input [14:0] off,
                          input [3:0] be, output [31:0] dout);
    integer k, p;
    reg [7:0] bacc, tw;
    reg [15:0] wacc;
    begin
      dout = 32'd0;
      if (be == 4'hF) begin
        wacc = 16'h0000;
        for (p = 0; p < 4; p = p + 1)
          if (!(r_mode & (8'h01 << p))) begin
            tw = r_tile[p];
            wacc = wacc | ({mem[pg][p][off + 1], mem[pg][p][off]} ^ {tw, tw});
          end
        dout[15:0] = ~wacc;
        wacc = 16'h0000;
        for (p = 0; p < 4; p = p + 1)
          if (!(r_mode & (8'h01 << p))) begin
            tw = r_tile[p];
            wacc = wacc | ({mem[pg][p][off + 3], mem[pg][p][off + 2]} ^ {tw, tw});
          end
        dout[31:16] = ~wacc;
      end else begin
        for (k = 0; k < 4; k = k + 1)
          if (be[k]) begin
            bacc = 8'h00;
            for (p = 0; p < 4; p = p + 1)
              if (!(r_mode & (8'h01 << p))) bacc = bacc | (mem[pg][p][off + k] ^ r_tile[p]);
            dout[8 * k +: 8] = ~bacc;
          end
      end
    end
  endtask

  function [7:0] read_mode();
    read_mode = r_mode;
  endfunction

endmodule

`default_nettype wire
