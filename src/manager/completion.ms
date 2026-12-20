// dnd-kit packages/abstract/src/core/manager/completion.ts @5fb553a. dnd-kit keeps this state in a
// WeakMap keyed by manager; here the manager holds it. dnd-kit's input queue doubles as a generation
// token; here the generation is a counter.
import { DragSession } from "./lifecycle";
import { DragDropManager } from "./manager";
import {
	CollisionEvent,
	DragEndEvent,
	DragMoveEvent,
	DragOverEvent,
	DragStartEvent,
} from "./events";
import { Renderer, resolved } from "./renderer";
import { Collision, CollisionInput, CollisionPriority, CollisionType } from "../collision/types";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { Reactive, microtask } from "../state/reactive";

export struct ActionHandle {
	applied: () => void;
	complete: () => void;
}

export class ActionState {
	session: DragSession | null = null;
	renderer: Renderer | null = null;
	// A normal drop drains all accepted work. Collision delivery waits only for
	// placement, relative commands and an absolute move's queued write.
	pending: int32 = 0;
	readonly pendingUpdates: Reactive<int32> = new Reactive<int32>(0);
	onIdle: (() => void) | null = null;
	sequence: int32 = 0;
	lastApplied: int32 = 0;
	writes: (() => void)[] = [];
	private inputs: (() => void)[] = [];
	private generation: int32 = 0;

	input(callback: (complete: () => void, applied: () => void) => void, sequential: boolean): void {
		const action = this.begin();
		if (!sequential) {
			callback(action.complete, action.applied);
			return;
		}
		const generation = this.generation;
		let start: () => void = () => {};
		start = () => {
			callback(
				() => {
					action.complete();
					if (this.generation != generation) { return; }
					if (this.inputs.length == 0 || this.inputs[0] !== start) { return; }
					this.inputs.shift();
					if (this.inputs.length == 0) { return; }
					const next = this.inputs[0];
					microtask(() => {
						if (this.generation != generation) { return; }
						if (this.inputs.length == 0 || this.inputs[0] !== next) { return; }
						// A deferred input has no caller left; its failure still
						// cancels its default movement and completes its action.
						try {
							next();
						} catch (error) {}
					});
				},
				() => {},
			);
		};
		this.inputs.push(start);
		if (this.inputs.length == 1) { start(); }
	}

	// A late completion from a canceled session cannot release work belonging
	// to its successor.
	begin(): ActionHandle {
		const generation = this.generation;
		this.pending += 1;
		this.pendingUpdates.value = this.pendingUpdates.peek() + 1;
		let updating = true;
		let done = false;
		const applied = (): void => {
			if (updating && this.generation == generation) {
				updating = false;
				this.pendingUpdates.value = this.pendingUpdates.peek() - 1;
			}
		};
		return {
			applied,
			complete: (): void => {
				applied();
				if (done || this.generation != generation) { return; }
				done = true;
				this.pending -= 1;
				const idle = this.onIdle;
				if (this.pending == 0 && idle !== null) { microtask(idle!); }
			},
		};
	}

	reset(): void {
		this.generation += 1;
		this.inputs = [];
		this.pending = 0;
		this.sequence = 0;
		this.lastApplied = 0;
		this.onIdle = null;
		this.pendingUpdates.value = 0;
	}
}

function rejected(error: Error): Promise<void> {
	return new Promise<void>((resolve, reject) => { reject(error); });
}

function settled(work: Promise<void>): Promise<Error | null> {
	return work.then(
		(value: void): Error | null => null,
		(error: Error): Error | null => error,
	);
}

// Waits for every sibling and the render together, then for a render that
// replaced it, and reports the first failure in listener order.
export async function finishAction(
	work: Promise<void>[] | null,
	render: () => Promise<void>,
): Promise<void> {
	const all: Promise<void>[] = work ?? [];
	try {
		all.push(render());
	} catch (error) {
		all.push(rejected(error));
	}
	const outcomes = await Promise.all(all.map(settled));
	let failure: Error | null = null;
	for (const outcome of outcomes) {
		if (failure === null && outcome !== null) { failure = outcome; }
	}
	try {
		await render();
	} catch (error) {
		if (failure === null) { failure = error; }
	}
	const reported = failure;
	if (reported !== null) { throw reported; }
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

function idOf(target: Droppable | null): string {
	return target === null ? "none" : target!.id;
}

function targetsOf(ends: DragEndEvent[]): string {
	return ends.map((end: DragEndEvent): string => idOf(end.operation.target)).join(",");
}

const pointerHit = (input: CollisionInput): Collision | null => {
	const shape = input.droppableShape;
	if (shape === null || !shape!.containsPoint(input.position)) { return null; }
	return {
		id: input.droppableId,
		value: 1,
		type: CollisionType.PointerIntersection,
		priority: CollisionPriority.Normal as int32,
	};
};

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

function point(x: float64, y: float64): Point {
	return { x, y };
}

class Fixture {
	readonly manager: DragDropManager;
	readonly source: Draggable;
	ends: DragEndEvent[] = [];

	constructor() {
		const manager = new DragDropManager();
		this.manager = manager;
		this.source = new Draggable({ id: "source", register: false }, manager);
		this.source.register();
		const ids = ["A", "B", "C"];
		for (let i: int32 = 0; i < ids.length; i += 1) {
			const target = new Droppable(
				{ id: ids[i], register: false, collisionDetector: pointerHit },
				manager,
			);
			target.shape = rectangle((i * 200) as float64, 0, 100, 100);
			target.register();
		}
		manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			this.ends.push(event);
		});
	}

	droppable(id: string): Droppable {
		return this.manager.registry.droppables.get(id)!;
	}
}

async function begin(fixture: Fixture): Promise<void> {
	const manager = fixture.manager;
	manager.actions.start({ source: fixture.source, coordinates: { x: 50, y: 50 } });
	await settle();
	manager.dragOperation.shape = rectangle(45, 45, 10, 10);
	await settle();
	const target = manager.dragOperation.targetIdentifier;
	if (target != "A") { throw new Error(`the drag began over ${target ?? "nothing"}, not A`); }
}

async function setup(): Promise<Fixture> {
	const fixture = new Fixture();
	await begin(fixture);
	return fixture;
}

test "dragend can still query collisions explicitly" {
	const { manager } = await setup();
	const targets: string[] = [];
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		targets.push(manager.collisionObserver.computeCollisions()[0].id);
	});
	manager.actions.stop();
	assert targets.join(",") == "A";
	manager.destroy();
}

test "collision delivery stops after a detector destroys the manager or cancels" {
	for (const action of ["destroy", "cancel"]) {
		const fixture = await setup();
		const manager = fixture.manager;
		const observer = manager.collisionObserver;
		const calls: string[] = [];
		manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
			calls.push("collision");
		});
		observer.disable();
		observer.enable();
		const a = fixture.droppable("A");
		const detect = a.collisionDetector;
		a.collisionDetector = (input: CollisionInput): Collision | null => {
			const hit = detect(input);
			if (action == "destroy") {
				manager.destroy();
			} else {
				manager.actions.stop({ canceled: true });
			}
			return hit;
		};
		fixture.droppable("B").collisionDetector = (input: CollisionInput): Collision | null => {
			calls.push("detector");
			return null;
		};
		manager.dragOperation.shape = rectangle(46, 46, 10, 10);
		await settle();
		assert fixture.ends.length == 1 && fixture.ends[0].canceled, action;
		assert calls.length == 0, `${action}: ${calls.join(",")}`;
		manager.destroy();
	}
}

test "a collision pass that fails while a drop waits for work cancels the drop" {
	const fixture = await setup();
	const manager = fixture.manager;
	const work = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	const target = fixture.droppable("B");
	const detect = target.collisionDetector;
	target.collisionDetector = (input: CollisionInput): Collision | null => {
		throw new Error("detector failed");
	};
	assert throwsWith(() => { manager.collisionObserver.forceUpdate(); }, "detector failed");
	target.collisionDetector = detect;
	work.resolve();
	await settle();
	assert fixture.ends.map((end: DragEndEvent): string => `${end.canceled}`).join(",") == "true";
	manager.destroy();
}

test "a detector or collision listener that calls stop commits the final target" {
	for (const during of ["detector", "collision"]) {
		const fixture = await setup();
		const manager = fixture.manager;
		if (during == "collision") {
			manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
				manager.actions.stop();
			});
		} else {
			const target = fixture.droppable("B");
			const detect = target.collisionDetector;
			target.collisionDetector = (input: CollisionInput): Collision | null => {
				manager.actions.stop();
				return detect(input);
			};
		}
		manager.dragOperation.position.current = point(250, 50);
		await settle();
		assert fixture.ends.length == 1, during;
		assert targetsOf(fixture.ends) == "B", during;
		manager.destroy();
	}
}

test "a final detector or collision listener that throws cancels the drop" {
	for (const during of ["detector", "collision"]) {
		const fixture = await setup();
		const manager = fixture.manager;
		const operation = manager.dragOperation;
		const target = fixture.droppable("B");
		const detect = target.collisionDetector;
		const remove = manager.monitor.onCollision(
			(event: CollisionEvent, m: DragDropManager): void => {
				if (during == "collision") { throw new Error(during); }
			},
		);
		if (during == "detector") {
			target.collisionDetector = (input: CollisionInput): Collision | null => {
				throw new Error(during);
			};
		}
		operation.position.current = point(250, 50);
		assert throwsWith(() => { manager.actions.stop(); }, during), during;
		remove();
		target.collisionDetector = detect;
		await settle();
		assert fixture.ends.length == 1 && fixture.ends[0].canceled, during;
		assert operation.status.idle, during;
		await begin(fixture);
		manager.destroy();
	}
}

test "the drop target waits for the final id or shape change" {
	for (const change of ["id", "shape"]) {
		const fixture = await setup();
		const manager = fixture.manager;
		const operation = manager.dragOperation;
		operation.position.current = point(250, 50);
		if (change == "id") {
			fixture.droppable("B").id = "renamed";
		} else {
			let remove: () => void = () => {};
			remove = manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
				remove();
				operation.shape = rectangle(245, 45, 10, 10);
			});
		}
		manager.actions.stop();
		await settle();
		assert fixture.ends.length == 1, change;
		assert targetsOf(fixture.ends) == (change == "id" ? "renamed" : "B"), change;
		manager.destroy();
	}
}

test "relative input handlers run in order and accepted commands drain before the drop" {
	const fixture = await setup();
	const manager = fixture.manager;
	const operation = manager.dragOperation;
	const render = new Deferred();
	const positions: float64[] = [];
	manager.monitor.onDragMove(async (event: DragMoveEvent, m: DragDropManager): Promise<void> => {
		event.preventDefault();
		positions.push(operation.position.current.x);
		if (positions.length == 1) { await render.promise; }
		operation.position.current = point(operation.position.current.x + 200, 50);
	});
	manager.actions.move({ by: point(200, 0) });
	manager.actions.move({ by: point(200, 0) });
	manager.actions.stop();
	await settle();
	assert positions.join(",") == "50";
	assert fixture.ends.length == 0;
	render.resolve();
	await settle();
	assert positions.join(",") == "50,250";
	assert fixture.ends.length == 1 && targetsOf(fixture.ends) == "C";
	manager.destroy();
}

test "cancellation discards relative commands not yet dispatched" {
	const fixture = await setup();
	const manager = fixture.manager;
	const render = new Deferred();
	let calls: int32 = 0;
	const unsubscribe = manager.monitor.onDragMove(
		(event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			calls += 1;
			return render.promise;
		},
	);
	manager.actions.move({ by: point(200, 0) });
	manager.actions.move({ by: point(200, 0) });
	manager.actions.stop({ canceled: true });
	unsubscribe();
	await settle();
	await begin(fixture);
	render.resolve();
	await settle();
	assert calls == 1;
	assert manager.dragOperation.position.current.equals(point(50, 50));
	manager.destroy();
}

test "default motion stays immediate and old input never replays after asynchronous work" {
	const fixture = await setup();
	const manager = fixture.manager;
	const operation = manager.dragOperation;
	const work = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	manager.actions.move({ to: point(250, 50) });
	await settle();
	assert operation.position.current.equals(point(250, 50));
	manager.actions.move({ to: point(450, 50) });
	await settle();
	assert operation.position.current.equals(point(450, 50));
	work.resolve();
	await settle();
	assert operation.position.current.equals(point(450, 50));
	assert operation.targetIdentifier == "C";
	manager.destroy();
}

test "geometry an overlapping pointer handler changed is rechecked whichever finishes first" {
	for (const first of ["move", "placement"]) {
		const fixture = await setup();
		const manager = fixture.manager;
		const movement = new Deferred();
		const placement = new Deferred();
		const layout = new Deferred();
		const targets: string[] = [];
		manager.monitor.onDragMove(async (event: DragMoveEvent, m: DragDropManager): Promise<void> => {
			await layout.promise;
			fixture.droppable("B").shape = rectangle(400, 0, 100, 100);
			fixture.droppable("C").shape = rectangle(200, 0, 100, 100);
			await movement.promise;
		});
		manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			const id = idOf(event.operation.target);
			targets.push(id);
			return id == "B" ? placement.promise : null;
		});
		manager.actions.move({ to: point(250, 50) });
		manager.actions.stop();
		await settle();
		assert targets.join(",") == "B", first;
		layout.resolve();
		await settle();
		(first == "move" ? movement : placement).resolve();
		await settle();
		assert fixture.ends.length == 0, first;
		movement.resolve();
		placement.resolve();
		await settle();
		assert targets.join(",") == "B,C", `${first}: ${targets.join(",")}`;
		assert targetsOf(fixture.ends) == "C", first;
		manager.destroy();
	}
}

test "an explicit sortable self-target holds when the pointer handler finishes" {
	const fixture = await setup();
	const manager = fixture.manager;
	const movement = new Deferred();
	const placement = new Deferred();
	new Droppable(
		{
			id: "source",
			register: false,
			collisionDetector: (input: CollisionInput): Collision | null => null,
		},
		manager,
	).register();
	manager.monitor.onDragMove(async (event: DragMoveEvent, m: DragDropManager): Promise<void> => {
		await movement.promise;
		fixture.droppable("B").shape = rectangle(400, 0, 100, 100);
		fixture.droppable("C").shape = rectangle(200, 0, 100, 100);
	});
	manager.monitor.onDragOver(async (event: DragOverEvent, m: DragDropManager): Promise<void> => {
		if (idOf(event.operation.target) == "B") {
			await manager.actions.setDropTarget("source");
			await placement.promise;
		}
	});
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	await settle();
	movement.resolve();
	await settle();
	placement.resolve();
	await settle();
	assert targetsOf(fixture.ends) == "source", targetsOf(fixture.ends);
	manager.destroy();
}

test "collisions are published and applied throughout overlapping absolute move handlers" {
	const fixture = await setup();
	const manager = fixture.manager;
	const work: Deferred[] = [];
	for (let i: int32 = 0; i < 6; i += 1) { work.push(new Deferred()); }
	const published: string[] = [];
	let moves: int32 = 0;
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		const at = moves;
		moves += 1;
		return work[at].promise;
	});
	manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		published.push(event.collisions.length > 0 ? event.collisions[0].id : "none");
	});
	for (let i: int32 = 0; i < work.length; i += 1) {
		const target = i % 2 == 1 ? "C" : "B";
		manager.actions.move({ to: point(i % 2 == 1 ? 450 : 250, 50) });
		await settle();
		const collisions = manager.collisionObserver.collisions;
		assert collisions.length > 0 && collisions[0].id == target, `${i}`;
		assert published[published.length - 1] == target, `${i}`;
		assert manager.dragOperation.targetIdentifier == target, `${i}`;
		if (i > 0) {
			work[i - 1].resolve();
			await settle();
		}
	}
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 0;
	work[work.length - 1].resolve();
	await settle();
	assert fixture.ends.length == 1 && targetsOf(fixture.ends) == "C";
	manager.destroy();
}

test "every accepted absolute move drains before the drop without holding back newer targets" {
	const fixture = await setup();
	const manager = fixture.manager;
	const operation = manager.dragOperation;
	const first = new Deferred();
	const second = new Deferred();
	let moves: int32 = 0;
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		moves += 1;
		return moves > 1 ? second.promise : first.promise;
	});
	manager.actions.move({ to: point(250, 50) });
	await settle();
	assert operation.targetIdentifier == "B";
	manager.actions.move({ to: point(450, 50) });
	await settle();
	assert operation.targetIdentifier == "C";
	manager.actions.stop();
	manager.actions.move({ to: point(50, 50) });
	second.resolve();
	await settle();
	assert fixture.ends.length == 0;
	assert moves == 2;
	assert operation.position.current.equals(point(450, 50));
	first.resolve();
	await settle();
	assert fixture.ends.length == 1 && targetsOf(fixture.ends) == "C";
	assert fixture.ends[0].operation.position.current.equals(point(450, 50));
	manager.destroy();
}

test "a cancel ends a normal drop without draining overlapping absolute move handlers" {
	const fixture = await setup();
	const manager = fixture.manager;
	const work = [new Deferred(), new Deferred()];
	let moves: int32 = 0;
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		const at = moves;
		moves += 1;
		return work[at].promise;
	});
	manager.actions.move({ to: point(250, 50) });
	await settle();
	manager.actions.move({ to: point(450, 50) });
	await settle();
	manager.actions.stop();
	assert fixture.ends.length == 0;
	manager.actions.stop({ canceled: true });
	assert fixture.ends.length == 1 && fixture.ends[0].canceled;
	assert targetsOf(fixture.ends) == "C";
	for (const entry of work) { entry.resolve(); }
	await settle();
	assert fixture.ends.length == 1;
	assert manager.dragOperation.status.idle;
	manager.destroy();
}

test "a synchronous move error keeps the earlier returned work" {
	const fixture = await setup();
	const manager = fixture.manager;
	const work = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		throw new Error("move");
	});
	assert throwsWith(() => { manager.actions.move({ to: point(250, 50) }); }, "move");
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 0;
	work.resolve();
	await settle();
	assert fixture.ends.length == 1;
	assert fixture.ends[0].operation.position.current.equals(point(50, 50));
	manager.destroy();
}

test "a target action waits for every returned handler while keeping the latest pointer input" {
	const fixture = await setup();
	const manager = fixture.manager;
	const operation = manager.dragOperation;
	const first = new Deferred();
	const second = new Deferred();
	for (const hold of [first, second]) {
		manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null =>
			idOf(event.operation.target) == "B" ? hold.promise : null);
	}
	let finished = false;
	const action = manager.actions.setDropTarget("B").then((prevented: boolean): void => {
		finished = true;
	});
	manager.actions.move({ to: point(450, 50) });
	await settle();
	assert operation.position.current.equals(point(450, 50));
	assert manager.collisionObserver.computeCollisions()[0].id == "C";
	assert operation.targetIdentifier == "B";
	assert !manager.collisionObserver.disabled;
	first.resolve();
	await settle();
	assert !finished;
	assert operation.targetIdentifier == "B";
	second.resolve();
	await action;
	await settle();
	assert operation.targetIdentifier == "C";
	manager.destroy();
}

test "a handler can await its nested target action without waiting on itself" {
	const fixture = await setup();
	const manager = fixture.manager;
	const child = new Deferred();
	const order: string[] = [];
	manager.monitor.onDragOver(async (event: DragOverEvent, m: DragDropManager): Promise<void> => {
		const id = idOf(event.operation.target);
		if (id == "B") {
			order.push("parent");
			await manager.actions.setDropTarget("C");
			order.push("parent finished");
		} else if (id == "C") {
			order.push("child");
			await child.promise;
			order.push("child finished");
		}
	});
	const action = manager.actions.setDropTarget("B");
	await settle();
	assert order.join(",") == "parent,child";
	child.resolve();
	await action;
	assert order.join(",") == "parent,child,child finished,parent finished";
	manager.destroy();
}

test "a same-target acknowledgment does not attach to its own pending action" {
	const fixture = await setup();
	const manager = fixture.manager;
	manager.monitor.onDragOver(async (event: DragOverEvent, m: DragDropManager): Promise<void> => {
		const target = event.operation.target;
		await manager.actions.setDropTarget(target === null ? null : target!.id);
	});
	await manager.actions.setDropTarget("B");
	assert manager.dragOperation.targetIdentifier == "B";
	manager.destroy();
}

test "an accepted input handler finishes before the drop and new movement is refused" {
	const fixture = await setup();
	const manager = fixture.manager;
	const input = new Deferred();
	manager.monitor.onDragMove(async (event: DragMoveEvent, m: DragDropManager): Promise<void> => {
		event.preventDefault();
		await input.promise;
		manager.dragOperation.position.current = point(450, 50);
	});
	manager.actions.move({ by: point(10, 0) });
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 0;
	manager.actions.move({ to: point(250, 50) });
	input.resolve();
	await settle();
	assert fixture.ends.length == 1;
	assert fixture.ends[0].operation.position.current.equals(point(450, 50));
	assert targetsOf(fixture.ends) == "C";
	manager.destroy();
}

test "a cancel ends at once and old default movement is ignored in a later drag" {
	const fixture = await setup();
	const manager = fixture.manager;
	const operation = manager.dragOperation;
	const old = new Deferred();
	const unsubscribe = manager.monitor.onDragMove(
		(event: DragMoveEvent, m: DragDropManager): Promise<void> | null => old.promise,
	);
	manager.actions.move({ to: point(450, 50) });
	manager.actions.stop({ canceled: true });
	assert fixture.ends.length == 1 && fixture.ends[0].canceled;
	unsubscribe();
	await settle();
	await begin(fixture);
	const current = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		current.promise);
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	old.resolve();
	await settle();
	assert operation.position.current.equals(point(250, 50));
	assert operation.targetIdentifier == "B";
	assert fixture.ends.length == 1;
	current.resolve();
	await settle();
	assert fixture.ends.length == 2 && idOf(fixture.ends[1].operation.target) == "B";
	manager.destroy();
}

test "sibling work is retained after a handler throws or rejects" {
	for (const synchronous of [false, true]) {
		const fixture = await setup();
		const manager = fixture.manager;
		const sibling = new Deferred();
		const failed = new Deferred();
		manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null =>
			sibling.promise);
		manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			if (synchronous) { throw new Error("handler"); }
			return failed.promise;
		});
		const errors: string[] = [];
		const action = manager.actions.setDropTarget("B").then(
			(prevented: boolean): void => {},
			(error: Error): void => { errors.push(error.message); },
		);
		manager.actions.stop();
		if (!synchronous) { failed.reject(new Error("handler")); }
		await settle();
		assert errors.length == 0, `${synchronous}`;
		assert fixture.ends.length == 0, `${synchronous}`;
		sibling.resolve();
		await action;
		await settle();
		assert errors.join(",") == "handler", `${synchronous}`;
		assert fixture.ends.length == 1, `${synchronous}`;
		manager.destroy();
	}
}

test "a failed asynchronous move does not stay pending" {
	const fixture = await setup();
	const manager = fixture.manager;
	const input = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		event.preventDefault();
		return input.promise;
	});
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	input.reject(new Error("move"));
	await settle();
	assert fixture.ends.length == 1 && targetsOf(fixture.ends) == "A";
	assert fixture.ends[0].operation.position.current.equals(point(50, 50));
	manager.destroy();
}

test "a render a failing handler started finishes before its error is reported" {
	const fixture = await setup();
	const manager = fixture.manager;
	const handler = new Deferred();
	const render = new Deferred();
	manager.monitor.onDragOver(async (event: DragOverEvent, m: DragDropManager): Promise<void> => {
		await handler.promise;
		manager.renderer = (): Promise<void> => render.promise;
		throw new Error("handler");
	});
	let finished = false;
	const action = manager.actions.setDropTarget("B").then(
		(prevented: boolean): void => {},
		(error: Error): void => { finished = true; },
	);
	handler.resolve();
	await settle();
	assert !finished;
	render.resolve();
	await action;
	assert finished;
	manager.destroy();
}

test "a target action waits for a render that replaces a synchronous dragover commit" {
	const fixture = await setup();
	const manager = fixture.manager;
	manager.collisionObserver.disable();
	const first = new Deferred();
	const replacement = new Deferred();
	manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		manager.renderer = (): Promise<void> => first.promise;
		return null;
	});
	let complete = false;
	const action = manager.actions.setDropTarget("B").then((prevented: boolean): void => {
		complete = true;
	});
	manager.actions.stop();
	manager.renderer = (): Promise<void> => replacement.promise;
	first.resolve();
	await settle();
	assert !complete;
	assert fixture.ends.length == 0;
	replacement.resolve();
	await action;
	await settle();
	assert complete;
	assert fixture.ends.length == 1 && targetsOf(fixture.ends) == "B";
	manager.destroy();
}

test "the renderer is read again after returned target work finishes" {
	const fixture = await setup();
	const manager = fixture.manager;
	manager.collisionObserver.disable();
	const work = new Deferred();
	let renders: int32 = 0;
	manager.renderer = (): Promise<void> => {
		renders += 1;
		return resolved();
	};
	manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	const action = manager.actions.setDropTarget("B");
	await settle();
	assert renders == 1, `${renders}`;
	work.resolve();
	await action;
	assert renders == 2, `${renders}`;
	manager.destroy();
}

test "disabling the observer survives a handler's completion" {
	const fixture = await setup();
	const manager = fixture.manager;
	const observer = manager.collisionObserver;
	const placement = new Deferred();
	manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null =>
		idOf(event.operation.target) == "B" ? placement.promise : null);
	const action = manager.actions.setDropTarget("B");
	manager.actions.move({ to: point(450, 50) });
	observer.disable();
	placement.resolve();
	await action;
	await settle();
	assert observer.disabled;
	assert manager.dragOperation.targetIdentifier == "B";
	observer.enable();
	await settle();
	assert manager.dragOperation.targetIdentifier == "C";
	manager.destroy();
}

// dnd-kit's dragstart listener returns work that must not be waited on; a dragstart listener here
// returns no work, so the case pins only that another manager's drag is not held.
test "a drop waits neither for an unrelated dispatch nor for another manager's work" {
	const first = await setup();
	const second = await setup();
	const work = new Deferred();
	first.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null =>
		work.promise);
	const action = first.manager.actions.setDropTarget("B");
	let started: int32 = 0;
	second.manager.monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => {
		started += 1;
	});
	second.manager.monitor.dispatchDragStart(
		new DragStartEvent(second.manager.dragOperation.snapshot(), null),
	);
	second.manager.actions.move({ to: point(250, 50) });
	second.manager.actions.stop();
	await settle();
	assert started == 1;
	assert second.ends.length == 1 && targetsOf(second.ends) == "B";
	work.resolve();
	await action;
	first.manager.destroy();
	second.manager.destroy();
}
