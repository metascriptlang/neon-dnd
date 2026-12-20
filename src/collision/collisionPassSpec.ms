// dnd-kit packages/collision/tests/collision-pass.test.ts @5fb553a.
import { pointerIntersection } from "./detectors";
import { Collision, CollisionInput } from "./types";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Rectangle } from "../geometry/rectangle";
import { CollisionEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { batch } from "../state/reactive";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 30; i += 1) { await Promise.resolve(0); }
}

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

// dnd-kit's detector also checks that it receives the manager's drag operation and its
// own droppable; a detector here takes the fields they carry (docs/DND.md §collision).
test "input and geometry batches coalesce into one pass that keeps each target's own detector" {
	const manager = new DragDropManager();
	const source = new Draggable({ id: "source", register: false }, manager);
	source.register();
	const shape = rectangle(45, 45, 10, 10);
	let calls: int32 = 0;
	let events: int32 = 0;
	let wrongInput = "";
	const targets: Droppable[] = [];
	for (let index: int32 = 0; index < 20; index += 1) {
		const id = `${index}`;
		const detector = (input: CollisionInput): Collision | null => {
			calls += 1;
			const current = input.dragShape === null ? null : input.dragShape!.current;
			if (input.droppableId != id || current === null || !current!.sameAs(shape)) {
				wrongInput = input.droppableId;
			}
			return pointerIntersection(input);
		};
		const target = new Droppable(
			{ id, register: false, collisionDetector: detector },
			manager,
		);
		target.shape = rectangle((index * 200) as float64, 0, 100, 100);
		target.register();
		targets.push(target);
	}
	manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		events += 1;
	});
	manager.actions.start({ source, coordinates: { x: 50, y: 50 } });
	await settle();
	manager.dragOperation.shape = shape;
	await settle();
	calls = 0;
	events = 0;

	batch(() => {
		for (const target of targets) { target.shape = target.shape!.translated(0, 1); }
	});
	await settle();
	assert calls == 20 && events == 1, `batch: ${calls} ${events}`;

	calls = 0;
	events = 0;
	for (const target of targets) { target.shape = target.shape!.translated(0, 1); }
	await settle();
	assert calls == 20 && events == 1, `writes: ${calls} ${events}`;

	calls = 0;
	events = 0;
	manager.actions.move({ to: { x: 51, y: 50 } });
	manager.actions.move({ to: { x: 52, y: 50 } });
	await settle();
	assert calls == 20 && events == 1, `moves: ${calls} ${events}`;

	calls = 0;
	events = 0;
	for (let i: int32 = 0; i < 10; i += 1) { manager.collisionObserver.forceUpdate(false); }
	assert calls == 0;
	await settle();
	assert calls == 20 && events == 1, `forced: ${calls} ${events}`;
	assert wrongInput == "", wrongInput;
	manager.destroy();
	await settle();
}
