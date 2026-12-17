# CPU segment rules outside plain protected mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

CPUEDGE group S (`tools/hwprobe/cpuedge/segs.inc`, 36 rows, `RUNSEG.BAT`) asks the Xe10 six
questions about segments and stacks that the manuals and the references leave open or answer
differently. In the last column "z486" is the vendored CPU on the core (the capture below), and "86Box" is its interpreter.

| rows | question | z486 and 86Box |
|---|---|---|
| `S-W-*` | The width of a real-mode stack whose SS was loaded in protected mode, kept and reloaded | both follow the stale B bit, kept and reloaded |
| `S-L-*` | Which type and limit rules a segment keeps in real mode: expand-down, a 4 KiB and a 4 GiB limit, read-only | the same, except that a read-modify-write of a kept read-only segment faults on 86Box only |
| `S-V-UP`, `S-V-DN*`, `S-V-LIM-*` | A fault out of virtual 8086 mode onto an expand-down SS0, and onto one 0 to 4 bytes too small for the frame | both deliver on the expand-down SS0; 1 to 4 bytes short is #SS on z486, 86Box checks no limit |
| `S-V-WRAP-*` | The same frame pushed across offset 0 | #SS on z486, delivered on 86Box |
| `S-V-DF`, `S-V-DF-INT` | #SS on a stack that can hold no frame, its handler on the same stack | #DF on z486, delivered on 86Box |
| `S-T-*` | The selectors a task switch leaves when the new SS or DS is refused | z486 keeps the old task's selector from the refused register on, 86Box has loaded all the new ones |

Software that depends on these: programs that switch modes with an expand-down or 32-bit stack
still cached, DOS extenders, and memory managers that take every interrupt out of virtual 8086 mode.

**The Xe10's answers** (`docs/probes/CPUEDGE-XE10-SEGS.TXT`, the binary of the core's capture
`docs/probes/core/CPUEDGE-CORE-segs-6cfb872f-s3.TXT`; 22 of the 36 rows match z486):

- `S-W-*`, the expand-down and limit rows of `S-L-*`, `S-V-UP`, `S-V-DN*`, `S-V-LIM-0`, `S-V-DF*`:
  as z486. The fork's expand-down and double-#SS rules are the machine's.
- `S-L-RO-K`, `S-L-RO-R`: in real mode the machine writes through a kept read-only segment; z486
  raises #GP. The limit still applies on both.
- `S-V-LIM-1`, `-2`: the machine delivers the frame on an SS0 1 or 2 bytes short; `-3`, `-4`: it
  shuts down. z486 raises #SS for all four.
- `S-V-WRAP-*`: the machine delivers the frame across offset 0; z486 raises #SS.
- `S-T-*`: the machine has loaded every new selector when SS or DS is refused, as 86Box; z486 keeps
  the old task's from the refused register on. `S-T-SS-IG` shuts the machine down; z486 delivers
  #TS.

**To do**, in the fork first, each with a test whose expected values are the capture's, or recorded
as unmatched with its reason in `docs/dev/z486-local-patch.md`:

1. The real-mode write through a read-only segment (the one a program can meet without a fault of
   its own: a return to real mode with a read-only or code selector left in DS or ES).
2. The selectors after a refused task switch.
3. The short and the wrapping SS0 frame.

**Done when:** each of the three is fixed and re-vendored, or recorded as unmatched.
