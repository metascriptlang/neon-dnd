# Drag and drop — what neon-dnd has to be

## What it has to be

The person's requirements (2026-12-20):

1. **Every Neon backend.** "mình thì không chỉ cần nó hoạt động ở Browser mà còn Native, và cả bên trong Void nữa". This rules out HTML5 drag and drop, which only a browser has; React DnD and Atlassian's Pragmatic drag and drop are built on it.
2. **Composable.** "tao không thích giữ mọi thứ phức tạp, nên là thư viện composable được á". The app picks sensors, collision detection, modifiers and plugins; there is no monolithic widget.
3. **A library of its own, like Pulse, that may depend on Neon.** "thành một thư viện kiểu Pulse", "mình có thể phụ thuộc Neon được nha, có thể đặt tên là neon-dnd".

## Reference

dnd-kit, the layered packages, MIT: `~/projects/dnd-kit` @5fb553a (2026-12-20). Packages are 0.5.x and pre-1.0, so the port follows this commit, not the moving API.

| dnd-kit package | TS lines | here |
|---|---|---|
| `geometry` | 433 | `src/geometry/` |
| `collision` | 301 | `src/collision/` |
| `abstract` (manager, entities, sensors, modifiers, plugins) | 4,011 | to port |
| `helpers` (`move`, `swap`) | 343 | to port |
| `state` (Preact signals) | 322 | Neon signals instead |
| `dom` (pointer and keyboard sensors, feedback, auto-scroll, accessibility, sortable) | 8,235 | rewritten over Neon events and layout, as the first consumer needs |
| `solid` (`DragDropProvider`, `useDraggable`, `useDroppable`, `useSortable`, `DragOverlay`) | 840 | the reference for the component surface, Neon being Solid-like |

The other candidates were read on 2026-12-20. solid-dnd (thisbeyond) is a smaller rewrite inspired by dnd-kit, with only vertical sorting. dnd-kit's own `@dnd-kit/solid` adapter (February 2026) is the stronger Solid reference.

## Departures

- **`geometry`:** points, rectangles and distances are structs with extensions. dnd-kit's abstract `Shape` has one implementation, `Rectangle`, so only the rectangle is kept. dnd-kit's `Distance` (a number, or an object with x and/or y) is one struct with `radius`, `x` and `y`, each nullable. The results are the same.
- **`collision`:** a detector takes `CollisionInput`, the fields dnd-kit's detectors read (droppable id and shape, pointer position and direction, the drag shape and transform), instead of the whole drag operation and droppable entity; the manager fills it in. Ids are strings (dnd-kit allows string or number). A collision carries no free-form `data` record; nothing in dnd-kit's own detectors writes one. Since every shape is a Rectangle, dnd-kit's `isRectangle` checks always hold and their other branches are gone. The scores and priorities are dnd-kit's.

## How `abstract` maps onto MetaScript and Neon

dnd-kit's core is TypeScript classes whose fields are reactive through `@reactive` decorators over Preact signals, with plugins, sensors and modifiers passed as constructors. The port keeps every behaviour and changes only the spelling:

| dnd-kit | here | why |
|---|---|---|
| `@reactive accessor x` | a private `createSignal` pair and a `get x` / `set x` | Neon signals are the reactive layer the person allowed; reads stay tracked |
| `computed`, `effect`, `effects`, `untracked`, `batch` | Neon `createMemo`, `createEffect`, `untrack`, and a batch that writes before one `flush()` | the same reactive contract |
| `queueMicrotask(fn)` | `Promise.resolve(0).then(fn)` | Neon's own runtime does this (`neon/src/core/runtime.ms:1140`) while `queueMicrotask` is parked on a compiler card |
| `new plugin(manager, options)` from a constructor or `Plugin.configure(options)` descriptor | a factory `(manager) => T`; `configure` returns a factory with the options bound | a constructor is not a value to pass in MetaScript; a factory has the same effect |
| `abstract class Sensor`, `Plugin`, `Modifier` | a base class whose unimplemented method throws an error naming the class | fail loud instead of a silent default |
| `Data = Record<string, any>` on entities | left out until a consumer needs it; `type` and `accept` stay | no `any` bag; the first consumer, Alloium's tabs, keys by id |
| `UniqueIdentifier = string \| number` | `string` | one key type |

## First consumer

Alloium's pane tabs (`~/metascript/alloium/src/editor/parts/tabs/`), arc ur-editor (`~/metascript/.wt/ur-editor.md`). They need a tab dragged to reorder its strip, and a tab dragged onto a pane with a drop overlay; the overlay's zones follow Dockview's `dnd/droptarget.ts` (`~/projects/dockview` @cdd1b1d).
