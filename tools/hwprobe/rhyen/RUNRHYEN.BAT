@ECHO OFF
REM RHYEN: what the PC-9801-86 extension enable (0xA460 bit 0) does to the
REM YM2608 rhythm and to FM registers 0xB4 and 0x29, from the line out.
REM Writes RHYEN.TXT here.
REM Recorder already running on the LINE OUT, level already set (README.TXT).
REM About 1 minute 20 seconds of sound: 47 segments of 1.6 s each.
REM The first sound is a 2756 Hz tone (SEG 00, the start marker).
REM Writes 0x188-0x18E (FM channels 1 and 4, the rhythm, 0x29), 0xA460
REM (bit 0; bits 1:0 put back as found at the end), the 8259 slave IMR
REM (replayed) and the -86 PCM ports 0xA466-0xA46C. Every 0xA466 line is
REM left at attenuation 0.

IF NOT EXIST RHYEN.COM GOTO NOPROG
ECHO Running RHYEN (about 1 minute 20 seconds; recorder on, level set)...
RHYEN > RHYEN.TXT
ECHO.
FIND "RHYEN DONE" RHYEN.TXT > NUL
IF ERRORLEVEL 1 GOTO INCOMPLETE
ECHO RHYEN DONE - wait 2 seconds, then stop the recorder.
ECHO Bring back RHYEN.TXT and the recording.
GOTO END

:NOPROG
ECHO RHYEN.COM is not in this directory.
GOTO END

:INCOMPLETE
ECHO RHYEN did not reach its DONE line. The LAST "SEG nn" line in
ECHO RHYEN.TXT names where it stopped; bring RHYEN.TXT back anyway.

:END
