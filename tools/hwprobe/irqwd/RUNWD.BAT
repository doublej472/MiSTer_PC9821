@ECHO OFF
REM ============================================================
REM  IRQWD - the masked-ack / request-withdraw capture.
REM  Fresh boot.  Run:  RUNWD        -> IRQWD.TXT
REM  Decode: python3 tools/hwprobe/irqwd/irqwd_decode.py IRQWD.TXT
REM  It masks one line at a time, triggers a request, polls the
REM  IRR until it latches, does the acking access, and reads the
REM  IRR again.  postack bit set = HOLD; clear = WITHDRAW.
REM  Nothing is delivered and no vector is touched, so the
REM  keyboard cannot be left disabled.  IRQ1 asks you to press a
REM  key (bounded wait; the prompt goes to the screen through
REM  stderr).  It saves and restores the master/slave IMRs, 0x0432
REM  and the calendar rate, and stops the OPNA timers.  When PIT
REM  channel 0 is not in mode 3 it is set to mode 3 for the IRQ0
REM  row, then written back with its mode and the count latched
REM  before (not the BIOS reload value, which cannot be read).
REM  A hang is a BEGIN: with no END: - the
REM  rows before it are still valid; power-cycle and send the file.
REM ============================================================
IF NOT EXIST IRQWD.COM GOTO NOPROG
IRQWD > IRQWD.TXT
ECHO.
ECHO IRQWD finished.  Copy IRQWD.TXT off the machine BEFORE the next boot.
GOTO END

:NOPROG
ECHO IRQWD.COM is not in this directory.
:END
