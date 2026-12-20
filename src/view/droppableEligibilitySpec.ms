// dnd-kit dom/tests/droppable-eligibility.test.ts @5fb553a. dnd-kit's DOM droppable refuses a source's
// own descendants; Neon has no DOM ancestry, so that check is left out (docs/DND.md, dom shapes) and
// these cases keep the accept policies and the collision filtering around it. The reference's `child`
// target, whose only role is that descendant check, is not registered here.
import { ViewDraggable } from "./draggable";
import { ViewDroppable } from "./droppable";
import { Draggable } from "../entities/draggable";
import { Accept, acceptTypes } from "../entities/droppable";
import { closestCorners, pointerIntersection } from "../collision/detectors";
import { Collision, CollisionDetector, CollisionInput } from "../collision/types";
import { DragDropManager } from "../manager/manager";
import { StatusValue } from "../manager/status";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { batch } from "../state/reactive";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function createSource(): ViewDraggable {
	return new ViewDraggable({ id: "source", type: "container" }, null);
}

function createTarget(id: string = "target"): ViewDroppable {
	return new ViewDroppable({ id }, null);
}

class Calls {
	count: int32 = 0;
	last: Draggable | null = null;
}

test "retains type, array and callback accept policies, including self-targets" {
	const source = createSource();
	const external = createTarget();
	const self = createTarget(source.id);
	for (const accept of [acceptTypes(["container"]), acceptTypes(["card", "container"])]) {
		external.accept = accept;
		assert external.accepts(source);
	}
	const refuse: Accept = (draggable: Draggable): boolean => false;
	for (const accept of [acceptTypes(["card"]), acceptTypes(["card"]), refuse]) {
		external.accept = accept;
		self.accept = accept;
		assert !external.accepts(source);
		assert !self.accepts(source);
	}
	const calls = new Calls();
	external.accept = (draggable: Draggable): boolean => {
		calls.count += 1;
		calls.last = draggable;
		return draggable === source;
	};
	assert external.accepts(source);
	assert calls.count == 1 && calls.last === source;
	external.accept = acceptTypes(["container"]);
	source.type = null;
	assert !external.accepts(source);
}

test "keeps element-less sources and targets compatible with the base API" {
	const target = createTarget();
	const abstractSource = new Draggable({ id: "abstract" }, null);
	assert target.accepts(abstractSource);
	assert target.accepts(createSource());
	target.accept = (draggable: Draggable): boolean => false;
	assert !target.accepts(abstractSource);
}

function ids(collisions: Collision[]): string {
	return collisions.map((c: Collision): string => c.id).join(",");
}

test "filters disabled targets and rejected types in the observer and keyboard paths" {
	for (const path of ["observer", "keyboard"]) {
		const manager = new DragDropManager();
		const source = new ViewDraggable({ id: "source", type: "container", register: false }, manager);
		const self = new ViewDroppable({ id: "source", register: false }, manager);
		const peer = new ViewDroppable({ id: "peer", register: false }, manager);
		const disabled = new ViewDroppable({ id: "disabled", register: false }, manager);
		const rejected = new ViewDroppable({ id: "rejected", register: false }, manager);
		disabled.disabled = true;
		rejected.accept = acceptTypes(["card"]);
		const entries = [self, peer, disabled, rejected];
		const detector = path == "keyboard" ? closestCorners : pointerIntersection;
		const visited: string[] = [];
		const detect: CollisionDetector = (input: CollisionInput): Collision | null => {
			visited.push(input.droppableId);
			return detector(input);
		};
		source.register();
		const square: Rectangle = { left: 0, top: 0, width: 100, height: 100 };
		for (const target of entries) {
			target.shape = square;
			target.collisionDetector = detect;
			target.register();
		}
		const operation = manager.dragOperation;
		const pointer: Point = { x: 25, y: 25 };
		const shape: Rectangle = { left: 20, top: 20, width: 10, height: 10 };
		batch(() => {
			operation.sourceIdentifier = source.id;
			operation.position.current = pointer;
			operation.shape = shape;
			operation.status.set(StatusValue.Dragging);
		});
		const compute = (): Collision[] => path == "keyboard"
			? manager.collisionObserver.computeCollisions([self, peer, disabled, rejected], detect)
			: manager.collisionObserver.computeCollisions();
		visited.length = 0;
		assert ids(compute()) == "source,peer", `${path}: ${ids(compute())}`;
		assert visited.join(",") == "source,peer", `${path}: ${visited.join(",")}`;
		await settle();
		assert ids(manager.collisionObserver.collisions) == "source,peer", path;
		peer.disabled = true;
		self.accept = (draggable: Draggable): boolean => false;
		assert compute().length == 0, path;
		await settle();
		assert manager.collisionObserver.collisions.length == 0, path;
		manager.destroy();
	}
}
