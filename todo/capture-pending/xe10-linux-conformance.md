# The GDC and EGC conformance suites on the Xe10 under Linux.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The DOS run of `pc98-gdc-tests-v1.0-rc6` locked up the Xe10 in `GDCDRAW`, and every `GDCRDX` row and most
`GDCRDAT` rows ended in ERROR on both sides (`docs/probes/gdc-conformance/README.md`). The suites now run as Linux
rows with a bounded wait and a GDC recovery after each case (`docs/dev/xe10-linux.md`, "The conformance suites"):
3,919 GDC cases in twelve row files and 263 EGC cases. The core's run of the same row files is
`python3 tools/xe10/xe10conf.py --core`.

**Xe10 test:**

```
XE10_SSH=<user@machine> XE10_SSH_OPTS="-o ServerAliveInterval=5 -o ServerAliveCountMax=6" \
  python3 tools/xe10/xe10conf.py
```

Then `python3 tools/xe10/xe10conf.py --core`, `--diff`, and `--vs-csv xe10` to check the rebuilt stimulus against
the DOS capture.

**Done when:** the thirteen `docs/probes/LNX-XE10-CONF_*.TXT` captures are committed, each case that differs from
the core has a todo item or a fix, and the cases that timed out are listed in `docs/probes/gdc-conformance/README.md`.
