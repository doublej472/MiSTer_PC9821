# MPU status port: the idle byte by card model.

- Status: **CAPTURE-PENDING**
- Theme: audio

`pc9821_mpu.sv` and
`tb_pc9821_mpu`, `tb_pc9821_mpu_system` and the `mputest_decode.py` selftest read the status
port as NP2kai's MPU-PC98II (`ret = mpu98.status`: idle 0x80, bits 5-0 clear). The Xe10's own
card, the older MPU-PC98, reads bits 7-6 = 10 idle and 0xFF while busy
(`docs/probes/MPUTEST-XE10.TXT:42` `FIFOST FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF`); its
idle bits 5-0 differ between the two DETECT reads
(`docs/probes/MPUTEST-XE10-BYTES.TXT:24` `PORT base=E0D0 st=BF dat=FE` against
`docs/probes/MPUTEST-XE10.TXT:24` `PORT base=E0D0 st=84 dat=04`), each matching the data port's
last byte, so they look undriven rather than set as the Roland MPU-401 sets them; a row that
reads the idle status many times after different data-port and bus values settles them. The core models the MPU-PC98II, which has not been measured
(`todo/audio/mpu-uart-exit.md` and `todo/audio/mpu-midi-wire.md`). **Done when:** an MPUTEST run on an MPU-PC98II
(or MPU-401) records the idle and busy status bytes, and the RTL and benches follow it (or the
benches mask the status to bits 7-6 and the claim says the low six bits are NP2kai's).
