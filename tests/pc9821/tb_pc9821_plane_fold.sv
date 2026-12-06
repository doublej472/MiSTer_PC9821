`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The four-plane column folded to a palette index the way the machine orders it, exhaustively: all 16 plane-bit combinations at all 8 dot positions. GVRAM is four planes (0 = blue at 0xA8000, 1 = red at 0xB0000, 2 = green at 0xB8000, 3 = intensity at 0xE0000), the index is {E,G,R,B} in bits 3..0, the column is one byte per plane MSB first so dot 0 is bit 7. Also walks every dot of 512 random multi-dot columns against the per-dot rule (so a fold that mixes in a neighbouring dot cannot pass), round-trips every index through a column built from its bits in NP2kai's order (B = i&1, R = (i>>1)&1, G = (i>>2)&1), so a red/green swap cannot pass, and names the blue and intensity lanes individually.

module tb_pc9821_plane_fold;
  reg  [31:0] column;
  reg  [ 2:0] dot;
  wire [ 3:0] idx;

  // ==== DUT ====
  pc9821_plane_fold dut (.column(column), .dot(dot), .idx(idx));

  // ==== CHECKS ====

  integer errors   = 0;
  integer d, p, i;
  reg     bit_of_plane;
  reg [3:0] want;

  initial begin
    for (d = 0; d < 8; d = d + 1) begin
      for (p = 0; p < 16; p = p + 1) begin
        dot = d[2:0];
        column = { 8'h00, 8'h00, 8'h00, 8'h00 };
        for (i = 0; i < 4; i = i + 1) begin
          bit_of_plane = (p >> i) & 1;
          column[8*i + 7 - d] = bit_of_plane;
        end
        #1;
        want[3] = (p >> 3) & 1;
        want[2] = (p >> 2) & 1;
        want[1] = (p >> 1) & 1;
        want[0] = (p >> 0) & 1;
        if (idx !== want) begin
          $display("FAIL fold at dot %0d planes %b: idx=%b, expected %b (idx[3]=E,idx[2]=G,idx[1]=R,idx[0]=B)",
                   d, p[3:0], idx, want);
          errors = errors + 1;
        end
      end
    end

    begin : multi_dot
      reg [31:0] rng;
      reg [7:0]  pb;
      integer    n, k;
      rng = 32'h1F2E_3D4C;
      for (k = 0; k < 512; k = k + 1) begin
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
        column = rng;
        for (d = 0; d < 8; d = d + 1) begin
          dot = d[2:0];
          #1;
          for (n = 0; n < 4; n = n + 1) begin
            pb = column[8*n +: 8];
            want[n] = pb[7 - d];
          end
          if (idx !== want) begin
            if (errors < 8)
              $display("FAIL multi-dot column %08x dot %0d: idx=%b, expected %b", column, d, idx, want);
            errors = errors + 1;
          end
        end
      end
    end

    // Index order: NP2kai degpal1 (B = i&1, R = (i>>1)&1, G = (i>>2)&1).
    for (i = 0; i < 16; i = i + 1) begin
      dot = 3'd0;
      column = { 8'h00, 8'h00, 8'h00, 8'h00 };
      column[8*0 + 7] = i[0];
      column[8*1 + 7] = i[1];
      column[8*2 + 7] = i[2];
      column[8*3 + 7] = i[3];
      #1;
      if (idx !== i[3:0]) begin
        $display("FAIL index round trip for %0d: idx=%0d", i, idx);
        errors = errors + 1;
      end
    end

    dot = 3'd0;
    column = 32'h0000_0000; column[8*0 + 7] = 1'b1;
    #1;
    if (idx !== 4'b0001) begin
      $display("FAIL blue lane alone at dot 0 gives idx=%b, expected 0001 (B is bit 0)", idx);
      errors = errors + 1;
    end
    column = 32'h0000_0000; column[8*3 + 7] = 1'b1;
    #1;
    if (idx !== 4'b1000) begin
      $display("FAIL intensity lane alone at dot 0 gives idx=%b, expected 1000 (E is bit 3)", idx);
      errors = errors + 1;
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PLANE_FOLD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PLANE_FOLD: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PLANE_FOLD: TIMEOUT");
  end

endmodule
