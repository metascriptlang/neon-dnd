# neon-dnd — drag and drop for Neon

Workspace rules (toolchain, compiler boundary, arcs and cards, code style) are in `~/metascript/CLAUDE.md` and are not repeated here.

## Where the truth is

| question | file |
|---|---|
| what the library has to be, its reference, the pinned commit, departures | `docs/DND.md` |
| the code | `src/`, one module per dnd-kit concept; tests sit in the module they cover |

## Rules

- The reference is dnd-kit at the commit `docs/DND.md` pins. Read the whole reference unit before porting it; a result that differs from it is either a departure recorded in `docs/DND.md` or a bug.
- neon-dnd may import Neon (the person, 2026-12-20). It reads input through Neon's events and layout, never the DOM, so it runs on every Neon backend.
- Every module is tested native and with `--target=js`.

## Commands

```bash
msc test src/geometry/rectangle.ms               # one module, native; add --target=js for the JS lane
sh tests/run.sh                                  # the gate: every module with tests, native then JS
```

Run both through `~/metascript/.gate-host/run-remote.sh`, as the workspace requires.
