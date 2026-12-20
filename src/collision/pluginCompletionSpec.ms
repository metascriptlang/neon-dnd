// dnd-kit packages/collision/tests/plugin-completion.test.ts @5fb553a. dnd-kit's
// PlacementPlugin only owns a createDragTasks; the DragTasks stand for it.
import { pointerIntersection } from "./detectors";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { DragEndEvent, DragMoveEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { DragTask, DragTasks } from "../utilities/dragTasks";

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};

	constructor() {
		let resolve: () => void = () => {};
		this.promise = new Promise<void>((done, fail) => { resolve = () => { done(); }; });
		this.resolve = resolve;
	}
}

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "returned plugin work joins collision and drop delivery" {
	const manager = new DragDropManager();
	const tasks = new DragTasks(manager);
	const source = new Draggable({ id: "source", register: false }, manager);
	source.register();
	const droppable = new Droppable(
		{ id: "target", register: false, collisionDetector: pointerIntersection },
		manager,
	);
	droppable.shape = rectangle(200, 0, 100, 100);
	droppable.register();
	const ends: string[] = [];
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		const target = event.operation.target;
		ends.push(target === null ? "none" : target!.id);
	});
	manager.actions.start({ source, coordinates: { x: 50, y: 50 } });
	await settle();
	manager.dragOperation.shape = rectangle(45, 45, 10, 10);
	await settle();
	const work = new Deferred();
	manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null =>
		tasks.run(async (task: DragTask): Promise<void> => {
			event.preventDefault();
			if (!(await task.waitFor(work.promise))) { return; }
			const moved: Point = { x: 251, y: 50 };
			manager.dragOperation.position.current = moved;
		}));
	manager.actions.move({ to: { x: 250, y: 50 } });
	manager.actions.stop();
	await settle();
	assert !manager.collisionObserver.disabled;
	assert manager.dragOperation.targetIdentifier === null;
	assert ends.length == 0, ends.join(",");
	manager.actions.move({ to: { x: 0, y: 0 } });
	work.resolve();
	await settle();
	assert ends.join(",") == "target";
	assert manager.dragOperation.status.idle;
	tasks.destroy();
	manager.destroy();
	await settle();
}
