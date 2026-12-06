@ECHO OFF
REM PCMVOL2: the PC-9801-86 0xA466 line selects against the FM, the SSG,
REM the rhythm and the PCM, from the line out (todo item 298).
REM Writes PCMVOL2.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 3 minutes 35 seconds of sound: 153 segments of 1.4 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes only 0x188/0x18A (the FM, SSG and rhythm, every source silenced), the
REM 8259 slave IMR (replayed) and the -86 PCM ports 0xA466-0xA46C; 0xA460
REM is only read. Every 0xA466 line is left at attenuation 0.

IF NOT EXIST PCMVOL2.COM GOTO NOPROG
ECHO Running PCMVOL2 (about 3 minutes 35 seconds; recorder on, level set)...
PCMVOL2 > PCMVOL2.TXT
ECHO.
FIND "PCMVOL2 DONE" PCMVOL2.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO PCMVOL2 DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back PCMVOL2.TXT and the recording.
GOTO END

:NOPROG
ECHO PCMVOL2.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO PCMVOL2 did not reach its DONE line. The LAST "SEG nn" line in
ECHO PCMVOL2.TXT names where it stopped; bring PCMVOL2.TXT back anyway.

:END
