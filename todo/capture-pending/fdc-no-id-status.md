# FDC: an MFM READ ID on an FM track.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

On the Xe10 an MFM READ ID on cylinder 76, which `FMFMT76` formatted in FM, gives no interrupt within the probe's
3 s, and the controller then takes no command byte (`docs/probes/XE10FD-XE10-FDW.TXT` `NOIDRID76 end=T`, then
`NOIDRD76` and `FMRID76` `end=C`). The core answers MA after two index pulses, as for a cylinder with no format
(`NOIDRID78`, which both answer `st0=40 st1=01`). A 3 s limit cannot tell a hung controller from a long search.

**Xe10 test:** the `NOIDRID76` row with a 30 s limit, MSR read every 100 ms, then a DOR reset and SENSE INTERRUPT
STATUS: whether an answer comes, and what MSR shows meanwhile.

**Done when:** the row is captured and the core follows it with a fail-first `tb_pc9821_fdc_xfdw` row, or the
answer is listed in `docs/dev/known-differences.md`.
