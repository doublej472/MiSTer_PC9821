# Contributing

Start here to change the core. [`AGENTS.md`](../AGENTS.md) is the full guide: the repository layout,
the binding rules, the build command and the test gates. It applies to people and coding agents alike.

## Read first

1. [`AGENTS.md`](../AGENTS.md): at least "The rules that bind every change", "Building" and "Gates".
2. [`dev/single-cycle-event-discipline.md`](dev/single-cycle-event-discipline.md): before writing any
   pulse, strobe or handshake.
3. [`dev/policies.md`](dev/policies.md): the full text of each rule, when one touches your change.

Then, as you need them:

| to | read |
|---|---|
| build the core | [`dev/build.md`](dev/build.md) |
| write and run tests | [`dev/testing.md`](dev/testing.md) |
| try a build on a MiSTer | [`dev/mister-testing.md`](dev/mister-testing.md) |
| judge timing and area | [`dev/fitting.md`](dev/fitting.md) |
| find anything else | [`README.md`](README.md), the index of all documents |

## The usual path of a change

1. Find the expected behaviour in a real-hardware capture or a reference, never in our own RTL
   ([evidence order](../AGENTS.md#evidence-where-expected-values-come-from)).
2. Write a bench that fails.
3. Make the change, and run the benches it affects: `python3 tools/bench.py --changed`.
4. Compile it in Quartus. Verilator accepts code that Quartus rejects.
5. Run the [gates](../AGENTS.md#gates-run-before-declaring-a-change-done). If the guest can see the
   change, also run the hardware regression on a MiSTer.

CPU changes go to the z486 fork first, and `sys/` and `src/opna/` are frozen
([`AGENTS.md`](../AGENTS.md#frozen-and-vendored-trees)).

## The project rule: Single-Cycle Event Discipline

> **An event is data.** A single-cycle pulse has exactly one owner of its consumption, and its
> next-state update is written exactly once per register per cycle.

This is mandatory for every pulse, strobe and one-shot event. A change that breaks one of its eight
rules is grounds to reject the change, not a style question:

- **R1**: one event, one consumer.
- **R2**: no source-order semantics.
- **R3**: set and clear collisions need a named, local, asserted rule.
- **R4**: coincident events are merged, never arbitrated by luck.
- **R5**: never suppress an event to fix a coincidence; account for it.
- **R6**: no level-bubble edge detection.
- **R7**: deferred consumption, not lost consumption.
- **R8**: assertions are the contract.

[`dev/single-cycle-event-discipline.md`](dev/single-cycle-event-discipline.md) has the full rules, an
example of each in the tree, and a checklist for a new pulse.
