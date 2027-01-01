// Guest RAM size and firmware-pack base-address latch and lookup table.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain with active-high synchronous `reset`.
// 2. Configuration Inputs (`rom_ready`, `ram_size[2:0]`, `ram_size_max[2:0]`):
//    - 3-bit size codes map `0..7` -> 1, 2, 4, 8, 16, 32, 64, 96 MiB.
//    - Callers must keep `ram_size <= ram_size_max` while out of reset (enforced by sim `$fatal`).
//    - `ram_size_sel` samples `ram_size` on `reset || !rom_ready`; `pack_size_sel` samples
//      `ram_size_max` while `!rom_ready` (so the firmware pack base stays fixed across warm resets).
// 3. Power-Up Defaults:
//    - Internal registers `ram_size_sel` and `pack_size_sel` power up to `3'd5` (32 MiB) via
//      internal register initializers (preserved by Quartus, never on output ports).
// 4. Derived Size Outputs:
//    - `ram_size_sel_out[2:0]` exposes the latched guest RAM code for status telemetry.
//    - `guest_ram_bytes[31:0]` and `pack_base[31:0]` are the byte ceilings for `ram_size_sel` and
//      `pack_size_sel`.
//    - `cfg_ram_mib[6:0]` reflects live `ram_size` during `reset || !rom_ready` (zero-lag reset
//      sampling) and latched `ram_size_sel` otherwise.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_ram_cfg (
    input  wire        clk,
    input  wire        reset,
    input  wire        rom_ready,
    input  wire [2:0]  ram_size,
    input  wire [2:0]  ram_size_max,

    output wire [2:0]  ram_size_sel_out,
    output wire [31:0] guest_ram_bytes,
    output wire [31:0] pack_base,
    output wire [6:0]  cfg_ram_mib
);

  function automatic [31:0] size_code_bytes(input [2:0] code);
    case (code)
      3'd0:    size_code_bytes = 32'h0010_0000;
      3'd1:    size_code_bytes = 32'h0020_0000;
      3'd2:    size_code_bytes = 32'h0040_0000;
      3'd3:    size_code_bytes = 32'h0080_0000;
      3'd4:    size_code_bytes = 32'h0100_0000;
      3'd5:    size_code_bytes = 32'h0200_0000;
      3'd6:    size_code_bytes = 32'h0400_0000;
      3'd7:    size_code_bytes = 32'h0600_0000;
      default: size_code_bytes = 32'h0600_0000;
    endcase
  endfunction

  /* verilator lint_off PROCASSINIT */ // internal power-up default 32 MiB before first reset
  reg [2:0] ram_size_sel  = 3'd5;
  reg [2:0] pack_size_sel = 3'd5;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk) begin
    if (reset || !rom_ready) ram_size_sel <= ram_size;
  end

  always @(posedge clk) begin
    if (!rom_ready) pack_size_sel <= ram_size_max;
  end

  wire [2:0] cfg_ram_code = (reset || !rom_ready) ? ram_size : ram_size_sel;
  /* verilator lint_off UNUSEDSIGNAL */ // byte table returns 32 bits; MiB count lives in [26:20]
  wire [31:0] cfg_ram_bytes = size_code_bytes(cfg_ram_code);
  /* verilator lint_on UNUSEDSIGNAL */

  assign ram_size_sel_out = ram_size_sel;
  assign guest_ram_bytes  = size_code_bytes(ram_size_sel);
  assign pack_base        = size_code_bytes(pack_size_sel);
  assign cfg_ram_mib      = cfg_ram_bytes[26:20];

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && (ram_size > ram_size_max))
      $fatal(1, "pc9821_ram_cfg: ram_size (%0d) exceeds ram_size_max (%0d)",
             ram_size, ram_size_max);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
