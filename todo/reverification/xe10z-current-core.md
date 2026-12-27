# XE10Z on the current core.

- Status: **WORK**
- Theme: reverification

The Xe10's XE10Z capture (`docs/probes/XE10Z-XE10.TXT`) was compared only with a core run older than the fixes
it led to (`docs/probes/core/XE10Z-CORE-rs-8b71a248-s6.TXT`): SAL, the 0x841E store, READ NATIVE MAX, the MPU
clock-to-host dither, the TIME SET folds and the port 0x29 bounds. Each fix was checked by a bench only.
`xe10z_decode.py` still models that old core, so it cannot show "no difference".

**Steps:**

1. Give `xe10z_decode.py` a compare mode (core, machine) that exits non-zero on a difference, with
   `--selftest` rows; update its models, the `xe10z.s` header and the XE10Z text in `tools/hwprobe/README.md`
   (SAL /6 is now SAME-AS-SHL; the 0x851E bank-B row is missing).
2. On a MiSTer, with the MPU-PC98II fitted, run `tools/hwprobe/xe10z/xe10z.com` (sha256 bf45714c) from a plain
   DOS: `XE10Z > XE10Z.TXT`, about 40 s. Commit it as `docs/probes/core/XE10Z-CORE-<build>.TXT`.
3. Cite the capture in `pc9821_mpu.sv` for about 5 ms (1523-1524 ARTIC ticks, 4.96 ms) and NP2kai for exactly
   5 ms.

**Expected**, from the Xe10's rows: SAL 200 rows SAME-AS-SHL; D29 `00 0C 0C 8C 8E 86 86 50`; every SDIP `got`
= `wrote`; NMX `err=04` for dh E0 (st0=50) and A0 (st0=51); MPU v=05 one extra in four; the CAL reads of all
14 patterns byte for byte.

**May differ:** the SDIP `was=` and `back=` values, the NMX capacity and ID, the MPU interval's length (1524
ticks against 1536), `CAL live` and `CAL restore`. The dither's origin is `todo/audio/mpu-midi-wire.md`; the
folds XE10Z does not set are in `docs/dev/calendar.md`.

**Done when:** the compare reports only those differences; any other is its own item or a fix with a bench
that fails on the captured value.
