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

- **`abstract`:** events are one class each with their own `on…` and `dispatch…` on the monitor, instead of one map keyed by name; a dragmove or dragover listener returns its asynchronous work or null. `activatorEvent` and `nativeEvent` are `unknown`, cast by the sensor that made them. Manager options take lists, not dnd-kit's `(defaults) => list` form. A snap size is always `x` and `y`. The `state` that dnd-kit keeps in WeakMaps keyed by manager (`actionState`, `collisionState`) is a field of the manager. dnd-kit's tests that pin the lifecycle are ported beside the code (`src/manager/lifecycle.ms`).
- **`dom` sensors (`src/view/`):** a draggable's element is a `DragElement` whose `handlers` a View spreads (`<View {...element.handlers}>`, Neon's PanResponder idiom), since Neon gives a library no `addEventListener` on a host node; a sensor's `bind` adds its listeners to that element as dnd-kit adds them to a DOM element. The pointer stream is the View's touch stream (`onTouchStart/Move/End/Cancel`): on every Neon host it follows the press that began on the View past the View's edge, which is what dnd-kit's document-level `pointermove`/`pointerup` listeners give it. dnd-kit's `setPointerCapture` is a responder claim: once a drag starts the View answers `onMoveShouldSetResponder` and refuses `onResponderTerminationRequest`, so a pressable under it is not pressed and a scroll view does not take the touch; a responder that takes the touch anyway cancels the drag, as `pointercancel` does. Neon's events carry no `pointerId`, `pointerType`, `isPrimary`, event target or `preventDefault`, so: the stream is one touch (RN's responder model), which retires dnd-kit's other-pointer checks; the primary button is Neon's own reading (`button` 0 or 1, `platform/void/host.ms` `primary`); the default constraints cannot tell a touch or a text input apart and use dnd-kit's mouse defaults (none on a handle, else a 200 ms hold within 10 points or a 5-point move); `preventActivation` has no interactive-element default; nested elements share one press through a module-level claim, as Neon's pressability does. Constraints are given as a function of the event and source (dnd-kit's fixed list is that function returning it). Not ported: `activatorElements`, frame transforms (Neon coordinates are window points already), the `touchmove` window patch, click suppression after a drop (the responder claim swallows the press), and Escape to cancel a pointer drag (Neon gives a library no window-level key listener). The move scheduler runs on Neon's `requestFrame`. Events reach the abstract layer as `PointerInput`, a class holding the NeonEvent, because an interface has no runtime identity to cast `unknown` back to.
- **`dom` shapes (`src/view/`):** a View is measured through Neon's `getBoundingClientRect` (window points, the space of Neon's pointer coordinates). dnd-kit's `PositionObserver` is the View's `onLayout`, which the element's handlers carry: a droppable is measured when a drag it accepts starts and again whenever Neon lays its View out; a View moved only because an ancestor moved is not re-measured. dnd-kit's `CollisionGeometry` pass after each rendered action is not ported: on the Void host a View has no new rectangle until the next frame lays it out, and `onLayout` reports it then. Feedback is its geometry only: the drag's shape is the source View's rectangle at the start, moved by the drag's transform; drawing the dragged item (moving the element to the top layer, placeholders, drop animation) is not ported, and `DragOverlay` draws it instead. The DOM-descendant check in `Droppable.accepts` has no Neon counterpart and is left out. The DOM manager's other default plugins (accessibility, auto-scroll, cursor, selection, style injection) are not ported.
- **`dom/sortable` and `helpers`:** a sortable's start index and group live in a `SortableState` core plugin, one per manager, where dnd-kit keeps a WeakStore keyed by manager. `disabled` is one boolean (dnd-kit also takes `{draggable, droppable}`). Not ported: `OptimisticSortingPlugin`, which moves DOM nodes behind the framework (Neon owns its tree, so the app reorders its list with `move` in `onDragOver`, dnd-kit's controlled path); `SortableKeyboardPlugin`; the index-change transition (FLIP animation); separate `source`/`target` elements. `move` and `swap` take the items and an `idOf` that reads an item's id, where dnd-kit takes ids or `{id}` objects; the grouped-record form is not ported yet. They are overloaded on the dragover and dragend event, as dnd-kit's take either.
- **Known red:** on C, every module that imports `src/manager/manager.ms` stops with a compiler error (`unresolved type (kind=48)`: an empty `[]` assigned through a setter, card `~/metascript/.inbox/compiler/2026-12-20-an-empty-array-assigned-through-a-setter-reaches-codegen-unresolved.md`); on JS they pass. `sh tests/run.sh` exits 1 until that card is delivered.

## How `abstract` maps onto MetaScript and Neon

dnd-kit's core is TypeScript classes whose fields are reactive through `@reactive` decorators over Preact signals, with plugins, sensors and modifiers passed as constructors. The port keeps every behaviour and changes only the spelling:

| dnd-kit | here | why |
|---|---|---|
| `@reactive accessor x` | a private `Reactive<T>` cell (`src/state/reactive.ms`, over a Neon `Signal`) and a `get x` / `set x` | Neon signals are the reactive layer the person allowed; a read serves the latest write and a write outside a batch flushes, as Preact does |
| `@derived` / `computed` | `Derived<T>` for a value compared by identity (status flags, `source`, `target`, `isDragSource`, `direction`); a plain getter for one that builds a fresh object (`shape`, `transform`, `delta`) | an effect reading a derived value reruns only when it changes, as with Preact; Neon `createMemo` serves the committed value inside a batch, where dnd-kit reads a source it has just set |
| `effect`, `effects`, `untracked`, `batch` | `effect` over Neon `createEffect` in its own root, `untrack`, and a batch that writes before one `flush()` | the same reactive contract |
| `queueMicrotask(fn)` | `Promise.resolve(0).then(fn)` | Neon's own runtime does this (`neon/src/core/runtime.ms:1140`) while `queueMicrotask` is parked on a compiler card |
| `new plugin(manager, options)` from a constructor or `Plugin.configure(options)` descriptor | a factory `(manager, options) => T`; `configure(factory, options)` returns a `PluginDescriptor`; options are a class instance the plugin casts back | a constructor is not a value to pass in MetaScript; the factory's identity is what the constructor's was |
| `abstract class Sensor`, `Plugin`, `Modifier` | a base class whose unimplemented method throws an error naming the class | fail loud instead of a silent default |
| `Data = Record<string, any>` on entities | left out until a consumer needs it; `type` and `accept` stay | no `any` bag; the first consumer, Alloium's tabs, keys by id |
| `UniqueIdentifier = string \| number` | `string` | one key type |

## First consumer

Alloium's pane tabs (`~/metascript/alloium/src/editor/parts/tabs/`), arc ur-editor (`~/metascript/.wt/ur-editor.md`). They need a tab dragged to reorder its strip, and a tab dragged onto a pane with a drop overlay; the overlay's zones follow Dockview's `dnd/droptarget.ts` (`~/projects/dockview` @cdd1b1d).
