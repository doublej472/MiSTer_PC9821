# The pll_hdmi deploy gate of tools/mister/mister_load.sh and tools/mister/deploy_mister.sh, sourced from the repository root.
# Deploy floor for the framework pll_hdmi setup margin: docs/dev/fitting.md ("Timing and area facts").
HDMI_FLOOR=$(python3 tools/fit/fit_metrics.py --print-hdmi-floor 2>/dev/null || echo -0.35)

hdmi_gate() {
    local timing=$1 rbf=${2:-} margin tns clock seed rsum wedge fields
    if [ ! -f "$timing" ]; then
        echo "  no $timing: this RBF's pll_hdmi margin is NOT recorded"
        echo "    (a pre-guard build, or an RBF copied here without its timing record)"
        return 0
    fi
    fields=$(python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    assert isinstance(d, dict), "not a JSON object"
    v = d.get("hdmi_setup", d.get("other_setup"))
    t = d.get("hdmi_tns", d.get("other_tns"))
    f = lambda x: "-" if x is None else "%.3f" % float(x)
    s = lambda x: "-" if x in (None, "") else str(x).replace("\t", " ")
    print("\t".join(["ok", f(v), f(t), s(d.get("other_clock", "pll_hdmi")), s(d.get("seed")),
                     s(d.get("rbf_sha256")), s(d.get("wedge_class"))]))
except Exception as e:
    print("bad\t" + str(e).replace("\t", " ").replace(chr(10), " ")[:120])' "$timing" 2>&1)
    if [ "${fields%%$'\t'*}" != "ok" ]; then
        echo "ERROR: $timing cannot be read (${fields#*$'\t'}): the RBF's pll_hdmi margin is unknown." >&2
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: deploying it unchecked" >&2
            return 0
        fi
        echo "       Refusing to deploy it (rewrite the record with tools/fit/fit_metrics.py" >&2
        echo "       --write-artifact, or pass --allow-marginal-hdmi and say why)." >&2
        return 1
    fi
    IFS=$'\t' read -r _ margin tns clock seed rsum wedge <<< "$fields"
    if [ "$rsum" != "-" ] && [ -n "$rbf" ]; then
        local have
        have=$(sha256sum "$rbf" | awk '{print $1}')
        if [ "$have" != "$rsum" ]; then
            echo "ERROR: $timing describes another RBF (rbf_sha256 $rsum," >&2
            echo "       $rbf is $have): its margin says nothing about this placement." >&2
            if [ "$allow_marginal_hdmi" = "1" ]; then
                echo "  WARNING: --allow-marginal-hdmi: deploying it unchecked" >&2
                return 0
            fi
            echo "       Refusing to deploy it. Copy the RBF together with its own" >&2
            echo "       artifact-timing.json, or pass --allow-marginal-hdmi and say why." >&2
            return 1
        fi
        echo "  timing record matches this RBF (sha256)"
    elif [ "$rsum" = "-" ]; then
        echo "  $timing does not name its RBF (no rbf_sha256): it is trusted to describe this one"
    fi
    if [ "$wedge" = "1" ]; then
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: this placement is in the load-wedge class" >&2
            echo "  (docs/dev/fitting.md); deploy it only with a passed load screen." >&2
        else
            echo "ERROR: this fit's framework clocks sit on the global lines of every seed that" >&2
            echo "       wedged the scaler on load (h2f_user0_clk GCLK9, h2f_rst_n GCLK10," >&2
            echo "       FPGA_CLK2_50 GCLK11: docs/dev/fitting.md, \"The load-wedge class\")." >&2
            echo "       Refusing to deploy it. Deploy another seed (tools/fit/seed_sweep.py --report" >&2
            echo "       flags this class), or pass --allow-marginal-hdmi after a passed load screen." >&2
            return 1
        fi
    fi
    if [ "$margin" = "-" ]; then
        echo "  $timing records no pll_hdmi margin: cannot check it"
        return 0
    fi
    [ "$tns" = "-" ] && tns="not recorded"
    [ "$seed" = "-" ] && seed="not recorded"
    echo "  pll_hdmi margin ${margin} ns (TNS ${tns} ns, ${clock};" \
         "seed ${seed}), deploy floor ${HDMI_FLOOR} ns"
    if ! awk -v v="$margin" -v f="$HDMI_FLOOR" 'BEGIN { exit !(v + 0 < f + 0) }'; then
        echo "  clears the ${HDMI_FLOOR} ns deploy floor"
        return 0
    fi
    if [ "$allow_marginal_hdmi" = "1" ]; then
        echo "  WARNING: --allow-marginal-hdmi: ${margin} ns is below the ${HDMI_FLOOR} ns" >&2
        echo "  deploy floor; this placement may wedge the HDMI scaler on load. Hardware-test" >&2
        echo "  it and record why it was accepted - do not widen the floor silently." >&2
        return 0
    fi
    echo "ERROR: this fit's framework pll_hdmi setup slack is ${margin} ns, below the" >&2
    echo "       ${HDMI_FLOOR} ns deploy floor. A seed in that band can wedge the scaler on" >&2
    echo "       load: the card then cannot screenshot even the Menu core until it is" >&2
    echo "       rebooted. Refusing to deploy it. Deploy a seed that clears the floor:" >&2
    echo "         python3 tools/fit/seed_sweep.py --dir <sweep> --report --min-seeds 6" >&2
    echo "         cp <sweep>/seedNNN/output_files/z486_mister.rbf output_files/" >&2
    echo "         cp <sweep>/seedNNN/output_files/artifact-timing.json output_files/" >&2
    echo "         cp <sweep>/seedNNN/output_files/fit-source.sha256 output_files/" >&2
    echo "       or pass --allow-marginal-hdmi to deploy this one anyway (and say why)." >&2
    return 1
}
