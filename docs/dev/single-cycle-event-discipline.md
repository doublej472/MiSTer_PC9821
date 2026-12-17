# Single-Cycle Event Discipline

The mandatory rule for every pulse, strobe and one-shot event in this core. It applies to every new
`always` block, handshake and module boundary that carries one.

**An event is data.** A single-cycle pulse has exactly one owner of its consumption. Its next-state
update is written exactly once per register per cycle.

To add or review a pulse, run the checklist first, then read the rules it points to.

## Quick audit checklist for any new pulse

1. **Who sets it?** List *all* set sites.
2. **Who consumes it?** At most one sequential consumer (R1).
3. **Can any other event write the same registers in the same cycle?** Write the merge (R2, R3, R4).
4. **Can it coincide with its own accept or ack?** Fold it or flag it (R5).
5. **Is it derived from an edge or a level?** If from a level drop, redesign it (R6).
6. **Does it cross a clock domain?** Use a FIFO or a toggle or held handshake, never a bare pulse. The
   audio crossings use `src/common/cdc_vector_handshake_continuous.sv`.
7. **Which assertion pins it** (R8), and which bench fires the two colliding events together? Name both.

Also check that an event arriving while its consumer is busy is kept (R7).

## The rules

### R1 — One event, one consumer

Many places may *observe* a pulse, for telemetry. Exactly one sequential handler may *consume* it: act
on it, clear it or acknowledge it.

- If two handlers must react, route the pulse to one merge point that updates the shared state once.
- Several `if` arms over the same pulse inside one `always` block are banned. Use `else if` with a
  **stated** priority or, better, remove the overlap.
- Examples: the PIC's single `ir_latch` assignment; the PCM86's `D_DONE` count fold.

### R2 — No source-order semantics

Two writers must never reach one register in one cycle and be resolved by their position in the file.

- A comment that says *last*, *first*, *precede* or *wins* marks such a defect. "This assignment must
  be last" is not a fix.
- Fold the writers into one expression: `next = f(old, eventA, eventB)`.
- In review, flag any register with two or more `<=` sites reachable in the same evaluation of one
  `always` block.

### R3 — Set vs. clear collisions need a named, local, asserted rule

For latches where a lost event cannot be recovered (interrupt requests, completions), **set wins**:
`latch <= (latch & ~clear) | set`.

- If the protocol demands that an ack also consumes the event that just arrived (clear wins), the
  producer must be able to request again, and an assertion must state the contract.
- Never let the two conventions coexist in one tree.

### R4 — Coincident dual events are merged, never arbitrated by luck

Write the combined case explicitly for accept+completion, tick+reload, ack+set and service+pending. Use
one of these forms:

- `(old & ~clear) | set`
- `count <= count - n + writes_this_cycle`
- `promote = queued ? ... : accepted_this_cycle ? ...`
- `case ({eventA, eventB})` with an explicit `2'b11` arm, as the keyboard FIFO's
  `{enqueue_key, deliver_key}` does

Each merge has a comment naming both events and a test that fires them together.

### R5 — Never suppress an event to fix a coincidence; account for it

`done && !accept` deletes a completion. Do one of these instead:

- attach a **taken/owner flag**, set at accept and tested at consume, so every completion reaches the
  transaction that owns it (the EGC's `req_acc`, the INTA bridge's `inta_responded`);
- queue the completion.

Assert `!(waiter && done_suppressed)`.

### R6 — No level-bubble edge detection

Never leave a wait state by observing a level drop (`if (!cpu_valid)`). A back-to-back request never
drops the level, and the state machine can hang.

- Use an unconditional one-cycle bubble (`S_HOLD` in `pc9821_window_responder`, `G_HOLD` in the GRCG), or
  tag transactions with a sequence counter or a one-hot grant.
- If a bubble is part of the protocol, the *producer* must assert it, for example
  `assert ($fell(cpu_valid) || !accept_seen)`.

### R7 — Deferred consumption, not lost consumption

An event that arrives while its consumer is busy goes into a pending flag, consumed at the boundary with
R3's set priority.

- Only the consumer may clear a pending flag, never a free-running timer wrap:
  `assert (!(pending && wrap))`.
- Examples: the EGC's `shift_arm_pend`, the SDRAM's `pnd_valid`, the PIT's `read_stat_pend`.

### R8 — Assertions are the contract

Every module boundary that hands pulses across has both:

- one `$fatal` or `$error` per invariant ("two routes ready in one cycle", "queue underflow", "route
  overlap"), in the style of `pc9821_memory_subsystem`;
- a directed test that fires the two colliding events in the same cycle, as `tb_pc9821_pcm86_bufrst`
  does.

A comment that documents a race must name the assertion that pins it. The invariant blocks of
`pc9821_gvram_arb` are the model: done-vs-accept masking, the in-flight owner latch and the burst merge
are each an assertion, not a paragraph.
