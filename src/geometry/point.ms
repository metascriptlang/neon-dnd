// dnd-kit packages/geometry/src/point/Point.ts and types/{coordinates,axis}.ts @5fb553a.
export struct Point {
	x: float64;
	y: float64;
}

export enum Axis {
	Horizontal,
	Vertical,
}

export function delta(this typeof Point, a: Point, b: Point): Point {
	return { x: a.x - b.x, y: a.y - b.y };
}

export function distance(this typeof Point, a: Point, b: Point): float64 {
	return Math.hypot(a.x - b.x, a.y - b.y);
}

export function equals(this a: Point, b: Point): boolean {
	return a.x == b.x && a.y == b.y;
}

export function along(this p: Point, axis: Axis): float64 {
	return axis == Axis.Horizontal ? p.x : p.y;
}

test "delta and distance between two points" {
	const a: Point = { x: 4, y: 6 };
	const b: Point = { x: 1, y: 2 };
	const d = Point.delta(a, b);
	assert d.x == 3 && d.y == 4;
	assert Point.distance(a, b) == 5;
	assert a.equals({ x: 4, y: 6 }) && !a.equals(b);
	assert a.along(Axis.Vertical) == 6;
}
