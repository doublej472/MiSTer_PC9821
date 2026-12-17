# Core runs of the same binary owed for the remaining kits.

- Status: **WORK**
- Theme: probe-corrections

The hwprobe rule runs a binary on the core first and commits that run beside the Xe10's
(`tools/hwprobe/README.md`). No core capture is committed for GDCRUN, GVST, KBDK, DMAROUTE, IDE640,
IRQWD, A20MAP, the PEGCW kit and probe2 `/WIPE`, nor for the XE10A audio rows outside
`XAUD-CORE-batch1-*`; the benches and trade rows built on those captures compare the machine with
RTL, not with the core's own run. No Xe10 time is needed. Other probes' core runs are in
`todo/capture-pending/core-probe-runs.md`, `todo/capture-pending/audio-probe-core-runs.md` and
`todo/capture-pending/cpusuite-triage.md`.
**Done when:** each run is committed under `docs/probes/core/` with its build id and a
`docs/probes/core/README.md` row, and compared with its decoder's `--compare` (or by hand where
there is none), every difference named in the item that owns the row.
