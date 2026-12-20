import { Point } from "./point";
import { Position } from "./position";
import { Direction } from "../collision/types";
import { CleanupFunction, effect } from "../state/reactive";

function at(x: float64, y: float64): Point {
	return { x, y };
}

test "a position keeps its initial, previous and current points" {
	const position = new Position({ x: 1, y: 2 });
	position.current = at(3, 4);
	assert position.initial.equals({ x: 1, y: 2 });
	assert position.previous!.equals({ x: 1, y: 2 });
	assert position.current.equals({ x: 3, y: 4 });
}

class Reading {
	delta: Point;
	direction: Direction | null;
	constructor(delta: Point, direction: Direction | null) {
		this.delta = delta;
		this.direction = direction;
	}
}

const readings: Reading[] = [];

class CustomPosition extends Position {
	constructor(initial: Point) {
		super(initial);
	}

	reset(point: Point | null = null): void {
		super.reset(point);
		readings.push(new Reading(this.delta, this.direction));
	}
}

test "an overridden reset reads the delta and direction during construction" {
	const position = new CustomPosition({ x: 1, y: 2 });
	assert readings.length == 1, `${readings.length}`;
	assert readings[0].delta.equals({ x: 0, y: 0 });
	assert readings[0].direction === null;
	assert position.delta.equals(readings[0].delta);
	position.current = at(3, 2);
	assert position.delta.equals({ x: 2, y: 0 });
	assert position.direction == Direction.Right;
}

test "a position's direction notifies only when it changes" {
	const position = new Position({ x: 1, y: 1 });
	const directions: string[] = [];
	const dispose = effect((): CleanupFunction | null => {
		const direction = position.direction;
		directions.push(direction === null ? "null" : direction!.toString());
		return null;
	});
	position.current = at(3, 1);
	assert position.delta.equals(position.delta);
	const copy = position.current;
	position.current = at(5, 1);
	assert position.delta.equals({ x: 4, y: 0 });
	position.current = at(5, 2);
	position.reset();
	dispose();
	const expected = [
		"null",
		Direction.Right.toString(),
		Direction.Down.toString(),
		"null",
	];
	assert directions.join(",") == expected.join(","), directions.join(",");
	assert copy.equals({ x: 3, y: 1 });
	assert position.delta.equals({ x: 0, y: 0 });
}
