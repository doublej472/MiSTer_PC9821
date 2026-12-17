# Makefile for z486 testing
#
# Builds and runs instruction, protected-mode, cache, x87, and timing tests for the z486 core

# Paths
Z486_DIR := ..
VERILATOR := verilator

# Source files
X87_DIR := $(Z486_DIR)/x87
X87_REF_DIR := x87_reference
X87_UCODE_GEN := $(X87_DIR)/x87_ucode.svh \
			$(X87_DIR)/x87_ucode.mif \
			$(X87_DIR)/x87_ucode.mem \
			$(X87_DIR)/x87_entries.svh
X87_COMMAND_GEN := $(X87_DIR)/x87_command_decode.svh \
			$(X87_DIR)/x87_command_decode.mif
X87_LOGEXP_GEN := $(X87_DIR)/x87_logexp_tables.svh \
			$(X87_DIR)/x87_logexp_tables.mif
X87_POLY_GEN := $(X87_DIR)/x87_poly_rom.svh
X87_GEN := $(X87_UCODE_GEN) $(X87_COMMAND_GEN) $(X87_LOGEXP_GEN) $(X87_POLY_GEN)
X87_RTL := $(X87_DIR)/x87_pkg.sv \
			$(X87_DIR)/x87_ucode_pkg.sv \
			$(X87_DIR)/x87_ucode_rom.sv \
			$(X87_DIR)/x87_sequencer.sv \
			$(X87_DIR)/x87_executor.sv \
			$(X87_DIR)/x87_transfer_fifo.sv \
			$(X87_DIR)/x87_stack_mem.sv \
			$(X87_DIR)/x87_command_rom.sv \
			$(X87_DIR)/x87_control.sv

RTL_SRCS := $(Z486_DIR)/z486_pkg.sv \
			$(Z486_DIR)/z486_cache_map_pkg.sv \
			$(Z486_DIR)/z486_roms.sv \
			$(Z486_DIR)/dsp_mul.sv \
			$(Z486_DIR)/z486_eu2_sidecar.sv \
			$(Z486_DIR)/z486_eu3_x87.sv \
			$(Z486_DIR)/z486_btb_pf.sv \
			$(Z486_DIR)/z486_decoder.sv \
			$(Z486_DIR)/z486_mmu_arb.sv \
			$(Z486_DIR)/z486_prot_pm.sv \
			$(Z486_DIR)/memory.sv \
			$(Z486_DIR)/bus_unit.sv \
			$(Z486_DIR)/cache_unit.sv \
			$(Z486_DIR)/l1_cache.sv \
			$(Z486_DIR)/l1_icache.sv \
			$(Z486_DIR)/paging_tlb.sv \
			$(Z486_DIR)/paging_walker.sv \
			$(X87_RTL) \
			$(Z486_DIR)/z486.sv

RTL_DEPS := $(Z486_DIR)/z486_types.svh \
			$(Z486_DIR)/z486_platform.svh \
			$(Z486_DIR)/z486_pc98_preset.svh \
			$(Z486_DIR)/uop_defs.svh \
			$(Z486_DIR)/rom_entries.svh \
			$(Z486_DIR)/struct_op.svh \
			$(Z486_DIR)/dispatch_op.hex \
			$(Z486_DIR)/dispatch_grp.hex \
			$(Z486_DIR)/ucode.hex \
			$(X87_GEN) \
			$(X87_DIR)/x87_logexp_rom.sv

TB_SRCS := tb_z486.sv
CPP_SRCS := sim_main.cpp

# Verilator flags (common, no --top-module -- set per target)
VFLAGS_BASE := --timing
VFLAGS_BASE += -Wall -Wno-fatal -Wno-TIMESCALEMOD -Wno-VARHIDDEN
VFLAGS_BASE += -Wno-UNOPTFLAT -Wno-SYNCASYNCNET -Wno-LATCH -Wno-MULTIDRIVEN
VFLAGS_BASE += -Wno-CASEINCOMPLETE -Wno-WIDTH -Wno-UNUSED -Wno-UNDRIVEN
VFLAGS_BASE += -DZ486_ROM_DIR='"$(abspath $(Z486_DIR))"'
VFLAGS_BASE += -cc --exe
VFLAGS_BASE += -O3
VFLAGS_BASE += --build
VFLAGS_BASE += -j 0
VFLAGS_BASE += -I$(Z486_DIR)
VFLAGS_BASE += -I$(X87_DIR)
VFLAGS_BASE += -I$(X87_REF_DIR)
VFLAGS_BASE += -CFLAGS "-std=c++14 -O3"

# With VCD trace support (singlestep tests -- short runs, need waveforms)
VFLAGS := $(VFLAGS_BASE) --trace --trace-structs
# With FST trace (test386 -- millions of cycles, FST is compact)
VFLAGS_FST := $(VFLAGS_BASE) --trace-fst
# Without trace (default unit tests and snapshot replay)
VFLAGS_NOTRACE := $(VFLAGS_BASE)

# test386 testbench sources
TB386_SRCS := tb_test386.sv
CPP386_SRCS := sim_main_test386.cpp

# protected mode testbench sources
TB_PROT_SRCS := tb_protected_mode.sv cpu_ce_gen.sv
CPP_PROT_SRCS := sim_main_protected_mode.cpp
CPP_QUAKE_SNAPSHOT_SRCS := sim_main_quake_snapshot.cpp

# Unit test sources
TB_L1_SRCS := tb_l1_cache.sv
CPP_L1_SRCS := sim_main_l1_cache.cpp
TB_L1I_SRCS := tb_l1_icache.sv
CPP_L1I_SRCS := sim_main_l1_icache.cpp
TB_MEMORY_ORDER_SRCS := tb_memory_order.sv
CPP_MEMORY_ORDER_SRCS := sim_main_memory_order.cpp
TB_X87_SEQ_SRCS := tb_x87_sequencer.sv
CPP_X87_SEQ_SRCS := sim_main_x87_sequencer.cpp
TB_X87_EXECUTOR_SRCS := tb_x87_executor.sv
CPP_X87_EXECUTOR_SRCS := sim_main_x87_executor.cpp
TB_X87_TESTFLOAT_SRCS := tb_x87_testfloat.sv
CPP_X87_TESTFLOAT_SRCS := sim_main_x87_testfloat.cpp
TB_X87_CORE_SRCS := tb_x87_core.sv
CPP_X87_CORE_SRCS := sim_main_x87_core.cpp
TB_X87_FIFO_SRCS := tb_x87_transfer_fifo.sv
CPP_X87_FIFO_SRCS := sim_main_x87_transfer_fifo.cpp

# Targets
.PHONY: all build roms test test-simple test-full test-386 test-protected \
        test-l1-cache test-l1-icache test-memory-order test-shared-mailbox \
        test-x87-sequencer test-x87-executor test-x87-testfloat test-x87-fifo \
        test-x87-core test-x87-integration test-x87-integer timing dhrystone dhrystone-pc98 clean help \
        test-pc98-map test-bigmem

all: build

# Build primary testbenches
build: obj_dir/Vtb_z486 obj_dir/Vtb_protected_mode

roms:
	python3 $(Z486_DIR)/scripts/sync_roms.py

obj_dir/Vtb_z486: $(RTL_SRCS) $(RTL_DEPS) $(TB_SRCS) $(CPP_SRCS)
	@echo "Building z486 testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --top-module tb_z486 $(TB_SRCS) $(RTL_SRCS) $(CPP_SRCS)
	@echo "Build complete: obj_dir/Vtb_z486"

obj_dir/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_PROT_SRCS)
	@echo "Building protected mode testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --top-module tb_protected_mode $(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)
	@echo "Build complete: obj_dir/Vtb_protected_mode"

obj_dir_x87/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_PROT_SRCS)
	@echo "Building x87-enabled protected mode testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_x87 -GENABLE_X87=1 --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)
	@echo "Build complete: obj_dir_x87/Vtb_protected_mode"

# The PC-98 memory map (z486_pc98_preset.svh, RAM bound at the bench's 1 MiB).
obj_dir_pc98/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_PROT_SRCS)
	@echo "Building PC-98 map protected mode testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_pc98 -GPC98_MAP=1 -GMEM_SIZE=1048576 --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)
	@echo "Build complete: obj_dir_pc98/Vtb_protected_mode"

# 4 MiB of bench memory: an A20 alias above 1 MiB with its own backing.
obj_dir_bigmem/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_PROT_SRCS)
	@echo "Building 4 MiB protected mode testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_bigmem -GMEM_SIZE=4194304 --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)
	@echo "Build complete: obj_dir_bigmem/Vtb_protected_mode"

obj_dir_quake/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS)
	@echo "Building 64MB workload snapshot replay..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_quake \
		-GENABLE_X87=1 -GMEM_SIZE=67108864 --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS)
	@echo "Build complete: obj_dir_quake/Vtb_protected_mode"

obj_dir_quake_trace/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS)
	@echo "Building trace-enabled 64MB workload snapshot replay..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS_FST) --Mdir obj_dir_quake_trace \
		-GENABLE_X87=1 -GMEM_SIZE=67108864 --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS)
	@echo "Build complete: obj_dir_quake_trace/Vtb_protected_mode"

# Replay ordinary workloads with the shared-mailbox cache policy enabled.
obj_dir_quake_shared/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS) Makefile
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_quake_shared \
		-GENABLE_X87=1 -GENABLE_SHARED_MAILBOX=1 -GMEM_SIZE=67108864 \
		--top-module tb_protected_mode $(RTL_SRCS) $(TB_PROT_SRCS) $(CPP_QUAKE_SNAPSHOT_SRCS)

obj_dir_x87_int/Vtb_z486: $(RTL_SRCS) $(RTL_DEPS) $(TB_SRCS) $(CPP_SRCS)
	@echo "Building x87-enabled integer testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_x87_int -GENABLE_X87=1 --top-module tb_z486 \
		$(TB_SRCS) $(RTL_SRCS) $(CPP_SRCS)
	@echo "Build complete: obj_dir_x87_int/Vtb_z486"

obj_dir/Vtb_test386: $(RTL_SRCS) $(RTL_DEPS) $(TB386_SRCS) $(CPP386_SRCS)
	@echo "Building test386 testbench with Verilator..."
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) $(VFLAGS_FST) --top-module tb_test386 $(TB386_SRCS) $(RTL_SRCS) $(CPP386_SRCS)
	@echo "Build complete: obj_dir/Vtb_test386"

obj_dir/Vtb_l1_cache: $(Z486_DIR)/l1_cache.sv $(TB_L1_SRCS) $(CPP_L1_SRCS)
	@echo "Building L1 cache unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --top-module tb_l1_cache $(TB_L1_SRCS) $(Z486_DIR)/l1_cache.sv $(CPP_L1_SRCS)
	@echo "Build complete: obj_dir/Vtb_l1_cache"

obj_dir/Vtb_l1_icache: $(Z486_DIR)/l1_icache.sv $(TB_L1I_SRCS) $(CPP_L1I_SRCS)
	@echo "Building L1 instruction cache unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --top-module tb_l1_icache $(TB_L1I_SRCS) $(Z486_DIR)/l1_icache.sv $(CPP_L1I_SRCS)
	@echo "Build complete: obj_dir/Vtb_l1_icache"

obj_dir/Vtb_memory_order: $(Z486_DIR)/memory.sv $(Z486_DIR)/bus_unit.sv $(Z486_DIR)/cache_unit.sv $(Z486_DIR)/l1_cache.sv $(Z486_DIR)/l1_icache.sv $(TB_MEMORY_ORDER_SRCS) $(CPP_MEMORY_ORDER_SRCS)
	@echo "Building memory ordering unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --top-module tb_memory_order $(TB_MEMORY_ORDER_SRCS) \
		$(Z486_DIR)/memory.sv $(Z486_DIR)/bus_unit.sv $(Z486_DIR)/cache_unit.sv $(Z486_DIR)/l1_cache.sv $(Z486_DIR)/l1_icache.sv $(CPP_MEMORY_ORDER_SRCS)
	@echo "Build complete: obj_dir/Vtb_memory_order"

$(X87_UCODE_GEN): $(X87_DIR)/build_x87_microcode.py
	cd $(X87_DIR) && ./build_x87_microcode.py

$(X87_COMMAND_GEN): $(X87_DIR)/build_x87_command_decode.py
	cd $(X87_DIR) && ./build_x87_command_decode.py

$(X87_LOGEXP_GEN): $(X87_DIR)/build_x87_logexp_tables.py
	cd $(X87_DIR) && ./build_x87_logexp_tables.py

obj_dir/Vtb_x87_sequencer: $(X87_DIR)/x87_ucode.svh $(X87_DIR)/x87_entries.svh \
		$(X87_DIR)/x87_ucode_pkg.sv $(X87_DIR)/x87_ucode_rom.sv \
		$(X87_DIR)/x87_sequencer.sv $(TB_X87_SEQ_SRCS) $(CPP_X87_SEQ_SRCS)
	@echo "Building x87 sequencer unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --top-module tb_x87_sequencer \
		$(X87_DIR)/x87_ucode_pkg.sv $(TB_X87_SEQ_SRCS) \
		$(X87_DIR)/x87_ucode_rom.sv $(X87_DIR)/x87_sequencer.sv \
		$(CPP_X87_SEQ_SRCS)
	@echo "Build complete: obj_dir/Vtb_x87_sequencer"

obj_dir/Vtb_x87_executor: $(X87_DIR)/x87_ucode.svh $(X87_DIR)/x87_entries.svh \
		$(X87_DIR)/x87_pkg.sv $(X87_REF_DIR)/x87_roundint.sv \
		$(X87_REF_DIR)/x87_addsub.sv $(X87_REF_DIR)/x87_mul.sv \
		$(X87_REF_DIR)/x87_divsqrt.sv \
		$(X87_DIR)/x87_ucode_pkg.sv $(X87_DIR)/x87_ucode_rom.sv \
		$(X87_DIR)/x87_sequencer.sv $(X87_DIR)/x87_executor.sv \
		$(TB_X87_EXECUTOR_SRCS) $(CPP_X87_EXECUTOR_SRCS)
	@echo "Building x87 executor unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --top-module tb_x87_executor \
		$(X87_DIR)/x87_pkg.sv $(X87_DIR)/x87_ucode_pkg.sv \
		$(TB_X87_EXECUTOR_SRCS) $(X87_REF_DIR)/x87_roundint.sv \
		$(X87_REF_DIR)/x87_addsub.sv $(X87_REF_DIR)/x87_mul.sv \
		$(X87_REF_DIR)/x87_divsqrt.sv \
		$(X87_DIR)/x87_ucode_rom.sv $(X87_DIR)/x87_sequencer.sv \
		$(X87_DIR)/x87_executor.sv $(CPP_X87_EXECUTOR_SRCS)
	@echo "Build complete: obj_dir/Vtb_x87_executor"

obj_dir_x87_testfloat/Vtb_x87_testfloat: \
		$(X87_DIR)/x87_ucode.svh $(X87_DIR)/x87_entries.svh \
		$(X87_DIR)/x87_pkg.sv \
		$(X87_DIR)/x87_ucode_pkg.sv $(X87_DIR)/x87_ucode_rom.sv \
		$(X87_DIR)/x87_sequencer.sv $(X87_DIR)/x87_executor.sv \
		$(TB_X87_TESTFLOAT_SRCS) $(CPP_X87_TESTFLOAT_SRCS)
	@echo "Building x87 TestFloat testbench with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_x87_testfloat \
		--top-module tb_x87_testfloat \
		$(X87_DIR)/x87_pkg.sv $(X87_DIR)/x87_ucode_pkg.sv \
		$(TB_X87_TESTFLOAT_SRCS) \
		$(X87_DIR)/x87_ucode_rom.sv $(X87_DIR)/x87_sequencer.sv \
		$(X87_DIR)/x87_executor.sv $(CPP_X87_TESTFLOAT_SRCS)
	@echo "Build complete: obj_dir_x87_testfloat/Vtb_x87_testfloat"

obj_dir_x87_core/Vtb_x87_core: $(X87_DIR)/x87_ucode.svh \
		$(X87_DIR)/x87_entries.svh $(X87_DIR)/x87_pkg.sv \
		$(X87_DIR)/x87_ucode_pkg.sv \
		$(X87_DIR)/x87_ucode_rom.sv $(X87_DIR)/x87_sequencer.sv \
		$(X87_DIR)/x87_executor.sv \
		$(X87_DIR)/x87_transfer_fifo.sv \
		$(X87_DIR)/x87_stack_mem.sv \
		$(X87_DIR)/x87_command_rom.sv \
		$(X87_DIR)/x87_logexp_rom.sv \
		$(X87_DIR)/x87_control.sv $(TB_X87_CORE_SRCS) \
		$(CPP_X87_CORE_SRCS)
	@echo "Building x87 core unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_x87_core \
		--top-module tb_x87_core $(TB_X87_CORE_SRCS) \
		$(X87_DIR)/x87_pkg.sv \
		$(X87_DIR)/x87_ucode_pkg.sv $(X87_DIR)/x87_ucode_rom.sv \
		$(X87_DIR)/x87_sequencer.sv $(X87_DIR)/x87_executor.sv \
		$(X87_DIR)/x87_transfer_fifo.sv \
		$(X87_DIR)/x87_stack_mem.sv $(X87_DIR)/x87_command_rom.sv \
		$(X87_DIR)/x87_control.sv \
		$(CPP_X87_CORE_SRCS)
	@echo "Build complete: obj_dir_x87_core/Vtb_x87_core"

obj_dir_x87_fifo/Vtb_x87_transfer_fifo: \
		$(X87_DIR)/x87_transfer_fifo.sv $(TB_X87_FIFO_SRCS) \
		$(CPP_X87_FIFO_SRCS)
	@echo "Building x87 transfer FIFO unit test with Verilator..."
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_x87_fifo \
		--top-module tb_x87_transfer_fifo $(TB_X87_FIFO_SRCS) \
		$(X87_DIR)/x87_transfer_fifo.sv $(CPP_X87_FIFO_SRCS)
	@echo "Build complete: obj_dir_x87_fifo/Vtb_x87_transfer_fifo"

test: test-simple

# Run tests
test-simple: build
	@echo "Running z486 simple instruction tests..."
	./test_simple.py

test-full: build
	@echo "Running z486 full instruction tests..."
	./test_singlestep_real.py

test-protected: obj_dir/Vtb_protected_mode
	@echo "Running protected mode tests..."
	./test_protected_mode.py

test-386: obj_dir/Vtb_test386
	@echo "Running test386.asm..."
	./test386.py

test-l1-cache: obj_dir/Vtb_l1_cache
	@echo "Running L1 cache unit test..."
	./obj_dir/Vtb_l1_cache

test-l1-icache: obj_dir/Vtb_l1_icache
	@echo "Running L1 instruction cache unit test..."
	./obj_dir/Vtb_l1_icache

test-memory-order: obj_dir/Vtb_memory_order
	@echo "Running device/store ordering unit test..."
	./obj_dir/Vtb_memory_order

test-shared-mailbox: obj_dir_l1_shared/Vtb_l1_cache obj_dir_l1i_shared/Vtb_l1_icache
	./obj_dir_l1_shared/Vtb_l1_cache
	./obj_dir_l1i_shared/Vtb_l1_icache

obj_dir_l1_shared/Vtb_l1_cache: tb_l1_cache.sv ../l1_cache.sv sim_main_l1_cache.cpp
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_l1_shared \
		-GENABLE_SHARED_MAILBOX=1 --top-module tb_l1_cache $^

obj_dir_l1i_shared/Vtb_l1_icache: tb_l1_icache.sv ../l1_icache.sv sim_main_l1_icache.cpp
	$(VERILATOR) $(VFLAGS_NOTRACE) --Mdir obj_dir_l1i_shared \
		-GENABLE_SHARED_MAILBOX=1 --top-module tb_l1_icache $^

test-x87-sequencer: obj_dir/Vtb_x87_sequencer
	@echo "Running x87 sequencer unit test..."
	./obj_dir/Vtb_x87_sequencer

test-x87-executor: obj_dir/Vtb_x87_executor
	@echo "Running x87 executor unit test..."
	./obj_dir/Vtb_x87_executor

TESTFLOAT_GEN ?= $(CURDIR)/../../qemu/subprojects/berkeley-testfloat-3/build/Linux-x86_64-GCC/testfloat_gen
X87_TESTFLOAT_CASES ?= 512

test-x87-testfloat: obj_dir_x87_testfloat/Vtb_x87_testfloat
	@echo "Running x87 arithmetic against Berkeley TestFloat..."
	./run_x87_testfloat.sh "$(TESTFLOAT_GEN)" \
		./obj_dir_x87_testfloat/Vtb_x87_testfloat \
		"$(X87_TESTFLOAT_CASES)"

test-x87-fifo: obj_dir_x87_fifo/Vtb_x87_transfer_fifo
	@echo "Running x87 transfer FIFO unit test..."
	./obj_dir_x87_fifo/Vtb_x87_transfer_fifo

test-x87-core: obj_dir_x87_core/Vtb_x87_core
	@echo "Running x87 core unit test..."
	./obj_dir_x87_core/Vtb_x87_core

test-x87-integration: obj_dir_x87/Vtb_protected_mode
	@echo "Running x87-enabled CPU protocol tests..."
	Z486_ENABLE_X87=1 Z486_TESTBENCH=$(CURDIR)/obj_dir_x87/Vtb_protected_mode ./test_protected_mode.py x87_protocol x87_env32 x87_arithmetic x87_m32_page_fault x87_heap32 x87_qemu_special x87_qemu_exceptions x87_off_sx x87_387_ops x87_trans_poly x87_bcd_alias x87_m80_multiply x87_store_rounding

test-x87-integer: obj_dir_x87_int/Vtb_z486
	@echo "Running integer regressions with x87 enabled..."
	Z486_TESTBENCH=$(CURDIR)/obj_dir_x87_int/Vtb_z486 ./test_simple.py --no-color
	Z486_TESTBENCH=$(CURDIR)/obj_dir_x87_int/Vtb_z486 ./test_singlestep_real.py --no-color
	Z486_TESTBENCH=$(CURDIR)/obj_dir_x87_int/Vtb_z486 ./test_singlestep_protected.py -nt

# The PC-98 map programs (requires_pc98_map): code and data in the device
# aperture, window 0 and the high alias, A20, posted stores and device RMW
# reads, each with the line-fill model, the narrow one (+no_line_fill) and
# the earliest responses (+zero_wait).
PC98_MAP_TESTS := pc98_direct_code pc98_noalloc_code hz_nonalloc_target pc98_high_alias rmw_device_reads pc98_a20_bit20 pc98_direct_read_shapes pc98_store_post pc98_store_post_win0 pc98_memwin_timing pc98_memwin_timing_nopg
PC98_MAP_RUN := Z486_PC98_MAP=1 Z486_TESTBENCH=$(CURDIR)/obj_dir_pc98/Vtb_protected_mode ./test_protected_mode.py --strict $(PC98_MAP_TESTS)
test-pc98-map: obj_dir_pc98/Vtb_protected_mode
	$(PC98_MAP_RUN)
	SIM_PLUSARGS=+no_line_fill $(PC98_MAP_RUN)
	SIM_PLUSARGS=+zero_wait $(PC98_MAP_RUN)
	SIM_PLUSARGS="+zero_wait +no_line_fill" $(PC98_MAP_RUN)

# Programs that need bench memory above 1 MiB (requires_bigmem).
BIGMEM_TESTS := hz_spec_a20_rm hz_out_a20_load hz_out_a20_jmp
test-bigmem: obj_dir_bigmem/Vtb_protected_mode
	Z486_BIGMEM=1 Z486_TESTBENCH=$(CURDIR)/obj_dir_bigmem/Vtb_protected_mode ./test_protected_mode.py --strict $(BIGMEM_TESTS)

# `make -s print-VAR` prints a variable (e.g. PC98_MAP_TESTS) for scripts.
print-%:
	@echo $($*)

timing: obj_dir_x87/Vtb_protected_mode
	python3 run_timing.py $(TIMING_ARGS)

dhrystone:
	$(MAKE) -C dhrystone compare

# Dhrystone on z486 built as the PC-9821 core instantiates it (the PC-98 memory-map template).
dhrystone-pc98:
	cd dhrystone && ./run_dhrystone.py --pc98-map --iters 200

# Clean build artifacts
clean:
	rm -rf obj_dir_x87_testfloat
	rm -rf obj_dir_x87_fifo
	rm -rf obj_dir_x87_core
	rm -rf obj_dir_x87
	rm -rf obj_dir_pc98
	rm -rf obj_dir_bigmem
	rm -rf obj_dir_x87_int
	rm -rf obj_dir_quake
	rm -rf obj_dir_quake_trace
	rm -rf obj_dir_quake_shared
	rm -rf obj_dir_l1_shared
	rm -rf obj_dir_l1i_shared
	rm -rf obj_dir
	rm -f trace.fst trace.vcd
	rm -f result.txt
	rm -f *.hex

# Help
help:
	@echo "z486 Test Makefile"
	@echo "=================="
	@echo ""
	@echo "Targets:"
	@echo "  make build                 - Build primary testbenches with Verilator"
	@echo "  make roms                  - Regenerate microcode and dispatch ROMs"
	@echo "  make test-simple           - Run simple instruction tests"
	@echo "  make test-protected        - Run protected-mode regression tests"
	@echo "  make test-386              - Run test386.asm"
	@echo "  make test-l1-cache         - Run VIPT L1 data cache unit test"
	@echo "  make test-l1-icache        - Run L1 instruction cache unit test"
	@echo "  make test-memory-order     - Run device/store ordering unit test"
	@echo "  make test-shared-mailbox   - Run shared-mailbox cache policy tests"
	@echo "  make test-x87-core         - Run x87 state and transfer unit test"
	@echo "  make test-x87-testfloat    - Check arithmetic with Berkeley TestFloat"
	@echo "  make test-x87-integration  - Run x87-enabled CPU protocol tests"
	@echo "  make test-pc98-map         - Run the PC-98 memory-map programs (four bus models)"
	@echo "  make test-bigmem           - Run the programs that need 4 MiB of bench memory"
	@echo "  make timing                - Run 65-kernel instruction & micro-kernel timing suite"
	@echo "  make dhrystone             - Run Dhrystone benchmark"
	@echo "  make dhrystone-pc98        - Dhrystone with the PC-98 memory-map template (the PC-9821 core's configuration)"
	@echo "  make clean                 - Remove build artifacts"
	@echo "  make help                  - Show this help message"

# ---- Unit benches carried from the fork ------------------------------------
JOBS ?= 4
UNIT_VFLAGS := --timing -Wall -Wno-fatal -Wno-UNOPTFLAT -Wno-SYNCASYNCNET \
	--binary -O3 -j $(JOBS) -I$(Z486_DIR) -CFLAGS "-std=c++14 -O3"

obj_dir/Vtb_reset_dtr: $(RTL_SRCS) $(RTL_DEPS) tb_reset_dtr.sv
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) --binary --timing -Wno-fatal -Wno-UNOPTFLAT -j $(JOBS) -I$(Z486_DIR) -I$(X87_DIR) \
		-DZ486_ROM_DIR='"$(abspath $(Z486_DIR))"' --top-module tb_reset_dtr $(RTL_SRCS) tb_reset_dtr.sv

obj_dir_reset_sweep/Vtb_reset_sweep: $(RTL_SRCS) $(RTL_DEPS) tb_reset_sweep.sv sim_main_reset_sweep.cpp
	cp -f $(Z486_DIR)/*.hex .
	$(VERILATOR) --timing -Wall -Wno-fatal -Wno-UNOPTFLAT -Wno-SYNCASYNCNET \
		-O3 -j $(JOBS) -I$(Z486_DIR) -I$(X87_DIR) -I$(X87_REF_DIR) \
		-DZ486_ROM_DIR='"$(abspath $(Z486_DIR))"' \
		--Mdir obj_dir_reset_sweep --top-module tb_reset_sweep --cc --exe --build \
		-CFLAGS "-std=c++14 -O3 -DVL_USER_STOP -DVL_USER_FATAL" \
		tb_reset_sweep.sv sim_main_reset_sweep.cpp $(RTL_SRCS)

.PHONY: test-reset-dtr test-reset-sweep
test-reset-dtr: obj_dir/Vtb_reset_dtr
	./obj_dir/Vtb_reset_dtr
test-reset-sweep: obj_dir_reset_sweep/Vtb_reset_sweep
	@rc=0; ./obj_dir_reset_sweep/Vtb_reset_sweep > obj_dir_reset_sweep/z486_reset_sweep.out 2>&1 || rc=$$?; \
	grep -v -e '%Fatal' -e 'Verilog $$stop' -e '%Warning: ignoring' \
		obj_dir_reset_sweep/z486_reset_sweep.out || true; \
	if [ $$rc -ne 0 ] || ! grep -q "TB_RESET_SWEEP: PASS" obj_dir_reset_sweep/z486_reset_sweep.out; then \
		echo "reset-at-cycle sweep FAIL (exit $$rc)"; exit 1; fi

# Release gate: every self-contained gate, serialized.  check_gate_benches.py
# fails when a tb_*.sv is built by none of its targets.
.PHONY: test-release
test-release:
	./check_gate_benches.py
	$(MAKE) -j1 test-l1-cache test-shared-mailbox test-l1-icache test-memory-order test-reset-dtr test-reset-sweep test-cache-flush test-fill-response
	$(MAKE) -j1 test-memmap-template test-pc98-map-bus
	$(MAKE) -j1 obj_dir/Vtb_protected_mode
	./test_protected_mode.py --strict
	$(MAKE) -j1 test-protected-throttled test-throttle-rate test-throttle-invariance
	$(MAKE) -j1 test-pc98-map test-bigmem
	$(MAKE) -j1 test-simple test-x87-fifo test-x87-core test-x87-executor test-x87-sequencer
	$(MAKE) -j1 obj_dir_x87/Vtb_protected_mode
	Z486_ENABLE_X87=1 Z486_TESTBENCH=$(CURDIR)/obj_dir_x87/Vtb_protected_mode ./test_protected_mode.py --strict
	$(MAKE) -j1 test-x87-integer
	$(MAKE) -j1 dhrystone dhrystone-pc98

# A throttled CPU is the same CPU seeing fewer clock edges (tests/cpu_ce_gen.sv
# gates the bench CPU's clock; memory and I/O run at the full rate).
THROTTLE_SELS ?= 3 7
INVARIANCE_LATS ?= 1 9
.PHONY: test-protected-throttled test-throttle-rate test-throttle-invariance
test-protected-throttled: obj_dir/Vtb_protected_mode
	for s in $(THROTTLE_SELS); do SIM_PLUSARGS=+cpu_speed=$$s ./test_protected_mode.py --strict || exit 1; done

# Throttled time is the requested time, a REP string included.
test-throttle-rate: obj_dir/Vtb_protected_mode
	./test_throttle_rate.py

# Every program's architectural result is identical to full speed at each
# (throttle setting, memory latency).
test-throttle-invariance: obj_dir/Vtb_protected_mode
	./test_throttle_invariance.py --jobs $(JOBS) --sel $(THROTTLE_SELS) --lat $(INVARIANCE_LATS)

# Memory-map template package: every window function against a reference.
TB_MEMMAP_SRCS := tb_memmap_template.sv
CPP_MEMMAP_SRCS := sim_main_memmap_template.cpp
obj_dir/Vtb_memmap_template: $(Z486_DIR)/z486_cache_map_pkg.sv $(Z486_DIR)/z486_pc98_preset.svh $(TB_MEMMAP_SRCS) $(CPP_MEMMAP_SRCS)
	$(VERILATOR) $(VFLAGS) --top-module tb_memmap_template \
		$(Z486_DIR)/z486_cache_map_pkg.sv $(TB_MEMMAP_SRCS) $(CPP_MEMMAP_SRCS)

.PHONY: test-memmap-template
test-memmap-template: obj_dir/Vtb_memmap_template
	./obj_dir/Vtb_memmap_template

# Full-core PC-98 map at the external port: each window's line-fill vs
# single-beat shape, DIRECT-write I$ invalidation (launch pulse, snoop
# collision slot) and DIRECT SMC, with immediate and delayed write acceptance.
TB_PC98_MAP_SRCS := tb_pc98_map.sv
CPP_PC98_MAP_SRCS := sim_main_pc98_map.cpp
obj_dir/Vtb_pc98_map: $(RTL_SRCS) $(RTL_DEPS) $(TB_PC98_MAP_SRCS) $(CPP_PC98_MAP_SRCS)
	$(VERILATOR) $(VFLAGS) --top-module tb_pc98_map \
		$(TB_PC98_MAP_SRCS) $(RTL_SRCS) $(CPP_PC98_MAP_SRCS)

.PHONY: test-pc98-map-bus
test-pc98-map-bus: obj_dir/Vtb_pc98_map
	@./obj_dir/Vtb_pc98_map > obj_dir/z486_pc98_map.out 2>&1 \
		&& grep -q "PC98 MAP TEST PASS" obj_dir/z486_pc98_map.out \
		|| (tail -n 30 obj_dir/z486_pc98_map.out; exit 1)
	@./obj_dir/Vtb_pc98_map +write_wait=5 > obj_dir/z486_pc98_map_wait.out 2>&1 \
		&& grep -q "PC98 MAP TEST PASS" obj_dir/z486_pc98_map_wait.out \
		|| (tail -n 30 obj_dir/z486_pc98_map_wait.out; exit 1)
	@echo "PC-98 map port bench: PASS (immediate and delayed write accept)"

# Whole-L1 flush controller at the memory.sv boundary: the platform and
# instruction request paths, done, a fill in flight, and the invalidation.
TB_CACHE_FLUSH_SRCS := tb_cache_flush.sv
obj_dir/Vtb_cache_flush: $(RTL_SRCS) $(RTL_DEPS) $(TB_CACHE_FLUSH_SRCS)
	$(VERILATOR) --timing -Wall -Wno-fatal -Wno-UNOPTFLAT -Wno-SYNCASYNCNET \
		--binary -O3 -j $(JOBS) -I$(Z486_DIR) -I$(X87_DIR) -I$(X87_REF_DIR) \
		-CFLAGS "-std=c++14 -O3" --top-module tb_cache_flush \
		$(RTL_SRCS) $(TB_CACHE_FLUSH_SRCS)

.PHONY: test-cache-flush
test-cache-flush: obj_dir/Vtb_cache_flush
	./obj_dir/Vtb_cache_flush

# Line fills at every response latency, the accept cycle included, and
# external invalidations racing them, at the memory.sv boundary.
TB_FILL_RESPONSE_SRCS := tb_fill_response.sv
obj_dir/Vtb_fill_response: $(RTL_SRCS) $(RTL_DEPS) $(TB_FILL_RESPONSE_SRCS)
	$(VERILATOR) --timing -Wall -Wno-fatal -Wno-UNOPTFLAT -Wno-SYNCASYNCNET \
		--binary -O3 -j $(JOBS) -I$(Z486_DIR) -I$(X87_DIR) -I$(X87_REF_DIR) \
		-CFLAGS "-std=c++14 -O3" --top-module tb_fill_response \
		$(RTL_SRCS) $(TB_FILL_RESPONSE_SRCS)

.PHONY: test-fill-response
test-fill-response: obj_dir/Vtb_fill_response
	for s in 1 2 3 4; do ./obj_dir/Vtb_fill_response +seed=$$s || exit 1; done
