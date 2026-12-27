// z486 PC-98 memory-map preset; splice `Z486_PC98_MAP_PARAMS into a `z486
// parameter list. VGA_BASE/VGA_TOP default to A0000-BFFFF. The no-allocate
// bound defaults to the 128 MiB L1 tag reach; use
// `Z486_PC98_MAP_PARAMS_BOUND(bound) to pass a lower bound, such as the RAM top.
// The graphics windows, A0000-BFFFF, the device window E0000-E7FFF and the
// PEGC linear window F00000-F7FFFF (device window 1), are NO_ALLOC: their bytes
// change behind the CPU (GDC drawing, the 0xA6 access page, the PEGC bank
// registers, GRCG tile stores into the other planes, a store through the packed
// window A8000-B7FFF to the same VRAM as F00000, the aperture enable at
// E0102), so neither L1 holds a line of them. The rest of the aperture and of
// the alias windows stays DIRECT.
// A PC-9821 has no SVGA linear framebuffer, so the preset drops that device page,
// nor the PC/AT VGA/IDE ports, so every I/O access waits for the posted stores.
`ifndef Z486_PC98_PRESET_SVH
`define Z486_PC98_PRESET_SVH

`define Z486_PC98_NO_ALLOC_BOUND 32'h0800_0000

// The A20 mask with A20 off: bit 20 cleared and nothing else. The PC-9821's
// A20 gate (ports F2h/F6h) drives the 486's A20M#; measured on a real Xe10
// (A20MAP: with A20 masked, X+1M aliases X and X+3M aliases X+2M, while X+2M
// and X+16M keep their own cells). The 1 MiB wrap this preset used before
// (NP2kai's model) folded masked accesses above 2 MiB - including the page
// walker's - onto low memory. Exported so a bench instantiates the same value
// (tests/programs/pc98_a20_bit20).
`define Z486_PC98_A20_MASK_OFF 32'hffef_ffff

`define Z486_PC98_MAP_PARAMS_BOUND(bound) \
    .A20_MASK_OFF    (`Z486_PC98_A20_MASK_OFF), \
    .VGA_ENABLE      (1'b1), \
    .VGA_PRE_WRAP    (1'b0), \
    .VGA_CLASS       (z486_cache_map_pkg::Z486_CACHE_NO_ALLOC), \
    .APERTURE_ENABLE (1'b1), \
    .DEVWIN_ENABLE   (1'b1), \
    .DEVWIN1_ENABLE  (1'b1), \
    .DEVWIN1_BASE    (32'h00f0_0000), \
    .DEVWIN1_TOP     (32'h00f7_ffff), \
    .ALIAS_ENABLE    (1'b1), \
    .WIN0_ENABLE     (1'b1), \
    .NO_ALLOC_ENABLE (1'b1), \
    .NO_ALLOC_BOUND  (bound), \
    .LFB_DEVICE_PAGE (1'b0), \
    .AT_IO_UNORDERED (1'b0)

`define Z486_PC98_MAP_PARAMS `Z486_PC98_MAP_PARAMS_BOUND(`Z486_PC98_NO_ALLOC_BOUND)

`endif
