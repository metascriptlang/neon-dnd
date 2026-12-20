import { Point } from "./point";
import { Align, CENTERED, Rectangle } from "./rectangle";

test "aligned delta measures signed offsets on each axis with each rectangle's size" {
	const a: Rectangle = { left: -0.5, top: 2, width: 20, height: 7 };
	const b: Rectangle = { left: 8, top: 5, width: 4, height: 10 };
	const alignments = [Align.Start, Align.Center, Align.End];
	const x = [-8.5, -0.5, 7.5];
	const y = [-3.0, -4.5, -6.0];
	for (let h: int32 = 0; h < 3; h += 1) {
		for (let v: int32 = 0; v < 3; v += 1) {
			const delta = Rectangle.alignedDelta(a, b, { x: alignments[h], y: alignments[v] });
			assert delta.equals({ x: x[h], y: y[v] }), `${h} ${v}: ${delta.x} ${delta.y}`;
		}
	}
	assert Rectangle.alignedDelta(a, b, CENTERED).equals(Point.delta(a.center(), b.center()));
}

test "a point on the boundary is inside, and rectangles intersect only with positive area" {
	const a: Rectangle = { left: -4, top: 10, width: 12, height: 6 };
	const b: Rectangle = { left: 6, top: 14, width: 4, height: 6 };
	for (const point of a.corners()) {
		assert a.containsPoint(point), `${point.x} ${point.y}`;
	}
	assert !a.containsPoint({ x: 8.01, y: 16 });
	assert a.intersectionArea(b) == 4;
	assert a.intersectionRatio(b) == 4.0 / (72.0 + 24.0 - 4.0);
	assert a.intersectionArea(b.translated(2, 0)) == 0;
	assert a.intersectionArea(b.translated(0, 2)) == 0;
	assert a.intersectionArea(b.translated(3, 3)) == 0;
	assert a.intersectionArea({ left: 0, top: 10, width: 0, height: 1 }) == 0;
}
