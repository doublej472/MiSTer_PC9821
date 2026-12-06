#!/usr/bin/env bash
# The unit tier: every Verilator bench, the diagnostic boot and z486's own suite.
#
#   tools/bench.py --all              every Verilator unit bench in the manifest
#   tests/pc9821/run_boot.sh          the diagnostic-pack boot tier
#   tests/pc9821/run_z486_suite.sh    z486's own protected-mode suite
set -euo pipefail
cd "$(dirname "$0")/../.."

python3 tools/bench.py --all
bash tests/pc9821/run_boot.sh
bash tests/pc9821/run_z486_suite.sh
