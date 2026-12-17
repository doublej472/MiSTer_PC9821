# INTR falls registers behind a mask or a withdraw: an IF = 1 masking OUT can deliver 0x0F.

- Status: **WORK**
- Theme: interrupts

Between the PIC and the CPU's instruction-boundary decision are two registers: the
PIC's `int_out` (`src/pc9821/interrupts/pc9821_pic.sv`) and the bridge's
`cpu_intr <= pic_interrupt_do;` (`src/pc9821/interrupts/pc9821_inta_bridge.sv`); the six-stage
z486 samples `intr` itself at the boundary
(`src/z486/z486.sv:4263` `wire boundary_irq = !single_step && intr && EFLAGS[EFL_BIT_IF] && !inhibit_irq;`), while the I/O
bus readies the CPU two cycles
after the device strobe (`pc9821_iobus.sv` S_BYTE, then S_REPLY). An `OUT 02h` that masks a
pending request with IF = 1, or an I/O access that lowers a device line, can therefore reach the
next boundary with INTR still high; the INTA finds nothing pending and the master answers
`icw2|7` = 0x0F with no ISR bit set. A slave mask or withdraw adds two more registers (the slave's
`int_out` and master IR7). NP2kai applies the IMR at once and checks `irr & ~imr` at the next
instruction (`io/pic.c` `pic_o02`, `pic_irq`); MAME updates INT straight from the IMR write
(`pic8259.cpp`); on the Xe10 a slave mask or an OPNA flag reset clears master IRR7 at once and
STI delivers nothing (`docs/probes/XE10T-XE10-AUDIT.TXT` CASC and CASC_DEV, `n0f=0`, taken with
IF = 0). A z486 + PIC harness with an I/O model shaped like the bus measured 672 spurious 0x0F
in 5081 deliveries on a tight `out 02h,F7 / out 02h,FF` loop, and none with the reply held one
cycle longer (master) or three (slave), on the CPU the six-stage core replaced (which held
`intr` in one more register); the harness is re-run on the six-stage core to size the hold before
the trade row is raised, and may find a shorter window or none. No title is known to show it. The
fix is the I/O hold:
the bus holds the reply of a PIC write (ports 0x00/0x02/0x08/0x0A), and of a device access that
lowers an interrupt line, until INTR has settled at the CPU (on the replaced CPU, master: one more
cycle; slave: three),
a few clk_sys of guest-visible I/O time on those accesses only: a latency trade, raised as a row
in `docs/dev/trade-candidates.md` for the maintainer to decide before it lands. The withdraw-filtered
lines need one cycle more: master IR1 and IR6
and slave IRQ12 are withdrawn only once the line has been low for two cycles
(`pc9821_pic.sv:83` `wire    [7:0] ir_fall_held = ~ir_in & ~ir_prev & ir_prev2;`), so a hold
sized from the IMR loop is one cycle short for an access that lowers one of them (a 0x41
keyboard read, an MPU read, an OPNA 0x27 flag reset). The AUDIT CASC rows were taken with
IF = 0; a CASC row with IF = 1 (`AUDIT`) is taken before the hold is sized. Not the
combinational INTR drop (a timing path into the CPU) and not a
CPU re-sample (fork work). **Done when:** the hold is in `pc9821_iobus.sv` (or the bridge), a
fail-first bench with the real z486 and `pc9821_interrupts` runs that loop for the master and the
slave and reads no 0x0F (failing on the present RTL), the trade row is raised and the maintainer has
taken it, and the boot
golden and the real-controller lines report any cycle change with attribution.
