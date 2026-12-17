//
// TLB for 80386 Paging Unit
// 32-entry 4-way set-associative TLB with pseudo-LRU, plus a 256-entry direct-mapped sidecar TLB
//
`timescale 1ns/1ns
`include "z486_platform.svh"

(* altera_attribute = "-name QII_AUTO_PACKED_REGISTERS NORMAL" *)
module paging_tlb
    import z486_pkg::*;
#(
    // The Intel486 TLB test registers (TR6/TR7, PRM 10.3): 0 leaves the
    // tlbt_* inputs inert.
    parameter bit ENABLE_TLB_TEST = 1'b1
)
(
    input               clk,
    input               reset_n,

    // Registered lookup interface (combinational output)
    input        [31:0] linear_addr,
    output reg          hit,
    output reg   [31:0] physical_addr,
    output reg          writable,       // Combined PDE & PTE R/W
    output reg          user,           // Combined PDE & PTE U/S
    output reg          dirty,          // D bit from PTE
    output              is_vga_mem,     // Physical address is in A0000-BFFFF
    output              pcd,            // PTE.PCD of the hit entry

    // Side-effect-free D2 preread for VIPT lookups (8-bit VPN[7:0] RAM index on
    // preread; full registered linear address arrives in M/EX finalize cycle).
    input               vipt_preread,
    input         [7:0] vipt_preread_index,
    input               vipt_resolve_valid,
    input        [31:0] vipt_resolve_linear,
    output reg          vipt_hit,
    output reg   [31:0] vipt_physical_addr,
    output reg          vipt_writable,
    output reg          vipt_user,
    output reg          vipt_dirty,
    output              vipt_is_vga_mem,

    // Refill the sidecar after a registered demand hits the authoritative TLB.
    input               vipt_refill_valid,
    input        [19:0] vipt_refill_vpn,
    input        [19:0] vipt_refill_pfn,
    input               vipt_refill_writable,
    input               vipt_refill_user,
    input               vipt_refill_dirty,
    input               vipt_refill_dev,  // device page (z486_mmu_arb memmap_page_dev)
    input               vipt_refill_pcd,  // PTE.PCD: not written

    // Update interface (from page walker)
    input               update_valid,
    input        [19:0] update_vpn,     // Virtual page number
    input        [19:0] update_pfn,     // Physical frame number
    input               update_writable,
    input               update_user,
    input               update_dirty,
    input               update_dev,       // device page (z486_mmu_arb memmap_page_dev)
    input               update_pcd,       // PTE.PCD
    input               update_pwt,       // PTE.PWT (reported through TR7)

    // TR6/TR7 test commands (Intel486 PRM 10.3). The lookup port holds TR6's
    // linear address in the cycle tlbt_lookup or tlbt_write is high: a write
    // installs TR6/TR7 in way TR7.REP (TR7.PL=1) or the PLRU victim, a lookup
    // registers the TR6/TR7 images its result loads.
    input               tlbt_lookup,
    input               tlbt_write,
    input        [31:0] tlbt_tr6,
    input        [31:0] tlbt_tr7,
    input               tlbt_dev,         // device page for an installed PFN
    output reg   [31:0] tlbt_tr6_out,
    output reg   [31:0] tlbt_tr7_out,

    // Invalidate all entries (on CR3 write)
    input               invalidate_all,

    // Invalidate every cached translation for one linear page (INVLPG).
    input               invalidate_page,
    input        [19:0] invalidate_vpn
);

// 32 sets x 2 ways (64 entries), one lookup port as on the i486: the registered
// lookup address carries walker, demand and prefetch requests in that priority.
// 2-way 32-deep MLABs keep authoritative TLB compact (-40 MLAB ALMs, -128 FFs)
// while the 512-entry 2-way M10K VIPT sidecar serves Stage-M demand lookups.
reg valid_q    [31:0][1:0];
reg pwt_q      [31:0][1:0];      // PTE.PWT, read only through TR7

reg lru [31:0];

localparam bit TRACE_PAGING_EN = 1'b0;

// Registered lookup address decomposition
wire [19:0] lookup_vpn = linear_addr[31:12];
wire [4:0]  lookup_set = lookup_vpn[4:0];        // Set index: VPN[4:0] (32 sets)
wire [14:0] lookup_tag = lookup_vpn[19:5];       // Tag: VPN[19:5] (15 bits)

// Walker refills always target the registered lookup address
// (paging_unit drives update_vpn from tlb_lookup_addr), so the lookup port's
// hit vector doubles as the refill's existing-entry match.
wire [4:0]  update_set = update_vpn[4:0];
wire [14:0] update_tag = update_vpn[19:5];
wire [4:0]  invalidate_set = invalidate_vpn[4:0];
// A TR6 write (Intel486 PRM 10.3) installs TR6/TR7 in this TLB's geometry:
// set TR6[16:12], tag TR6[31:17], way TR7.REP[0] (TR7.PL) or the LRU victim.
wire        tlbt_wr = ENABLE_TLB_TEST && tlbt_write;
wire        tlb_write = reset_n && !invalidate_all && !invalidate_page && (update_valid || tlbt_wr);
wire        victim_way;
wire        tlbt_way;
wire        write_way = tlbt_wr ? tlbt_way : victim_way;
wire [4:0]  write_set = tlbt_wr ? tlbt_tr6[16:12] : update_set;
wire [14:0] write_tag = tlbt_wr ? tlbt_tr6[31:17] : update_tag;
wire [19:0] write_pfn = tlbt_wr ? tlbt_tr7[31:12] : update_pfn;
wire        write_w   = tlbt_wr ? tlbt_tr6[6]  : update_writable;
wire        write_u   = tlbt_wr ? tlbt_tr6[8]  : update_user;
wire        write_d   = tlbt_wr ? tlbt_tr6[10] : update_dirty;
wire        write_dev = tlbt_wr ? tlbt_dev     : update_dev;
wire        write_pcd = tlbt_wr ? tlbt_tr7[11] : update_pcd;

logic [14:0] lookup_tag_q [2];
logic [19:0] lookup_pfn_q [2];
logic        lookup_wr_q  [2];
logic        lookup_us_q  [2];
logic        lookup_dt_q  [2];
logic        lookup_vga_q [2];
logic        lookup_pcd_q [2];

// Quartus 17 does not apply ramstyle to memories declared inside a generate
// block (they stay as registers), so the two copies are written out flat.
// Each 40-bit x 32 copy (with PTE.PCD) fills two 32x20 Cyclone V MLABs completely.
`Z486_DISTRIBUTED_RAM reg [39:0] lookup_copy0 [0:31];
`Z486_DISTRIBUTED_RAM reg [39:0] lookup_copy1 [0:31];
wire update_is_vga = update_dev;
always_ff @(posedge clk) begin
    if (tlb_write && !write_way) begin
        lookup_copy0[write_set] <= {write_tag, write_pfn, write_w, write_u, write_d, write_dev, write_pcd};
    end
    if (tlb_write && write_way) begin
        lookup_copy1[write_set] <= {write_tag, write_pfn, write_w, write_u, write_d, write_dev, write_pcd};
    end
end
assign {lookup_tag_q[0], lookup_pfn_q[0], lookup_wr_q[0], lookup_us_q[0], lookup_dt_q[0], lookup_vga_q[0], lookup_pcd_q[0]} = lookup_copy0[lookup_set];
assign {lookup_tag_q[1], lookup_pfn_q[1], lookup_wr_q[1], lookup_us_q[1], lookup_dt_q[1], lookup_vga_q[1], lookup_pcd_q[1]} = lookup_copy1[lookup_set];

// Hit detection - combinational, parallel comparison within selected set
wire hit0 = valid_q[lookup_set][0] && (lookup_tag_q[0] == lookup_tag);
wire hit1 = valid_q[lookup_set][1] && (lookup_tag_q[1] == lookup_tag);

// Compute device classification per way, in parallel with hit detection. This
// avoids putting the selected-PFN mux on cache request routing controls.
assign is_vga_mem = (hit0 && lookup_vga_q[0]) ||
                    (hit1 && lookup_vga_q[1]);

assign pcd = (hit0 && lookup_pcd_q[0]) ||
             (hit1 && lookup_pcd_q[1]);

// Encode hit into 1-bit way index
wire hit_way = hit1 && !hit0;

// The D2 port uses one synchronous RAM read followed by an EX tag compare.
// It is maintained as an independent TLB: retaining a translation after the
// four-way TLB replaces it is valid until software executes INVLPG or reloads
// CR3, just as retaining it in any other TLB entry would be.
// 256 entries, direct-mapped on VPN[19:12]: one M10K, and no way select on
// the hit path (it feeds D2 issue through a direct load's hit). Fewer
// entries let a program's read and write pages collide (Quake: 32 entries
// cost 1.9%).
// Validity is an epoch tag stored with each entry, so the RAM holds it and no
// flip-flop array or 256:1 select does: an entry is valid when its epoch
// equals vipt_epoch. A CR3 write advances the epoch; INVLPG writes the
// INVALID code to its index. Live epochs run 0-14, so a wrap could revive an
// entry from 15 flushes earlier: a wrap (and reset, since the RAM keeps its
// contents) starts a scrub that writes INVALID to every index, and the
// sidecar reports misses until the scrub completes.
localparam integer VIPT_TLB_INDEX_BITS = 8;
localparam integer VIPT_TLB_ENTRIES = 1 << VIPT_TLB_INDEX_BITS;
localparam logic [3:0] VIPT_EPOCH_INVALID = 4'hF;
wire [VIPT_TLB_INDEX_BITS-1:0] vipt_refill_index = vipt_refill_vpn[7:0];
// The sidecar holds no PCD page: its loads take the two-way TLB, which
// carries the bit to the demand request.
wire vipt_refill_write = vipt_refill_valid && !update_valid && !vipt_refill_pcd;
reg        vipt_hazard_r;
reg [3:0]  vipt_epoch;
reg        vipt_scrub;                 // sweeping INVALID over every index
reg [VIPT_TLB_INDEX_BITS-1:0] vipt_scrub_index;
// The write port: INVLPG, then a walker update, then a refill, then the scrub.
wire vipt_scrub_write = vipt_scrub && !invalidate_page && !update_valid &&
                        !vipt_refill_write;
// 2-way 512-entry M10K VIPT sidecar DTLB (256 sets x 2 ways, 2 M10Ks total):
// {epoch(4), VPN tag[19:8](12), PFN[19:0](20), writable(1), user(1), dirty(1), VGA(1)} = 40b
`Z486_BLOCK_RAM_NO_RW_CHECK reg [39:0] vipt_tlb_w0 [0:VIPT_TLB_ENTRIES-1];
`Z486_BLOCK_RAM_NO_RW_CHECK reg [39:0] vipt_tlb_w1 [0:VIPT_TLB_ENTRIES-1];
reg [39:0] vipt_tlb_q0, vipt_tlb_q1;
reg        vipt_rr_r;
wire       vipt_flush_all = invalidate_all || tlbt_wr;
wire       vipt_mutation = vipt_flush_all || invalidate_page || update_valid ||
                           vipt_refill_write || vipt_scrub_write;

always_ff @(posedge clk) begin
    if (vipt_preread) begin
        // Any simultaneous mutation conservatively poisons this preread. TLB
        // mutations are rare, and a false collision only takes the normal
        // authoritative lookup; avoiding the live index compares keeps D2 EA
        // formation out of this register input.
        vipt_hazard_r <= vipt_mutation;
        vipt_tlb_q0   <= vipt_tlb_w0[vipt_preread_index];
        vipt_tlb_q1   <= vipt_tlb_w1[vipt_preread_index];
    end else if (vipt_mutation) begin
        // A held preread no longer reflects the table.
        vipt_hazard_r <= 1'b1;
    end
end

always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
        vipt_epoch       <= 4'd0;
        vipt_scrub       <= 1'b1;
        vipt_scrub_index <= '0;
        vipt_rr_r        <= 1'b0;
    end else begin
        if (vipt_flush_all) begin
            vipt_epoch      <= (vipt_epoch == 4'd14) ? 4'd0 : vipt_epoch + 4'd1;
            if (vipt_epoch == 4'd14) begin
                // Restart: entries written since the scrub began may carry
                // epochs the wrap revives.
                vipt_scrub <= 1'b1;
                vipt_scrub_index <= '0;
            end
        end
        if (vipt_scrub_write && !(vipt_flush_all && vipt_epoch == 4'd14)) begin
            vipt_scrub_index <= vipt_scrub_index + 1'b1;
            if (&vipt_scrub_index)
                vipt_scrub <= 1'b0;
        end
        if (!invalidate_page && (update_valid || vipt_refill_write)) begin
            vipt_rr_r <= ~vipt_rr_r;
        end
    end
end

// Un-gated way matches strictly off local M10K + pure-FF vipt_probe_lin_r/vipt_epoch:
// completely severs m_first_cyc_r / ex_state / vipt_match_in_w / vipt_hazard_r from vipt_physical_addr -> dcache!
wire vipt_way0_hit = (vipt_tlb_q0[39:36] == vipt_epoch) &&
                     (vipt_tlb_q0[35:24] == vipt_resolve_linear[31:20]);
wire vipt_way1_hit = (vipt_tlb_q1[39:36] == vipt_epoch) &&
                     (vipt_tlb_q1[35:24] == vipt_resolve_linear[31:20]);
assign vipt_is_vga_mem = (vipt_way0_hit && vipt_tlb_q0[0]) || (vipt_way1_hit && vipt_tlb_q1[0]);

always_comb begin
    vipt_hit           = vipt_resolve_valid && !vipt_hazard_r && !vipt_scrub && (vipt_way0_hit || vipt_way1_hit);
    vipt_physical_addr = {vipt_way0_hit ? vipt_tlb_q0[23:4] : vipt_tlb_q1[23:4], vipt_resolve_linear[11:0]};
    // If both ways hold the same VPN (e.g., after a D-bit upgrade without INVLPG), OR picks the upgraded bit.
    vipt_writable      = (vipt_way0_hit && vipt_tlb_q0[3]) || (vipt_way1_hit && vipt_tlb_q1[3]);
    vipt_user          = (vipt_way0_hit && vipt_tlb_q0[2]) || (vipt_way1_hit && vipt_tlb_q1[2]);
    vipt_dirty         = (vipt_way0_hit && vipt_tlb_q0[1]) || (vipt_way1_hit && vipt_tlb_q1[1]);
end

wire [39:0] vipt_upd_entry    = {vipt_epoch, update_vpn[19:8], update_pfn,
                                 update_writable, update_user, update_dirty,
                                 update_is_vga};
wire [39:0] vipt_refill_entry = {vipt_epoch, vipt_refill_vpn[19:8],
                                 vipt_refill_pfn, vipt_refill_writable,
                                 vipt_refill_user, vipt_refill_dirty,
                                 vipt_refill_dev};

always_ff @(posedge clk) begin
    if (invalidate_page) begin
        vipt_tlb_w0[invalidate_vpn[7:0]] <= {VIPT_EPOCH_INVALID, 36'd0};
        vipt_tlb_w1[invalidate_vpn[7:0]] <= {VIPT_EPOCH_INVALID, 36'd0};
    end else if (update_valid && update_pcd) begin
        vipt_tlb_w0[update_vpn[7:0]] <= {VIPT_EPOCH_INVALID, 36'd0};
        vipt_tlb_w1[update_vpn[7:0]] <= {VIPT_EPOCH_INVALID, 36'd0};
    end else if (update_valid) begin
        if (!vipt_rr_r) vipt_tlb_w0[update_vpn[7:0]] <= vipt_upd_entry;
        else            vipt_tlb_w1[update_vpn[7:0]] <= vipt_upd_entry;
    end else if (vipt_refill_write) begin
        if (!vipt_rr_r) vipt_tlb_w0[vipt_refill_index] <= vipt_refill_entry;
        else            vipt_tlb_w1[vipt_refill_index] <= vipt_refill_entry;
    end else if (vipt_scrub_write) begin
        vipt_tlb_w0[vipt_scrub_index] <= {VIPT_EPOCH_INVALID, 36'd0};
        vipt_tlb_w1[vipt_scrub_index] <= {VIPT_EPOCH_INVALID, 36'd0};
    end
end

// synthesis translate_off
// Reference: the flip-flop valid bits the epoch tag replaces (both ways).
reg [VIPT_TLB_ENTRIES-1:0] vipt_valid_ref0, vipt_valid_ref1;
reg                        vipt_valid_ref0_q, vipt_valid_ref1_q;
always_ff @(posedge clk) begin
    if (!reset_n) begin
        vipt_valid_ref0 <= '0;
        vipt_valid_ref1 <= '0;
    end else if (vipt_flush_all) begin
        vipt_valid_ref0 <= '0;
        vipt_valid_ref1 <= '0;
    end else if (invalidate_page) begin
        vipt_valid_ref0[invalidate_vpn[7:0]] <= 1'b0;
        vipt_valid_ref1[invalidate_vpn[7:0]] <= 1'b0;
    end else if (update_valid && update_pcd) begin
        vipt_valid_ref0[update_vpn[7:0]] <= 1'b0;
        vipt_valid_ref1[update_vpn[7:0]] <= 1'b0;
    end else if (update_valid) begin
        if (!vipt_rr_r) vipt_valid_ref0[update_vpn[7:0]] <= 1'b1;
        else            vipt_valid_ref1[update_vpn[7:0]] <= 1'b1;
    end else if (vipt_refill_write) begin
        if (!vipt_rr_r) vipt_valid_ref0[vipt_refill_index] <= 1'b1;
        else            vipt_valid_ref1[vipt_refill_index] <= 1'b1;
    end
    if (vipt_preread) begin
        vipt_valid_ref0_q <= vipt_valid_ref0[vipt_preread_index];
        vipt_valid_ref1_q <= vipt_valid_ref1[vipt_preread_index];
    end
    if (reset_n && vipt_resolve_valid && !vipt_hazard_r && !vipt_scrub &&
        ((vipt_way0_hit && !vipt_valid_ref0_q) || (vipt_way1_hit && !vipt_valid_ref1_q)))
        $fatal(1, "sidecar hit on an entry the valid-bit reference rejects (linear %08x)",
               vipt_resolve_linear);
end
// synthesis translate_on

// Output signals - combinational
always_comb begin
    hit = hit0 | hit1;

    // Select physical address and attributes from matching entry
    physical_addr = {lookup_pfn_q[hit_way], linear_addr[11:0]};
    writable = lookup_wr_q[hit_way];
    user = lookup_us_q[hit_way];
    dirty = lookup_dt_q[hit_way];

    // If no hit, output linear address (will be overridden by page walker result)
    if (!hit) begin
        physical_addr = linear_addr;
        writable = 1'b1;
        user = 1'b0;
        dirty = 1'b0;
    end
end

// LRU victim selection for the update set (existing entry wins).
assign victim_way = hit0 ? 1'b0 :
                    hit1 ? 1'b1 :
                    lru[update_set];

// synthesis translate_off
always @(posedge clk)
    if (reset_n && update_valid && (update_vpn != lookup_vpn || tlbt_lookup || tlbt_write))
        $fatal(1, "TLB refill vpn %05x differs from the registered lookup %05x",
               update_vpn, lookup_vpn);
// synthesis translate_on


// TLB state update and LRU management. Tag/PFN writes are in the MLAB
// copies above, enabled by tlb_write and victim_way.
integer s;
always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
        // Invalidate all entries on reset
        for (s = 0; s < 32; s = s + 1) begin
            valid_q[s][0] <= 1'b0;
            valid_q[s][1] <= 1'b0;
            lru[s]        <= 1'b0;
        end
    end else if (invalidate_all) begin
        // CR3 write - flush entire TLB
        for (s = 0; s < 32; s = s + 1) begin
            valid_q[s][0] <= 1'b0;
            valid_q[s][1] <= 1'b0;
            lru[s]        <= 1'b0;
        end
    end else if (invalidate_page) begin
        // INVLPG clears the whole set: dropping extra translations is always
        // legal, and it needs no tag compare (or tag copy) for a rare event.
        valid_q[invalidate_set][0] <= 1'b0;
        valid_q[invalidate_set][1] <= 1'b0;
    end else begin
        // Update LRU on hit (point away from accessed way in the hit set)
        if (hit && !(ENABLE_TLB_TEST && (tlbt_lookup || tlbt_write))) begin
            lru[lookup_set] <= !hit_way;
        end

        // Insert new entry from page walker or a TR6 write (TR6: V bit 11,
        // D 10, U 8, W 6; TR7: PCD 11, PWT 10)
        if (update_valid || tlbt_wr) begin
            valid_q[write_set][write_way] <= tlbt_wr ? tlbt_tr6[11] : 1'b1;
            pwt_q[write_set][write_way]   <= tlbt_wr ? tlbt_tr7[10] : update_pwt;
            lru[write_set]                <= !write_way;

            // synthesis translate_off
            if (TRACE_PAGING_EN)
                $display("TLB UPDATE: vpn=%05x pfn=%05x writable=%b user=%b set=%0d victim_way=%0d",
                         update_vpn, update_pfn, update_writable, update_user, update_set, victim_way);
            // synthesis translate_on
        end
    end
end

// TR6 lookup (Intel486 PRM 10.3.2): an entry matches when its V equals TR6.V,
// its tag TR6's, and each attribute its TR6 pair allows (bit set: the pair's
// first bit, clear: its second; D 10/9, U 8/7, W 6/5). PL reports exactly one
// match, TR7 its PFN, PCD, PWT and way, and LRU the set's state before.
function automatic logic tlbt_attr_ok(input logic bit_v, input logic want_set,
                                      input logic want_clear);
    tlbt_attr_ok = bit_v ? want_set : want_clear;
endfunction
logic [1:0] tlbt_match;
always_comb begin
    for (int w = 0; w < 2; w++)
        tlbt_match[w] = (valid_q[lookup_set][w] == tlbt_tr6[11]) &&
                        (lookup_tag_q[w] == lookup_tag) &&
                        tlbt_attr_ok(lookup_dt_q[w], tlbt_tr6[10], tlbt_tr6[9]) &&
                        tlbt_attr_ok(lookup_us_q[w], tlbt_tr6[8],  tlbt_tr6[7]) &&
                        tlbt_attr_ok(lookup_wr_q[w], tlbt_tr6[6],  tlbt_tr6[5]);
end
wire       tlbt_one = (tlbt_match == 2'b01) || (tlbt_match == 2'b10);
wire       tlbt_hit_way = tlbt_match[1];
// The two-way set's LRU state in the TR7 LRU field's low bit.
wire [2:0] tlbt_plru = {2'b00, lru[lookup_set]};
assign tlbt_way = tlbt_tr7[4] ? tlbt_tr7[2] : lru[write_set];
always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
        tlbt_tr6_out <= 32'd0;
        tlbt_tr7_out <= 32'd0;
    end else if (ENABLE_TLB_TEST && tlbt_lookup) begin
        tlbt_tr7_out <= {tlbt_one ? lookup_pfn_q[tlbt_hit_way] : tlbt_tr7[31:12],
                         tlbt_one && lookup_pcd_q[tlbt_hit_way],
                         tlbt_one && pwt_q[lookup_set][tlbt_hit_way],
                         tlbt_plru, 2'b00, tlbt_one,
                         tlbt_one ? {1'b0, tlbt_hit_way} : 2'b00, 2'b00};
        tlbt_tr6_out <= tlbt_one
            ? {tlbt_tr6[31:12], valid_q[lookup_set][tlbt_hit_way],
               lookup_dt_q[tlbt_hit_way], !lookup_dt_q[tlbt_hit_way],
               lookup_us_q[tlbt_hit_way], !lookup_us_q[tlbt_hit_way],
               lookup_wr_q[tlbt_hit_way], !lookup_wr_q[tlbt_hit_way],
               tlbt_tr6[4:0]}
            : tlbt_tr6;
    end
end

endmodule
