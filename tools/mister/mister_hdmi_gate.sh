# The pll_hdmi, SDRAM I/O, and 4-corner hold/removal/MPW deploy gate of
# tools/mister/mister_load.sh and tools/mister/deploy_mister.sh, sourced from the repository root.
HDMI_FLOOR=$(python3 tools/profile/fit_metrics.py --print-hdmi-floor 2>/dev/null || echo -0.35)
SDRAM_IO_FLOOR=$(python3 tools/profile/fit_metrics.py --print-sdram-io-floor 2>/dev/null || echo 0)

hdmi_gate() {
    local timing=$1 rbf=${2:-} margin tns clock seed rsum wedge sio sio_where
    local mc_hold mc_hold_w mc_rem mc_rem_w mc_mpw mc_mpw_w fields
    if [ ! -f "$timing" ]; then
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: no $timing; deploying unchecked" >&2
            return 0
        fi
        echo "ERROR: no $timing: this RBF's pll_hdmi and SDRAM I/O margins are NOT recorded." >&2
        echo "       Refusing to deploy it. Copy the RBF together with its artifact-timing.json," >&2
        echo "       or pass --allow-marginal-hdmi and say why." >&2
        return 1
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
    print("\t".join([
        "ok", f(v), f(t), s(d.get("other_clock", "pll_hdmi")), s(d.get("seed")),
        s(d.get("rbf_sha256")), s(d.get("wedge_class")),
        f(d.get("sdram_io_min")), s(d.get("sdram_io_worst")),
        f(d.get("mc_hold_min")), s(d.get("mc_hold_worst")),
        f(d.get("mc_removal_min")), s(d.get("mc_removal_worst")),
        f(d.get("mc_mpw_min")), s(d.get("mc_mpw_worst")),
    ]))
except Exception as e:
    print("bad\t" + str(e).replace("\t", " ").replace(chr(10), " ")[:120])' "$timing" 2>&1)
    if [ "${fields%%$'\t'*}" != "ok" ]; then
        echo "ERROR: $timing cannot be read (${fields#*$'\t'}): the RBF's timing margins are unknown." >&2
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: deploying it unchecked" >&2
            return 0
        fi
        echo "       Refusing to deploy it (rewrite the record with tools/profile/fit_metrics.py" >&2
        echo "       --write-artifact, or pass --allow-marginal-hdmi and say why)." >&2
        return 1
    fi
    IFS=$'\t' read -r _ margin tns clock seed rsum wedge sio sio_where \
        mc_hold mc_hold_w mc_rem mc_rem_w mc_mpw mc_mpw_w <<< "$fields"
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
            echo "  WARNING: --allow-marginal-hdmi: this placement is in the load-wedge class;" >&2
            echo "  deploy it only with a passed load screen." >&2
        else
            echo "ERROR: this fit's framework clocks sit on the global lines of every seed that" >&2
            echo "       wedged the scaler on load (h2f_user0_clk GCLK9, h2f_rst_n GCLK10," >&2
            echo "       FPGA_CLK2_50 GCLK11)." >&2
            echo "       Refusing to deploy it. Build another seed, or pass --allow-marginal-hdmi" >&2
            echo "       after a passed load screen." >&2
            return 1
        fi
    fi

    # 1. Framework pll_hdmi setup margin.
    if [ "$margin" = "-" ]; then
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: $timing records no pll_hdmi margin" >&2
        else
            echo "ERROR: $timing records no pll_hdmi margin: refusing to deploy unchecked." >&2
            echo "       Rewrite with tools/profile/fit_metrics.py --write-artifact, or pass" >&2
            echo "       --allow-marginal-hdmi and say why." >&2
            return 1
        fi
    else
        [ "$tns" = "-" ] && tns="not recorded"
        [ "$seed" = "-" ] && seed="not recorded"
        echo "  pll_hdmi margin ${margin} ns (TNS ${tns} ns, ${clock};" \
             "seed ${seed}), deploy floor ${HDMI_FLOOR} ns"
        if awk -v v="$margin" -v f="$HDMI_FLOOR" 'BEGIN { exit !(v + 0 < f + 0) }'; then
            if [ "$allow_marginal_hdmi" = "1" ]; then
                echo "  WARNING: --allow-marginal-hdmi: ${margin} ns is below the ${HDMI_FLOOR} ns" >&2
                echo "  deploy floor; this placement may wedge the HDMI scaler on load. Hardware-test" >&2
                echo "  it and record why it was accepted - do not widen the floor silently." >&2
            else
                echo "ERROR: this fit's framework pll_hdmi setup slack is ${margin} ns, below the" >&2
                echo "       ${HDMI_FLOOR} ns deploy floor. A seed in that band can wedge the scaler on" >&2
                echo "       load: the card then cannot screenshot even the Menu core until it is" >&2
                echo "       rebooted. Refusing to deploy it. Build or select a seed that clears the floor:" >&2
                echo "         python3 tools/build.py --seed <N>" >&2
                echo "         python3 tools/profile/fit_metrics.py ." >&2
                echo "       or pass --allow-marginal-hdmi to deploy this one anyway (and say why)." >&2
                return 1
            fi
        else
            echo "  clears the ${HDMI_FLOOR} ns deploy floor"
        fi
    fi

    # 2. SDRAM I/O 4-corner floor (>= SDRAM_IO_FLOOR = 0.0 ns).
    if [ "$sio" = "-" ]; then
        if [ "$allow_marginal_hdmi" = "1" ]; then
            echo "  WARNING: --allow-marginal-hdmi: $timing records no sdram_io_min margin" >&2
        else
            echo "ERROR: $timing records no sdram_io_min margin: SDRAM I/O corner timing is unknown." >&2
            echo "       Refusing to deploy it (rebuild with tools/build.py, or pass" >&2
            echo "       --allow-marginal-hdmi and say why)." >&2
            return 1
        fi
    else
        echo "  SDRAM I/O min ${sio} ns (${sio_where}), deploy floor ${SDRAM_IO_FLOOR} ns"
        if awk -v v="$sio" -v f="$SDRAM_IO_FLOOR" 'BEGIN { exit !(v + 0 < f + 0) }'; then
            if [ "$allow_marginal_hdmi" = "1" ]; then
                echo "  WARNING: --allow-marginal-hdmi: SDRAM I/O min ${sio} ns (${sio_where})" >&2
                echo "  is below the ${SDRAM_IO_FLOOR} ns floor." >&2
            else
                echo "ERROR: this fit's SDRAM I/O worst corner slack is ${sio} ns (${sio_where})," >&2
                echo "       below the ${SDRAM_IO_FLOOR} ns deploy floor. Refusing to deploy it." >&2
                echo "       Pass --allow-marginal-hdmi to override (and say why)." >&2
                return 1
            fi
        else
            echo "  clears the ${SDRAM_IO_FLOOR} ns SDRAM I/O floor"
        fi
    fi

    # 3. 4-corner hold, removal, and minimum pulse width across all clocks (when recorded).
    local label val where
    for pair in "hold:${mc_hold}:${mc_hold_w}" "removal:${mc_rem}:${mc_rem_w}" "mpw:${mc_mpw}:${mc_mpw_w}"; do
        IFS=: read -r label val where <<< "$pair"
        if [ "$val" != "-" ]; then
            if awk -v v="$val" 'BEGIN { exit !(v + 0 < 0.0) }'; then
                if [ "$allow_marginal_hdmi" = "1" ]; then
                    echo "  WARNING: --allow-marginal-hdmi: 4-corner ${label} slack ${val} ns (${where}) < 0 ns" >&2
                else
                    echo "ERROR: 4-corner ${label} slack is ${val} ns (${where}), below 0.0 ns." >&2
                    echo "       Refusing to deploy it. Pass --allow-marginal-hdmi to override (and say why)." >&2
                    return 1
                fi
            fi
        fi
    done

    return 0
}
