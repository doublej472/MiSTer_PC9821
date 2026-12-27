@ECHO OFF
REM CPUEDGE group S: todo/cpu/cpu-segment-edges.md. Writes CPUSEGS.TXT here.
CPUEDGE /C:S
COPY CPUEDGE.TXT CPUSEGS.TXT
ECHO Finished: bring back CPUSEGS.TXT
