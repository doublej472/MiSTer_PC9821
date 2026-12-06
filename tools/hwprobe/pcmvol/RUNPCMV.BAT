@ECHO OFF
REM PCMVOL: the PC-9801-86 PCM volume register 0xA466, measured from the
REM line out (todo item 298). Writes PCMVOL.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 2 minutes 15 seconds of sound: 94 segments of 1.4 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes only 0x188/0x18A (FM reference, every source silenced), the
REM 8259 slave IMR (replayed) and the -86 PCM ports 0xA466-0xA46C; 0xA460
REM is only read. Reboot before using sound software afterwards.

IF NOT EXIST PCMVOL.COM GOTO NOPROG
ECHO Running PCMVOL (about 2 minutes 15 seconds; recorder on, level set)...
PCMVOL > PCMVOL.TXT
ECHO.
FIND "PCMVOL DONE" PCMVOL.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO PCMVOL DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back PCMVOL.TXT and the recording.
GOTO END

:NOPROG
ECHO PCMVOL.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO PCMVOL did not reach its DONE line. The LAST "SEG nn" line in
ECHO PCMVOL.TXT names where it stopped; bring PCMVOL.TXT back anyway.

:END
