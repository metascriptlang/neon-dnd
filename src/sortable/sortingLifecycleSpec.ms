// dnd-kit dom/src/sortable/plugins/__tests__/sorting-lifecycle.test.ts @5fb553a: the cases that
// src/sortable/optimisticSorting.ms and src/sortable/keyboard.ms do not already carry. dnd-kit drives
// the plugins through a fixture manager; here the manager is real, the sortables' Views sit on a host
// that measures where the test puts them, and `positions` counts the drag's position writes after
// the start while the drag runs. The fixture moves the drag shape with the position, as Feedback
// does; `followPointer` does that here.
import { OptimisticSortingPlugin } from "./optimisticSorting";
import { SortableKeyboardPlugin } from "./keyboard";
import { Sortable } from "./sortable";
import { LAYOUT } from "../view/element";
import { KeyboardInput } from "../view/keys";
import { MeasuredHost } from "../view/measuredHost";
import { neonEvent } from "../../../neon/src/render/event";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { DragMoveEvent, DragOverEvent } from "../manager/events";
import { CleanupFunction, effect, untracked } from "../state/reactive";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 60; i += 1) { await Promise.resolve(0); }
}

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};
	reject: (error: Error) => void = (error: Error) => {};

	constructor() {
		let resolve: () => void = () => {};
		let reject: (error: Error) => void = (error: Error) => {};
		this.promise = new Promise<void>((done, fail) => {
			resolve = () => { done(); };
			reject = (error: Error) => { fail(error); };
		});
		this.resolve = resolve;
		this.reject = reject;
	}
}

class Setup {
	readonly measured: MeasuredHost = new MeasuredHost();
	readonly manager: DragDropManager;
	readonly items: Sortable[] = [];
	readonly calls: string[] = [];
	readonly moves: DragMoveEvent[] = [];
	positions: int32 = 0;
	render: Promise<void> | null = null;
	keyboard: SortableKeyboardPlugin | null = null;
	optimistic: OptimisticSortingPlugin | null = null;
	private stops: CleanupFunction[] = [];

	constructor(count: int32 = 3) {
		this.manager = new DragDropManager({
			renderer: (): Promise<void> => this.render ?? Promise.resolve(0).then((n: int32): void => {}),
		});
		for (let i: int32 = 0; i < count; i += 1) {
			const item = new Sortable(
				{ id: i.toString(), index: i },
				this.manager,
				this.measured.element(0, (i * 60) as float64, 100, 50),
			);
			item.register();
			this.items.push(item);
		}
		this.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			const target = event.operation.target;
			this.calls.push(target === null ? "null" : target!.id);
			return null;
		});
	}

	withKeyboard(): Setup {
		this.keyboard = new SortableKeyboardPlugin(this.manager, null);
		this.manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			this.moves.push(event);
			return null;
		});
		return this;
	}

	withOptimistic(): Setup {
		this.optimistic = new OptimisticSortingPlugin(this.manager, null);
		return this;
	}

	// The app draws the sortables in index order, and the host lays their Views out again.
	layoutByIndex(): void {
		this.stops.push(effect((): CleanupFunction | null => {
			for (const item of this.items) {
				const index = item.index;
				untracked<void>((): void => {
					this.measured.move(item.element!, 0, (index * 60) as float64);
					item.element!.dispatch(LAYOUT, neonEvent(LAYOUT));
				});
			}
			return null;
		}));
	}

	// The drag shape moves with the position, as Feedback moves it.
	followPointer(): void {
		const operation = this.manager.dragOperation;
		let last: Point | null = null;
		this.stops.push(effect((): CleanupFunction | null => {
			const current = operation.position.current;
			const previous = last;
			last = current;
			if (previous === null || !untracked<boolean>((): boolean => operation.status.dragging)) { return null; }
			this.positions += 1;
			untracked<void>((): void => {
				const shape = operation.shape;
				if (shape === null) { return; }
				const moved: Rectangle = shape!.current.translated(current.x - previous!.x, current.y - previous!.y);
				operation.shape = moved;
			});
			return null;
		}));
	}

	async start(source: string = "0"): Promise<boolean> {
		const event = this.keyboard === null ? null : new KeyboardInput(neonEvent("keydown"));
		this.manager.actions.start({ source, coordinates: { x: 50, y: 25 }, event });
		await settle();
		const shape: Rectangle = { left: 0, top: 0, width: 100, height: 50 };
		this.manager.dragOperation.shape = shape;
		await settle();
		this.calls.length = 0;
		this.moves.length = 0;
		this.positions = 0;
		return this.manager.dragOperation.status.dragging;
	}

	key(by: Point = { x: 0, y: 25 }): void {
		this.manager.actions.move({ by, event: new KeyboardInput(neonEvent("keydown")) });
	}

	indices(): string {
		return this.items.map((item: Sortable): string => item.index.toString()).join(",");
	}

	done(): void {
		for (const stop of this.stops) { stop(); }
		if (this.keyboard !== null) { this.keyboard!.destroy(); }
		if (this.optimistic !== null) { this.optimistic!.destroy(); }
		this.manager.destroy();
	}
}

test "optimistic sorting returns work covering source acknowledgment" {
	const s = new Setup().withOptimistic();
	assert await s.start();
	const render = new Deferred();
	const acknowledgment = new Deferred();
	s.render = render.promise;
	s.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		const target = event.operation.target;
		if (target !== null && target!.id == "0") { s.render = acknowledgment.promise; }
		return null;
	});
	let done = false;
	const targeting = s.manager.actions.setDropTarget("1").then((prevented: boolean): void => { done = true; });
	await settle();
	render.resolve();
	await settle();
	assert s.indices() == "1,0,2", s.indices();
	assert s.calls.join(",") == "1,0", s.calls.join(",");
	assert !done;
	acknowledgment.resolve();
	await targeting;
	assert done;
	s.done();
}

test "optimistic sorting finishes placement before its action reports completion" {
	const s = new Setup().withOptimistic();
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	const indicesAtCompletion: int32[] = [];
	s.manager.actions.setDropTarget("1").then((prevented: boolean): void => {
		indicesAtCompletion.push(s.items[0].index);
	});
	await settle();
	render.resolve();
	await settle();
	assert s.calls.join(",") == "1,0", s.calls.join(",");
	assert indicesAtCompletion.join(",") == "1", indicesAtCompletion.join(",");
	s.done();
}

test "keyboard sorting excludes its own header when the drag footprint is taller and the current target is elsewhere" {
	const s = new Setup().withKeyboard();
	assert await s.start();
	const tall: Rectangle = { left: 0, top: 0, width: 100, height: 200 };
	s.manager.dragOperation.shape = tall;
	s.measured.move(s.items[1].element!, 0, -80);
	await s.manager.actions.setDropTarget(null);
	await settle();
	s.calls.length = 0;
	s.key({ x: 0, y: -25 });
	await settle();
	assert s.calls.length > 0 && s.calls[0] == "1", s.calls.join(",");
	s.done();
}

test "keyboard sorting restores temporary shapes within the batch and releases when no target exists" {
	const s = new Setup().withKeyboard();
	s.followPointer();
	assert await s.start();
	const original = s.items[1].droppable.shape;
	assert original !== null;
	let observations: int32 = 0;
	let foreign: int32 = 0;
	const stop = effect((): CleanupFunction | null => {
		observations += 1;
		if (s.items[1].droppable.shape !== original) { foreign += 1; }
		return null;
	});
	s.key();
	await settle();
	stop();
	assert s.calls.length > 0 && s.calls[0] == "1", s.calls.join(",");
	assert foreign == 0, `${foreign} of ${observations} observations saw a temporary shape`;
	assert s.items[1].droppable.shape === original;
	s.done();

	const empty = new Setup().withKeyboard();
	empty.followPointer();
	assert await empty.start();
	empty.key({ x: 0, y: -25 });
	await settle();
	assert empty.moves.length == 1 && empty.moves[0].defaultPrevented;
	assert empty.calls.length == 0, empty.calls.join(",");
	assert empty.positions == 0, `${empty.positions}`;
	empty.done();
}

test "keyboard sorting serializes accepted arrow presses through their optimistic commits" {
	const s = new Setup().withKeyboard().withOptimistic();
	s.layoutByIndex();
	s.followPointer();
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	s.key();
	s.key();
	await settle();
	assert s.moves.length == 1 && s.moves[0].defaultPrevented, `${s.moves.length}`;
	assert s.calls.join(",") == "1", s.calls.join(",");
	render.resolve();
	await settle();
	await settle();
	assert s.moves.length == 2 && s.moves[1].defaultPrevented, `${s.moves.length}`;
	assert s.calls.join(",") == "1,0,2,0", s.calls.join(",");
	assert s.items[0].index == 2, s.indices();
	assert s.positions == 2, `${s.positions}`;
	s.done();
}

test "keyboard sorting releases when the target element disappears during rendering" {
	const s = new Setup().withKeyboard();
	s.followPointer();
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	s.key();
	await settle();
	s.items[1].target = null;
	render.resolve();
	await settle();
	assert s.positions == 0, `${s.positions}`;
	s.done();
}

// The fixture keeps dragging after the abort; a real manager cancels the drag on its controller's
// abort, so the next command belongs to a new drag.
test "keyboard sorting discards queued commands and alignment from an aborted drag" {
	const s = new Setup().withKeyboard();
	s.followPointer();
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	s.key();
	s.key();
	await settle();
	s.manager.dragOperation.controller!.abort();
	s.render = null;
	render.resolve();
	await settle();
	assert s.calls.join(",") == "1", s.calls.join(",");
	assert s.positions == 0, `${s.positions}`;
	assert s.manager.dragOperation.status.idle;
	assert await s.start();
	s.key();
	await settle();
	assert s.calls.length > 0 && s.calls[0] == "1", s.calls.join(",");
	assert s.positions == 1, `${s.positions}`;
	s.done();
}

test "keyboard sorting rejects a queued event belonging to a previous controller" {
	const s = new Setup().withKeyboard();
	s.followPointer();
	assert await s.start();
	s.key();
	s.manager.dragOperation.controller = new AbortController();
	await settle();
	assert s.calls.length == 0, s.calls.join(",");
	assert s.positions == 0, `${s.positions}`;
	s.done();
}

test "keyboard sorting releases without alignment when target rendering rejects" {
	const s = new Setup().withKeyboard();
	s.followPointer();
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	s.key();
	await settle();
	render.reject(new Error("render failed"));
	await settle();
	assert s.positions == 0, `${s.positions}`;
	s.done();
}

test "keyboard sorting does not align a stale command after the source or a disabled target changes during rendering" {
	for (const change of ["source", "disabled target"]) {
		const s = new Setup().withKeyboard();
		s.followPointer();
		assert await s.start();
		const render = new Deferred();
		s.render = render.promise;
		s.key();
		await settle();
		if (change == "source") { s.manager.dragOperation.sourceIdentifier = "2"; }
		if (change == "disabled target") { s.items[1].droppable.disabled = true; }
		render.resolve();
		await settle();
		assert s.positions == 0, `${change}: ${s.positions}`;
		s.done();
	}
}
