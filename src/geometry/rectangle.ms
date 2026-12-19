// dnd-kit packages/geometry/src/shapes/Rectangle.ts and types/{bounding-rectangle,alignment}.ts @5fb553a.
// dnd-kit's abstract Shape has one implementation, Rectangle, so the port keeps only the rectangle.
import { Point } from "./point";

export struct Rectangle {
	left: float64;
	top: float64;
	width: float64;
	height: float64;
}

export enum Align {
	Start,
	Center,
	End,
}

export struct Alignment {
	x: Align;
	y: Align;
}

export const CENTERED: Alignment = { x: Align.Center, y: Align.Center };

export function right(this r: Rectangle): float64 {
	return r.left + r.width;
}

export function bottom(this r: Rectangle): float64 {
	return r.top + r.height;
}

export function center(this r: Rectangle): Point {
	return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
}

export function area(this r: Rectangle): float64 {
	return r.width * r.height;
}

export function aspectRatio(this r: Rectangle): float64 {
	return r.width / r.height;
}

export function corners(this r: Rectangle): Point[] {
	return [
		{ x: r.left, y: r.top },
		{ x: r.right(), y: r.top },
		{ x: r.left, y: r.bottom() },
		{ x: r.right(), y: r.bottom() },
	];
}

export function translated(this r: Rectangle, x: float64, y: float64): Rectangle {
	return { ...r, left: r.left + x, top: r.top + y };
}

export function sameAs(this a: Rectangle, b: Rectangle): boolean {
	return a.left == b.left && a.top == b.top &&
		a.width == b.width && a.height == b.height;
}

export function containsPoint(this r: Rectangle, p: Point): boolean {
	return r.top <= p.y && p.y <= r.bottom() &&
		r.left <= p.x && p.x <= r.right();
}

export function intersectionArea(this a: Rectangle, b: Rectangle): float64 {
	const left = Math.max(b.left, a.left);
	const right = Math.min(b.left + b.width, a.left + a.width);
	if (!(left < right)) { return 0; }
	const top = Math.max(b.top, a.top);
	const bottom = Math.min(b.top + b.height, a.top + a.height);
	return top < bottom ? (right - left) * (bottom - top) : 0;
}

// Intersection over union.
export function intersectionRatio(this a: Rectangle, b: Rectangle): float64 {
	const shared = a.intersectionArea(b);
	return shared / (b.area() + a.area() - shared);
}

function coordinate(start: float64, size: float64, align: Align): float64 {
	return match (align) {
		Align.Start => start,
		Align.Center => start + size / 2,
		Align.End => start + size,
	};
}

export function alignedDelta(
	this typeof Rectangle,
	a: Rectangle,
	b: Rectangle,
	alignment: Alignment,
): Point {
	return {
		x: coordinate(a.left, a.width, alignment.x) -
			coordinate(b.left, b.width, alignment.x),
		y: coordinate(a.top, a.height, alignment.y) -
			coordinate(b.top, b.height, alignment.y),
	};
}

test "a rectangle's edges, centre and containment" {
	const r: Rectangle = { left: 10, top: 20, width: 100, height: 50 };
	assert r.right() == 110 && r.bottom() == 70 && r.area() == 5000;
	assert r.center().equals({ x: 60, y: 45 });
	assert r.containsPoint({ x: 110, y: 70 }) && !r.containsPoint({ x: 111, y: 70 });
	assert r.translated(5, -5).sameAs({ left: 15, top: 15, width: 100, height: 50 });
}

test "intersection area and ratio" {
	const a: Rectangle = { left: 0, top: 0, width: 10, height: 10 };
	const b: Rectangle = { left: 5, top: 5, width: 10, height: 10 };
	assert a.intersectionArea(b) == 25;
	assert Math.abs(a.intersectionRatio(b) - 25.0 / 175.0) < 0.000001;
	assert a.intersectionArea({ left: 10, top: 0, width: 5, height: 5 }) == 0;
}

test "aligned delta compares two rectangles at the chosen alignment" {
	const a: Rectangle = { left: 0, top: 0, width: 10, height: 10 };
	const b: Rectangle = { left: 20, top: 0, width: 30, height: 10 };
	const centred = Rectangle.alignedDelta(a, b, CENTERED);
	assert centred.x == 5 - 35 && centred.y == 0;
	const starts = Rectangle.alignedDelta(a, b, { x: Align.Start, y: Align.Start });
	assert starts.x == -20;
}
