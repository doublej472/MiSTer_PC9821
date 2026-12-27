# The EGC dword store in the 31 kHz vertical blank is slower than the machine's.

- Status: **WORK**
- Theme: video

On the Xe10 a dword store through the EGC in the 31 kHz vertical blank takes 183.6 ns
(`docs/probes/XAUTO2-XE10-GVST.TXT:414`, `EGCD_31V`, `pit=` median 231 counts per 512 stores; the same in
`docs/probes/XAUTO2-XE10-GVSTS.TXT` and `docs/probes/XAUTO2-XE10-GVSTS2.TXT`). The core takes 292
counts in every mode and phase, 26 % longer (`docs/probes/core/XAUTO2-CORE-8b39fce8e-s1-GVST.TXT`). In the
24 kHz blank the machine takes 270. Every other EGC store row is equal or faster on the core. The EGC is not
priced by the Xe10 class table, so this is the core's own speed in either CPU IO port timing. Affected: EGC fills and
copies in the blank; speed only.

The core does a dword as two word passes of about 10 clocks; meeting the machine needs 16 in all, so the passes
must overlap. The EGC path is also one of the tight timing paths, so weigh it against the fit.

**Done when:** a fail-first bench drives the store in the 31 kHz blank and expects 183.6 ns or less, the store
path meets it.
