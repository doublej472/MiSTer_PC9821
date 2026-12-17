# XE10Z on the current core.

- Status: **WORK**
- Theme: reverification

The Xe10's XE10Z capture
(`docs/probes/XE10Z-XE10.TXT`) was compared only with a core run that predates the fixes it led
to (`docs/probes/core/XE10Z-CORE-rs-8b71a248-s6.TXT`): the 0x841E store (`f184dcc80`), READ
NATIVE MAX (`af56bb2d6`, `8d51d8740`), the MPU clock-to-host dither (`d40b39a08`), the calendar
TIME SET folds (`25cdb2382`), the port 0x29 DMA bounds (`5181cc8cd`) and the z486 SAL re-vendor
were each checked only by a bench. `xe10z_decode.py` states each row against the STEP-Z0 core
model (its docstring), so a correct current core reads DIFFERS on D29, SDIP bit 1, NMX, the
dithered MPU rows and the CAL rows the fixes moved: "no difference" cannot be read from it
today. **Run.** `tools/hwprobe/xe10z/xe10z.com` (sha256 bf45714c,
`make -C tools/hwprobe xe10z/xe10z.com`) on a copy of a plain-DOS image (the kit
`mkxe10z.py` builds, or any plain-DOS disk; no drivers, the MPU-PC98II fitted: UART mode `MIDI`
or MT32-pi `On`, as the STEP-Z0 run), loaded as `docs/dev/mister-testing.md` describes, then
`XE10Z > XE10Z.TXT` (about 40 s; `RUNZ.BAT`), the file read back from the image copy; it must
end `XE10Z DONE` and the CAL section puts the clock back. Keep the build id in the name
(`XE10Z-CORE-<build>.TXT`). **Expected on the current core** (the Xe10's rows,
`XE10Z-XE10.TXT`): SAL 200 rows, 200 SAME-AS-SHL (the fork's /6 OF fix; `:3-202`); D29
`00 0C 0C 8C 8E 86 86 50` (`:204-206` packed bounds); SDIP every `got == wrote` in both banks,
bit 1 included (`:208-214`); NMX `F8 ... err=04` for dh E0 (st0=50) and A0 (st0=51)
(`:218-219`; :220 is `END:NMX`), the capacity words being the drive's own; MPU the 4-phase intervals (v=05 one
extra in four, `:224-230`); CAL r0/r1/r2 of each of the 14 patterns equal to the Xe10's, byte
for byte (`:233-247`, the folds of `docs/dev/calendar.md`). Not expected to match: the SDIP
`was=`/`back=` values, NMX capacity words and the ID row, the ARTIC counts of the MPU interval
(the Xe10's internal clock is 1524 ARTIC ticks, 4.96 ms, against the core's 1536, 5.000 ms; the sequence of extras, not
the length, is compared), `CAL live` and `CAL restore`. `todo/audio/mpu-midi-wire.md` holds the MIDI wire and the
dither's origin (the Xe10's rotations 0, 1|3, 3, 3, 0|2, 2 per row), `todo/capture-pending/upd4990a-time-set.md` the folds XE10Z
does not set; those rows may differ. The vendored CPU is the six-stage core (`todo/cpu/six-stage-merge.md`); the core-side runs named here are made on it, and core runs on earlier CPUs compare nothing about it. **Done when:** (1) `xe10z_decode.py` gains a compare mode
(two captures, core then machine) that prints, per section and row, whether the core's verdict,
or for CAL/SDIP/D29/NMX the decoded fields listed above, equal the machine's, exits non-zero on
any difference, and has `--selftest` rows planted from the step-Z0 capture (differences found)
and from a copy of the Xe10 capture (none); the decoder docstring's models describe the current
core (its SAL paragraph no longer says the vendored z486 leaves OF unchanged for /6; the
D29/SDIP/NMX/MPU/CAL 'core' models are the post-fix ones) and the `xe10z.s` header lists every
row the probe runs, the SDIP 0x851E (bank B, bit 4) round trip included; `tools/hwprobe/README.md`'s XE10Z
expectation for the core reads SAME-AS-SHL on /6 (it still says DIFF on OF) and lists the
0x851E row; and `pc9821_mpu.sv`'s comment cites the row for about 5 ms (1523-1524 ARTIC ticks,
4.96 ms; whether the card's clock or the ARTIC is off is not resolved) and NP2kai for the exact
5 ms; (2) the capture of a build of the current tree is
committed as `docs/probes/core/XE10Z-CORE-<build>.TXT` with its row in `docs/probes/README.md`
(the STEP-Z0 capture stays as the before); (3) the compare reports no difference except the
excused rows above; any other differing row becomes its own item, and a row only a bench covered
is added to the owning bench's cited rows. A capture that differs on a fix's own row (for
instance `err=04` absent) means the integrated core does not follow the bench-tested unit: fix
with a bench that fails on that capture's value.
