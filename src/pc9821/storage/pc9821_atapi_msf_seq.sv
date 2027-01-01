// Serial MSF-to-LBA converter for ATAPI PLAY AUDIO MSF (0x47).
// Reference: NP2kai cbus/atapicmd.c atapi_cmd_playaudiomsf (pos = (((M * 60) + S) * 75) + F per triple,
// BCD2HEX in NEC mode, len = end > start ? end - start : 0, pos = start >= 150 ? start - 150 : 0).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain, no parameters.
//    - Active-low synchronous `rst_n` clears `busy` and internal walk state (`tri_e`, `fld`, `nb`,
//      `acc`, `sf`) immediately; power-up internal initializers match reset state (zero output-port inits).
// 2. Handshake:
//    - `start`: 1-cycle synchronous strobe capturing `bytes[47:0]` (start M/S/F in [23:0], end M/S/F in
//      [47:24]) and `bcd` (1 = NEC BCD MSF, 0 = binary MSF); inputs must remain static until `!busy`.
//    - `busy`: high from the cycle after `start` until the final clamp cycle finishes.
//    - `pos[19:0]`, `len[19:0]`: valid from the cycle `busy` deasserts until the next `start` or `!rst_n`.
//    - `chk_en`: simulation-only consumer strobe checked for completion and input stability (`$fatal`).
// 3. Latency & Mode Asymmetry:
//    - Exact latency is the sum of all 12 nibbles of `bytes` plus 6 `clk` cycles (minimum 6, maximum 186).
//    - Same latency and clamp rules in binary (`bcd=0`) and BCD (`bcd=1`) modes; only digit step differs.
// 4. Packing & Valid Ranges:
//    - `bytes = {end_f, end_s, end_m, start_f, start_s, start_m}` (6 bytes, full 0x00..0xFF accepted).
//    - Intermediate frame counts wrap to 20 bits to match the drive's 20-bit position field; final `pos`
//      and `len` saturate at 0 on underflow.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_atapi_msf_seq (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire        bcd,
    input  wire [47:0] bytes,
    output wire        busy,
    output wire [19:0] pos,
    output wire [19:0] len,
    // Simulation-only consumer-timing check strobe.
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        chk_en
    /* verilator lint_on UNUSEDSIGNAL */
);
  // Power-up initializers keep cycle-0 outputs deterministic without output-port inits.
  /* verilator lint_off PROCASSINIT */
  reg        busy_r = 1'b0;
  reg        tri_e  = 1'b0;
  reg [ 1:0] fld    = 2'd0;
  reg [ 7:0] nb     = 8'd0;
  reg [19:0] acc    = 20'd0;
  reg [19:0] sf     = 20'd0;
  /* verilator lint_on PROCASSINIT */

  wire [2:0] idx = {tri_e, fld};
  function automatic [7:0] byte_at(input [47:0] b, input [2:0] i);
    case (i)
      3'd0:    byte_at = b[7:0];
      3'd1:    byte_at = b[15:8];
      3'd2:    byte_at = b[23:16];
      3'd4:    byte_at = b[31:24];
      3'd5:    byte_at = b[39:32];
      default: byte_at = b[47:40];
    endcase
  endfunction

  wire       last_fld = (fld == 2'd2);
  wire [2:0] idx_n    = last_fld ? {1'b1, 2'd0} : {tri_e, fld + 2'd1};
  wire       hi_ph    = (nb[7:4] != 4'd0);
  reg [16:0] step;
  always @* begin
    case ({fld, hi_ph, bcd})
      4'b00_1_1:            step = 17'd45000;
      4'b00_1_0:            step = 17'd72000;
      4'b00_0_1, 4'b00_0_0: step = 17'd4500;
      4'b01_1_1:            step = 17'd750;
      4'b01_1_0:            step = 17'd1200;
      4'b01_0_1, 4'b01_0_0: step = 17'd75;
      4'b10_1_1:            step = 17'd10;
      4'b10_1_0:            step = 17'd16;
      default:              step = 17'd1;
    endcase
  end

  wire        byte_end = !hi_ph && (nb[3:0] == 4'd0);
  wire [20:0] pos_s    = {1'b0, sf} - 21'd150;
  // The last byte's end subtracts the start, every other clock adds a digit's step.
  wire        acc_sub  = byte_end;
  wire [20:0] acc_s    = {1'b0, acc} + {acc_sub, acc_sub ? ~sf : {3'd0, step}} + {20'd0, acc_sub};

  always @(posedge clk) begin
    if (!rst_n) begin
      busy_r <= 1'b0;
      tri_e  <= 1'b0;
      fld    <= 2'd0;
      nb     <= 8'd0;
      acc    <= 20'd0;
      sf     <= 20'd0;
    end else if (start) begin
      busy_r <= 1'b1;
      tri_e  <= 1'b0;
      fld    <= 2'd0;
      acc    <= 20'd0;
      nb     <= bytes[7:0];
    end else if (busy_r) begin
      if (!byte_end) begin
        acc <= acc_s[19:0];
        if (hi_ph) nb[7:4] <= nb[7:4] - 4'd1;
        else       nb[3:0] <= nb[3:0] - 4'd1;
      end else begin
        nb    <= byte_at(bytes, idx_n);
        tri_e <= idx_n[2];
        fld   <= idx_n[1:0];
        if (idx == 3'd2) begin
          sf  <= acc;
          acc <= 20'd0;
        end
        if (idx == 3'd6) begin
          busy_r <= 1'b0;
          sf     <= pos_s[20] ? 20'd0 : pos_s[19:0];
          acc    <= acc_s[20] ? 20'd0 : acc_s[19:0];
        end
      end
    end
  end

  assign busy = busy_r;
  assign pos  = sf;
  assign len  = acc;

  // synthesis translate_off
  // Power-up initializers for simulation-only static-input checker.
  /* verilator lint_off PROCASSINIT */
  reg        cap_pend = 1'b0;
  reg [48:0] cap      = 49'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (!rst_n) begin
      cap_pend <= 1'b0;
      cap      <= 49'd0;
    end else begin
      if (start) cap_pend <= 1'b1;
      else if (cap_pend) begin
        cap      <= {bcd, bytes};
        cap_pend <= 1'b0;
      end
      if (chk_en) begin
        if (busy || start || cap_pend)
          $fatal(1, "pc9821_atapi_msf_seq %m: consumed before the walk finished");
        if (cap != {bcd, bytes})
          $fatal(1, "pc9821_atapi_msf_seq %m: consumed with bytes %0h, which were %0h when the walk began: the input was not static",
                 {bcd, bytes}, cap);
      end
    end
  end
  // synthesis translate_on
endmodule

`default_nettype wire
