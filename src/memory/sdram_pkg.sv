// Shared SDRAM geometry, gather-slot packing, and hidden-region layout constants.
// Hidden regions sit above the 1 MiB firmware pack starting at `pack_base + SDRAM_PACK_BYTES`
// (NOT `pack_base`, where the MiB-aligned firmware pack itself begins at the guest RAM ceiling).
//
// Package contract:
//   1. Clock / reset / parameters: pure compile-time constant package; no state, clocks, or reset.
//   2. Handshake: none (imported by `sdram_backend`, memory/DMA route decoders, and testbenches).
//   3. Latency / mode asymmetry: none (static address layout shared across 32/64/128 MB geometries
//      and `ADQM = 0/1`; the 256 KiB sound buffer serves either PCM86 32 KiB or Speak Board
//      ADPCM-B 256 KiB).
//   4. Packing / valid ranges & alignment:
//      - `SDRAM_AW = 27` (128 MiB maximum physical SDRAM byte address space).
//      - `pack_base` must be aligned to `SDRAM_PACK_ALIGN_BYTES` (1 MiB, `pack_base[19:0] == 0`);
//        the firmware pack occupies `[pack_base, pack_base + SDRAM_PACK_BYTES)` (1 MiB) with
//        `FONT.ROM` at `pack_base + SDRAM_FONT_OFF` (`+0x80000`).
//      - Hidden regions occupy `[pack_base + SDRAM_PACK_BYTES, pack_base + SDRAM_PACK_BYTES + SDRAM_HIDDEN_BYTES)`
//        (1 MiB total, contiguous and non-overlapping): all `SDRAM_*_ABOVE_PACK` offsets are relative
//        to `pack_base + SDRAM_PACK_BYTES`, whereas `SDRAM_SND_BUF_OFF = SDRAM_PACK_BYTES + SDRAM_SND_BUF_ABOVE_PACK`
//        is relative to `pack_base`. Total reserved footprint above guest RAM is 2 MiB
//        (`SDRAM_PACK_BYTES + SDRAM_HIDDEN_BYTES`).
//      - Gather-RMW slot packing (`1 <= GATHER_K <= GATHER_MAX = 8`): `GATH_EXTRA_SLOTS = 7` slots of
//        `GENT_W = 63` bits (`GATH_EXTRA_W = 441`), each `{addr[26:0], din[31:0], be[3:0]}`
//        (`GENT_BE_LO = 0`, `GENT_DIN_LO = 4`, `GENT_ADDR_LO = 36`); `be[3:0]` is per-byte active-high.

`timescale 1ns / 1ps
`default_nettype none

package sdram_pkg;
  /* verilator lint_off UNUSEDPARAM */  // shared layout/geometry constants exported for downstream modules and benches
  // Physical controller limits (src/memory/sdram.v): 128 MiB byte address.
  localparam integer SDRAM_AW = 27;

  // Gather-RMW slot packing (src/memory/sdram.v): {addr[26:0], din[31:0], be[3:0]} x (GATHER_MAX - 1) extra slots.
  localparam integer GATHER_MAX       = 8;
  localparam integer GENT_AW          = SDRAM_AW;
  localparam integer GENT_DW          = 32;
  localparam integer GENT_BEW         = 4;
  localparam integer GENT_W           = GENT_AW + GENT_DW + GENT_BEW;
  localparam integer GATH_EXTRA_SLOTS = GATHER_MAX - 1;
  localparam integer GATH_EXTRA_W     = GATH_EXTRA_SLOTS * GENT_W;
  localparam integer GENT_BE_LO       = 0;
  localparam integer GENT_DIN_LO      = GENT_BE_LO + GENT_BEW;
  localparam integer GENT_ADDR_LO     = GENT_DIN_LO + GENT_DW;

  // Firmware pack (1 MiB, MiB-aligned) and FONT.ROM offset inside it.
  localparam [SDRAM_AW-1:0] SDRAM_PACK_ALIGN_BYTES = 27'h010_0000;
  localparam [SDRAM_AW-1:0] SDRAM_PACK_BYTES       = 27'h010_0000;
  localparam [SDRAM_AW-1:0] SDRAM_FONT_OFF         = 27'h008_0000;

  // Hidden regions above pack_base + SDRAM_PACK_BYTES (1 MiB total):
  //   +0x00000 .. +0x3FFFF : 256 KiB sound buffer (PCM86 32 KiB / Speak Board ADPCM-B 256 KiB)
  //   +0x40000 .. +0x47FFF :  32 KiB reserved gap 0 (unallocated)
  //   +0x48000 .. +0x57FFF :  64 KiB EMS page frames
  //   +0x58000 .. +0x5FFFF :  32 KiB top-window firmware shadow
  //   +0x60000 .. +0x7FFFF : 128 KiB reserved gap 1 (unallocated)
  //   +0x80000 .. +0xFFFFF : 512 KiB PEGC 256-color packed VRAM
  localparam [SDRAM_AW-1:0] SDRAM_SND_BUF_ABOVE_PACK = 27'h000_0000;
  localparam [SDRAM_AW-1:0] SDRAM_SND_BUF_BYTES      = 27'h004_0000;
  localparam [SDRAM_AW-1:0] SDRAM_RSVD0_ABOVE_PACK   = 27'h004_0000;
  localparam [SDRAM_AW-1:0] SDRAM_RSVD0_BYTES        = 27'h000_8000;
  localparam [SDRAM_AW-1:0] SDRAM_EMS_ABOVE_PACK     = 27'h004_8000;
  localparam [SDRAM_AW-1:0] SDRAM_EMS_BYTES          = 27'h001_0000;
  localparam [SDRAM_AW-1:0] SDRAM_SHADOW_ABOVE_PACK  = 27'h005_8000;
  localparam [SDRAM_AW-1:0] SDRAM_SHADOW_BYTES       = 27'h000_8000;
  localparam [SDRAM_AW-1:0] SDRAM_RSVD1_ABOVE_PACK   = 27'h006_0000;
  localparam [SDRAM_AW-1:0] SDRAM_RSVD1_BYTES        = 27'h002_0000;
  localparam [SDRAM_AW-1:0] SDRAM_PEGC_ABOVE_PACK    = 27'h008_0000;
  localparam [SDRAM_AW-1:0] SDRAM_PEGC_BYTES         = 27'h008_0000;
  localparam [SDRAM_AW-1:0] SDRAM_HIDDEN_BYTES       = 27'h010_0000;

  // Offset of the sound buffer from pack_base with the standard 1 MiB pack.
  localparam [SDRAM_AW-1:0] SDRAM_SND_BUF_OFF = SDRAM_PACK_BYTES + SDRAM_SND_BUF_ABOVE_PACK;
  /* verilator lint_on UNUSEDPARAM */
endpackage

`default_nettype wire
