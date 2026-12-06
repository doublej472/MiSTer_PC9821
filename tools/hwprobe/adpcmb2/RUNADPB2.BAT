@ECHO OFF
REM ADPCMB2: the YM2608 ADPCM-B fed by the CPU on the -86 board: what its
REM BRDY flag means, three paced feeds and the BRDY feed, and the level and
REM select 000 on each, from the line out. Writes ADPCMB2.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 2.5 minutes of sound: 81 segments of 0.5 to 2.0 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes 0x188-0x18E (FM channel 1, Timer A, 0x29, the ADPCM-B), 0xA460
REM (bit 0; bits 1:0 put back as found at the end), 0xA466 (every line left
REM at attenuation 0), the 8259 slave IMR (replayed) and the -86 PCM ports
REM 0xA468-0xA46C.

IF NOT EXIST ADPCMB2.COM GOTO NOPROG
ECHO Running ADPCMB2 (about 2.5 minutes; recorder on, level set)...
ADPCMB2 > ADPCMB2.TXT
ECHO.
FIND "ADPCMB2 DONE" ADPCMB2.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO ADPCMB2 DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back ADPCMB2.TXT and the recording.
GOTO END

:NOPROG
ECHO ADPCMB2.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO ADPCMB2 did not reach its DONE line. The LAST "SEG nn" line in
ECHO ADPCMB2.TXT names where it stopped; bring ADPCMB2.TXT back anyway.

:END
