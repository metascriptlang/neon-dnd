// dnd-kit packages/geometry/src/position/position.ts @5fb553a. dnd-kit's Position extends ValueHistory;
// here it holds one, so its points are never null.
import { Point } from "./point";
import { Direction } from "../collision/types";
import { ValueHistory } from "../state/history";
import { Derived, batch } from "../state/reactive";

export class Position {
	private history: ValueHistory<Point>;
	private defaultValue: Point;
	private timestamp: float64 = 0;
	velocity: Point = { x: 0, y: 0 };
	private directionValue: Derived<Direction | null>;

	constructor(initial: Point) {
		this.defaultValue = initial;
		this.directionValue = new Derived<Direction | null>((): Direction | null => this.findDirection());
		this.history = new ValueHistory<Point>(
			initial,
			(a: Point, b: Point): boolean => a.equals(b),
		);
		this.reset(initial);
	}

	get current(): Point {
		return this.history.current!;
	}

	get initial(): Point {
		return this.history.initial!;
	}

	get previous(): Point | null {
		return this.history.previous;
	}

	get delta(): Point {
		return Point.delta(this.current, this.initial);
	}

	get direction(): Direction | null {
		return this.directionValue.value;
	}

	private findDirection(): Direction | null {
		const previous = this.previous;
		if (previous === null) { return null; }
		const x = this.current.x - previous!.x;
		const y = this.current.y - previous!.y;
		if (x == 0 && y == 0) { return null; }
		if (Math.abs(x) > Math.abs(y)) { return x > 0 ? Direction.Right : Direction.Left; }
		return y > 0 ? Direction.Down : Direction.Up;
	}

	set current(point: Point) {
		const current = this.history.current!;
		const timestamp = Date.now() as float64;
		const elapsed = timestamp - this.timestamp;
		batch(() => {
			this.timestamp = timestamp;
			this.velocity = {
				x: Math.round((point.x - current.x) / elapsed * 100),
				y: Math.round((point.y - current.y) / elapsed * 100),
			};
			this.history.current = point;
		});
	}

	reset(point: Point | null = null): void {
		this.history.reset(point ?? this.defaultValue);
		this.velocity = { x: 0, y: 0 };
	}
}

test "a position keeps its start, its last point and the direction between them" {
	const position = new Position({ x: 0, y: 0 });
	const first: Point = { x: 10, y: 4 };
	const second: Point = { x: 10, y: -6 };
	position.current = first;
	assert position.delta.equals({ x: 10, y: 4 });
	assert position.direction == Direction.Right;
	position.current = second;
	assert position.direction == Direction.Up;
	assert position.previous!.equals({ x: 10, y: 4 });
	position.current = second;
	assert position.previous!.equals({ x: 10, y: 4 });
	position.reset({ x: 5, y: 5 });
	assert position.initial.equals({ x: 5, y: 5 }) && position.previous === null;
	assert position.direction === null;
}
