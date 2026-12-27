// z486 memory-map template parameters (z486_cache_map_pkg). Z486_MEMMAP_PARAMS
// declares them, last in a parameter list; Z486_MEMMAP_PASS forwards them to a
// submodule that declares the same list. Every window is off by default, which
// keeps the upstream PC/AT classification; z486_pc98_preset.svh sets the
// PC-98 map.
`ifndef Z486_MEMMAP_SVH
`define Z486_MEMMAP_SVH

`define Z486_MEMMAP_PARAMS \
    parameter [31:0] A20_MASK_OFF = 32'hffef_ffff, \
    parameter        VGA_ENABLE = 0, \
    parameter        VGA_PRE_WRAP = 1, \
    parameter [1:0]  VGA_CLASS = z486_cache_map_pkg::Z486_CACHE_DIRECT, \
    parameter [31:0] VGA_BASE = 32'h000a_0000, \
    parameter [31:0] VGA_TOP  = 32'h000b_ffff, \
    parameter        APERTURE_ENABLE = 0, \
    parameter [1:0]  APERTURE_CLASS = z486_cache_map_pkg::Z486_CACHE_DIRECT, \
    parameter [31:0] APERTURE_BASE = 32'h000a_0000, \
    parameter [31:0] APERTURE_TOP  = 32'h000f_ffff, \
    parameter        DEVWIN_ENABLE = 0, \
    parameter [1:0]  DEVWIN_CLASS = z486_cache_map_pkg::Z486_CACHE_NO_ALLOC, \
    parameter [31:0] DEVWIN_BASE = 32'h000e_0000, \
    parameter [31:0] DEVWIN_TOP  = 32'h000e_7fff, \
    parameter        DEVWIN1_ENABLE = 0, \
    parameter [31:0] DEVWIN1_BASE = 32'h00f0_0000, \
    parameter [31:0] DEVWIN1_TOP  = 32'h00f7_ffff, \
    parameter        ALIAS_ENABLE = 0, \
    parameter [1:0]  ALIAS_CLASS = z486_cache_map_pkg::Z486_CACHE_DIRECT, \
    parameter [31:0] ALIAS0_BASE = 32'h00f0_0000, \
    parameter [31:0] ALIAS0_TOP  = 32'h00ff_ffff, \
    parameter [31:0] ALIAS1_BASE = 32'hfff0_0000, \
    parameter [31:0] ALIAS1_TOP  = 32'hfff7_ffff, \
    parameter [31:0] ALIAS2_BASE = 32'hffff_8000, \
    parameter [31:0] ALIAS2_TOP  = 32'hffff_ffff, \
    parameter        WIN0_ENABLE = 0, \
    parameter [1:0]  WIN0_CLASS = z486_cache_map_pkg::Z486_CACHE_NO_ALLOC, \
    parameter [31:0] WIN0_BASE = 32'h0008_0000, \
    parameter [31:0] WIN0_TOP  = 32'h0009_ffff, \
    parameter        NO_ALLOC_ENABLE = 0, \
    parameter [1:0]  NO_ALLOC_CLASS = z486_cache_map_pkg::Z486_CACHE_NO_ALLOC, \
    parameter [31:0] NO_ALLOC_BOUND = 32'h0800_0000, \
    parameter        RAM_BOUND_ENABLE = 0, \
    parameter        LFB_DEVICE_PAGE = 1, \
    parameter        AT_IO_UNORDERED = 1

`define Z486_MEMMAP_PASS \
    .A20_MASK_OFF(A20_MASK_OFF), \
    .VGA_ENABLE(VGA_ENABLE), .VGA_PRE_WRAP(VGA_PRE_WRAP), .VGA_CLASS(VGA_CLASS), \
    .VGA_BASE(VGA_BASE), .VGA_TOP(VGA_TOP), \
    .APERTURE_ENABLE(APERTURE_ENABLE), .APERTURE_CLASS(APERTURE_CLASS), \
    .APERTURE_BASE(APERTURE_BASE), .APERTURE_TOP(APERTURE_TOP), \
    .DEVWIN_ENABLE(DEVWIN_ENABLE), .DEVWIN_CLASS(DEVWIN_CLASS), \
    .DEVWIN_BASE(DEVWIN_BASE), .DEVWIN_TOP(DEVWIN_TOP), \
    .DEVWIN1_ENABLE(DEVWIN1_ENABLE), .DEVWIN1_BASE(DEVWIN1_BASE), .DEVWIN1_TOP(DEVWIN1_TOP), \
    .ALIAS_ENABLE(ALIAS_ENABLE), .ALIAS_CLASS(ALIAS_CLASS), \
    .ALIAS0_BASE(ALIAS0_BASE), .ALIAS0_TOP(ALIAS0_TOP), \
    .ALIAS1_BASE(ALIAS1_BASE), .ALIAS1_TOP(ALIAS1_TOP), \
    .ALIAS2_BASE(ALIAS2_BASE), .ALIAS2_TOP(ALIAS2_TOP), \
    .WIN0_ENABLE(WIN0_ENABLE), .WIN0_CLASS(WIN0_CLASS), \
    .WIN0_BASE(WIN0_BASE), .WIN0_TOP(WIN0_TOP), \
    .NO_ALLOC_ENABLE(NO_ALLOC_ENABLE), .NO_ALLOC_CLASS(NO_ALLOC_CLASS), \
    .NO_ALLOC_BOUND(NO_ALLOC_BOUND), .RAM_BOUND_ENABLE(RAM_BOUND_ENABLE), \
    .LFB_DEVICE_PAGE(LFB_DEVICE_PAGE), .AT_IO_UNORDERED(AT_IO_UNORDERED)

// The template's verdict for one 4 KB physical page, as a function a module
// declaring Z486_MEMMAP_PARAMS can call: 1 = not plain cacheable RAM with
// window 0 closed and the no-allocate bound at NO_ALLOC_BOUND (a device page:
// no posted store, no VIPT load). Without windows this is upstream's
// z486_pkg::is_device_page (the VGA window and, with LFB_DEVICE_PAGE, the
// SVGA linear framebuffer page).
`define Z486_MEMMAP_PAGE_DEV_FN \
    function automatic logic memmap_page_dev(input logic [19:0] pfn); \
        logic [1:0] pb; \
        pb = z486_cache_map_pkg::z486_page_post_bits(pfn, \
            VGA_ENABLE, VGA_CLASS, VGA_BASE, VGA_TOP, \
            APERTURE_ENABLE, APERTURE_CLASS, APERTURE_BASE, APERTURE_TOP, \
            DEVWIN_ENABLE, DEVWIN_CLASS, DEVWIN_BASE, DEVWIN_TOP, \
            DEVWIN1_ENABLE, DEVWIN1_BASE, DEVWIN1_TOP, \
            ALIAS_ENABLE, ALIAS_CLASS, \
            ALIAS0_BASE, ALIAS0_TOP, ALIAS1_BASE, ALIAS1_TOP, ALIAS2_BASE, ALIAS2_TOP, \
            WIN0_ENABLE, WIN0_CLASS, WIN0_BASE, WIN0_TOP, \
            NO_ALLOC_ENABLE, NO_ALLOC_CLASS, NO_ALLOC_BOUND); \
        memmap_page_dev = (VGA_ENABLE ? z486_cache_map_pkg::z486_page_in_window(pfn, VGA_BASE, VGA_TOP) \
                                      : (pfn[19:5] == 15'h5)) || \
                          (LFB_DEVICE_PAGE && (pfn[19:10] == 10'h03E)) || \
                          !pb[1]; \
    endfunction

`endif
