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
import { Point } from "../geometry/point";
import { idChangesPending } from "../entities/entity";
import { CleanupFunction, batch, effect, microtask } from "../state/reactive";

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
		for (let i: int32 = 0; i < 2; i += 1) {
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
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
