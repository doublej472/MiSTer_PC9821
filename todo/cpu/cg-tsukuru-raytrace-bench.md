# CG Tsukūru 3D's ray tracer as a CPU/FPU benchmark and correctness check.

- Status: **WORK**
- Theme: cpu

CG Tsukūru 3D (CGツクール3D, ASCII, 1992; renderer by EDIX) ray-traces a scene to four 32000-byte plane files
(`.R1 .G1 .B1 .E1`). `PROG\TRACE.BAT <scene>` runs `CONV`, `POL_CONV`, `ENC` and `RT.EXE`. `RT.EXE` is built
with the 1990 Microsoft C runtime and its 8087 emulator (`MSEM87`), so it uses the FPU when one is present. The
owner holds the install disk (`CG-SCHOOL-INSTALL.FDI`) and the data disk with sample models, materials and
pictures (`SAMPLE3.FDI`); neither is committed. Copy them into `.build/` before use.

1. Install to a scratch HDD image and find a way to render one sample scene unattended: the shell is
   mouse-driven, so `TRACE.BAT <scene>` from a prompt is the likely route.
2. Render the same scene in NP2kai, on the core (33/25/16 MHz), and on the Xe10 if possible. Time each run.
3. Compare the plane files byte for byte. A difference from the Xe10 or NP2kai is an FPU or CPU defect to
   chase; the time is a benchmark against the Xe10.
