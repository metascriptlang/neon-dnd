// dnd-kit packages/dom/src/core/sensors/pointer/{DistanceConstraint,DelayConstraint}.ts @5fb553a. The
// events are Neon's touch stream (src/view/element.ms), so a constraint reads their types.
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
import { POINTER_DOWN, POINTER_MOVE, POINTER_UP, PointerInput } from "./element";
import { Distance } from "../geometry/distance";
import { Point } from "../geometry/point";
import { ActivationConstraint, ActivationController } from "../sensors/activation";

function at(event: NeonEvent): Point {
	return { x: event.x, y: event.y };
}

export interface DistanceConstraintOptions {
	value: float64;
	tolerance?: Distance;
}

export class DistanceConstraint extends ActivationConstraint {
	private value: float64;
	private tolerance: Distance | null;
	private coordinates: Point | null = null;

	constructor(options: DistanceConstraintOptions) {
		super(options);
		this.value = options.value;
		this.tolerance = options.tolerance;
	}

	onEvent(event: unknown): void {
		const e = (event as PointerInput).event;
		if (e.type == POINTER_DOWN) {
			this.coordinates = at(e);
		} else if (e.type == POINTER_MOVE) {
			const start = this.coordinates;
			if (start === null) { return; }
			const delta = Point.delta(at(e), start!);
			const tolerance = this.tolerance;
			if (tolerance !== null && tolerance!.exceededBy(delta)) {
				this.abort();
				return;
			}
			if (Distance.radius(this.value).exceededBy(delta)) { this.activate(event); }
		} else if (e.type == POINTER_UP) {
			this.abort();
		}
	}

	abort(): void {
		this.coordinates = null;
	}
}

export interface DelayConstraintOptions {
	value: float64;
	tolerance: Distance;
}

export class DelayConstraint extends ActivationConstraint {
	private value: float64;
	private tolerance: Distance;
	private timeout: int32 | null = null;
	private coordinates: Point | null = null;

	constructor(options: DelayConstraintOptions) {
		super(options);
		this.value = options.value;
		this.tolerance = options.tolerance;
	}

	onEvent(event: unknown): void {
		const e = (event as PointerInput).event;
		if (e.type == POINTER_DOWN) {
			this.coordinates = at(e);
			this.timeout = setTimeout((): void => { this.activate(event); }, this.value) as int32;
		} else if (e.type == POINTER_MOVE) {
			const start = this.coordinates;
			if (start === null) { return; }
			if (this.tolerance.exceededBy(Point.delta(at(e), start!))) { this.abort(); }
		} else if (e.type == POINTER_UP) {
			this.abort();
		}
	}

	abort(): void {
		const timeout = this.timeout;
		if (timeout === null) { return; }
		clearTimeout(timeout!);
		this.coordinates = null;
		this.timeout = null;
	}
}

function pointer(type: string, x: float64 = 0, y: float64 = 0): PointerInput {
	const event = neonEvent(type);
	event.x = x;
	event.y = y;
	return new PointerInput(event);
}

function sleep(ms: float64): Promise<void> {
	return new Promise<void>((resolve, reject) => {
		setTimeout((): void => { resolve(); }, ms);
	});
}

class Count {
	n: int32 = 0;
}

function delayed(value: float64, activations: Count): ActivationController {
	const constraint = new DelayConstraint({ value, tolerance: Distance.radius(5) });
	return new ActivationController([constraint], (event: unknown): void => { activations.n += 1; });
}

// dnd-kit dom/tests/pointer-sensor.test.ts "ActivationController with DelayConstraint".
test "a delay activates after it elapses" {
	const activations = new Count();
	const controller = delayed(50, activations);
	controller.onEvent(pointer(POINTER_DOWN));
	assert activations.n == 0;
	await sleep(80);
	assert activations.n == 1;
}

test "a delay is canceled when the controller is aborted" {
	const activations = new Count();
	const controller = delayed(50, activations);
	controller.onEvent(pointer(POINTER_DOWN));
	controller.abort();
	await sleep(80);
	assert activations.n == 0 && controller.signal.aborted;
}

test "a delay aborted just before it elapses does not activate" {
	const activations = new Count();
	const controller = delayed(50, activations);
	controller.onEvent(pointer(POINTER_DOWN));
	await sleep(40);
	assert activations.n == 0;
	controller.abort();
	await sleep(30);
	assert activations.n == 0;
}

test "a release before the delay cancels the activation" {
	const activations = new Count();
	const controller = delayed(100, activations);
	controller.onEvent(pointer(POINTER_DOWN));
	controller.onEvent(pointer(POINTER_UP));
	await sleep(150);
	assert activations.n == 0;
}

test "a move past the tolerance cancels a delay" {
	const activations = new Count();
	const controller = delayed(50, activations);
	controller.onEvent(pointer(POINTER_DOWN, 0, 0));
	controller.onEvent(pointer(POINTER_MOVE, 6, 0));
	await sleep(80);
	assert activations.n == 0;
}

test "a distance activates once the pointer moves past it, and not after a release" {
	const activations = new Count();
	const controller = new ActivationController(
		[new DistanceConstraint({ value: 5 })],
		(event: unknown): void => { activations.n += 1; },
	);
	controller.onEvent(pointer(POINTER_DOWN, 10, 10));
	controller.onEvent(pointer(POINTER_MOVE, 13, 14));
	assert activations.n == 0;
	controller.onEvent(pointer(POINTER_MOVE, 14, 14));
	assert activations.n == 1;

	const released = new Count();
	const second = new ActivationController(
		[new DistanceConstraint({ value: 5 })],
		(event: unknown): void => { released.n += 1; },
	);
	second.onEvent(pointer(POINTER_DOWN, 0, 0));
	second.onEvent(pointer(POINTER_UP, 0, 0));
	second.onEvent(pointer(POINTER_MOVE, 20, 0));
	assert released.n == 0;
}

test "a distance with a tolerance stops listening once the tolerance is passed" {
	const activations = new Count();
	const controller = new ActivationController(
		[new DistanceConstraint({ value: 10, tolerance: Distance.axes(null, 3) })],
		(event: unknown): void => { activations.n += 1; },
	);
	controller.onEvent(pointer(POINTER_DOWN, 0, 0));
	controller.onEvent(pointer(POINTER_MOVE, 0, 4));
	controller.onEvent(pointer(POINTER_MOVE, 20, 4));
	assert activations.n == 0;
}
