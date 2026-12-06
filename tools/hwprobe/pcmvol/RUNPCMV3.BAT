@ECHO OFF
REM PCMVOL3: the PC-9801-86 rhythm's enable, then 0xA466 select 000 and
REM the other line selects against the rhythm, from the line out (todo
REM item 298). Writes PCMVOL3.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 1 minute 50 seconds of sound: 76 segments of 1.4 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes 0x188/0x18A (the FM and rhythm, 0x29 and 0x2D once each), 0xA460
REM (bit 0 set, put back as found at the end), the
REM 8259 slave IMR (replayed) and the -86 PCM ports 0xA466-0xA46C.
REM Every 0xA466 line is left at attenuation 0.

IF NOT EXIST PCMVOL3.COM GOTO NOPROG
ECHO Running PCMVOL3 (about 1 minute 50 seconds; recorder on, level set)...
PCMVOL3 > PCMVOL3.TXT
ECHO.
FIND "PCMVOL3 DONE" PCMVOL3.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO PCMVOL3 DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back PCMVOL3.TXT and the recording.
GOTO END

:NOPROG
ECHO PCMVOL3.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO PCMVOL3 did not reach its DONE line. The LAST "SEG nn" line in
ECHO PCMVOL3.TXT names where it stopped; bring PCMVOL3.TXT back anyway.

:END
