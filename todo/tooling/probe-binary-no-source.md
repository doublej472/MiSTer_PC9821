# Probe directories with a binary and no source.

- Status: **WORK**
- Theme: tooling

The sources of the probes `cgprobe`, `crtcpro`, `dostest`, `egcport`, `iobfix`, `logtime` and
`probe3` were pruned from the tree and live only in git history, while committed captures still name
some of them (`docs/probes/OPNA.TXT` and `docs/probes/GFX2.TXT` name `egcport`), so a capture cited
from one of them has no source to rebuild or review. **Done when:** each probe whose capture is still cited has its source back
under `tools/hwprobe/<name>/` (with its build line in `tools/hwprobe/README.md`) and
the others' captures are no longer cited.
