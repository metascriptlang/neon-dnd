// dnd-kit packages/collision/tests/stable-geometry.test.ts @5fb553a. dnd-kit calls a
// detector with the drag operation and the droppable; `inputOf` reads the fields the
// collision observer reads from them (observer.ms computeCollisions).
import {
	closestCenter,
	closestCorners,
	defaultCollisionDetection,
	directionBiased,
	pointerDistance,
	pointerIntersection,
	shapeIntersection,
} from "./detectors";
import {
	Collision,
	CollisionDetector,
	CollisionInput,
	CollisionPriority,
	CollisionType,
	DragShape,
} from "./types";
import { Droppable } from "../entities/droppable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { Modifier } from "../modifiers/modifier";

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

function point(x: float64, y: float64): Point {
	return { x, y };
}

function inputOf(manager: DragDropManager, droppable: Droppable): CollisionInput {
	const operation = manager.dragOperation;
	const shape = operation.shape;
	const dragShape: DragShape | null = shape === null
		? null
		: { initial: shape!.initial, current: shape!.current };
	return {
		droppableId: droppable.id,
		droppableShape: droppable.shape,
		position: operation.position.current,
		direction: operation.position.direction,
		dragShape,
		transform: operation.transform,
	};
}

function same(a: Collision | null, b: Collision | null): boolean {
	if (a === null || b === null) { return a === null && b === null; }
	return a!.id == b!.id && a!.value == b!.value && a!.type == b!.type &&
		a!.priority == b!.priority;
}

function describe(found: Collision | null): string {
	return found === null
		? "null"
		: `${found!.id} ${found!.value} ${found!.type.toString()} ${found!.priority}`;
}

class Setup {
	readonly manager: DragDropManager;

	constructor(shape: Rectangle = rectangle(180, 20, 100, 60)) {
		this.manager = new DragDropManager();
		this.manager.dragOperation.position.reset(point(231, 50));
		this.manager.dragOperation.shape = shape;
	}

	target(id: string, shape: Rectangle): Droppable {
		const droppable = new Droppable(
			{ id, register: false, collisionDetector: defaultCollisionDetection },
			this.manager,
		);
		droppable.shape = shape;
		return droppable;
	}

	detect(detector: CollisionDetector, droppable: Droppable): Collision | null {
		return detector(inputOf(this.manager, droppable));
	}
}

class Offset extends Modifier {
	constructor(manager: DragDropManager) {
		super(manager, null);
	}

	apply(operation: DragOperationSnapshot): Point {
		return point(-20, 0);
	}
}

test "auto-height columns keep their gap affinity as they gain and lose children" {
	const setup = new Setup();
	const a = setup.target("A", rectangle(0, 0, 220, 280));
	const b = setup.target("B", rectangle(252, 0, 220, 128));
	const beforeA = setup.detect(defaultCollisionDetection, a)!;
	const beforeB = setup.detect(defaultCollisionDetection, b)!;
	assert beforeA.value > beforeB.value;
	a.shape = rectangle(0, 0, 220, 204);
	b.shape = rectangle(252, 0, 220, 204);
	assert same(setup.detect(defaultCollisionDetection, a), beforeA);
	assert same(setup.detect(defaultCollisionDetection, b), beforeB);
	setup.manager.destroy();
}

test "scores are finite at zero distance and equal for equidistant edges" {
	const setup = new Setup(rectangle(0, 0, 400, 100));
	const a = setup.target("A", rectangle(0, 0, 220, 100));
	const b = setup.target("B", rectangle(242, 0, 1000, 10000));
	assert setup.detect(shapeIntersection, a)!.value == setup.detect(shapeIntersection, b)!.value;
	const overlap = setup.target("overlap", rectangle(200, 0, 100, 100));
	assert setup.detect(shapeIntersection, overlap)!.value == 1;
	setup.manager.destroy();
}

test "an intersection still needs a positive area, also at touching edges" {
	const setup = new Setup(rectangle(180, 20, 40, 60));
	assert setup.detect(shapeIntersection, setup.target("touch", rectangle(220, 0, 10, 100))) === null;
	assert setup.detect(shapeIntersection, setup.target("empty", rectangle(200, 20, 0, 60))) === null;
	setup.manager.destroy();
}

test "pointer containment and its priority are unchanged" {
	const setup = new Setup();
	const input = setup.target("inside", rectangle(220, 0, 20, 100));
	const explicit = setup.detect(pointerIntersection, input)!;
	const found = setup.detect(defaultCollisionDetection, input);
	assert same(found, { ...explicit, value: 1.0 / (1.0 + 20.0 * 100.0) }), describe(found);
	assert explicit.value == 1;
	assert found!.priority == CollisionPriority.High as int32;
	assert found!.type == CollisionType.PointerIntersection;
	setup.manager.destroy();
}

test "a nested rectangle stays ahead of its parent as their centres move" {
	const setup = new Setup();
	setup.manager.dragOperation.position.current = point(458, 419);
	const parent = setup.target("parent", rectangle(150, 259, 355, 636));
	const child = setup.target("child", rectangle(163, 418, 329, 129));
	const explicit = (): float64 =>
		setup.detect(pointerIntersection, child)!.value - setup.detect(pointerIntersection, parent)!.value;
	const ahead = (): boolean =>
		setup.detect(defaultCollisionDetection, child)!.value >
			setup.detect(defaultCollisionDetection, parent)!.value;
	assert explicit() > 0;
	assert ahead();
	child.shape = rectangle(163, 418, 329, 343);
	parent.shape = rectangle(150, 259, 355, 553);
	assert explicit() < 0;
	assert ahead();
	setup.manager.destroy();
}

test "a nested pointer target is entered and left on the first subpixel crossing" {
	const setup = new Setup(rectangle(450, 400, 10, 10));
	const child = setup.target("child", rectangle(163, 418, 329, 343));
	for (const y of [418.125, 417.875, 418.125, 417.875]) {
		setup.manager.dragOperation.position.current = point(458, y);
		const found = setup.detect(defaultCollisionDetection, child);
		const pointer = found !== null && found!.type == CollisionType.PointerIntersection;
		assert pointer == (y >= 418), `${y}`;
	}
	setup.manager.destroy();
}

test "resizing the feedback at a destination admits no new default candidate" {
	const setup = new Setup(rectangle(200, 20, 40, 60));
	const operation = setup.manager.dragOperation;
	const input = setup.target("left", rectangle(100, 0, 90, 100));
	assert setup.detect(defaultCollisionDetection, input) === null;
	const resized = rectangle(160, 20, 120, 60);
	operation.shape = resized;
	assert setup.detect(defaultCollisionDetection, input) === null;
	assert setup.detect(shapeIntersection, input) !== null;
	assert operation.shape!.current.sameAs(resized);
	setup.manager.destroy();
}

test "the established footprint moves on the first subpixel input" {
	const setup = new Setup(rectangle(200, 20, 40, 60));
	const input = setup.target("left", rectangle(100, 0, 100, 100));
	assert setup.detect(defaultCollisionDetection, input) === null;
	setup.manager.dragOperation.position.current = point(230.75, 50);
	assert setup.detect(defaultCollisionDetection, input) !== null;
	setup.manager.dragOperation.position.current = point(231, 50);
	assert setup.detect(defaultCollisionDetection, input) === null;
	setup.manager.destroy();
}

// dnd-kit also sets a scale on the initial shape and checks that it and the bounding
// rectangle are untouched; a Rectangle here carries no scale (docs/DND.md §geometry).
test "the footprint uses the transform the modifiers resolve" {
	const initial = rectangle(200, 20, 40, 60);
	const setup = new Setup(initial);
	const operation = setup.manager.dragOperation;
	const offset: Modifier = new Offset(setup.manager);
	operation.modifiers = [offset];
	const input = setup.target("left", rectangle(100, 0, 100, 100));
	assert setup.detect(defaultCollisionDetection, input) !== null;
	assert operation.shape!.initial.sameAs(initial);
	setup.manager.destroy();
}

test "resetting the shape history rebases the footprint" {
	const setup = new Setup(rectangle(200, 20, 40, 60));
	const operation = setup.manager.dragOperation;
	const input = setup.target("left", rectangle(100, 0, 90, 100));
	assert setup.detect(defaultCollisionDetection, input) === null;
	operation.shape = null;
	operation.shape = rectangle(160, 20, 120, 60);
	assert setup.detect(defaultCollisionDetection, input) !== null;
	setup.manager.destroy();
}

test "closest corners averages corresponding corner distances and falls back to the pointer" {
	const source = rectangle(-2.3, 5.4, 9.1, 17.2);
	const setup = new Setup(source);
	const bounds = rectangle(3.4, -22.1, 41.3, 3.8);
	const input = setup.target("corners", bounds);
	const scores = (corners: Point[]): boolean => {
		const targetCorners = bounds.corners();
		let total: float64 = 0;
		for (let i: int32 = 0; i < 4; i += 1) {
			total += Point.distance(targetCorners[i], corners[i]);
		}
		const expected: Collision = {
			id: "corners",
			value: 1 / (total / 4),
			type: CollisionType.Collision,
			priority: CollisionPriority.Normal as int32,
		};
		const found = setup.detect(closestCorners, input);
		return same(found, expected);
	};
	assert scores(source.corners());
	setup.manager.dragOperation.shape = null;
	const pointer = setup.manager.dragOperation.position.current;
	assert scores([pointer, pointer, pointer, pointer]);
	setup.manager.destroy();
}

test "exact-match scores, direction filtering and intersection precedence hold" {
	const bounds = rectangle(222, 40, 20, 20);
	const setup = new Setup(bounds);
	const operation = setup.manager.dragOperation;
	const input = setup.target("same", bounds);
	assert same(setup.detect(directionBiased, input), setup.detect(defaultCollisionDetection, input));
	operation.position.current = point(232, 50);
	assert setup.detect(directionBiased, input)!.value == 1;
	assert setup.detect(directionBiased, setup.target("left", rectangle(0, 40, 20, 20))) === null;
	assert setup.detect(closestCorners, input)!.value == Infinity;
	assert setup.detect(pointerDistance, input)!.value == Infinity;
	assert same(setup.detect(closestCenter, input), setup.detect(defaultCollisionDetection, input));
	const far = setup.target("right", rectangle(322, 40, 20, 20));
	assert setup.detect(closestCenter, far)!.value == 1.0 / 100.0;
	operation.shape = null;
	assert setup.detect(directionBiased, input) === null;
	assert same(setup.detect(closestCenter, far), setup.detect(pointerDistance, far));
	setup.manager.destroy();
}

test "every detector skips an unmeasured droppable" {
	const setup = new Setup();
	const input = setup.target("unmeasured", rectangle(0, 0, 400, 400));
	input.shape = null;
	const detectors: CollisionDetector[] = [
		closestCorners,
		closestCenter,
		directionBiased,
		pointerDistance,
		pointerIntersection,
		shapeIntersection,
		defaultCollisionDetection,
	];
	for (const detector of detectors) {
		assert setup.detect(detector, input) === null;
	}
	setup.manager.destroy();
}
