// dnd-kit packages/geometry/src/distance/{distance,types}.ts @5fb553a. dnd-kit's Distance is a number or an
// object with x and/or y; here an absent axis is null, and a radius stands for the number form.
import { Point } from "./point";

export struct Distance {
	radius: float64 | null;
	x: float64 | null;
	y: float64 | null;
}

export function radius(this typeof Distance, value: float64): Distance {
	return { radius: value, x: null, y: null };
}

export function axes(this typeof Distance, x: float64 | null, y: float64 | null): Distance {
	return { radius: null, x, y };
}

// True once a movement from the start goes past the distance.
export function exceededBy(this limit: Distance, moved: Point): boolean {
	const dx = Math.abs(moved.x);
	const dy = Math.abs(moved.y);
	if (limit.radius !== null) { return Math.sqrt(dx * dx + dy * dy) > limit.radius!; }
	if (limit.x !== null && limit.y !== null) { return dx > limit.x! && dy > limit.y!; }
	if (limit.x !== null) { return dx > limit.x!; }
	if (limit.y !== null) { return dy > limit.y!; }
	return false;
}

test "a distance is exceeded by radius, by both axes, or by one axis" {
	assert Distance.radius(5).exceededBy({ x: 3, y: 4.1 });
	assert !Distance.radius(5).exceededBy({ x: 3, y: 4 });
	assert Distance.axes(2, 2).exceededBy({ x: 3, y: 3 }) && !Distance.axes(2, 2).exceededBy({ x: 3, y: 1 });
	assert Distance.axes(2, null).exceededBy({ x: -3, y: 0 });
	assert Distance.axes(null, 2).exceededBy({ x: 0, y: 2.5 });
	assert !Distance.axes(null, null).exceededBy({ x: 9, y: 9 });
}
