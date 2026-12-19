// dnd-kit packages/abstract/src/core/collision/types.ts @5fb553a. dnd-kit hands a detector the whole drag
// operation and droppable entity; a detector reads only the fields below, so they are its input here, and the
// manager fills them in.
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";

export enum CollisionPriority {
	Lowest,
	Low,
	Normal,
	High,
	Highest,
}

export enum CollisionType {
	Collision,
	ShapeIntersection,
	PointerIntersection,
}

export enum Direction {
	Up,
	Down,
	Left,
	Right,
}

export struct Collision {
	id: string;
	// A CollisionPriority, or a finer number between them.
	priority: int32;
	type: CollisionType;
	value: float64;
}

export struct DragShape {
	initial: Rectangle;
	current: Rectangle;
}

export struct CollisionInput {
	droppableId: string;
	droppableShape: Rectangle | null;
	position: Point;
	direction: Direction | null;
	dragShape: DragShape | null;
	transform: Point;
}

export type CollisionDetector = (input: CollisionInput) => Collision | null;

// Pointer hits take precedence over the other built-in collision scores.
export function collision(
	id: string,
	value: float64,
	type: CollisionType = CollisionType.Collision,
): Collision {
	const priority = type == CollisionType.PointerIntersection
		? CollisionPriority.High
		: CollisionPriority.Normal;
	return { id, value, type, priority: priority as int32 };
}
