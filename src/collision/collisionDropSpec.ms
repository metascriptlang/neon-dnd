// dnd-kit packages/collision/tests/collision-drop.test.ts @5fb553a.
import { pointerIntersection } from "./detectors";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { CollisionEvent, DragEndEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";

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

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

function point(x: float64, y: float64): Point {
	return { x, y };
}

function targetOf(event: DragEndEvent): string {
	const target = event.operation.target;
	return target === null ? "none" : target!.id;
}

function at(event: DragEndEvent, x: float64, y: float64): boolean {
	return event.operation.position.current.equals(point(x, y));
}

class Fixture {
	readonly manager: DragDropManager;
	ends: DragEndEvent[] = [];

	constructor() {
		const manager = new DragDropManager();
		this.manager = manager;
		new Draggable({ id: "source", register: false }, manager).register();
		const ids = ["A", "B", "C"];
		for (let i: int32 = 0; i < ids.length; i += 1) {
			const target = new Droppable(
				{ id: ids[i], register: false, collisionDetector: pointerIntersection },
				manager,
			);
			target.shape = rectangle((i * 200) as float64, 0, 100, 100);
			target.register();
		}
		manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			this.ends.push(event);
		});
	}

	// A renderer whose placement waits until the test releases it.
	hold(): Deferred {
		const gate = new Deferred();
		this.manager.renderer = (): Promise<void> => gate.promise;
		return gate;
	}
}

async function setup(): Promise<Fixture> {
	const fixture = new Fixture();
	const manager = fixture.manager;
	manager.actions.start({ source: "source", coordinates: point(50, 50) });
	await settle();
	manager.dragOperation.shape = rectangle(45, 45, 10, 10);
	await settle();
	const target = manager.dragOperation.targetIdentifier;
	if (target != "A") { throw new Error(`the drag began over ${target ?? "nothing"}, not A`); }
	return fixture;
}

test "the last queued move is consumed before the dragend snapshot" {
	const fixture = await setup();
	const manager = fixture.manager;
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 1;
	assert targetOf(fixture.ends[0]) == "B";
	assert at(fixture.ends[0], 250, 50);
	assert manager.dragOperation.status.idle;
	manager.destroy();
}

test "a drop waits for a pending placement and delivers the latest input" {
	const fixture = await setup();
	const manager = fixture.manager;
	const gate = fixture.hold();
	manager.actions.move({ to: point(250, 50) });
	await settle();
	assert manager.dragOperation.targetIdentifier == "B";
	manager.actions.move({ to: point(450, 50) });
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 0;
	manager.actions.move({ to: point(50, 50) });
	await settle();
	assert manager.dragOperation.position.current.equals(point(450, 50));
	gate.resolve();
	await settle();
	assert fixture.ends.length == 1;
	assert targetOf(fixture.ends[0]) == "C";
	assert at(fixture.ends[0], 450, 50);
	assert manager.dragOperation.status.idle;
	manager.destroy();
}

test "a cancel skips queued movement and does not wait for the renderer" {
	const fixture = await setup();
	const manager = fixture.manager;
	const gate = fixture.hold();
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop({ canceled: true });
	assert fixture.ends.length == 1;
	assert fixture.ends[0].canceled;
	assert targetOf(fixture.ends[0]) == "A";
	assert at(fixture.ends[0], 50, 50);
	gate.resolve();
	await settle();
	assert manager.dragOperation.status.idle;
	manager.destroy();
}

test "a normal drop waiting for its placement can still be canceled" {
	const fixture = await setup();
	const manager = fixture.manager;
	const gate = fixture.hold();
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	assert fixture.ends.length == 0;
	manager.actions.stop({ canceled: true });
	assert fixture.ends.length == 1;
	assert fixture.ends[0].canceled;
	gate.resolve();
	await settle();
	assert fixture.ends.length == 1;
	manager.destroy();
}

test "a prevented collision stays prevented on the final input" {
	const fixture = await setup();
	const manager = fixture.manager;
	manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		event.preventDefault();
	});
	manager.actions.move({ to: point(250, 50) });
	manager.actions.stop();
	await settle();
	assert fixture.ends.length == 1;
	assert targetOf(fixture.ends[0]) == "A";
	manager.destroy();
}
