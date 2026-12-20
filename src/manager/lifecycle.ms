// dnd-kit packages/abstract/src/core/manager/lifecycle.ts @5fb553a. The public status stays the same
// while accepted input drains and while dragend is suspended; only this machine moves a session past
// either boundary (dnd-kit model/DragLifecycle.tla).
import { DragDropManager } from "./manager";
import {
	BeforeDragStartEvent,
	DragEndEvent,
	DragMoveEvent,
	DragOverEvent,
	DragStartEvent,
	Suspension,
} from "./events";
import { resolved } from "./renderer";
import { StatusValue } from "./status";
import { Draggable, DraggableStatus } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Collision, CollisionInput, CollisionPriority, CollisionType } from "../collision/types";
import { Rectangle } from "../geometry/rectangle";
import { Point } from "../geometry/point";
import { idChangesPending } from "../entities/entity";
import { CleanupFunction, batch, effect, microtask, untracked } from "../state/reactive";

enum Phase {
	Idle,
	InitializationPending,
	Initializing,
	Dragging,
	Dropped,
	Draining,
	Ended,
}

export class DragSession {
	readonly controller: AbortController = new AbortController();
	private manager: DragDropManager;
	private phase: Phase = Phase.InitializationPending;
	private stopEvent: unknown = null;
	private dispose: CleanupFunction | null = null;

	constructor(manager: DragDropManager) {
		this.manager = manager;
	}

	private isCurrent(): boolean {
		return this.manager.dragOperation.controller === this.controller;
	}

	get acceptsInput(): boolean {
		return this.phase == Phase.Dragging && this.isCurrent();
	}

	start(nativeEvent: unknown): void {
		const manager = this.manager;
		const operation = manager.dragOperation;
		const before = new BeforeDragStartEvent(operation.snapshot(), null);
		manager.monitor.dispatchBeforeDragStart(before);
		if (before.defaultPrevented) {
			this.reset();
			return;
		}
		if (!this.isCurrent()) { return; }
		this.phase = Phase.Initializing;
		operation.status.set(StatusValue.Initializing);
		if (this.controller.signal.aborted) { return; }
		manager.renderer().then(
			(value: void): void => {
				if (!this.isCurrent() || this.phase != Phase.Initializing || !operation.status.initializing) {
					return;
				}
				try {
					batch(() => {
						this.phase = Phase.Dragging;
						operation.status.set(StatusValue.Dragging);
						manager.monitor.dispatchDragStart(
							new DragStartEvent(operation.snapshot(), nativeEvent),
						);
					});
				} catch (error) {
					this.stop(true, null);
					throw error;
				}
			},
			(error: Error): void => { this.stop(true, null); },
		);
	}

	stop(canceled: boolean, event: unknown): void {
		if (!this.isCurrent()) { return; }
		if (this.phase == Phase.InitializationPending) {
			this.reset();
			return;
		}
		if (this.phase == Phase.Initializing || this.phase == Phase.Dragging) {
			this.phase = Phase.Draining;
			this.stopEvent = event;
		} else if (this.phase == Phase.Draining) {
			if (!canceled) { return; }
		} else {
			return;
		}
		if (canceled) {
			this.finish(true);
			return;
		}
		const manager = this.manager;
		const actions = manager.actionState;
		const collisions = manager.collisionState;
		let drain: () => void = () => {};
		drain = () => {
			if (!this.isCurrent() || this.phase != Phase.Draining || actions.pending > 0) { return; }
			if (collisions.depth > 0 || idChangesPending()) {
				microtask(drain);
				return;
			}
			if (collisions.dirty) { manager.collisionObserver.forceUpdate(); }
			const flushCollisions = collisions.flush;
			if (flushCollisions !== null) { flushCollisions!(); }
			// A collision listener can start a placement or invalidate the result.
			if (actions.pending > 0) { return; }
			if (collisions.dirty || idChangesPending()) {
				microtask(drain);
				return;
			}
			this.finish(false);
		};
		actions.onIdle = drain;
		drain();
	}

	private finish(canceled: boolean): void {
		if (!this.isCurrent() || this.phase != Phase.Draining) { return; }
		this.phase = Phase.Ended;
		const manager = this.manager;
		const operation = manager.dragOperation;
		manager.actionState.reset();
		// Abort listeners and effects that observe cancellation can destroy the
		// manager; a session is never updated or notified after teardown.
		this.controller.abort();
		if (!this.isCurrent()) { return; }
		operation.canceled = canceled;
		if (!this.isCurrent()) { return; }
		const holds: Promise<void>[] = [];
		const suspend = (): Suspension => {
			let resume: () => void = () => {};
			let abort: () => void = () => {};
			holds.push(new Promise<void>((resolve, reject) => {
				resume = () => { resolve(); };
				abort = () => { reject(new Error("the drop was aborted")); };
			}));
			return { resume, abort };
		};
		try {
			manager.monitor.dispatchDragEnd(
				new DragEndEvent(operation.snapshot(), this.stopEvent, canceled, suspend),
			);
		} catch (error) {
			this.reset();
			throw error;
		} finally {
			if (holds.length > 0) {
				Promise.all(holds).then(
					(values: void[]): void => { this.drop(); },
					(error: Error): void => { this.reset(); },
				);
			}
		}
		if (holds.length == 0) { this.drop(); }
	}

	private async drop(): Promise<void> {
		if (!this.isCurrent()) { return; }
		const manager = this.manager;
		try {
			await manager.renderer();
			if (!this.isCurrent()) { return; }
			this.phase = Phase.Dropped;
			manager.dragOperation.status.set(StatusValue.Dropped);
			if (!this.isCurrent()) { return; }
			const source = manager.dragOperation.source;
			if (source !== null && source!.status == DraggableStatus.Dropping) {
				this.dispose = effect(() => {
					if (source!.status == DraggableStatus.Idle) { this.reset(); }
					return null;
				});
				return;
			}
			await manager.renderer();
		} catch (error) {
			// A failed renderer must still release the session.
		}
		this.reset();
	}

	reset(): void {
		if (!this.isCurrent()) { return; }
		this.phase = Phase.Idle;
		const dispose = this.dispose;
		if (dispose !== null) { dispose!(); }
		const manager = this.manager;
		this.controller.abort();
		manager.dragOperation.controller = null;
		manager.collisionState.reset();
		manager.actionState.session = null;
		manager.actionState.reset();
		manager.dragOperation.reset();
	}
}

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};

	constructor() {
		let resolve: () => void = () => {};
		this.promise = new Promise<void>((done, fail) => { resolve = () => { done(); }; });
		this.resolve = resolve;
	}
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function throwsWith(fn: () => void, text: string): boolean {
	try {
		fn();
	} catch (error) {
		return error.message.includes(text);
	}
	return false;
}

class Bit {
	readonly bit: int32;
	constructor(bit: int32) { this.bit = bit; }
}

class Setup {
	readonly manager: DragDropManager;
	events: string[] = [];
	ends: DragEndEvent[] = [];

	constructor() {
		this.manager = new DragDropManager();
		for (const id of ["A", "B"]) {
			new Draggable({ id, register: false }, this.manager).register();
		}
		const monitor = this.manager.monitor;
		monitor.onDragStart((event: DragStartEvent, manager: DragDropManager): void => {
			this.events.push("start");
		});
		monitor.onDragOver((event: DragOverEvent, manager: DragDropManager): Promise<void> | null => {
			this.events.push("over");
			return null;
		});
		monitor.onDragEnd((event: DragEndEvent, manager: DragDropManager): void => {
			this.events.push("end");
			this.ends.push(event);
		});
	}

	start(source: string = "A"): AbortController {
		return this.manager.actions.start({ source, coordinates: { x: 0, y: 0 } });
	}
}

// dnd-kit abstract/tests/drag-lifecycle.test.ts "rejects competing starts before changing the owner"
test "a second start is refused while a drag is active" {
	const setup = new Setup();
	const operation = setup.manager.dragOperation;
	let refusedInside = false;
	setup.manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, manager: DragDropManager): void => {
		refusedInside = throwsWith(() => { setup.start("B"); }, "active");
	});
	const controller = setup.start();
	await settle();
	assert refusedInside;
	assert throwsWith(() => { setup.start("B"); }, "active");
	assert operation.source!.id == "A" && operation.controller === controller;
	setup.manager.destroy();
}

// "does not start an unknown source using a preselected draggable"
test "an unknown source does not start a drag" {
	const setup = new Setup();
	setup.manager.actions.setDragSource("A");
	assert throwsWith(() => { setup.start("missing"); }, "without a drag source");
	assert setup.manager.dragOperation.status.idle;
	setup.manager.destroy();
}

// "rolls back ${action} during beforedragstart without emitting a late start"
test "stop, abort, prevent or destroy during beforedragstart rolls the start back" {
	for (const action of ["stop", "abort", "prevent", "destroy"]) {
		const setup = new Setup();
		const manager = setup.manager;
		manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
			if (action == "stop") { manager.actions.stop({ canceled: true }); }
			if (action == "abort") { manager.dragOperation.controller!.abort(); }
			if (action == "prevent") { event.preventDefault(); }
			if (action == "destroy") { manager.destroy(); }
		});
		const controller = setup.start();
		await settle();
		assert controller.signal.aborted, action;
		assert setup.events.length == 0, action;
		assert manager.dragOperation.status.idle, action;
		assert manager.dragOperation.controller === null, action;
		manager.destroy();
	}
}

// "handles cancellation synchronously triggered by the initializing status"
test "a cancel from the initializing status ends the drag canceled" {
	const setup = new Setup();
	const operation = setup.manager.dragOperation;
	const dispose = effect((): CleanupFunction | null => {
		if (operation.status.initializing) { setup.manager.actions.stop({ canceled: true }); }
		return null;
	});
	assert setup.start().signal.aborted;
	await settle();
	assert setup.events.join(",") == "end";
	assert setup.ends[0].canceled && operation.status.idle;
	dispose();
	setup.manager.destroy();
}

// "cancels a rejected initial render and admits another drag"
test "a rejected initial render cancels the drag and admits another" {
	const setup = new Setup();
	const manager = setup.manager;
	manager.renderer = (): Promise<void> =>
		new Promise<void>((resolve, reject) => { reject(new Error("render")); });
	const controller = setup.start();
	await settle();
	assert controller.signal.aborted && manager.dragOperation.status.idle;
	assert setup.events.join(",") == "end" && setup.ends[0].canceled;
	manager.renderer = (): Promise<void> => resolved();
	setup.start("B");
	await settle();
	assert manager.dragOperation.status.dragging;
	manager.destroy();
}

test "stop with canceled ends the drag canceled and idle" {
	const setup = new Setup();
	const operation = setup.manager.dragOperation;
	const controller = setup.start();
	await settle();
	assert operation.status.dragging && setup.events.join(",") == "start";
	setup.manager.actions.move({ to: { x: 10, y: 5 } });
	setup.manager.actions.stop({ canceled: true });
	await settle();
	assert setup.events.join(",") == "start,end";
	assert setup.ends[0].canceled && controller.signal.aborted;
	assert operation.status.idle && operation.controller === null;
	setup.manager.destroy();
}

// "keeps suspended drops terminal until ${abort ? 'any abort' : 'all resumes'}"
test "a suspended drop stays terminal until every hold resumes or one aborts" {
	for (const abort of [false, true]) {
		const setup = new Setup();
		const manager = setup.manager;
		const holds: Suspension[] = [];
		const heldBy: int32[] = [];
		for (let i: int32 = 0; i < 2; i += 1) {
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
				heldBy.push(i);
				holds.push(event.suspend());
			});
		}
		setup.start();
		await settle();
		manager.actions.stop();
		await manager.actions.setDropTarget("late");
		manager.actions.move({ to: { x: 20, y: 20 } });
		assert setup.events.join(",") == "start,end";
		assert manager.dragOperation.targetIdentifier === null;
		assert heldBy.join(",") == "0,1";
		if (abort) {
			holds[0].abort();
		} else {
			holds[1].resume();
			await settle();
			assert !manager.dragOperation.status.idle;
			holds[0].resume();
		}
		await settle();
		assert manager.dragOperation.status.idle;
		manager.destroy();
	}
}

// "applies a nested relative move to the outer absolute position"
test "a nested relative move applies to the outer absolute position" {
	const setup = new Setup();
	const manager = setup.manager;
	setup.start();
	await settle();
	let remove: () => void = () => {};
	remove = manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		remove();
		manager.actions.move({ by: { x: 3, y: 5 } });
		return null;
	});
	manager.actions.move({ to: { x: 10, y: 15 } });
	manager.actions.stop();
	await settle();
	assert setup.ends[0].operation.position.current.equals({ x: 13, y: 20 });
	manager.destroy();
}

// "matches serial position for all 64 three-command inputs and prevention choices"
test "relative and absolute moves land where serial application puts them" {
	for (let relative: int32 = 0; relative < 8; relative += 1) {
		for (let prevented: int32 = 0; prevented < 8; prevented += 1) {
			const setup = new Setup();
			const manager = setup.manager;
			const work = new Deferred();
			manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
				if (((event.nativeEvent as Bit).bit & prevented) != 0) { event.preventDefault(); }
				return work.promise;
			});
			setup.start();
			await settle();
			let x: float64 = 0;
			for (let i: int32 = 0; i < 3; i += 1) {
				const bit = 1 << i;
				const to: Point = { x: ((i + 1) * 10) as float64, y: 0 };
				if ((bit & relative) != 0) {
					manager.actions.move({ event: new Bit(bit), by: { x: 1, y: 0 } });
				} else {
					manager.actions.move({ event: new Bit(bit), to });
				}
				if ((bit & prevented) == 0) { x = (bit & relative) != 0 ? x + 1 : to.x; }
			}
			manager.actions.stop();
			await settle();
			assert setup.ends.length == 0;
			work.resolve();
			await settle();
			await settle();
			assert setup.ends.length == 1;
			assert setup.ends[0].operation.position.current.x == x;
			manager.destroy();
		}
	}
}

// "does not use the previous drag as a fallback for an unknown source"
test "a finished drag is no fallback for an unknown source" {
	const setup = new Setup();
	setup.start();
	await settle();
	setup.manager.actions.stop();
	await settle();
	assert throwsWith(() => { setup.start("missing"); }, "without a drag source");
	assert setup.manager.dragOperation.status.idle;
	assert !setup.start("B").signal.aborted;
	setup.manager.destroy();
}

test "a late initial render is ignored while a new drag initializes" {
	const setup = new Setup();
	const manager = setup.manager;
	const operation = manager.dragOperation;
	const first = new Deferred();
	const second = new Deferred();
	manager.renderer = (): Promise<void> => first.promise;
	const old = setup.start();
	manager.renderer = (): Promise<void> => resolved();
	old.abort();
	await settle();
	manager.renderer = (): Promise<void> => second.promise;
	const current = setup.start("B");
	first.resolve();
	await settle();
	assert operation.status.initializing && operation.controller === current;
	assert setup.events.join(",") == "end";
	second.resolve();
	await settle();
	assert setup.events.join(",") == "end,start";
	manager.destroy();
}

test "a throwing beforedragstart or dragend listener releases the drag before the error leaves" {
	for (const name of ["beforedragstart", "dragend"]) {
		const setup = new Setup();
		const manager = setup.manager;
		const monitor = manager.monitor;
		const remove = name == "dragend"
			? monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
				throw new Error(name);
			})
			: monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
				throw new Error(name);
			});
		if (name == "dragend") {
			setup.start();
			await settle();
			assert throwsWith(() => { manager.actions.stop(); }, name), name;
		} else {
			assert throwsWith(() => { setup.start(); }, name), name;
		}
		assert manager.dragOperation.status.idle, name;
		remove();
		assert !setup.start("B").signal.aborted, name;
		manager.destroy();
	}
}

test "an aborted start stops dispatching before it can cancel the next drag" {
	const setup = new Setup();
	const manager = setup.manager;
	const seen: string[] = [];
	let remove: () => void = () => {};
	remove = manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		remove();
		manager.dragOperation.controller!.abort();
		setup.start("B");
	});
	manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		const source = event.operation.source;
		const id = source === null ? "none" : source!.id;
		seen.push(id);
		if (id == "A") { manager.actions.stop({ canceled: true }); }
	});
	setup.start();
	await settle();
	assert seen.join(",") == "B";
	assert setup.events.join(",") == "start";
	assert manager.dragOperation.source!.id == "B";
	manager.destroy();
}

test "no listener runs after one destroys the manager" {
	for (const name of ["dragstart", "dragmove", "dragover", "dragend"]) {
		const setup = new Setup();
		const manager = setup.manager;
		const monitor = manager.monitor;
		for (const late of [false, true]) {
			const act = (): void => {
				if (late) {
					setup.events.push("late");
				} else {
					manager.destroy();
				}
			};
			if (name == "dragstart") {
				monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => { act(); });
			} else if (name == "dragmove") {
				monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
					act();
					return null;
				});
			} else if (name == "dragover") {
				monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
					act();
					return null;
				});
			} else {
				monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { act(); });
			}
		}
		setup.start();
		await settle();
		if (name == "dragmove") { manager.actions.move({ by: { x: 1, y: 0 } }); }
		if (name == "dragover") { await manager.actions.setDropTarget("B"); }
		if (name == "dragend") { manager.actions.stop(); }
		await settle();
		assert manager.dragOperation.status.idle, name;
		assert !setup.events.includes("late"), name;
	}
}

test "no dragend is sent after a teardown during the abort or the canceled write" {
	for (const during of ["abort", "canceled"]) {
		const setup = new Setup();
		const manager = setup.manager;
		const operation = manager.dragOperation;
		const controller = setup.start();
		await settle();
		const destroy = (): void => {
			manager.destroy();
			setup.events.push("destroyed");
		};
		if (during == "abort") { controller.signal.addEventListener("abort", destroy); }
		const dispose = effect((): CleanupFunction | null => {
			if (during == "canceled" && operation.canceled) { untracked<void>(destroy); }
			return null;
		});
		manager.actions.stop({ canceled: true });
		await settle();
		assert setup.events.join(",") == "start,destroyed", during;
		assert operation.status.idle, during;
		assert operation.canceled == (during == "canceled"), during;
		dispose();
	}
}

test "an external abort cancels a draining drop exactly once" {
	const setup = new Setup();
	const manager = setup.manager;
	const work = new Deferred();
	const controller = setup.start();
	await settle();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		manager.actions.stop({ canceled: true });
	});
	manager.actions.move({ to: { x: 10, y: 5 } });
	manager.actions.stop();
	assert setup.ends.length == 0;
	controller.abort();
	assert setup.ends.length == 1 && setup.ends[0].canceled;
	work.resolve();
	await settle();
	assert setup.ends.length == 1;
	assert manager.dragOperation.status.idle;
	manager.destroy();
}

test "a source change before the write discards the default movement" {
	const setup = new Setup();
	const manager = setup.manager;
	setup.start();
	await settle();
	manager.actions.move({ to: { x: 10, y: 20 } });
	manager.actions.setDragSource("B");
	await settle();
	assert manager.dragOperation.position.current.equals({ x: 0, y: 0 });
	manager.destroy();
}

test "newer nested input stays ahead of a stale relative or absolute write" {
	for (const relative of [false, true]) {
		const setup = new Setup();
		const manager = setup.manager;
		setup.start();
		await settle();
		let remove: () => void = () => {};
		remove = manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			remove();
			manager.actions.move({ to: { x: 20, y: 30 } });
			return null;
		});
		const point: Point = { x: 5, y: 5 };
		if (relative) {
			manager.actions.move({ by: point });
		} else {
			manager.actions.move({ to: point });
		}
		manager.actions.stop();
		await settle();
		assert setup.ends[0].operation.position.current.equals({ x: 20, y: 30 }), `${relative}`;
		manager.destroy();
	}
}

// "dispatches an older queued move after a prevented absolute move" and "skips ... committed ..."
test "an older queued move runs after a prevented absolute move, not after a committed one" {
	for (const prevent of [false, true]) {
		const setup = new Setup();
		const manager = setup.manager;
		const first = new Deferred();
		const delivered: float64[] = [];
		manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			if (event.to !== null) {
				if (prevent) { event.preventDefault(); }
				return null;
			}
			delivered.push(event.by!.x);
			return event.by!.x == 1 ? first.promise : null;
		});
		setup.start();
		await settle();
		manager.actions.move({ by: { x: 1, y: 0 } });
		manager.actions.move({ by: { x: 2, y: 0 } });
		manager.actions.move({ to: { x: 30, y: 0 } });
		manager.actions.move({ by: { x: 4, y: 0 } });
		manager.actions.stop();
		await settle();
		assert delivered.join(",") == "1", `${prevent}`;
		first.resolve();
		await settle();
		assert delivered.join(",") == (prevent ? "1,2,4" : "1,4"), `${prevent} ${delivered.join(",")}`;
		assert setup.ends.length == 1, `${prevent}`;
		assert setup.ends[0].operation.position.current.x == (prevent ? 7 : 34), `${prevent}`;
		manager.destroy();
	}
}

test "a throwing cancellation still destroys the registry" {
	const setup = new Setup();
	const manager = setup.manager;
	setup.start();
	await settle();
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		throw new Error("cancel");
	});
	assert throwsWith(() => { manager.destroy(); }, "cancel");
	assert !manager.registry.draggables.has("A");
}

test "a teardown on dropped requests no further render" {
	const setup = new Setup();
	const manager = setup.manager;
	const operation = manager.dragOperation;
	setup.start();
	await settle();
	let renders: int32 = 0;
	manager.renderer = (): Promise<void> => {
		renders += 1;
		return resolved();
	};
	const dispose = effect((): CleanupFunction | null => {
		if (operation.status.dropped) { untracked<void>(() => { manager.destroy(); }); }
		return null;
	});
	manager.actions.stop();
	await settle();
	assert operation.status.idle;
	assert renders == 1, `${renders}`;
	dispose();
}

test "destroying the manager releases a suspended drop that nobody resumes" {
	const setup = new Setup();
	const manager = setup.manager;
	const holds: Suspension[] = [];
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		holds.push(event.suspend());
	});
	setup.start();
	await settle();
	manager.actions.stop();
	manager.destroy();
	assert manager.dragOperation.status.idle;
	holds[0].resume();
	await settle();
	assert manager.dragOperation.status.idle;
}

// dnd-kit abstract/tests/drag-event-order.test.ts; the effect stands in for the Feedback plugin,
// which sets the drag shape once the status is dragging.
test "dragstart comes before dragover when one element is both draggable and droppable" {
	const manager = new DragDropManager();
	const events: string[] = [];
	manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		events.push("beforedragstart");
	});
	manager.monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => {
		events.push("dragstart");
	});
	manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		events.push("dragover");
		return null;
	});
	const draggable = new Draggable({ id: "item", register: false }, manager);
	draggable.register();
	const droppable = new Droppable(
		{
			id: "item",
			register: false,
			collisionDetector: (input: CollisionInput): Collision | null => ({
				id: input.droppableId,
				value: 1,
				type: CollisionType.ShapeIntersection,
				priority: CollisionPriority.Normal as int32,
			}),
		},
		manager,
	);
	const square: Rectangle = { left: 0, top: 0, width: 100, height: 100 };
	droppable.shape = square;
	droppable.register();
	const dispose = effect((): CleanupFunction | null => {
		const status = manager.dragOperation.status;
		if (status.initialized && !status.initializing) { manager.dragOperation.shape = square; }
		return null;
	});
	manager.actions.start({ source: draggable, coordinates: { x: 50, y: 50 } });
	await settle();
	const started = events.indexOf("dragstart");
	const over = events.indexOf("dragover");
	assert started != -1 && over != -1 && started < over, events.join(",");
	manager.actions.stop();
	await settle();
	dispose();
	draggable.destroy();
	droppable.destroy();
	manager.destroy();
}
