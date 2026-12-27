//
// Cache Unit
// A20 masking, the instruction and data caches, the VIPT load port and request steering
//
`include "z486_platform.svh"
`include "z486_memmap.svh"
module cache_unit
    import z486_pkg::*, z486_cache_map_pkg::*;
#(
    parameter PROTECT_UMA_ROM = 0,
    parameter ENABLE_SHARED_MAILBOX = 0,
    parameter DCACHE_SET_BITS = 7,
    parameter DCACHE_LINE_WRAP = 0,
    parameter ICACHE_SET_BITS = 7,
    parameter ENABLE_DEVICE_MMIO = 0,
    parameter [31:0] DEVICE_MMIO_MASK = 32'hff00_0000,
    `Z486_MEMMAP_PARAMS
)
(
    // Clock, reset and board configuration
    input  logic clk,
    input  logic reset_n,
    input  logic a20_enable,
    input  logic cache_enable,          // Dev menu: L1 caches on
    input  logic device_mmio_enable,
    input  logic [31:0] device_mmio_base,
    input  logic win0_unmapped,         // opens template window 0
    input  logic [31:0] ram_cache_top,  // read only with RAM_BOUND_ENABLE

    // Paging unit: demand data request (physical address, before A20 masking)
    input  logic dcache_req_valid,
    input  logic [31:0] dcache_req_phys_addr_raw,
    input  logic [11:0] dcache_req_preread_offset,
    input  logic dcache_req_preread_priority,
    input  logic dcache_req_write,
    input  logic [3:0] dcache_req_be,
    input  logic [31:0] dcache_req_wdata,
    input  logic dcache_req_is_io,
    input  logic dcache_req_is_inta,
    input  logic dcache_req_is_vga_mem,
    input  logic dcache_req_is_pcd,

    // Execution core: WR_FAST store and VIPT load/RMW preread
    input  logic fast_store_valid,
    input  logic [31:0] fast_store_phys_addr_raw,
    input  logic [3:0] fast_store_be,
    input  logic [31:0] fast_store_wdata,
    output logic fast_store_accepted,
    input  logic dcache_vipt_probe_valid,
    input  logic [11:0] dcache_vipt_probe_offset,
    output logic dcache_vipt_probe_ready,
    output logic dcache_vipt_probe_accepted,
    output logic dcache_vipt_probe_direct_accepted,
    input  logic dcache_vipt_resolve_valid,
    input  logic [31:0] dcache_vipt_resolve_phys_addr_raw,
    output logic dcache_vipt_resolve_hit,
    output logic [31:0] dcache_vipt_resolve_data,
    input  logic dcache_vipt_resolve_fill,      // a miss may fill at once
    output logic dcache_vipt_fill_start,        // the miss's fill started
    output logic dcache_vipt_fill_resp_valid,   // its missing dword
    output logic [31:0] dcache_vipt_fill_resp_data,

    // Paging unit: instruction line request (prefetch)
    input  logic icache_req_valid,
    input  logic [31:0] icache_req_phys_addr_raw,
    input  logic icache_req_is_pcd,
    output logic icache_req_accepted,
    output logic icache_req_complete,
    output logic [127:0] icache_rdata,
    output logic icache_resp_uncached,  // the completing line was not installed
    output logic icache_resp_no_alloc,  // ... and its window is NO_ALLOC

    // Bus interface unit: request routing and D-cache CPU response
    input  logic x87_req_selected,
    output logic normal_cache_req,
    output logic dcache_req_is_device_mmio,
    output logic dcache_req_is_uncached,  // routed around the L1 as a direct transaction
    output logic dcache_req_unordered,    // may pass older posted stores (the VGA window)
    output logic dcache_req_is_direct,    // template DIRECT class
    output logic [31:0] dcache_req_phys_addr,
    output logic dcache_cpu_ready,
    output logic dcache_cpu_wr_ready,
    output logic dcache_cpu_resp_valid,
    output logic [31:0] dcache_cpu_dout,
    output logic dcache_stores_drained,

    // Bus interface unit: line fills and write-buffer drain (KBA/KBWR/KBRD)
    output logic dcache_mem_valid,
    output logic [31:0] dcache_mem_addr,
    output logic dcache_mem_write,
    output logic [3:0] dcache_mem_be,
    output logic [7:0] dcache_mem_burstcount,
    output logic [31:0] dcache_mem_din,
    input  logic dcache_mem_ready,
    input  logic dcache_mem_resp_valid,
    input  logic dcache_mem_line_resp_valid,
    output logic icache_mem_valid,
    output logic [31:0] icache_mem_addr,
    output logic [3:0] icache_mem_be,
    output logic [7:0] icache_mem_burstcount,
    input  logic icache_mem_ready,
    input  logic icache_mem_resp_valid,
    input  logic icache_mem_line_resp_valid,
    input  logic ext_valid_r,
    input  logic direct_rd_pending,
    input  logic dcache_read_pending,
    input  logic icache_read_pending,
    input  logic [31:0] din,
    input  logic [127:0] line_din,

    // External coherence (snoop invalidation)
    input  logic [31:0] snoop_addr,
    input  logic snoop_valid,
    // I-cache invalidation: the snoop merged with the bus unit's DIRECT-write invalidate
    input  logic [31:0] icache_invalidate_addr,
    input  logic icache_invalidate_valid,
    // While a DIRECT-write invalidate waits, the I-cache takes no lookup: the
    // line it names may still hit with the bytes the write replaced.
    input  logic icache_invalidate_held,

    // Whole-L1 invalidate (486 INVD/WBINVD and the platform's flush). Two
    // request sources are arbitrated here: `cache_flush` is the platform's held
    // level (one walk per release), `cache_flush_insn` the instruction path's
    // (latched, so a request during a walk is queued rather than dropped).
    // busy is high from the request to the end of the walk; done pulses once
    // per completed walk.
    input  logic cache_flush,
    // Intel486 PRM 4.5: CR0.CD=1 allocates no new line, valid lines still hit;
    // CR0.NW=1 keeps a write hit in the cache. PCD (page) allocates no line.
    input  logic cache_cd,
    input  logic cache_nw,
    input  logic cache_flush_insn,
    output logic cache_flush_busy,
    output logic cache_flush_done
);


assign dcache_req_phys_addr = (!a20_enable && !dcache_req_is_io)
                                      ? (dcache_req_phys_addr_raw & ~32'h0010_0000)
                                      : dcache_req_phys_addr_raw;
wire [31:0] dcache_vipt_resolve_phys_addr = !a20_enable
                                      ? (dcache_vipt_resolve_phys_addr_raw & ~32'h0010_0000)
                                      : dcache_vipt_resolve_phys_addr_raw;
wire [31:0] fast_store_phys_addr = !a20_enable
                                      ? (fast_store_phys_addr_raw & ~32'h0010_0000)
                                      : fast_store_phys_addr_raw;
wire [31:0] icache_req_phys_addr = !a20_enable
                                      ? (icache_req_phys_addr_raw & ~32'h0010_0000)
                                      : icache_req_phys_addr_raw;
assign dcache_req_is_device_mmio = ENABLE_DEVICE_MMIO &&
                                  device_mmio_enable &&
                                  ((dcache_req_phys_addr & DEVICE_MMIO_MASK) ==
                                   (device_mmio_base & DEVICE_MMIO_MASK));
wire dcache_vipt_is_device_mmio = ENABLE_DEVICE_MMIO &&
                                   device_mmio_enable &&
                                   ((dcache_vipt_resolve_phys_addr &
                                     DEVICE_MMIO_MASK) ==
                                    (device_mmio_base & DEVICE_MMIO_MASK));

// synthesis translate_off
initial begin
    if (NO_ALLOC_ENABLE &&
        ({1'b0, NO_ALLOC_BOUND} > (33'd1 << `Z486_L1_PHYS_ADDR_BITS)))
        $fatal(1, "z486 NO_ALLOC_BOUND %h exceeds the L1 tag reach %0h (Z486_L1_PHYS_ADDR_BITS=%0d)",
               NO_ALLOC_BOUND, 33'd1 << `Z486_L1_PHYS_ADDR_BITS, `Z486_L1_PHYS_ADDR_BITS);
    if (VGA_BASE[11:0] !== 12'h000 || VGA_TOP[11:0] !== 12'hfff)
        $fatal(1, "z486 VGA window %h-%h is not page-aligned", VGA_BASE, VGA_TOP);
    if (DEVWIN_ENABLE && (DEVWIN_BASE[11:0] !== 12'h000 || DEVWIN_TOP[11:0] !== 12'hfff))
        $fatal(1, "z486 device window %h-%h is not page-aligned", DEVWIN_BASE, DEVWIN_TOP);
    if (DEVWIN1_ENABLE && (DEVWIN1_BASE[11:0] !== 12'h000 || DEVWIN1_TOP[11:0] !== 12'hfff))
        $fatal(1, "z486 device window 1 %h-%h is not page-aligned", DEVWIN1_BASE, DEVWIN1_TOP);
end
// synthesis translate_on

// Memory-map classification. Without template windows every class is
// CACHEABLE and the routing below is upstream's VGA-only verdict.
localparam bit TEMPLATE = VGA_ENABLE | APERTURE_ENABLE | DEVWIN_ENABLE | DEVWIN1_ENABLE |
                          ALIAS_ENABLE | WIN0_ENABLE | NO_ALLOC_ENABLE;

wire [31:0] no_alloc_bound_eff = (RAM_BOUND_ENABLE && (ram_cache_top < NO_ALLOC_BOUND))
                               ? ram_cache_top : NO_ALLOC_BOUND;

function automatic logic [1:0] map_class(input logic [31:0] raw, input logic [31:0] post,
                                         input logic win0_on, input logic [31:0] bound);
    map_class = z486_classify_phys(raw, post, VGA_PRE_WRAP ? raw : post,
        VGA_ENABLE, VGA_CLASS, VGA_BASE, VGA_TOP,
        APERTURE_ENABLE, APERTURE_CLASS, APERTURE_BASE, APERTURE_TOP,
        DEVWIN_ENABLE, DEVWIN_CLASS, DEVWIN_BASE, DEVWIN_TOP,
        DEVWIN1_ENABLE, DEVWIN1_BASE, DEVWIN1_TOP,
        ALIAS_ENABLE, ALIAS_CLASS,
        ALIAS0_BASE, ALIAS0_TOP, ALIAS1_BASE, ALIAS1_TOP, ALIAS2_BASE, ALIAS2_TOP,
        WIN0_ENABLE && win0_on, WIN0_CLASS, WIN0_BASE, WIN0_TOP,
        NO_ALLOC_ENABLE, NO_ALLOC_CLASS, bound);
endfunction

wire [1:0] dcache_req_class = TEMPLATE ? map_class(dcache_req_phys_addr_raw, dcache_req_phys_addr,
                                                   win0_unmapped, no_alloc_bound_eff)
                                       : Z486_CACHE_CACHEABLE;
wire [1:0] dcache_vipt_class = TEMPLATE ? map_class(dcache_vipt_resolve_phys_addr_raw,
                                                    dcache_vipt_resolve_phys_addr,
                                                    win0_unmapped, no_alloc_bound_eff)
                                        : Z486_CACHE_CACHEABLE;
wire [1:0] icache_req_class = TEMPLATE ? map_class(icache_req_phys_addr_raw, icache_req_phys_addr,
                                                   win0_unmapped, no_alloc_bound_eff)
                                       : Z486_CACHE_CACHEABLE;
// The uncached bit is the OR of the class bits (CACHEABLE is 2'd0): Quartus 17.0
// built `!= CACHEABLE` on a 2-bit class as `!= NO_ALLOC` (old fork 46e0d7a..,
// tests/equiv/cls_uncached_reduce.v there).
// With windows the class alone routes the request: the paging unit's device
// bit only keeps a page off the posted-store and VIPT paths, and is set for
// pages the live class may find cacheable (window 0 closed, an A20 alias), so
// routing on it would write around a valid L1 line.
assign dcache_req_is_uncached = TEMPLATE ? (|dcache_req_class) : dcache_req_is_vga_mem;
assign dcache_req_is_direct = TEMPLATE && (dcache_req_class == Z486_CACHE_DIRECT);
assign dcache_req_unordered = TEMPLATE
    ? (VGA_ENABLE && z486_addr_in_window(VGA_PRE_WRAP ? dcache_req_phys_addr_raw
                                                      : dcache_req_phys_addr,
                                         VGA_BASE, VGA_TOP))
    : dcache_req_is_vga_mem;
wire dcache_vipt_cacheable = !(|dcache_vipt_class);
wire icache_req_no_alloc = TEMPLATE && (icache_req_class == Z486_CACHE_NO_ALLOC);

// synthesis translate_off
// A store taken by the direct store port must be one the demand path would
// have sent into the L1: cacheable under the template with window 0 as it is
// now. The runtime RAM top is left out: above it no line exists and a store
// reaches the platform alike either way.
always @(posedge clk)
    if (reset_n && TEMPLATE && fast_store_valid &&
        (|map_class(fast_store_phys_addr_raw, fast_store_phys_addr, win0_unmapped, NO_ALLOC_BOUND)))
        $fatal(1, "cache_unit: direct-port store to %h, which the template does not classify cacheable (win0_unmapped %b, a20 %b)",
               fast_store_phys_addr_raw, win0_unmapped, a20_enable);
// synthesis translate_on

// dcache_cpu_dout: port
wire        dcache_vipt_resolve_hit_cache;
// dcache_cpu_ready: port
// dcache_cpu_resp_valid: port
// dcache_stores_drained: port
wire [31:0] dcache_store_patch_addr;
wire [31:0] dcache_store_patch_data;
wire  [3:0] dcache_store_patch_be;
wire        dcache_store_patch_valid;
// dcache_mem_addr: port
// dcache_mem_din: port
// dcache_mem_be: port
// dcache_mem_burstcount: port
// dcache_mem_valid: port
// dcache_mem_write: port

wire [127:0] icache_cpu_line;
wire         icache_cpu_ready;
wire         icache_cpu_resp_valid;
// icache_mem_addr: port
// icache_mem_be: port
// icache_mem_burstcount: port
// icache_mem_valid: port

assign dcache_vipt_resolve_hit = dcache_vipt_resolve_hit_cache &&
                                  !dcache_vipt_is_device_mmio &&
                                  dcache_vipt_cacheable;

logic       dcache_cpu_rd_pending;
logic       icache_cpu_rd_pending;

// VGA aperture accesses are device transactions. Bypass the posted L1 store
// queue so an ET4000 bank-register write cannot overtake framebuffer writes.
// The template's uncached windows are routed around the D-cache the same way.
assign normal_cache_req = dcache_req_valid && !dcache_req_is_io &&
                        !dcache_req_is_inta && !dcache_req_is_uncached &&
                        !dcache_req_is_device_mmio &&
                        !x87_req_selected;
wire use_norm_pr = normal_cache_req || dcache_req_preread_priority;
wire dcache_cpu_req = fast_store_valid || normal_cache_req;
wire [31:0] dcache_cpu_addr = normal_cache_req ? dcache_req_phys_addr
                                               : fast_store_phys_addr;
wire [31:0] dcache_cpu_wdata = normal_cache_req ? dcache_req_wdata
                                                : fast_store_wdata;
wire [3:0] dcache_cpu_be = normal_cache_req ? dcache_req_be : fast_store_be;
wire dcache_cpu_write = use_norm_pr ? dcache_req_write : 1'b1;
wire [11:0] dcache_cpu_preread_offset = dcache_req_preread_offset;
// Stores use dedicated Read Port 1 (st_tag_way0..3) and Write Port B, so
// only demand READS ever claim Read Port 0 over D2 VIPT probes!
wire dcache_cpu_preread_priority = dcache_req_preread_priority &&
                                   !dcache_req_write;

wire dcache_read_accept = normal_cache_req && !dcache_req_write && dcache_cpu_ready;
wire icache_read_accept = icache_req_valid && icache_cpu_ready && !icache_invalidate_held;
wire dcache_read_done = dcache_cpu_resp_valid &&
                        (dcache_cpu_rd_pending || dcache_read_accept);
wire icache_read_done = icache_cpu_resp_valid &&
                        (icache_cpu_rd_pending || icache_read_accept);

// 4-slot I-cache write-invalidate skid FIFO: passes W-stage invalidations
// straight through when empty and !snoop_valid, and absorbs DMA snoop
// and DIRECT-write invalidate collisions so store_patch_busy is purely registered.
logic [31:0] icp_addr_r [0:3];
logic  [1:0] icp_head_r, icp_tail_r;
logic  [2:0] icp_cnt_r;
wire         icp_has_pend = (icp_cnt_r != 3'd0);
wire         icp_pop      = !icache_invalidate_valid && icp_has_pend;
wire         icp_push     = dcache_store_patch_valid && (icache_invalidate_valid || icp_has_pend);
wire         l1_stores_drained;

assign dcache_stores_drained    = l1_stores_drained && !icp_has_pend;
wire   icache_write_patch_valid = !icache_invalidate_valid && (icp_has_pend || dcache_store_patch_valid);
wire [31:0] icache_write_patch_addr = icp_has_pend ? icp_addr_r[icp_tail_r] : dcache_store_patch_addr;

assign fast_store_accepted = fast_store_valid && dcache_cpu_wr_ready;

assign icache_req_accepted = icache_cpu_ready && !icache_invalidate_held;
assign icache_req_complete = icache_cpu_resp_valid;
assign icache_rdata = icache_cpu_line;

// Cache-side request tracking and the I-cache write-patch skid FIFO.
always_ff @(posedge clk) begin
    if (!reset_n) begin
        dcache_cpu_rd_pending <= 1'b0;
        icache_cpu_rd_pending <= 1'b0;
        icp_head_r <= 2'd0;
        icp_tail_r <= 2'd0;
        icp_cnt_r  <= 3'd0;
        for (int k = 0; k < 4; k++) begin
            icp_addr_r[k] <= 32'h0;
        end
    end else begin
        if (icp_push) begin
            icp_addr_r[icp_head_r] <= dcache_store_patch_addr;
            icp_head_r             <= icp_head_r + 2'd1;
        end
        if (icp_pop)
            icp_tail_r <= icp_tail_r + 2'd1;
        icp_cnt_r <= icp_cnt_r + {2'd0, icp_push} - {2'd0, icp_pop};

        if (dcache_read_accept && !dcache_read_done)
            dcache_cpu_rd_pending <= 1'b1;
        else if (dcache_read_done)
            dcache_cpu_rd_pending <= 1'b0;

        if (icache_read_accept && !icache_read_done)
            icache_cpu_rd_pending <= 1'b1;
        else if (icache_read_done)
            icache_cpu_rd_pending <= 1'b0;
    end
end

//=============================================================================
// One walk covers both L1s.  Posted stores are drained first: a store the bus
// has already accepted cannot fall behind the walk, so the drain completes as
// soon as the queue empties, and a walk cannot be overtaken by an older store
// draining during it.  Both caches then sweep their sets in parallel: the sweep
// is independent of the cache's fill/lookup state and cancels (rather than
// waits out) any fill in flight, so a walk always completes in a bounded number
// of cycles no matter what the bus is doing.
//
// Both request paths are latched rather than dropped: the platform
// `cache_flush` is armed while its input is low (so a held level is one walk)
// and a request seen during a walk starts a following one; `cache_flush_insn`
// has the same shape, so INVD/WBINVD can never be stranded by a platform walk
// that happened to be running.
localparam [1:0] CF_IDLE  = 2'd0;
localparam [1:0] CF_DRAIN = 2'd1;
localparam [1:0] CF_WALK  = 2'd2;

wire         dcache_flush_busy;
wire         dcache_flush_done;
wire         icache_flush_busy;
wire         icache_flush_done;

reg  [1:0] cf_state;
reg        cf_armed_r;        // platform request path re-armed (input seen low)
reg        cf_plat_pending_r; // platform request latched, not yet walked
reg        cf_insn_armed_r;   // instruction request path re-armed (input seen low)
reg        cf_insn_pending_r; // instruction request latched, not yet walked
reg        cf_d_done_r;
reg        cf_i_done_r;
reg        cache_flush_done_r;
reg        cf_start_r;       // one-cycle request pulse to both caches

// A held level counts once (re-armed only when released); a request seen while
// a walk runs is latched and starts the following one.
wire cf_insn_edge = cache_flush_insn && cf_insn_armed_r;
wire cf_plat_req = cache_flush && cf_armed_r;
wire cf_req = cf_plat_req || cf_plat_pending_r ||
              cf_insn_edge || cf_insn_pending_r;
wire cache_flush_start = cf_req && (cf_state == CF_IDLE);
wire cf_drain_ready = dcache_stores_drained;
// The cycle the caches actually begin their walk (the merge point for a request
// that arrived during the drain).
wire cf_launch = ((cf_state == CF_IDLE) && cache_flush_start && cf_drain_ready) ||
                 ((cf_state == CF_DRAIN) && cf_drain_ready);

assign cache_flush_busy = (cf_state != CF_IDLE);
assign cache_flush_done = cache_flush_done_r;

always_ff @(posedge clk) begin
    if (!reset_n) begin
        cf_state <= CF_IDLE;
        cf_armed_r <= 1'b1;
        cf_plat_pending_r <= 1'b0;
        cf_insn_armed_r <= 1'b1;
        cf_insn_pending_r <= 1'b0;
        cf_d_done_r <= 1'b0;
        cf_i_done_r <= 1'b0;
        cf_start_r <= 1'b0;
        cache_flush_done_r <= 1'b0;
    end else begin
        cf_start_r <= cf_launch;
        cache_flush_done_r <= 1'b0;

        // A held platform request re-arms only when released.
        if (!cache_flush)
            cf_armed_r <= 1'b1;

        // The platform path: a request seen before the walk starts is latched,
        // so a one-cycle pulse during a walk starts a following walk instead of
        // being lost.  Starting the walk consumes the latch and the level.
        if (cf_plat_req && !cf_launch)
            cf_plat_pending_r <= 1'b1;
        if (cf_launch) begin
            cf_plat_pending_r <= 1'b0;
            if (cf_plat_req)
                cf_armed_r <= 1'b0;
        end

        // The instruction path: release re-arms it; a request seen before the
        // walk starts is latched (a pulse during a walk is not lost); starting
        // the walk consumes both the pending latch and the held level.
        if (!cache_flush_insn)
            cf_insn_armed_r <= 1'b1;
        if (cf_insn_edge && !cf_launch)
            cf_insn_pending_r <= 1'b1;
        if (cf_launch) begin
            cf_insn_pending_r <= 1'b0;
            if (cache_flush_insn)
                cf_insn_armed_r <= 1'b0;
        end

        // Stores that are already accepted by the bus cannot fall behind the
        // walk, so the drain completes as soon as the queue empties.
        if (cf_launch)
            cf_state <= CF_WALK;

        unique case (cf_state)
            CF_IDLE: begin
                if (cache_flush_start) begin
                    cf_d_done_r <= 1'b0;
                    cf_i_done_r <= 1'b0;
                    if (cf_plat_req)
                        cf_armed_r <= 1'b0;
                    if (!cf_drain_ready)
                        cf_state <= CF_DRAIN;
                end
            end
            CF_DRAIN: ;
            CF_WALK: begin
                if (dcache_flush_done)
                    cf_d_done_r <= 1'b1;
                if (icache_flush_done)
                    cf_i_done_r <= 1'b1;
                if ((cf_d_done_r || dcache_flush_done) &&
                    (cf_i_done_r || icache_flush_done)) begin
                    cache_flush_done_r <= 1'b1;
                    cf_state <= CF_IDLE;
                end
            end
            default: cf_state <= CF_IDLE;
        endcase
    end
end

l1_cache #(
    .PROTECT_UMA_ROM(PROTECT_UMA_ROM),
    .ENABLE_SHARED_MAILBOX(ENABLE_SHARED_MAILBOX),
    .SET_BITS(DCACHE_SET_BITS),
    .LINE_WRAP(DCACHE_LINE_WRAP)
) dcache_inst (
    .clk(clk),
    .reset(!reset_n),
    .cpu_addr(dcache_cpu_addr),
    .cpu_preread_offset(dcache_cpu_preread_offset),
    .cpu_preread_priority(dcache_cpu_preread_priority),
    .cpu_din(dcache_cpu_wdata),
    .cpu_dout(dcache_cpu_dout),
    .cpu_be(dcache_cpu_be),
    .cpu_valid(dcache_cpu_req),
    .cpu_write(dcache_cpu_write),
    // I/O, INTA, x87, and VGA/device transactions are routed around this
    // cache above, so accepted D-cache requests need no physical-address
    // aperture decode on their register inputs.
    .cpu_uncacheable(1'b0),
    .cpu_no_fill(!dcache_cpu_write && (cache_cd || dcache_req_is_pcd)),
    .cache_nw(cache_nw),
    .cpu_ready(dcache_cpu_ready),
    .cpu_wr_ready(dcache_cpu_wr_ready),
    .store_patch_busy(icp_cnt_r >= 3'd2),
    .cpu_resp_valid(dcache_cpu_resp_valid),
    .stores_drained(l1_stores_drained),
    .store_patch_addr(dcache_store_patch_addr),
    .store_patch_data(dcache_store_patch_data),
    .store_patch_be(dcache_store_patch_be),
    .store_patch_valid(dcache_store_patch_valid),
    .vipt_probe_offset(dcache_vipt_probe_offset),
    .vipt_probe_valid(dcache_vipt_probe_valid),
    .vipt_probe_ready(dcache_vipt_probe_ready),
    .vipt_probe_accepted(dcache_vipt_probe_accepted),
    .vipt_probe_direct_accepted(dcache_vipt_probe_direct_accepted),
    .vipt_resolve_phys_addr(dcache_vipt_resolve_phys_addr),
    .vipt_resolve_valid(dcache_vipt_resolve_valid),
    .vipt_resolve_data(dcache_vipt_resolve_data),
    .vipt_resolve_hit(dcache_vipt_resolve_hit_cache),
    // Device windows are not cacheable: their misses take the CPU port.
    .vipt_resolve_fill(dcache_vipt_resolve_fill && !dcache_vipt_is_device_mmio &&
                       dcache_vipt_cacheable),
    .vipt_fill_start(dcache_vipt_fill_start),
    .vipt_fill_resp_valid(dcache_vipt_fill_resp_valid),
    .vipt_fill_resp_data(dcache_vipt_fill_resp_data),
    .mem_addr(dcache_mem_addr),
    .mem_din(dcache_mem_din),
    .mem_dout(din),
    .mem_line_dout(line_din),
    .mem_be(dcache_mem_be),
    .mem_burstcount(dcache_mem_burstcount),
    .mem_busy(ext_valid_r || direct_rd_pending || icache_read_pending),
    .mem_valid(dcache_mem_valid),
    .mem_write(dcache_mem_write),
    .mem_ready(dcache_mem_ready),
    .mem_resp_valid(dcache_mem_resp_valid),
    .mem_line_resp_valid(dcache_mem_line_resp_valid),
    .snoop_addr(snoop_addr),
    .snoop_valid(snoop_valid),
    .flush_req(cf_start_r),
    .flush_busy(dcache_flush_busy),
    .flush_done(dcache_flush_done),
    .cache_enable(cache_enable)
);

l1_icache #(
    .ENABLE_SHARED_MAILBOX(ENABLE_SHARED_MAILBOX),
    .SET_BITS(ICACHE_SET_BITS)
) icache_inst (
    .clk(clk),
    .reset(!reset_n),
    .cpu_addr(icache_req_phys_addr),
    .cpu_line(icache_cpu_line),
    .cpu_valid(icache_req_valid && !icache_invalidate_held),
    .cpu_no_alloc(icache_req_no_alloc),
    .cpu_no_fill(cache_cd || icache_req_is_pcd),
    .cpu_ready(icache_cpu_ready),
    .cpu_resp_valid(icache_cpu_resp_valid),
    .cpu_resp_uncached(icache_resp_uncached),
    .cpu_resp_no_alloc(icache_resp_no_alloc),
    .mem_addr(icache_mem_addr),
    .mem_dout(din),
    .mem_line_dout(line_din),
    .mem_be(icache_mem_be),
    .mem_burstcount(icache_mem_burstcount),
    .mem_busy(ext_valid_r || direct_rd_pending || dcache_read_pending ||
              dcache_mem_valid || !dcache_stores_drained),
    .mem_valid(icache_mem_valid),
    .mem_ready(icache_mem_ready),
    .mem_resp_valid(icache_mem_resp_valid),
    .mem_line_resp_valid(icache_mem_line_resp_valid),
    .patch_addr(icache_write_patch_addr),
    .patch_valid(icache_write_patch_valid),
    .patch_queue_busy(icp_has_pend),
    .invalidate_addr(icache_invalidate_addr),
    .invalidate_valid(icache_invalidate_valid),
    .flush_req(cf_start_r),
    .flush_busy(icache_flush_busy),
    .flush_done(icache_flush_done),
    .cache_enable(cache_enable)
);

endmodule
