// dnd-kit packages/collision/src/algorithms/*.ts @5fb553a. Every shape here is a Rectangle (geometry/rectangle.ms),
// so dnd-kit's isRectangle checks always hold and their non-rectangle branches are gone.
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { Collision, CollisionDetector, CollisionInput, CollisionType, Direction, collision } from "./types";

function pointerInside(input: CollisionInput, rankByArea: boolean): Collision | null {
	const target = input.droppableShape;
	if (target === null || !target!.containsPoint(input.position)) { return null; }
	const value = rankByArea
		? 1 / (1 + target!.area())
		: 1 / Point.distance(target!.center(), input.position);
	return collision(input.droppableId, value, CollisionType.PointerIntersection);
}

// The distance from the pointer to the target's nearest edge, so a container that grows when a
// card enters it does not undo the placement by moving its centre.
function shapeOverlap(input: CollisionInput, shape: Rectangle | null): Collision | null {
	const target = input.droppableShape;
	if (target === null || shape === null || shape!.intersectionArea(target!) == 0) { return null; }
	const p = input.position;
	const distance = Math.hypot(
		Math.max(target!.left - p.x, 0, p.x - target!.right()),
		Math.max(target!.top - p.y, 0, p.y - target!.bottom()),
	);
	return collision(input.droppableId, 1 / (1 + distance), CollisionType.ShapeIntersection);
}

export const pointerIntersection: CollisionDetector = (input: CollisionInput): Collision | null =>
	pointerInside(input, false);

export const shapeIntersection: CollisionDetector = (input: CollisionInput): Collision | null =>
	shapeOverlap(input, input.dragShape === null ? null : input.dragShape!.current);

// The smallest target holding the pointer; else a target the drag's starting footprint, moved by the
// drag, overlaps, nearest the pointer first.
export const defaultCollisionDetection: CollisionDetector = (input: CollisionInput): Collision | null => {
	const inside = pointerInside(input, true);
	if (inside !== null) { return inside; }
	const footprint = input.dragShape === null
		? null
		: input.dragShape!.initial.translated(input.transform.x, input.transform.y);
	return shapeOverlap(input, footprint);
};

export const closestCenter: CollisionDetector = (input: CollisionInput): Collision | null => {
	const target = input.droppableShape;
	if (target === null) { return null; }
	const found = defaultCollisionDetection(input);
	if (found !== null) { return found; }
	const center = input.dragShape === null ? input.position : input.dragShape!.current.center();
	return collision(input.droppableId, 1 / Point.distance(target!.center(), center));
};

export const closestCorners: CollisionDetector = (input: CollisionInput): Collision | null => {
	const target = input.droppableShape;
	if (target === null) { return null; }
	const source = input.dragShape === null ? null : input.dragShape!.current;
	const x = source === null ? input.position.x : source!.left;
	const y = source === null ? input.position.y : source!.top;
	const dxLeft = target!.left - x;
	const dyTop = target!.top - y;
	const dxRight = target!.right() - (source === null ? x : x + source!.width);
	const dyBottom = target!.bottom() - (source === null ? y : y + source!.height);
	const distance = Math.hypot(dxLeft, dyTop) + Math.hypot(dxRight, dyTop) +
		Math.hypot(dxLeft, dyBottom) + Math.hypot(dxRight, dyBottom);
	return collision(input.droppableId, 1 / (distance / 4));
};

export const pointerDistance: CollisionDetector = (input: CollisionInput): Collision | null => {
	const target = input.droppableShape;
	if (target === null) { return null; }
	return collision(input.droppableId, 1 / Point.distance(target!.center(), input.position));
};

// Only targets ahead of the drag in the direction it last moved.
export const directionBiased: CollisionDetector = (input: CollisionInput): Collision | null => {
	const target = input.droppableShape;
	if (target === null || input.dragShape === null) { return null; }
	if (input.direction === null) { return defaultCollisionDetection(input); }
	const center = input.dragShape!.current.center();
	const ahead = match (input.direction!) {
		Direction.Down => target!.bottom() >= center.y,
		Direction.Up => target!.top <= center.y,
		Direction.Left => target!.left <= center.x,
		Direction.Right => target!.right() >= center.x,
	};
	if (!ahead) { return null; }
	const distance = Point.distance(target!.center(), center);
	return collision(input.droppableId, distance == 0 ? 1 : 1 / distance);
};

function at(x: float64, y: float64, target: Rectangle | null, drag: Rectangle | null): CollisionInput {
	return {
		droppableId: "t",
		droppableShape: target,
		position: { x, y },
		direction: null,
		dragShape: drag === null ? null : { initial: drag!, current: drag! },
		transform: { x: 0, y: 0 },
	};
}

test "the default detector prefers the smaller target under the pointer" {
	const small: Rectangle = { left: 0, top: 0, width: 10, height: 10 };
	const big: Rectangle = { left: 0, top: 0, width: 100, height: 100 };
	const onSmall = defaultCollisionDetection(at(5, 5, small, null))!;
	const onBig = defaultCollisionDetection(at(5, 5, big, null))!;
	assert onSmall.type == CollisionType.PointerIntersection && onSmall.value > onBig.value;
	assert onSmall.priority > collision("x", 1).priority;
}

test "outside the pointer, the drag footprint moved by the transform decides" {
	const target: Rectangle = { left: 100, top: 0, width: 50, height: 50 };
	const drag: Rectangle = { left: 0, top: 0, width: 20, height: 20 };
	const still = at(10, 10, target, drag);
	assert defaultCollisionDetection(still) == null;
	const moved: CollisionInput = { ...still, transform: { x: 90, y: 0 } };
	const hit = defaultCollisionDetection(moved)!;
	assert hit.type == CollisionType.ShapeIntersection;
	assert Math.abs(hit.value - 1.0 / 91.0) < 0.000001;
}

test "closest centre and corners rank a nearer target higher" {
	const near: Rectangle = { left: 20, top: 0, width: 10, height: 10 };
	const far: Rectangle = { left: 200, top: 0, width: 10, height: 10 };
	assert closestCenter(at(0, 5, near, null))!.value > closestCenter(at(0, 5, far, null))!.value;
	assert closestCorners(at(0, 5, near, null))!.value > closestCorners(at(0, 5, far, null))!.value;
	assert pointerDistance(at(0, 5, near, null))!.value > pointerDistance(at(0, 5, far, null))!.value;
	assert closestCenter(at(0, 0, null, null)) == null;
}

test "a direction-biased drag skips targets behind it" {
	const drag: Rectangle = { left: 50, top: 50, width: 10, height: 10 };
	const above: Rectangle = { left: 50, top: 0, width: 10, height: 10 };
	const goingDown: CollisionInput = { ...at(55, 55, above, drag), direction: Direction.Down };
	const goingUp: CollisionInput = { ...at(55, 55, above, drag), direction: Direction.Up };
	assert directionBiased(goingDown) == null;
	assert directionBiased(goingUp) !== null;
}
