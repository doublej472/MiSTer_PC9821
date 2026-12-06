@ECHO OFF
REM ADPCMB: the YM2608 ADPCM-B fed by the CPU and the -86 select 000 on it,
REM FM channel 4 and register 0x22 (the LFO) while the -86 extension
REM (0xA460 bit 0) is closed, from the line out. Writes ADPCMB.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 2 minutes of sound: 68 segments of 1.4 to 2.0 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes 0x188-0x18E (FM channels 1 and 4, the LFO, 0x29, the ADPCM-B),
REM 0xA460 (bit 0; bits 1:0 put back as found at the end), 0xA466 (every
REM line left at attenuation 0), the 8259 slave IMR (replayed) and the -86
REM PCM ports 0xA468-0xA46C.

IF NOT EXIST ADPCMB.COM GOTO NOPROG
ECHO Running ADPCMB (about 2 minutes; recorder on, level set)...
ADPCMB > ADPCMB.TXT
ECHO.
FIND "ADPCMB DONE" ADPCMB.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO ADPCMB DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back ADPCMB.TXT and the recording.
GOTO END

:NOPROG
ECHO ADPCMB.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO ADPCMB did not reach its DONE line. The LAST "SEG nn" line in
ECHO ADPCMB.TXT names where it stopped; bring ADPCMB.TXT back anyway.

:END
