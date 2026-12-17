#!/usr/bin/env bash
# z486's OWN Verilator suite (src/z486/tests), run against the vendored CPU: a plain copy of the
# z486 fork (AGENTS.md, "The CPU: fork first").
set -euo pipefail
cd "$(dirname "$0")/../.."

SUITE=src/z486/tests
LOG=${Z486_SUITE_LOG:-.build/z486-suite/protected_mode.log}
mkdir -p "$(dirname "$LOG")"
MIN_TESTS=${Z486_SUITE_MIN:-368}

command -v nasm >/dev/null || {
  echo "nasm is not installed: z486's suite assembles its own test programs" >&2
  exit 1
}

make -C "$SUITE" obj_dir/Vtb_protected_mode

set +e
( cd "$SUITE" && env -u SIM_PLUSARGS -u Z486_TESTBENCH -u Z486_ENABLE_X87 -u Z486_PC98_MAP \
    -u Z486_BIGMEM ./test_protected_mode.py --strict ) 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
set -e

PLAIN=$LOG.plain
sed -e 's/\x1b\[[0-9;]*m//g' "$LOG" > "$PLAIN"

[ "$rc" -eq 0 ] || {
  echo "FAIL: z486's protected-mode suite exited $rc; the failing test is in $PLAIN" >&2
  exit 1
}

# The suite has no program for the LOCK# output (the core leaves the CPU's lock output
# unconnected): lock_b2b, lock_b2b_inc, lock_desc_abit, lock_desc_abit_ctl, lock_ltr_busy,
# lock_ltr_busy_ctl, lock_rmw, lock_rmw_forms, lock_run_ctl, lock_tss_busy, lock_tss_busy_ctl,
# lock_tss_busy_rmw, lock_walker_ad, lock_walker_ad_ctl, lock_walker_ad_rmw and the PC-98-map
# lock_window are not run. Nor is a program for the code that runs untranslated after MOV CR0
# sets PG: it waits on the Xe10 capture todo/owner-decisions/cpusuite-silicon.md (row 6) names.
REQUIRED=(
  seg_limit_dcache_miss sreg_absent_gdt_load gp_double_fault_deliver div_cyrix_probe
  spec_fetch_cpl_leak wb_order_same_dst
  seg_verdict_real ed_stack_real mcb_walk_real
  div_edges divtest_ref cs_indirect_call flags_restore
  seg_limit_older_commit seg_limit_stall_d2
  aaa_halfcarry aas_halfborrow bittst_after_wide_shift ed_seg_limit_check
  enter_check_cross_pf neg_size_carry rcl_count shld_overflow
  partial_reg flag_sequences far_jump_pm far_jump_real smc_basic smc_same_line
  smc_store_patch_stress
  seg_limit_edge seg_stack_wrap_rm store_fwd_word store_fwd_word_rm
  rep_stosd_4k rep_stosd_16k rep_stosd_64k
  xadd_cmpxchg min_cmp min_xadd jcc_then_fault of_stack_vs_ds pe_cpl0 pe_cs_visible
  shl1_overflow
  merge_collision probe_arpl probe_bcd probe_bsf_bsr probe_invd probe_xchg
  cpl3_retry cpl3_call_retry cpl3_enter_retry cpl3_push_retry cpl3_pushw_retry
  expand_down_b_bit expand_down_stack pf_store_held pf_store_jcc
  shifter_stack_flags unreal_cs_cpl v86_user_page
  pf_irq_entry
  esc_db6_mem desc_table_limit desc_table_limit_pg desc_table_limit_task
  rmw_pf_flags_restart outer_ret_ss_fault
  insn_length_limit intr_withdrawn cs_limit_refetch
  nmi_ss_shadow nmi_nested_pending idt_limit idt_limit_pg cs_override_read_xo
  outer_ret_cs_accessed ts_short_limit_paths cs_limit_fetch_errcode cs_limit_xfer
  cs_limit_xfer_priv x87_absent_esc_mem
  pe_cs_visible_far
  nmi_tf_trap_pending
  tf_trap_at_fetch_fault tf_trap_at_page_fault split_write_clean_tlb2
  outer_ret_null_use de_contributory_df int_gate_limit_accessed
  contributory_then_pf rep_string_into_salc db_data_int_frame task_switch_cs_accessed
  rmw_pf_and_outer_esp16 smc_icache_fill_snoop_race smc_icache_patchq_overflow task_gate_fault_rf
  unaligned_rmw_hazard
)
if grep -qE "^[0-9]+ of the [0-9]+ passes were skipped, not run$" "$PLAIN"; then
  echo "FAIL: $(grep -E 'passes were skipped, not run$' "$PLAIN"); see $PLAIN" >&2
  exit 1
fi
for name in "${REQUIRED[@]}"; do
  grep -qE "^PASS +${name}([[:space:]]|$)" "$PLAIN" || {
    echo "FAIL: the suite did not run and pass $name" >&2
    exit 1
  }
done
summary=$(sed -n 's/^Summary: \([0-9]*\)\/\([0-9]*\) tests passed (\(100\.0%\))$/\1 \2/p' "$PLAIN")
[ -n "$summary" ] || {
  echo "FAIL: the suite did not report 100.0% (see $PLAIN)" >&2
  exit 1
}
read -r passed total <<<"$summary"
[ "$total" -ge "$MIN_TESTS" ] || {
  echo "FAIL: the suite ran only $total test(s) (< $MIN_TESTS)" >&2
  exit 1
}

named=$(IFS=,; echo "${REQUIRED[*]}")
echo "Z486 PROTECTED-MODE SUITE: PASS ($passed/$total, incl. ${named//,/, })"

# The same suite at the data-cache size the core instantiates, then the fork's PC-98-map programs at
# that size in the fork's four modes (src/z486/tests/Makefile test-pc98-map). The bench's default is
# not the shipped size, and the instruction cache's size is not a bench parameter (owed to the fork).
[ "${Z486_SUITE_PROD:-1}" = 1 ] || exit 0
PROD_DSB=$(sed -n 's/^localparam DCACHE_SET_BITS = \([0-9]*\);.*/\1/p' z486_mister.sv)
[ -n "$PROD_DSB" ] || { echo "FAIL: no DCACHE_SET_BITS localparam in z486_mister.sv" >&2; exit 1; }
PMK=$(pwd)/tests/pc9821/z486_prod.mk
make -C "$SUITE" -f Makefile -f "$PMK" JOBS="${JOBS:-4}" PROD_DSB="$PROD_DSB" obj_dir_prod/Vtb_protected_mode obj_dir_prod98/Vtb_protected_mode
PLOG=${LOG%.log}.prod.log
set +e
( cd "$SUITE" && env -u SIM_PLUSARGS -u Z486_ENABLE_X87 -u Z486_PC98_MAP -u Z486_BIGMEM \
    Z486_TESTBENCH="$(pwd)/obj_dir_prod/Vtb_protected_mode" ./test_protected_mode.py --strict ) > "$PLOG" 2>&1
rc=$?
set -e
sed -i -e 's/\x1b\[[0-9;]*m//g' "$PLOG"
psum=$(sed -n 's/^Summary: \([0-9]*\)\/\([0-9]*\) tests passed (100\.0%)$/\1 \2/p' "$PLOG")
if [ "$rc" -ne 0 ] || [ -z "$psum" ] || [ "${psum#* }" != "$total" ]; then
  echo "FAIL: the suite at DCACHE_SET_BITS=$PROD_DSB (the core's) did not pass all $total tests (see $PLOG)" >&2
  exit 1
fi
P98=$(make -s -C "$SUITE" -f Makefile -f "$PMK" print-PC98_MAP_TESTS)
for mode in "" "+no_line_fill" "+zero_wait" "+zero_wait +no_line_fill"; do
  set +e
  ( cd "$SUITE" && env -u Z486_ENABLE_X87 -u Z486_BIGMEM SIM_PLUSARGS="$mode" Z486_PC98_MAP=1 \
      Z486_TESTBENCH="$(pwd)/obj_dir_prod98/Vtb_protected_mode" ./test_protected_mode.py --strict $P98 ) >> "$PLOG" 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "FAIL: the PC-98-map programs at DCACHE_SET_BITS=$PROD_DSB failed in mode '${mode:-default}' (see $PLOG)" >&2
    exit 1
  fi
done
echo "Z486 SUITE AT THE CORE'S DCACHE_SET_BITS=$PROD_DSB: PASS (${psum% *}/$total; PC-98 map $(echo $P98 | wc -w) programs x 4 modes)"
