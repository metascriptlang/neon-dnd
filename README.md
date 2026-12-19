# neon-dnd

Drag and drop for Neon, the same on every Neon backend: the browser, native windows and Void.
It is a port of [dnd-kit](https://github.com/clauderic/dnd-kit)'s layered core: draggables and
droppables registered with a manager, sensors that read input (pointer, keyboard), collision
detectors that choose the target, modifiers that constrain movement, and plugins that extend it.
Each piece is picked by the app, so a plain drag, a sortable list and a tab dragged onto a pane
are compositions of the same parts.

```ts
// build.ms of a project that uses it
deps: { "neon-dnd": "file:../neon-dnd" },
```

Design, reference and departures: `docs/DND.md`. MIT licensed.
