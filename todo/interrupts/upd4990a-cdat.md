# uPD4990A CDAT outside a shift.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

The core drives the calendar's
data-out low whenever no shift is running
(`pc9821_calendar.sv:72` `assign cdat      = shifting ? sreg[0] : 1'b0;`). The uPD4990A datasheet
gives DATA OUT the
1 Hz time pulse in register-hold mode (not re-fetched here); NP2kai models the shift only.
Software: a program that times one second from the calendar's data bit (port 0x33 bit 0) in hold
mode; none known. **Xe10 test:** a `/CAL` row: command HOLD, then sample port 0x33 bit
0 for 3 s with ARTIC times. **Done when:** the row is committed and CDAT follows it in hold mode,
with a fail-first case in `tb_pc9821_calendar` (expected levels and period from the row).
