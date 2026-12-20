// dnd-kit packages/abstract/src/modifiers/boundingRectangle.ts @5fb553a.
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";

// The transform that keeps the shape inside the bounds.
export function restrictShapeToBoundingRectangle(
	shape: Rectangle,
	transform: Point,
	bounds: Rectangle,
): Point {
	let x = transform.x;
	let y = transform.y;
	if (shape.top + transform.y <= bounds.top) {
		y = bounds.top - shape.top;
	} else if (shape.bottom() + transform.y >= bounds.top + bounds.height) {
		y = bounds.top + bounds.height - shape.bottom();
	}
	if (shape.left + transform.x <= bounds.left) {
		x = bounds.left - shape.left;
	} else if (shape.right() + transform.x >= bounds.left + bounds.width) {
		x = bounds.left + bounds.width - shape.right();
	}
	return { x, y };
}

test "a shape is held inside the bounds on each axis" {
	const shape: Rectangle = { left: 10, top: 10, width: 20, height: 20 };
	const bounds: Rectangle = { left: 0, top: 0, width: 100, height: 50 };
	const inside = restrictShapeToBoundingRectangle(shape, { x: 5, y: 5 }, bounds);
	assert inside.x == 5 && inside.y == 5;
	const past = restrictShapeToBoundingRectangle(shape, { x: 200, y: -40 }, bounds);
	assert past.x == 70 && past.y == -10;
	const below = restrictShapeToBoundingRectangle(shape, { x: -40, y: 30 }, bounds);
	assert below.x == -10 && below.y == 20;
}
