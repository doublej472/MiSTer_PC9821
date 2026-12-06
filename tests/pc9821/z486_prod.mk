# z486_prod.mk - the protected-mode bench built at the data-cache size the core instantiates
# (z486_mister.sv `localparam DCACHE_SET_BITS`), for run_z486_suite.sh. Read after the fork's
# own Makefile (make -C src/z486/tests -f Makefile -f <this>), whose variables it uses; the fork
# is not edited. PROD_DSB is passed by the runner.
obj_dir_prod/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(TB_PROT_DEPS) $(CPP_PROT_SRCS) obj_dir_prod.stamp/dsb
	cp -f ../*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_prod -GDCACHE_SET_BITS=$(PROD_DSB) --top-module tb_protected_mode \
		$(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)

obj_dir_prod98/Vtb_protected_mode: $(RTL_SRCS) $(RTL_DEPS) $(TB_PROT_SRCS) $(TB_PROT_DEPS) $(CPP_PROT_SRCS) obj_dir_prod.stamp/dsb
	cp -f ../*.hex .
	$(VERILATOR) $(VFLAGS) --Mdir obj_dir_prod98 -GPC98_MAP=1 -GMEM_SIZE=1048576 -GDCACHE_SET_BITS=$(PROD_DSB) \
		--top-module tb_protected_mode $(TB_PROT_SRCS) $(RTL_SRCS) $(CPP_PROT_SRCS)

# a rebuild when the core's cache size changes (under obj_dir*, which the fork's tree ignores)
obj_dir_prod.stamp/dsb: FORCE
	@mkdir -p $(@D); [ "$$(cat $@ 2>/dev/null)" = "$(PROD_DSB)" ] || echo "$(PROD_DSB)" > $@
FORCE:

print-PC98_MAP_TESTS:
	@echo $(PC98_MAP_TESTS)
