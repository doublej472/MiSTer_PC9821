@ECHO OFF
REM RUNFLIP.BAT - run the 0xA4 display-page flip latch-timing probe.
REM
REM Copy FLIPPRO.COM and this file to the machine, then:
REM     RUNFLIP
REM and send back FLIP.TXT, together with what you SAW on the screen.
REM
REM The measurement is on the graphics screen: page 0 is WHITE, page 1 is DARK BLUE.
REM Watch the ~25-second run and answer one question: did the screen ever SPLIT into a
REM white top and a blue bottom (and at roughly which row), or was it always one flat
REM colour that switched blue->white once part way through?
REM
REM The report MUST be redirected: the text console is not the measurement, and the run
REM switches the graphics layer on. READ-ONLY with respect to the disk (INT 21h AH=02/4C).

IF NOT EXIST FLIPPRO.COM GOTO NOPROG

ECHO Running the 0xA4 flip latch-timing probe (about 25 seconds).
ECHO WATCH THE SCREEN: white/blue split, or one flat colour? Note which.
FLIPPRO > FLIP.TXT

FIND "END:FLIPPRO" FLIP.TXT > NUL
IF ERRORLEVEL 1 ECHO    FLIP.TXT  INCOMPLETE - no END:FLIPPRO marker
IF NOT ERRORLEVEL 1 ECHO    FLIP.TXT  ok
ECHO Send FLIP.TXT back, plus what the screen did (split? at which row? or flat?).
GOTO END

:NOPROG
ECHO FLIPPRO.COM is not in this directory.
ECHO Copy FLIPPRO.COM here first, then run RUNFLIP again.

:END
