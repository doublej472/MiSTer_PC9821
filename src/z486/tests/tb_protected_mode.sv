`timescale 1ns/1ns
`include "z486_types.svh"
`include "z486_pc98_preset.svh"

module tb_protected_mode #(
    parameter ENABLE_X87 = 0,
    parameter ENABLE_SHARED_MAILBOX = 0,
    parameter MEM_SIZE = 1 << 19,
    parameter DCACHE_SET_BITS = 7,
    parameter DCACHE_LINE_WRAP = 1,
    // PC98_MAP=1 compiles the PC-98 memory-map template (z486_pc98_preset.svh)
    // with the RAM bound at MEM_SIZE: `make test-pc98-map`.
    parameter PC98_MAP = 0,
    // LINE_FILL=1 answers a cache-line read (line_read) with one 16-byte
    // line_resp_valid beat instead of four narrow resp_valid beats;
    // +no_line_fill restores the narrow model at run time.  On with the PC-98
    // map, so its programs cover both fill paths; off by default, so the
    // ordinary suite's and Dhrystone's bus timing stay as they are.
    parameter LINE_FILL = PC98_MAP
);

    reg clk = 0;
    always #5 clk <= ~clk;

    reg reset_n = 0;
    int max_cycles = 10_000_000;
    int cycle = 0;
    bit stop_on_hlt = 1'b1;
    longint prof_state [0:15];
    longint prof_idle_no_iq = 0, prof_idle_flush = 0;
    longint prof_chain_ok = 0, prof_nochain_no_iq = 0, prof_nochain_agi = 0, prof_nochain_fl = 0, prof_nochain_other = 0;
    longint prof_vipt_ld_hit = 0, prof_vipt_ld_miss = 0, prof_vipt_st_hit = 0, prof_vipt_st_miss = 0;
    longint prof_ic_fast = 0, prof_ic_slow = 0;
    longint prof_side_mul = 0, prof_side_div = 0, prof_side_shxd = 0, prof_side_sh = 0;
    longint prof_core_pure_ld = 0, prof_core_ret = 0, prof_core_x87 = 0, prof_core_alu = 0;
    longint prof_run_x87_hold = 0, prof_run_replay = 0;
    longint prof_x87_xs [0:15];
    longint prof_x87_fast_reg = 0, prof_x87_fast_m32 = 0, prof_x87_slow = 0;
    longint prof_nochain_br = 0, prof_nochain_smc = 0, prof_nochain_noret = 0;
    longint prof_msrom_cyc = 0;
    longint prof_msrom_opc_cnt [0:511];
    longint prof_msrom_opc_cyc [0:511];

    task automatic dump_prof();
        if ($test$plusargs("prof")) begin
            $display("  [PROF] states: IDLE=%0d(no_iq=%0d,fl=%0d) MSLAT=%0d RUN=%0d RMWP=%0d AUTHRD=%0d CORE=%0d AAM=%0d PRIWR=%0d SECWR=%0d SECWT=%0d SIDE=%0d X87=%0d PM=%0d MSADDR=%0d",
                     prof_state[0], prof_idle_no_iq, prof_idle_flush,
                     prof_state[1], prof_state[2], prof_state[3], prof_state[4], prof_state[5], prof_state[6],
                     prof_state[7], prof_state[8], prof_state[9], prof_state[10], prof_state[11], prof_state[12], prof_state[15]);
            $display("  [PROF] chain: ok=%0d no_iq=%0d agi=%0d flush=%0d other=%0d(br=%0d,smc=%0d,noret=%0d)",
                     prof_chain_ok, prof_nochain_no_iq, prof_nochain_agi, prof_nochain_fl, prof_nochain_other,
                     prof_nochain_br, prof_nochain_smc, prof_nochain_noret);
            $display("  [PROF] vipt: ld_hit=%0d ld_miss=%0d st_hit=%0d st_miss=%0d | ic_fast=%0d ic_slow=%0d | run_x87_hold=%0d replay=%0d",
                     prof_vipt_ld_hit, prof_vipt_ld_miss, prof_vipt_st_hit, prof_vipt_st_miss, prof_ic_fast, prof_ic_slow,
                     prof_run_x87_hold, prof_run_replay);
            $display("  [PROF] side: mul=%0d div=%0d shxd=%0d sh=%0d | core: pure_ld=%0d ret=%0d x87=%0d alu=%0d",
                     prof_side_mul, prof_side_div, prof_side_shxd, prof_side_sh,
                     prof_core_pure_ld, prof_core_ret, prof_core_x87, prof_core_alu);
            $display("  [PROF] x87: fast_reg=%0d fast_m32=%0d slow=%0d | xs: 0=%0d 1=%0d 2=%0d 3=%0d 4=%0d 5=%0d 6=%0d 7=%0d 8=%0d 9=%0d 10=%0d 11=%0d",
                     prof_x87_fast_reg, prof_x87_fast_m32, prof_x87_slow,
                     prof_x87_xs[0], prof_x87_xs[1], prof_x87_xs[2], prof_x87_xs[3], prof_x87_xs[4], prof_x87_xs[5],
                     prof_x87_xs[6], prof_x87_xs[7], prof_x87_xs[8], prof_x87_xs[9], prof_x87_xs[10], prof_x87_xs[11]);
            $display("  [PROF] msrom total_cyc=%0d:", prof_msrom_cyc);
            for (int k = 0; k < 512; k++) begin
                if (prof_msrom_opc_cyc[k] >= 5000) begin
                    $display("    opc=%s%02X: count=%0d cyc=%0d", (k >= 256) ? "0F_" : "", k & 8'hFF,
                             prof_msrom_opc_cnt[k], prof_msrom_opc_cyc[k]);
                end
            end
        end
    endtask

    wire [31:2] addr;
    wire [3:0]  be;
    wire [7:0]  burstcount;
    wire [31:0] dout;
    wire        valid, write, io;
    reg  [31:0] din;
    reg         ready_q;
    // A bank-switch write (OUT 0xBC) is held off the bus until the L1 flush it
    // starts is done, as a platform that remaps memory holds its OUT.
    wire        bank_hold;
    wire        ready = ready_q && !bank_hold;
    reg         resp_valid;
    // Whole-line fill (LINE_FILL): the CPU asserts line_read for a 4-DWORD L1
    // read, and the bench answers with the aligned line on line_din.
    wire        line_read;
    reg         line_resp_valid = 1'b0;
    reg [127:0] line_din = 128'd0;
    bit         line_fill_en = 1'b1;
    initial if ($test$plusargs("no_line_fill")) line_fill_en = 1'b0;
    wire        line_fill_on = LINE_FILL && line_fill_en;
    // +win0_unmapped opens template window 0 (0x80000-0x9FFFF) for the run.
    bit         win0_unmapped = 1'b0;
    initial win0_unmapped = $test$plusargs("win0_unmapped");
    initial if ($test$plusargs("expect_pc98_map") && !PC98_MAP)
        $fatal(1, "PC-98 map test requires -GPC98_MAP=1");
    reg         intr = 0;
    reg         nmi = 0;
    wire        inta;
    wire        triple_fault_reset;

    // +cpu_speed=N throttles the CPU (0 = full speed): cpu_ce_gen.sv gates the
    // CPU's clock, and everything on the bus side of the CPU runs on the
    // ungated clk.  clk is 85 MHz for the rate generator (TB_CLOCK_KHZ).
    localparam int TB_CLOCK_KHZ = 85000;
    bit [3:0] cpu_speed_sel = 4'd0;
    initial begin
        int speed;
        if ($value$plusargs("cpu_speed=%d", speed))
            cpu_speed_sel = speed[3:0];
    end
    wire cpu_ce;   // bus_ce: the CPU gets the clock edge that ends this cycle
    wire cclk;     // the CPU's gated clock
    cpu_ce_gen #(.CLOCK_RATE_KHZ(TB_CLOCK_KHZ)) throttle (
        .clk(clk), .reset_n(reset_n), .speed_sel(cpu_speed_sel), .cpu_ce(cpu_ce));
    cpu_clk_gate cpu_gate (.clk(clk), .ena(cpu_ce), .gclk(cclk));
    initial begin
        #1;
        if (cpu_speed_sel != 0)
            $display("[TB] throttle: speed %0d = %0d kHz of %0d kHz",
                     cpu_speed_sel, throttle.rate_khz(cpu_speed_sel), TB_CLOCK_KHZ);
    end
    // The bus side's pulse inputs reach the CPU only on its enabled edges.
    wire resp_valid_h, line_resp_valid_h, resp_stall, line_stall;
    wire zw_fire, zw_line;
    wire [31:0] zw_data;
    cpu_pulse_hold hold_resp (.clk(clk), .reset_n(reset_n), .bus_ce(cpu_ce),
        .pulse_i(resp_valid | (zw_fire & ~zw_line)), .pulse_o(resp_valid_h), .stall(resp_stall));
    cpu_pulse_hold hold_line (.clk(clk), .reset_n(reset_n), .bus_ce(cpu_ce),
        .pulse_i(line_resp_valid | zw_line), .pulse_o(line_resp_valid_h), .stall(line_stall));
    wire resp_backpressure = resp_stall | line_stall;

    // A device that announces its data: OUT 0xCC (data) starts it, and OUT
    // 0xD8 (clocks) later it writes the dword at dma_poke_addr (OUT 0xC4) with
    // a snoop.  Bit 0 of IN 0xC0 sets one clock after the write.
    // OUT 0xD4 (data) arms it instead: the next memory read of DEV_RD (in the
    // uncached A0000 window) starts it.  With bit 16 of the delay set it first
    // writes the data at dma_poke_addr + 0x400 (another D-cache set), and the
    // write at dma_poke_addr follows on the CPU edge after that snoop.  The
    // read of DEV_RD returns bit 0 set when the write at dma_poke_addr is no
    // later than the answer (its snoop then reaches the CPU on the response's
    // edge or before).
    localparam logic [31:0] DEV_RD = 32'h000A_0F00;
    reg  [31:0] dev_addr = 32'd0, dev_data = 32'd0, dev_snoop_addr = 32'd0;
    reg  [15:0] dev_delay = 16'd0, dev_wait = 16'd0;
    reg         dev_busy = 1'b0, dev_snoop = 1'b0, dev_written = 1'b0, dev_status = 1'b0;
    reg         dev_armed = 1'b0, dev_pre = 1'b0, dev_pre_en = 1'b0;
    // The device writes on this clock (its countdown is out and the previous
    // snoop is taken).
    wire        dev_write_now = dev_busy && (dev_wait == 16'd0) && !(dev_snoop_h && !cpu_ce);
    wire        dev_snoop_h;
    cpu_pulse_hold hold_snoop (.clk(clk), .reset_n(reset_n), .bus_ce(cpu_ce),
        .pulse_i(dev_snoop), .pulse_o(dev_snoop_h), .stall());
    // The A20 input, driven by I/O writes (0xF0 = mask, 0xF4 = unmask; the
    // same writes also load the signal-delay and vector registers below).
    reg  tb_a20 = 1'b1;
    // A banked window: OUT 0xBC selects which of two 256-byte banks appears at
    // BANK_BASE (bit 0).  The write starts a platform L1 flush (cache_flush
    // held until cache_flush_done) and completes only after it.
    localparam int BANK_BASE = 32'h0001_8000;
    localparam int BANK_LEN  = 256;
    reg  [7:0] bank_shadow [0:BANK_LEN-1];
    reg        bank_sel = 1'b0, bank_flush = 1'b0, bank_ok = 1'b0, bank_done_seen = 1'b0;
    wire       bank_flush_done;
    wire       bank_req = valid && write && io && ({addr[15:2], 2'b00} == 16'h00BC);
    assign     bank_hold = bank_req && !bank_ok;
    initial for (int i = 0; i < BANK_LEN; i++) bank_shadow[i] = 8'h00;

    wire [31:0] hw_dbg_data;
    wire        hw_issue_v, hw_event_v, hw_exc_v;
    wire [31:0] hw_issue_eip;
    wire [15:0] hw_issue_cs;
    wire  [7:0] hw_event_vec, hw_exc_vec;
    // +check_pf_irq_entry (+pf_irq_entry=<handler EIP>): INTR rises when the
    // CPU reports its first #PF, and the IRQ must be taken at the #PF
    // handler's first instruction boundary, before that instruction issues.
    // Observed on the hw_dbg outputs only; no DUT state is read or forced.
    int unsigned pf_irq_entry_eip = 32'h300;
    bit pf_irq_requested = 1'b0, pf_irq_entered = 1'b0, pf_irq_handler_issued = 1'b0;
    initial void'($value$plusargs("pf_irq_entry=%d", pf_irq_entry_eip));
    int unsigned expect_pf_err;
    z486 #(
        .ENABLE_X87(ENABLE_X87),
        .ENABLE_SHARED_MAILBOX(ENABLE_SHARED_MAILBOX),
        .DCACHE_SET_BITS(DCACHE_SET_BITS),
        .DCACHE_LINE_WRAP(DCACHE_LINE_WRAP),
        .ENABLE_HW_DEBUG(1'b1),
        // With PC98_MAP, the values of `Z486_PC98_MAP_PARAMS (z486_pc98_preset.svh)
        // and the RAM bound; without, the template's defaults.
        .A20_MASK_OFF(PC98_MAP ? `Z486_PC98_A20_MASK_OFF : 32'hffef_ffff),
        .VGA_ENABLE(PC98_MAP),
        .VGA_PRE_WRAP(!PC98_MAP),
        .APERTURE_ENABLE(PC98_MAP),
        .ALIAS_ENABLE(PC98_MAP),
        .WIN0_ENABLE(PC98_MAP),
        .NO_ALLOC_ENABLE(PC98_MAP),
        .NO_ALLOC_BOUND(`Z486_PC98_NO_ALLOC_BOUND),
        .RAM_BOUND_ENABLE(PC98_MAP),
        .LFB_DEVICE_PAGE(!PC98_MAP)
    ) dut (
        .clk               (cclk),
        .reset_n           (reset_n),
        .device_mmio_enable(1'b0),
        .device_mmio_base  (32'd0),
        .win0_unmapped(win0_unmapped),
        .ram_cache_top(PC98_MAP ? MEM_SIZE : 32'hffff_ffff),
        .cache_flush(bank_flush), .cache_flush_busy(), .cache_flush_done(bank_flush_done),
        .addr              (addr),
        .be                (be),
        .burstcount        (burstcount),
        .line_read         (line_read),
        .din               (zw_fire ? zw_data : din),
        .line_din          (zw_line ? mem_line({addr, 2'b00}) : line_din),
        .dout              (dout),
        .valid             (valid),
        .ready             (ready),
        .write             (write),
        .io                (io),
        .resp_valid        (resp_valid_h),
        .line_resp_valid   (line_resp_valid_h),
        .intr              (intr),
        .nmi               (nmi),
        .inta              (inta),
        .x87_ferr          (),
        .x87_ignne         (1'b0),
        .snoop_addr        (dev_snoop_addr),
        .snoop_valid       (dev_snoop_h),
        .a20_enable        (tb_a20),
        .fast_off_req      (1'b0),
        .cache_off_req     (1'b0),
        .x87_off_req       (1'b0),
        .single_step       (1'b0),
        .dbg_CS            (),
        .dbg_EIP           (),
        .dbg_CS_base       (),
        .dbg_pe            (),
        .dbg_vm            (),
        .dbg_x87_state     (),
        .hw_dbg_sel        (5'h19),
        .hw_dbg_data       (hw_dbg_data),
        .hw_dbg_issue_valid(hw_issue_v),
        .hw_dbg_issue_eip  (hw_issue_eip),
        .hw_dbg_issue_cs   (hw_issue_cs),
        .hw_dbg_uip        (),
        .hw_dbg_event_valid(hw_event_v),
        .hw_dbg_event_vector(hw_event_vec),
        .hw_dbg_exc_valid  (hw_exc_v),
        .hw_dbg_exc_vector (hw_exc_vec),
        .hw_dbg_halted     (),
        .hw_dbg_fetch_valid(),
        .hw_dbg_fetch_eip  (),
        .triple_fault_reset(triple_fault_reset)
    );

    reg [7:0] mem [0:MEM_SIZE-1];
    longint instruction_count = 0;
    longint uop_count = 0;
    reg [31:0] bench_uops = 32'd0;
    event load_snapshot_x87_state;

    reg [15:0] x87_control_arg, x87_status_arg, x87_tag_arg;
    reg [2:0]  x87_top_arg;
    reg [79:0] x87_fpr_arg [0:7];

    generate
        if (ENABLE_X87) begin : gen_snapshot_x87_init
            always @(load_snapshot_x87_state) begin
                dut.x87.gen_x87.control.control_word    = x87_control_arg;
                dut.x87.gen_x87.control.status_flags    = x87_status_arg;
                dut.x87.gen_x87.control.top             = x87_top_arg;
                dut.x87.gen_x87.control.tag_word        = x87_tag_arg;
                dut.x87.gen_x87.control.stack_mem.mem[0]= x87_fpr_arg[0];
                dut.x87.gen_x87.control.stack_mem.mem[1]= x87_fpr_arg[1];
                dut.x87.gen_x87.control.stack_mem.mem[2]= x87_fpr_arg[2];
                dut.x87.gen_x87.control.stack_mem.mem[3]= x87_fpr_arg[3];
                dut.x87.gen_x87.control.stack_mem.mem[4]= x87_fpr_arg[4];
                dut.x87.gen_x87.control.stack_mem.mem[5]= x87_fpr_arg[5];
                dut.x87.gen_x87.control.stack_mem.mem[6]= x87_fpr_arg[6];
                dut.x87.gen_x87.control.stack_mem.mem[7]= x87_fpr_arg[7];
            end
        end
    endgenerate

    reg [7:0]  test_status = 8'h00;
    reg [31:0] test_data   = 32'h0;
    reg        test_done   = 1'b0;

    // Hardware interrupt emulation
    reg [7:0] intr_vector = 8'h20;
    int unsigned fuzz_irq_period = 0;
    initial void'($value$plusargs("fuzz_irq_period=%d", fuzz_irq_period));
    reg       intr_request = 0;
    reg       intr_hardwired_load_arm = 0;
    reg       nmi_request  = 0;
    int       intr_delay   = 0;
    int       signal_delay_cycles = 50;
    int       signal_delay_instr  = 0;
    int       intr_instr_remaining = 0;
    int       nmi_instr_remaining  = 0;
    int       nmi_pulse_cycles = 1;
    int       nmi_hold_count   = 0;
    reg       inta_first       = 0;
    // A PIC whose INTR goes low at the acknowledge and comes back almost at
    // once (an 8259 raises INT again as soon as a higher-priority request
    // arrives).  +intr_rerequest=N makes the next N second INTA cycles drop
    // INTR for only +intr_regap=G cycles (G=0: INTR stays asserted through the
    // acknowledge); a 486 samples INTR as a level at every instruction
    // boundary, so each request must be acknowledged in its turn.
    // +intr_drop_delay=D: a slow PIC keeps INTR asserted for D cycles after the
    // second INTA (the stale level of the request just acknowledged).
    int unsigned intr_rerequest   = 0;
    int unsigned intr_regap       = 0;
    int unsigned intr_regap_count = 0;
    int unsigned intr_drop_delay  = 0;
    int unsigned intr_drop_count  = 0;
    // INTR pulse port (0xD0): bits 31:16 delay, bits 15:0 width, in cycles.
    // INTR rises after the delay and falls after the width unless an
    // acknowledge drops it first: a request the device withdraws on its own.
    int unsigned intr_pulse_wait  = 0;
    int unsigned intr_pulse_width = 0;
    initial begin
        void'($value$plusargs("intr_drop_delay=%d", intr_drop_delay));
        void'($value$plusargs("intr_rerequest=%d", intr_rerequest));
        void'($value$plusargs("intr_regap=%d", intr_regap));
    end
    // External write (0xC4 address, 0xC8 data): a DMA write into the RAM
    // model behind the caches, with no snoop.
    reg [31:0] dma_poke_addr = 32'd0;
    reg       inta_resp_pending = 0;
    reg [31:0] inta_resp_data  = 32'd0;

    // Configurable memory latency
    int        mem_latency = 1;
    int        wr_latency = 0;
    int        mem_beat_gap = 0;
    int        rd_wait_count = 0;
    reg [31:0] rd_byte_addr = 32'd0;
    reg [7:0]  rd_remaining = 8'd0;
    reg [7:0]  rd_index = 8'd0;
    reg        rd_io_pending = 1'b0;
    reg        rd_line = 1'b0;
    int        line_wait_count = 0;
    reg [31:0] line_byte_addr = 32'd0;
    wire       rd_busy = (rd_wait_count != 0) || (rd_remaining != 0) || inta_resp_pending ||
                         (line_wait_count != 0);

    // Memory writes counted by bus address, read back with IN: writes with
    // address bit 21 set (0xD0) and writes with bit 20 set while A20 was
    // masked (0xD4).  The RAM model wraps at MEM_SIZE, so data alone cannot
    // show which address a masked write was driven to; the bus address can.
    // (Port 0xD0 WRITES are the INTR pulse port: reads and writes are apart.)
    reg [31:0] a20_bit21_writes = 32'd0;
    reg [31:0] a20_masked_bit20_writes = 32'd0;

    function automatic logic [31:0] io_read_data(input logic [15:0] port);
        case (port)
            16'h00C0: return {31'd0, dev_status};
            16'h00FC: return cycle;
            16'h00F8: return uop_count[31:0];
            16'h00D0: return a20_bit21_writes;
            16'h00D4: return a20_masked_bit20_writes;
            default:  return 32'hFFFF_FFFF;
        endcase
    endfunction

    function automatic logic [31:0] mem_rd_word(input logic [31:0] byte_addr);
        logic [31:0] ba;
        if ({byte_addr[31:2], 2'b00} == DEV_RD)
            return {31'd0, dev_written || (dev_write_now && !dev_pre)};
        ba = byte_addr & (MEM_SIZE - 1);
        return {mem[ba+3], mem[ba+2], mem[ba+1], mem[ba+0]};
    endfunction

    function automatic logic [127:0] mem_line(input logic [31:0] byte_addr);
        logic [127:0] lv;
        logic [31:0]  lb;
        lb = {byte_addr[31:4], 4'b0000} & (MEM_SIZE - 1);
        for (int i = 0; i < 16; i++)
            lv[i*8 +: 8] = mem[lb + i];
        return lv;
    endfunction

    // +zero_wait: a read is answered as early as the bus contract allows.
    // Every read (I/O, an uncached one, a line fill in either shape) gets its
    // first beat, or its whole line (zw_line), in the accept cycle (valid &&
    // ready), as bus_unit's contract says it may.
    bit zero_wait_en = 1'b0;
    initial zero_wait_en = $test$plusargs("zero_wait");
    assign zw_fire = zero_wait_en && reset_n && valid && ready && cpu_ce && !write &&
                     !inta && !rd_busy && !resp_backpressure;
    assign zw_line = zw_fire && line_fill_on && line_read && !io;
    assign zw_data = io ? io_read_data({addr[15:2], 2'b00}) : mem_rd_word({addr, 2'b00});
    wire rd_fast = (mem_latency <= 1) || zero_wait_en;

    // External bus master (a DMA write with no snoop): +xdma_trig=<hex> arms
    // on the +xdma_trig_n=<n>'th (default 1) memory read accepted at that
    // dword address; +xdma_delay=<n> cycles later, once no read is
    // outstanding, it writes +xdma_data=<hex> under +xdma_be=<hex> to
    // +xdma_addr=<hex> straight into RAM.  +expect_xdma requires the write.
    bit         xdma_en = 1'b0;
    reg  [31:0] xdma_trig = 32'h0, xdma_addr = 32'h0, xdma_data = 32'h0;
    reg  [31:0] xdma_be_arg = 32'hF;
    int         xdma_trig_n = 1, xdma_delay = 0, xdma_seen = 0;
    bit         xdma_armed = 1'b0, xdma_done = 1'b0;
    int         xdma_arm_cycle = 0;
    initial begin
        xdma_en = $value$plusargs("xdma_trig=%h", xdma_trig);
        void'($value$plusargs("xdma_addr=%h", xdma_addr));
        void'($value$plusargs("xdma_data=%h", xdma_data));
        void'($value$plusargs("xdma_be=%h", xdma_be_arg));
        void'($value$plusargs("xdma_trig_n=%d", xdma_trig_n));
        void'($value$plusargs("xdma_delay=%d", xdma_delay));
    end
    // +count_rd=<hex> +expect_rd_count=<n>: memory reads accepted on the bus
    // at that dword address must number exactly n (one per RMW on a 486).
    reg  [31:0] count_rd_addr = 32'h0;
    bit         count_rd_en = 1'b0;
    int         expect_rd_count = -1;
    longint     rd_count_seen = 0;
    initial begin
        count_rd_en = $value$plusargs("count_rd=%h", count_rd_addr);
        void'($value$plusargs("expect_rd_count=%d", expect_rd_count));
    end

    // Stores taken by the direct store port (WR_FAST: posted past the
    // D-cache), and the share of them while paging was off.
    longint posted_stores = 0;
    longint posted_stores_unpaged = 0;
    // DIRECT-window CPU writes that invalidated an I-cache line, and code
    // fills the I-cache completed without installing (NO_ALLOC windows).
    longint direct_code_writes = 0;
    longint no_alloc_code_fills = 0;
    always @(posedge cclk) begin
        if (reset_n) begin
            if (dut.fast_store_valid && dut.fast_store_accepted) begin
                posted_stores <= posted_stores + 1;
                if (!dut.CR0[31]) posted_stores_unpaged <= posted_stores_unpaged + 1;
            end
            if (dut.memory_inst.bus_unit_inst.ext_direct_inval_r)
                direct_code_writes <= direct_code_writes + 1;
            if (dut.memory_inst.cache_unit_inst.icache_inst.tag_fill_write &&
                dut.memory_inst.cache_unit_inst.icache_inst.fill_uncached_r)
                no_alloc_code_fills <= no_alloc_code_fills + 1;
            if (dut.memory_inst.cache_unit_inst.icache_inst.req_uncacheable_r &&
                dut.memory_inst.cache_unit_inst.icache_inst.data_fill_write)
                $fatal(1, "NO_ALLOC code installed an I-cache line");
        end
    end

    // The run's required conditions, checked when the program reports PASS;
    // "" when every requested one held.
    function automatic string missing_condition();
        if ($test$plusargs("expect_store_post") && posted_stores == 0)
            return "no store was posted through the direct store port";
        if ($test$plusargs("expect_store_post_unpaged") && posted_stores_unpaged == 0)
            return "no store was posted with paging off";
        if ($test$plusargs("expect_direct_code") && direct_code_writes == 0)
            return "no DIRECT-window write invalidated an I-cache line";
        if ($test$plusargs("expect_no_alloc_code") && no_alloc_code_fills < 2)
            return $sformatf("%0d NO_ALLOC code fills (expected at least 2)", no_alloc_code_fills);
        if ($test$plusargs("expect_xdma") && !xdma_done)
            return "the external master write never happened";
        if (count_rd_en && expect_rd_count >= 0 && rd_count_seen != expect_rd_count)
            return $sformatf("%0d bus reads of %08x (expected %0d)",
                             rd_count_seen, count_rd_addr, expect_rd_count);
        return "";
    endfunction

    always @(posedge clk) begin
        ready_q      <= !rd_busy;
        if (!reset_n) begin
            bank_flush     <= 1'b0;
            bank_ok        <= 1'b0;
            bank_done_seen <= 1'b0;
        end else if (bank_req && !bank_ok && !bank_flush) begin
            if (dout[0] != bank_sel)
                for (int i = 0; i < BANK_LEN; i++) begin
                    mem[BANK_BASE + i] <= bank_shadow[i];
                    bank_shadow[i]     <= mem[BANK_BASE + i];
                end
            bank_sel       <= dout[0];
            bank_flush     <= 1'b1;
            bank_done_seen <= 1'b0;
        end else if (bank_flush) begin
            if (bank_flush_done) bank_done_seen <= 1'b1;
            if (bank_done_seen) begin
                bank_flush <= 1'b0;
                bank_ok    <= 1'b1;
            end
        end else if (bank_ok && valid && ready && cpu_ce) begin
            bank_ok <= 1'b0;
        end
        resp_valid <= 1'b0;
        line_resp_valid <= 1'b0;

        if (xdma_en && reset_n && !xdma_done) begin
            if (!xdma_armed && valid && ready && !rd_busy && cpu_ce && !write && !io && !inta &&
                ({addr, 2'b00} == {xdma_trig[31:2], 2'b00})) begin
                xdma_seen <= xdma_seen + 1;
                if (xdma_seen + 1 == xdma_trig_n) begin
                    xdma_armed     <= 1'b1;
                    xdma_arm_cycle <= cycle;
                end
            end
            if (xdma_armed && !rd_busy && (cycle - xdma_arm_cycle) > xdma_delay) begin
                if (xdma_be_arg[0]) mem[(xdma_addr+0) & (MEM_SIZE-1)] <= xdma_data[7:0];
                if (xdma_be_arg[1]) mem[(xdma_addr+1) & (MEM_SIZE-1)] <= xdma_data[15:8];
                if (xdma_be_arg[2]) mem[(xdma_addr+2) & (MEM_SIZE-1)] <= xdma_data[23:16];
                if (xdma_be_arg[3]) mem[(xdma_addr+3) & (MEM_SIZE-1)] <= xdma_data[31:24];
                xdma_done <= 1'b1;
                $display("XDMA write @%08x be=%x data=%08x cycle=%0d (armed %0d)",
                         xdma_addr, xdma_be_arg[3:0], xdma_data, cycle, xdma_arm_cycle);
            end
        end
        dev_snoop  <= 1'b0;
        dev_status <= dev_written;
        if (dev_busy && (dev_wait != 16'd0))
            dev_wait <= dev_wait - 16'd1;
        if (dev_write_now) begin
            logic [31:0] wa;
            wa = dev_pre ? dev_addr + 32'h400 : dev_addr;
            for (int i = 0; i < 4; i++)
                mem[(wa + i) & (MEM_SIZE-1)] <= dev_data[i*8 +: 8];
            dev_snoop_addr <= wa;
            dev_snoop      <= 1'b1;
            dev_pre        <= 1'b0;
            if (!dev_pre) begin
                dev_busy    <= 1'b0;
                dev_written <= 1'b1;
            end
        end
        if (count_rd_en && reset_n && valid && ready && !rd_busy && cpu_ce && !write && !io &&
            !inta && ({addr, 2'b00} == {count_rd_addr[31:2], 2'b00}))
            rd_count_seen <= rd_count_seen + 1;

        if (intr_pulse_wait > 0) begin
            intr_pulse_wait <= intr_pulse_wait - 1;
            if (intr_pulse_wait == 1) begin
                intr            <= 1'b1;
                intr_drop_count <= intr_pulse_width;
            end
        end
        if (intr_drop_count > 0) begin
            intr_drop_count <= intr_drop_count - 1;
            if (intr_drop_count == 1) intr <= 1'b0;
        end
        if (intr_regap_count > 0) begin
            intr_regap_count <= intr_regap_count - 1;
            if (intr_regap_count == 1) intr <= 1'b1;
        end

        if (resp_backpressure) begin
            // A response is waiting for the CPU's next enabled edge: present
            // nothing new until it is consumed (cpu_pulse_hold's contract).
        end else if (line_wait_count != 0) begin
            if (line_wait_count == 1) begin
                line_din        <= mem_line(line_byte_addr);
                line_resp_valid <= 1'b1;
            end
            line_wait_count <= line_wait_count - 1;
        end else if (inta_resp_pending) begin
            resp_valid        <= 1'b1;
            din               <= inta_resp_data;
            inta_resp_pending <= 1'b0;
        end else if (rd_wait_count != 0) begin
            rd_wait_count <= rd_wait_count - 1;
        end else if (rd_remaining != 8'd0) begin
            logic [31:0] ba;
            ba = rd_line
                ? {rd_byte_addr[31:4], rd_byte_addr[3:2] + rd_index[1:0], 2'b00}
                : rd_byte_addr + {22'd0, rd_index, 2'b00};
            if (ba >= MEM_SIZE) ba = ba & (MEM_SIZE - 1);
            resp_valid    <= 1'b1;
            rd_wait_count <= mem_beat_gap;
            if (rd_io_pending) begin
                din <= io_read_data(rd_byte_addr[15:0]);
            end else if (!rd_line && (rd_index == 8'd0)) begin
                din <= mem_rd_word(rd_byte_addr);
            end else begin
                din <= {mem[ba+3], mem[ba+2], mem[ba+1], mem[ba+0]};
            end
            rd_index     <= rd_index + 8'd1;
            rd_remaining <= rd_remaining - 8'd1;
        end

        if (valid && ready && !rd_busy && cpu_ce) begin
            if (inta) begin
                ready_q             <= 1'b0;
                inta_resp_pending <= 1'b1;
                if (!inta_first) begin
                    inta_first     <= 1'b1;
                    inta_resp_data <= 32'd0;
                end else begin
                    inta_first     <= 1'b0;
                    inta_resp_data <= {24'd0, intr_vector};
                    if (intr_rerequest > 0) begin
                        intr_rerequest <= intr_rerequest - 1;
                        if (intr_regap > 0) begin
                            intr             <= 1'b0;
                            intr_regap_count <= intr_regap;
                        end
                    end else if (intr_drop_delay > 0)
                        intr_drop_count <= intr_drop_delay;
                    else
                        intr           <= 1'b0;
                end
            end else if (line_fill_on && line_read && !write && !io) begin
                // One 16-byte beat; the narrow beats are not started, so the
                // CPU must complete the fill from line_din alone.
                ready_q <= 1'b0;
                if (zw_line) begin
                    // The line went out in the accept cycle.
                end else if (rd_fast) begin
                    line_din        <= mem_line({addr, 2'b00});
                    line_resp_valid <= 1'b1;
                end else begin
                    line_byte_addr  <= {addr, 2'b00};
                    line_wait_count <= mem_latency;
                end
            end else if (!write) begin
                logic [7:0] bl;
                bl = io ? 8'd1 : ((burstcount == 8'd0) ? 8'd1 : burstcount);
                rd_byte_addr  <= {addr, 2'b00};
                rd_line       <= !io && (bl == 8'd4);
                rd_index      <= rd_fast ? 8'd1 : 8'd0;
                rd_wait_count <= rd_fast ? mem_beat_gap : (mem_latency - 1);
                rd_io_pending <= io;
                if (zw_fire) begin
                    // Beat 0 went out in the accept cycle (zw_data).
                end else if (!io && rd_fast) begin
                    resp_valid <= 1'b1;
                    din        <= mem_rd_word({addr, 2'b00});
                end else if (io && rd_fast) begin
                    resp_valid <= 1'b1;
                    din        <= io_read_data({addr[15:2], 2'b00});
                end
                rd_remaining <= (rd_fast && bl > 8'd1) ? (bl - 8'd1) : (zw_fire ? 8'd0 : bl);
                if (dev_armed && !io && ({addr, 2'b00} == DEV_RD)) begin
                    dev_armed <= 1'b0;
                    dev_pre   <= dev_pre_en;
                    dev_wait  <= dev_delay;
                    dev_busy  <= 1'b1;
                end
                ready_q        <= (rd_fast && bl <= 8'd1);
            end else begin
                ready_q <= (!io && wr_latency > 0) ? 1'b0 : 1'b1;
                if (!io && wr_latency > 0)
                    rd_wait_count <= wr_latency;
                if (io) begin
                    logic [15:0] port;
                    port = {addr[15:2], 2'b00};
                    if (port == 16'h00F0) tb_a20 <= 1'b0;
                    if (port == 16'h00F4) tb_a20 <= 1'b1;
                    if (port == 16'h00E0 && dout[7:0] == 8'h01 && missing_condition() != "") begin
                        test_status <= 8'hFF;
                        $display("");
                        $display("========================================");
                        $display("  TEST FAILED!");
                        $display("  %s", missing_condition());
                        $display("========================================");
                        test_done <= 1'b1;
                    end else if (port == 16'h00E0) begin
                        test_status <= dout[7:0];
                        if (dout[7:0] == 8'h01) begin
                            if ($test$plusargs("expect_store_post") ||
                                $test$plusargs("expect_store_post_unpaged"))
                                $display("  Posted stores: %0d (%0d unpaged)",
                                         posted_stores, posted_stores_unpaged);
                            begin
                                string dump_file;
                                int unsigned dump_lo, dump_hi;
                                int fd;
                                if ($value$plusargs("dump_mem=%s", dump_file) &&
                                    $value$plusargs("dump_lo=%h", dump_lo) &&
                                    $value$plusargs("dump_hi=%h", dump_hi)) begin
                                    fd = $fopen(dump_file, "w");
                                    for (int unsigned a = dump_lo; a < dump_hi && a < MEM_SIZE; a++)
                                        $fwrite(fd, "%02x\n", mem[a]);
                                    $fclose(fd);
                                end
                            end
                            if ($test$plusargs("check_pf_irq_entry") &&
                                !(pf_irq_requested && pf_irq_entered && pf_irq_handler_issued))
                                $fatal(1, "#PF -> IRQ: the run did not reach the #PF handler entry boundary");
                            $display("");
                            $display("========================================");
                            $display("  TEST PASSED!");
                            $display("  Total cycles: %0d", cycle);
                            $display("  Total instructions: %0d", instruction_count);
                            // +arch_digest: a hash of final memory, for
                            // test_throttle_invariance.py (the status write is
                            // I/O, so posted stores have drained).
                            if ($test$plusargs("arch_digest")) begin
                                longint unsigned digest;
                                digest = 64'hcbf29ce484222325;
                                for (int unsigned a = 0; a < MEM_SIZE; a++)
                                    digest = (digest ^ {56'd0, mem[a]}) * 64'h00000100000001b3;
                                $display("ARCH_DIGEST memhash=%016x", digest);
                            end
                            $display("========================================");
                            test_done <= 1'b1;
                        end else if (dout[7:0] == 8'hFF) begin
                            $display("");
                            $display("========================================");
                            $display("  TEST FAILED!");
                            $display("  Failure data: 0x%08X", test_data);
                            $display("  Bench uops: 0x%08X", bench_uops);
                            $display("  Total cycles: %0d", cycle);
                            $display("  CS:EIP: %04X:%08X", dut.CS, dut.EIP);
                            $display("========================================");
                            test_done <= 1'b1;
                        end
                    end else if (port == 16'h00E4) begin
                        test_data <= dout;
                        if ($test$plusargs("trace_io"))
                            $display("TEST DATA: 0x%08X", dout);
                    end else if (port == 16'h00C4) begin
                        dma_poke_addr <= dout;
                    end else if (port == 16'h00C8) begin
                        if (dma_poke_addr + 4 <= MEM_SIZE) begin
                            if (be[0]) mem[dma_poke_addr+0] <= dout[7:0];
                            if (be[1]) mem[dma_poke_addr+1] <= dout[15:8];
                            if (be[2]) mem[dma_poke_addr+2] <= dout[23:16];
                            if (be[3]) mem[dma_poke_addr+3] <= dout[31:24];
                        end
                    end else if (port == 16'h00CC) begin
                        dev_addr    <= dma_poke_addr;
                        dev_data    <= dout;
                        dev_wait    <= dev_delay;
                        dev_busy    <= 1'b1;
                        dev_written <= 1'b0;
                        dev_status  <= 1'b0;
                    end else if (port == 16'h00D4) begin
                        dev_addr    <= dma_poke_addr;
                        dev_data    <= dout;
                        dev_armed   <= 1'b1;
                        dev_written <= 1'b0;
                        dev_status  <= 1'b0;
                    end else if (port == 16'h00D8) begin
                        dev_delay  <= dout[15:0];
                        dev_pre_en <= dout[16];
                    end else if (port == 16'h00D0) begin
                        if ($test$plusargs("trace_io"))
                            $display("SIGNAL: INTR pulse delay=%0d width=%0d",
                                     dout[31:16], dout[15:0]);
                        if (dout[31:16] == 16'd0) begin
                            intr            <= 1'b1;
                            intr_drop_count <= (dout[15:0] == 16'd0) ? 1 : 32'(dout[15:0]);
                        end else begin
                            intr_pulse_wait <= 32'(dout[31:16]);
                        end
                        intr_pulse_width <= (dout[15:0] == 16'd0) ? 1 : 32'(dout[15:0]);
                    end else if (port == 16'h00DC) begin
                        bench_uops <= dout;
                    end else if (port == 16'h00E8) begin
                        if ($test$plusargs("trace_io") && dout[7:0] >= 8'h01 && dout[7:0] <= 8'h03)
                            $display("SIGNAL: %s requested (mode=%0d, cyc=%0d, instr=%0d)",
                                     (dout[7:0] == 8'h02) ? "NMI" : "INTR", dout[7:0],
                                     signal_delay_cycles, signal_delay_instr);
                        if ($test$plusargs("trace_io") && dout[7:0] == 8'h04)
                            $display("SIGNAL: INTR armed for hardwired load boundary");
                        if (dout[7:0] == 8'h01 || dout[7:0] == 8'h03) begin
                            intr_request <= 1'b1;
                            if (signal_delay_instr > 0) intr_instr_remaining <= signal_delay_instr;
                            else                        intr_delay           <= signal_delay_cycles;
                        end else if (dout[7:0] == 8'h04) begin
                            intr_hardwired_load_arm <= 1'b1;
                        end else if (dout[7:0] == 8'h02) begin
                            nmi_request <= 1'b1;
                            if (signal_delay_instr > 0) nmi_instr_remaining <= signal_delay_instr;
                            else                        intr_delay          <= signal_delay_cycles;
                        end
                    end else if (port == 16'h00EC) begin
                        signal_delay_cycles <= dout[15:0];
                    end else if (port == 16'h00F0) begin
                        signal_delay_instr <= dout[15:0];
                    end else if (port == 16'h00F4) begin
                        intr_vector <= dout[7:0];
                    end else if (port == 16'h00F8) begin
                        nmi_pulse_cycles <= (dout[15:0] == 16'd0) ? 1 : {16'd0, dout[15:0]};
                    end
                end else begin
                    logic [31:0] ba;
                    ba = {addr, 2'b00};
                    if (ba[21]) a20_bit21_writes <= a20_bit21_writes + 1;
                    if (ba[20] && !tb_a20)
                        a20_masked_bit20_writes <= a20_masked_bit20_writes + 1;
                    if (ba < MEM_SIZE) begin
                        if (be[0]) mem[ba+0] <= dout[7:0];
                        if (be[1]) mem[ba+1] <= dout[15:8];
                        if (be[2]) mem[ba+2] <= dout[23:16];
                        if (be[3]) mem[ba+3] <= dout[31:24];
                    end
                end
            end
        end
    end

    string memfile, raw_memfile;
    integer raw_mem_fd, raw_mem_bytes;
    int eip_arg, cr0_arg, cr2_arg, cr3_arg, code_phys_base, start_protected, d_init;
    bit snapshot_mode, stop_eip_valid;
    int unsigned stop_eip, stop_cs, stop_occurrence, stop_match_count;
    int checksum_count;
    int unsigned checksum_start [0:3], checksum_bytes [0:3];
    int cs_base, cs_limit, cs_flags, ds_base, ds_limit, ds_flags;
    int ss_base, ss_limit, ss_flags, es_base, es_limit, es_flags;
    int fs_base, fs_limit, fs_flags, gs_base, gs_limit, gs_flags;
    int init_cs, init_ds, init_ss, init_es, init_fs, init_gs;
    int unsigned init_eax, init_ebx, init_ecx, init_edx, init_esi, init_edi, init_ebp, init_esp, init_eflags;
    int unsigned init_ldtr, init_tr, init_gdt_base, init_gdt_limit, init_idt_base, init_idt_limit;
    int unsigned ldt_base, ldt_limit, ldt_flags, tr_base, tr_limit, tr_flags;

    localparam DEFAULT_DATA_FLAGS = 16'h21E0;
    localparam DEFAULT_CODE_FLAGS = 16'hA1E0;
    localparam RM_DATA_FLAGS      = 16'h2900;
    localparam RM_CODE_FLAGS      = 16'hA900;

    function automatic z486_seg_t mk_seg(
        input logic [15:0] sel, input logic [31:0] base,
        input logic [19:0] lim, input logic [15:0] flg
    );
        z486_seg_t s;
        s.sel = sel; s.base = base; s.limit_raw = lim; s.flags = flg;
        return s;
    endfunction

    initial begin
        if ($value$plusargs("raw_mem=%s", raw_memfile)) begin
            raw_mem_fd = $fopen(raw_memfile, "rb");
            if (!raw_mem_fd) begin $display("[TB] ERROR: Could not open raw memory %s", raw_memfile); $finish; end
            raw_mem_bytes = $fread(mem, raw_mem_fd);
            $fclose(raw_mem_fd);
            $display("[TB] Loaded %0d raw memory bytes from %s", raw_mem_bytes, raw_memfile);
        end else if ($value$plusargs("mem=%s", memfile)) begin
            for (int i = 0; i < MEM_SIZE; i++) mem[i] = 8'h00;
            $readmemh(memfile, mem);
            $display("[TB] Loaded memory from %s", memfile);
        end else begin
            $display("[TB] ERROR: No memory file specified");
            $finish;
        end

        snapshot_mode = $test$plusargs("snapshot");
        void'($value$plusargs("cycles=%d", max_cycles));
        void'($value$plusargs("mem_beat_gap=%d", mem_beat_gap));
        void'($value$plusargs("mem_latency=%d", mem_latency));
        void'($value$plusargs("wr_latency=%d", wr_latency));
        if ($test$plusargs("continue_on_hlt")) stop_on_hlt = 1'b0;

        if (!$value$plusargs("eip=%d", eip_arg)) eip_arg = 0;
        if (!$value$plusargs("cr0=%d", cr0_arg)) cr0_arg = 32'h80000001;
        if (!$value$plusargs("cr2=%d", cr2_arg)) cr2_arg = 0;
        if (!$value$plusargs("cr3=%d", cr3_arg)) cr3_arg = 0;
        if (!$value$plusargs("code_phys_base=%d", code_phys_base)) code_phys_base = 32'h00010000;
        if (!$value$plusargs("start_protected=%d", start_protected)) start_protected = 1;

        if (!$value$plusargs("cs_base=%d", cs_base)) cs_base = start_protected ? 32'h10000000 : code_phys_base;
        if (!$value$plusargs("cs_limit=%d", cs_limit)) cs_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("cs_flags=%d", cs_flags)) cs_flags = start_protected ? DEFAULT_CODE_FLAGS : RM_CODE_FLAGS;
        if (!$value$plusargs("ds_base=%d", ds_base)) ds_base = start_protected ? 32'h20000000 : 32'h0;
        if (!$value$plusargs("ds_limit=%d", ds_limit)) ds_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("ds_flags=%d", ds_flags)) ds_flags = start_protected ? DEFAULT_DATA_FLAGS : RM_DATA_FLAGS;
        if (!$value$plusargs("ss_base=%d", ss_base)) ss_base = start_protected ? 32'h30000000 : 32'h0;
        if (!$value$plusargs("ss_limit=%d", ss_limit)) ss_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("ss_flags=%d", ss_flags)) ss_flags = start_protected ? DEFAULT_DATA_FLAGS : RM_DATA_FLAGS;
        if (!$value$plusargs("es_base=%d", es_base)) es_base = 0;
        if (!$value$plusargs("es_limit=%d", es_limit)) es_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("es_flags=%d", es_flags)) es_flags = start_protected ? DEFAULT_DATA_FLAGS : RM_DATA_FLAGS;
        if (!$value$plusargs("fs_base=%d", fs_base)) fs_base = 0;
        if (!$value$plusargs("fs_limit=%d", fs_limit)) fs_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("fs_flags=%d", fs_flags)) fs_flags = start_protected ? DEFAULT_DATA_FLAGS : RM_DATA_FLAGS;
        if (!$value$plusargs("gs_base=%d", gs_base)) gs_base = 0;
        if (!$value$plusargs("gs_limit=%d", gs_limit)) gs_limit = start_protected ? 20'hFFFFF : 20'h0FFFF;
        if (!$value$plusargs("gs_flags=%d", gs_flags)) gs_flags = start_protected ? DEFAULT_DATA_FLAGS : RM_DATA_FLAGS;

        if (!$value$plusargs("init_cs=%d", init_cs)) init_cs = start_protected ? 16'h0008 : ((code_phys_base >> 4) & 16'hFFFF);
        if (!$value$plusargs("init_ds=%d", init_ds)) init_ds = start_protected ? 16'h0010 : 16'h0000;
        if (!$value$plusargs("init_ss=%d", init_ss)) init_ss = start_protected ? 16'h0018 : 16'h0000;
        if (!$value$plusargs("init_es=%d", init_es)) init_es = start_protected ? 16'h0020 : 16'h0000;
        if (!$value$plusargs("init_fs=%d", init_fs)) init_fs = start_protected ? 16'h0028 : 16'h0000;
        if (!$value$plusargs("init_gs=%d", init_gs)) init_gs = start_protected ? 16'h0030 : 16'h0000;
        if (!$value$plusargs("d_init=%d", d_init))   d_init  = start_protected ? 1 : 0;

        init_eax = 0; init_ebx = 0; init_ecx = 0; init_edx = 0;
        init_esi = 0; init_edi = 0; init_ebp = 0; init_esp = 32'h0000ff00;
        init_eflags = 32'h00000002;
        void'($value$plusargs("init_eax=%h", init_eax));
        void'($value$plusargs("init_ebx=%h", init_ebx));
        void'($value$plusargs("init_ecx=%h", init_ecx));
        void'($value$plusargs("init_edx=%h", init_edx));
        void'($value$plusargs("init_esi=%h", init_esi));
        void'($value$plusargs("init_edi=%h", init_edi));
        void'($value$plusargs("init_ebp=%h", init_ebp));
        void'($value$plusargs("init_esp=%h", init_esp));
        void'($value$plusargs("init_eflags=%h", init_eflags));

        init_ldtr = 0; init_tr = 0;
        init_gdt_base = 0; init_gdt_limit = 20'h003ff;
        init_idt_base = 0; init_idt_limit = 20'h003ff;
        ldt_base = 0; ldt_limit = 0; ldt_flags = 0;
        tr_base = 0; tr_limit = 0; tr_flags = 0;
        void'($value$plusargs("init_ldtr=%h", init_ldtr));
        void'($value$plusargs("init_tr=%h", init_tr));
        void'($value$plusargs("gdt_base=%h", init_gdt_base));
        void'($value$plusargs("gdt_limit=%h", init_gdt_limit));
        void'($value$plusargs("idt_base=%h", init_idt_base));
        void'($value$plusargs("idt_limit=%h", init_idt_limit));
        void'($value$plusargs("ldt_base=%h", ldt_base));
        void'($value$plusargs("ldt_limit=%h", ldt_limit));
        void'($value$plusargs("ldt_flags=%h", ldt_flags));
        void'($value$plusargs("tr_base=%h", tr_base));
        void'($value$plusargs("tr_limit=%h", tr_limit));
        void'($value$plusargs("tr_flags=%h", tr_flags));

        stop_eip_valid = $value$plusargs("stop_eip=%h", stop_eip);
        if (!$value$plusargs("stop_cs=%h", stop_cs)) stop_cs = init_cs;
        if (!$value$plusargs("stop_occurrence=%d", stop_occurrence)) stop_occurrence = 1;
        if (stop_occurrence < 1) stop_occurrence = 1;
        stop_match_count = 0;

        if (!$value$plusargs("checksum_count=%d", checksum_count)) begin
            checksum_count = 1;
            if (!$value$plusargs("checksum_start=%h", checksum_start[0])) checksum_start[0] = 0;
            if (!$value$plusargs("checksum_bytes=%h", checksum_bytes[0])) checksum_bytes[0] = 0;
        end else begin
            for (int i = 0; i < 4; i++) begin checksum_start[i] = 0; checksum_bytes[i] = 0; end
            void'($value$plusargs("checksum0_start=%h", checksum_start[0]));
            void'($value$plusargs("checksum0_bytes=%h", checksum_bytes[0]));
            void'($value$plusargs("checksum1_start=%h", checksum_start[1]));
            void'($value$plusargs("checksum1_bytes=%h", checksum_bytes[1]));
            void'($value$plusargs("checksum2_start=%h", checksum_start[2]));
            void'($value$plusargs("checksum2_bytes=%h", checksum_bytes[2]));
            void'($value$plusargs("checksum3_start=%h", checksum_start[3]));
            void'($value$plusargs("checksum3_bytes=%h", checksum_bytes[3]));
        end

        x87_control_arg = 16'h037f; x87_status_arg = 0; x87_tag_arg = 16'hffff; x87_top_arg = 0;
        for (int i = 0; i < 8; i++) x87_fpr_arg[i] = 0;
        void'($value$plusargs("x87_control=%h", x87_control_arg));
        void'($value$plusargs("x87_status=%h", x87_status_arg));
        void'($value$plusargs("x87_tag=%h", x87_tag_arg));
        void'($value$plusargs("x87_top=%h", x87_top_arg));
        void'($value$plusargs("x87_fpr0=%h", x87_fpr_arg[0]));
        void'($value$plusargs("x87_fpr1=%h", x87_fpr_arg[1]));
        void'($value$plusargs("x87_fpr2=%h", x87_fpr_arg[2]));
        void'($value$plusargs("x87_fpr3=%h", x87_fpr_arg[3]));
        void'($value$plusargs("x87_fpr4=%h", x87_fpr_arg[4]));
        void'($value$plusargs("x87_fpr5=%h", x87_fpr_arg[5]));
        void'($value$plusargs("x87_fpr6=%h", x87_fpr_arg[6]));
        void'($value$plusargs("x87_fpr7=%h", x87_fpr_arg[7]));

        #20; reset_n = 0; #50; reset_n = 1; #1;

        begin
            logic [15:0] cs_f_eff;
            cs_f_eff = cs_flags[15:0];
            cs_f_eff[7] = d_init[0];
            dut.segs[ZSEG_CS]   = mk_seg(init_cs[15:0], cs_base, cs_limit[19:0], cs_f_eff);
            dut.segs[ZSEG_DS]   = mk_seg(init_ds[15:0], ds_base, ds_limit[19:0], ds_flags[15:0]);
            dut.segs[ZSEG_SS]   = mk_seg(init_ss[15:0], ss_base, ss_limit[19:0], ss_flags[15:0]);
            dut.segs[ZSEG_ES]   = mk_seg(init_es[15:0], es_base, es_limit[19:0], es_flags[15:0]);
            dut.segs[ZSEG_FS]   = mk_seg(init_fs[15:0], fs_base, fs_limit[19:0], fs_flags[15:0]);
            dut.segs[ZSEG_GS]   = mk_seg(init_gs[15:0], gs_base, gs_limit[19:0], gs_flags[15:0]);
            dut.segs[ZSEG_TR]   = mk_seg(init_tr[15:0], tr_base, tr_limit[19:0], tr_flags[15:0]);
            dut.segs[ZSEG_LDTR] = mk_seg(init_ldtr[15:0], ldt_base, ldt_limit[19:0], ldt_flags[15:0]);
            dut.gdtr_base       = init_gdt_base;
            dut.gdtr_limit      = init_gdt_limit[15:0];
            dut.idtr_base       = init_idt_base;
            dut.idtr_limit      = init_idt_limit[15:0];
            dut.cpl             = (cr0_arg[0] && init_eflags[17]) ? 2'd3 : (cr0_arg[0] ? init_cs[1:0] : 2'd0);
            dut.EIP             = eip_arg;
            dut.prefetch_inst.pf_eip = eip_arg;
            dut.prefetch_inst.d1_eip = eip_arg;
            dut.prefetch_inst.rd_ptr = {1'b0, dut.segs[ZSEG_CS].base[3:0] + eip_arg[3:0]};
            dut.prefetch_inst.wr_ptr = {1'b0, dut.segs[ZSEG_CS].base[3:0] + eip_arg[3:0]};
            dut.gpr[0] = init_eax; dut.gpr[1] = init_ecx; dut.gpr[2] = init_edx; dut.gpr[3] = init_ebx;
            dut.gpr[4] = init_esp; dut.gpr[5] = init_ebp; dut.gpr[6] = init_esi; dut.gpr[7] = init_edi;
            dut.EFLAGS = (init_eflags & ~32'h0000_8028) | 32'h0000_0002;
            dut.CR0    = cr0_arg | 32'h0000_0010;
            dut.CR2    = cr2_arg;
            dut.CR3    = cr3_arg;
        end
        if (snapshot_mode) -> load_snapshot_x87_state;

    end

    // Real time, in clk cycles (what the guest reads back on port 0xFC).
    always @(posedge clk) if (reset_n) cycle <= cycle + 1;

    // Main test loop, in CPU time: interrupt and NMI placement counts the
    // CPU's own clock edges, so a cycle-placed interrupt keeps its place in
    // the instruction stream at every throttle setting.
    always @(posedge cclk) begin
        if (reset_n) begin

            if (triple_fault_reset && $test$plusargs("expect_triple_fault")) begin
                $display("  TEST PASSED! Triple-fault reset requested.");
                $display("  Total cycles: %0d", cycle);
                #50; $finish;
            end

            if (dut.i_issue) instruction_count <= instruction_count + 1;

            if ($test$plusargs("check_pf_irq_entry")) begin
                if (hw_exc_v && (hw_exc_vec == 8'd14) && !pf_irq_requested) begin
                    intr             <= 1'b1;
                    pf_irq_requested <= 1'b1;
                end
                if (hw_event_v && (hw_event_vec == intr_vector) && pf_irq_requested && !pf_irq_entered) begin
                    if (pf_irq_handler_issued)
                        $fatal(1, "#PF -> IRQ: the #PF handler issued before the IRQ was taken");
                    pf_irq_entered <= 1'b1;
                end
                if (hw_issue_v && (hw_issue_cs == 16'h0008) && (hw_issue_eip == pf_irq_entry_eip) &&
                    pf_irq_requested) begin
                    if (!pf_irq_entered && !(hw_event_v && (hw_event_vec == intr_vector)))
                        $fatal(1, "#PF -> IRQ: the #PF handler issued before the IRQ was taken");
                    pf_irq_handler_issued <= 1'b1;
                end
            end
            if (dut.ret_fire) uop_count <= uop_count + 1;

            if (stop_eip_valid && dut.i_issue && (dut.CS == stop_cs[15:0]) && (dut.macro_eip == stop_eip)) begin
                if ((stop_match_count + 1) < stop_occurrence) begin
                    stop_match_count <= stop_match_count + 1;
                end else begin
                    longint unsigned checksum [0:3];
                    logic [7:0] pend [int unsigned];
                    begin
                        int unsigned depth, k, slot;
                        depth = $size(dut.memory_inst.cache_unit_inst.dcache_inst.storeq_valid);
                        // Oldest -> newest pending stores not yet committed to mem[]:
                        // 1. In-flight external bus write (completing on this edge or waiting for ready)
                        if (valid && write && !io)
                            for (int b = 0; b < 4; b++)
                                if (be[b])
                                    pend[{addr, 2'b00} + b] = dout[8*b +: 8];
                        // 2. Store buffer entries in FIFO program order (tail .. head-1)
                        for (k = 0; k < depth; k++) begin
                            slot = (dut.memory_inst.cache_unit_inst.dcache_inst.storeq_tail + k) % depth;
                            if (dut.memory_inst.cache_unit_inst.dcache_inst.storeq_valid[slot])
                                for (int b = 0; b < 4; b++)
                                    if (dut.memory_inst.cache_unit_inst.dcache_inst.storeq_be[slot][b])
                                        pend[{dut.memory_inst.cache_unit_inst.dcache_inst.storeq_addr[slot], 2'b00} + b] =
                                            dut.memory_inst.cache_unit_inst.dcache_inst.storeq_data[slot][8*b +: 8];
                        end
                        // 3. W-stage store (accepted on previous clock, enqueuing on this edge)
                        if (dut.memory_inst.cache_unit_inst.dcache_inst.w_valid_r &&
                            !dut.memory_inst.cache_unit_inst.dcache_inst.w_protect_r)
                            for (int b = 0; b < 4; b++)
                                if (dut.memory_inst.cache_unit_inst.dcache_inst.w_be_r[b])
                                    pend[{dut.memory_inst.cache_unit_inst.dcache_inst.w_addr_r[31:2], 2'b00} + b] =
                                        dut.memory_inst.cache_unit_inst.dcache_inst.w_data_r[8*b +: 8];
                    end
                    for (int r = 0; r < checksum_count; r++) begin
                        checksum[r] = 64'hcbf29ce484222325;
                        for (int i = 0; i < checksum_bytes[r]; i++) begin
                            if ((checksum_start[r] + i) < MEM_SIZE) begin
                                int unsigned a;
                                logic [7:0] vb;
                                a  = checksum_start[r] + i;
                                vb = pend.exists(a) ? pend[a] : mem[a];
                                checksum[r] = (checksum[r] ^ vb) * 64'h00000100000001b3;
                            end
                        end
                    end
                    $display("");
                    $display("========================================");
                    $display("  SNAPSHOT COMPLETE");
                    $display("  Stop occurrence: %0d", stop_occurrence);
                    $display("  Total cycles: %0d", cycle);
                    $display("  Total instructions: %0d", instruction_count);
                    $display("  CPI: %f", instruction_count ? real'(cycle) / real'(instruction_count) : 0.0);
                    for (int r = 0; r < checksum_count; r++)
                        $display("  FNV64[%08x+%08x]: %016x", checksum_start[r], checksum_bytes[r], checksum[r]);
                    $display("  CS:EIP: %04X:%08X", dut.CS, dut.macro_eip);
                    dump_prof();
                    $display("========================================");
                    #50; $finish;
                end
            end

            if ($test$plusargs("prof")) begin
                prof_state[dut.ex_state] <= prof_state[dut.ex_state] + 1;
                if (dut.ex_state == 0) begin
                    if (dut.ex_flush_v_r) prof_idle_flush <= prof_idle_flush + 1;
                    else if (!dut.iq_valid) prof_idle_no_iq <= prof_idle_no_iq + 1;
                end
                if (dut.ret_fire && dut.ex_uop.uop_end) begin
                    if (dut.ex_can_chain_d2 && dut.iq_valid) prof_chain_ok <= prof_chain_ok + 1;
                    else if (dut.ret_need_fl) prof_nochain_fl <= prof_nochain_fl + 1;
                    else if (!dut.iq_valid) prof_nochain_no_iq <= prof_nochain_no_iq + 1;
                    else if (dut.iq_agi_hazard) prof_nochain_agi <= prof_nochain_agi + 1;
                    else begin
                        prof_nochain_other <= prof_nochain_other + 1;
                        if (!dut.chain_ret_fire) prof_nochain_noret <= prof_nochain_noret + 1;
                        else if (dut.smc_chain_guard || dut.smc_pending_r) prof_nochain_smc <= prof_nochain_smc + 1;
                        else if (dut.cur_blocks_chain || (dut.ex_pred_taken && !dut.br_rel_pred_hit)) prof_nochain_br <= prof_nochain_br + 1;
                    end
                end
                if (dut.ex_state == 2) begin
                    if (dut.x87_need_pre && !dut.x87_pre_ready) prof_run_x87_hold <= prof_run_x87_hold + 1;
                    else if (dut.ex_replay_vipt) prof_run_replay <= prof_run_replay + 1;
                end
                if (dut.ex_state == 5) begin
                    if (dut.cur_is_pure_load) prof_core_pure_ld <= prof_core_pure_ld + 1;
                    else if (dut.ex_uop.op == OP_RET_NEAR) prof_core_ret <= prof_core_ret + 1;
                    else if (dut.cur_is_x87_op) prof_core_x87 <= prof_core_x87 + 1;
                    else prof_core_alu <= prof_core_alu + 1;
                end
                if (dut.ex_state == 10) begin
                    if (dut.ex_uop.op == OP_MUL || dut.ex_uop.op == OP_IMUL) prof_side_mul <= prof_side_mul + 1;
                    else if (dut.ex_uop.op == OP_DIV || dut.ex_uop.op == OP_IDIV) prof_side_div <= prof_side_div + 1;
                    else if (dut.ex_uop.op == OP_SHLD || dut.ex_uop.op == OP_SHRD) prof_side_shxd <= prof_side_shxd + 1;
                    else prof_side_sh <= prof_side_sh + 1;
                end
                if (dut.ex_state == 11) begin
                    prof_x87_xs[dut.x87.xstate] <= prof_x87_xs[dut.x87.xstate] + 1;
                end
                if (dut.x87_fast_reg_fire) prof_x87_fast_reg <= prof_x87_fast_reg + 1;
                if (dut.x87_fast_m32_fire) prof_x87_fast_m32 <= prof_x87_fast_m32 + 1;
                if (dut.x87_start_r)       prof_x87_slow     <= prof_x87_slow + 1;
                if (dut.ex_in_msrom && dut.ex_state != 0) begin
                    prof_msrom_cyc <= prof_msrom_cyc + 1;
                    prof_msrom_opc_cyc[{dut.ex_mar.pfx_0f, dut.ex_mar.opcode}] <= prof_msrom_opc_cyc[{dut.ex_mar.pfx_0f, dut.ex_mar.opcode}] + 1;
                end
                if (dut.i_issue && dut.iq_is_msrom) begin
                    prof_msrom_opc_cnt[{dut.iq_mar.pfx_0f, dut.iq_mar.opcode}] <= prof_msrom_opc_cnt[{dut.iq_mar.pfx_0f, dut.iq_mar.opcode}] + 1;
                end
                if (dut.ex_vipt_load_req) begin
                    if (dut.ex_vipt_hit) prof_vipt_ld_hit <= prof_vipt_ld_hit + 1;
                    else prof_vipt_ld_miss <= prof_vipt_ld_miss + 1;
                end
                if (dut.e_pre_st_req_w) begin
                    if (dut.e_pre_st_hit_w) prof_vipt_st_hit <= prof_vipt_st_hit + 1;
                    else prof_vipt_st_miss <= prof_vipt_st_miss + 1;
                end
                if (dut.mmu_inst.ic_fast_done) prof_ic_fast <= prof_ic_fast + 1;
                if (dut.mmu_inst.pf_ic_done_r) prof_ic_slow <= prof_ic_slow + 1;
            end

            if (test_done) begin dump_prof(); #50; $finish; end
            if (cycle >= max_cycles) begin
                $display("  TIMEOUT after %0d cycles (insns=%0d, CS:EIP=%04X:%08X) ex=%0d mstate=%0d auth_req=%0d q_cnt=%0d req_inf=%0d uip=%0d op=%0d",
                         max_cycles, instruction_count, dut.CS, dut.EIP,
                         dut.ex_state, dut.mmu_inst.mstate, dut.ex_auth_req_r,
                         dut.prefetch_inst.q_cnt, dut.prefetch_inst.req_inflight, dut.cur_uip, dut.ex_uop.op);
                $finish;
            end

            if (intr_hardwired_load_arm && dut.i_issue && !dut.ex_mar.pfx_0f && (dut.ex_mar.opcode == 8'hA1)) begin
                intr                    <= 1'b1;
                intr_hardwired_load_arm <= 1'b0;
            end

            if (fuzz_irq_period > 0 && !intr && !inta_first && (($urandom % fuzz_irq_period) == 0))
                intr <= 1'b1;

            if (intr_delay > 0) begin
                intr_delay <= intr_delay - 1;
                if (intr_delay == 1) begin
                    if (intr_request) begin intr <= 1'b1; intr_request <= 1'b0; end
                    if (nmi_request)  begin nmi <= 1'b1; nmi_hold_count <= nmi_pulse_cycles; nmi_request <= 1'b0; end
                end
            end

            if (dut.dpi_insn_valid) begin
                if (intr_request && intr_instr_remaining > 0) begin
                    intr_instr_remaining <= intr_instr_remaining - 1;
                    if (intr_instr_remaining == 1) begin intr <= 1'b1; intr_request <= 1'b0; end
                end
                if (nmi_request && nmi_instr_remaining > 0) begin
                    nmi_instr_remaining <= nmi_instr_remaining - 1;
                    if (nmi_instr_remaining == 1) begin nmi <= 1'b1; nmi_hold_count <= nmi_pulse_cycles; nmi_request <= 1'b0; end
                end
            end
            if (nmi_hold_count > 0) begin
                nmi_hold_count <= nmi_hold_count - 1;
                if (nmi_hold_count == 1) nmi <= 1'b0;
            end

            if (stop_on_hlt && dut.halted) begin
                // +expect_pf_err=N: debug-tap sel 0x19 holds the last #PF's
                // error code (bits 18:16) and SP (bits 15:0).
                if ($value$plusargs("expect_pf_err=%d", expect_pf_err) &&
                    ((hw_dbg_data[18:16] != expect_pf_err[2:0]) ||
                     (hw_dbg_data[15:0] != dut.ESP[15:0]))) begin
                    $display("  TEST FAILED (debug tap)");
                    $fatal(1, "hw_dbg sel 0x19 reads %08x, expected pf_err=%0d sp=%04x",
                           hw_dbg_data, expect_pf_err, dut.ESP[15:0]);
                end
                $display("  HLT EXECUTED (status=0x%02X, data=0x%08X, uops=0x%08X, cyc=%0d, CS:EIP=%04X:%08X)",
                         test_status, test_data, bench_uops, cycle, dut.CS, dut.EIP);
                #100; $finish;
            end
        end
    end
endmodule
