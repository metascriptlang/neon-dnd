// dnd-kit packages/abstract/src/core/sensors/activation.ts @5fb553a. dnd-kit's controller extends
// AbortController and is generic over the event type; here it holds an AbortController, and an event
// is `unknown` that a sensor casts to its own class.
export class ActivationController {
	activated: boolean = false;
	readonly controller: AbortController = new AbortController();
	private constraints: ActivationConstraint[];
	private onActivate: (event: unknown) => void;

	constructor(constraints: ActivationConstraint[] | null, onActivate: (event: unknown) => void) {
		this.constraints = constraints ?? [];
		this.onActivate = onActivate;
		for (const constraint of this.constraints) { constraint.attach(this); }
	}

	get signal(): AbortSignal {
		return this.controller.signal;
	}

	onEvent(event: unknown): void {
		if (this.activated || this.signal.aborted) { return; }
		if (this.constraints.length == 0) {
			this.activate(event);
			return;
		}
		for (const constraint of this.constraints) {
			constraint.onEvent(event);
			if (this.signal.aborted) { break; }
		}
	}

	activate(event: unknown): void {
		if (this.activated || this.signal.aborted) { return; }
		this.activated = true;
		this.onActivate(event);
	}

	abort(): void {
		this.activated = false;
		this.controller.abort();
	}
}

export class ActivationConstraint {
	protected options: unknown;
	private controller: ActivationController | null = null;

	constructor(options: unknown) {
		this.options = options;
	}

	attach(controller: ActivationController): void {
		this.controller = controller;
		controller.signal.addEventListener("abort", () => {
			if (this.controller === controller) { this.abort(); }
		});
	}

	activate(event: unknown): void {
		const controller = this.controller;
		if (controller !== null) { controller!.activate(event); }
	}

	abort(): void {
		throw new Error("an ActivationConstraint subclass must implement abort");
	}

	onEvent(event: unknown): void {
		throw new Error("an ActivationConstraint subclass must implement onEvent");
	}
}

class Tap {
	moved: float64;
	constructor(moved: float64) { this.moved = moved; }
}

class DistanceConstraint extends ActivationConstraint {
	aborted: int32 = 0;

	constructor(distance: float64) {
		super(new Tap(distance));
	}

	abort(): void {
		this.aborted += 1;
	}

	onEvent(event: unknown): void {
		const limit = (this.options as Tap).moved;
		if ((event as Tap).moved > limit) { this.activate(event); }
	}
}

test "a constraint activates once its condition holds" {
	const activated: float64[] = [];
	const constraint = new DistanceConstraint(5);
	const controller = new ActivationController([constraint], (event: unknown): void => {
		activated.push((event as Tap).moved);
	});
	controller.onEvent(new Tap(3));
	assert activated.length == 0;
	controller.onEvent(new Tap(6));
	controller.onEvent(new Tap(9));
	assert activated.length == 1 && activated[0] == 6;
	controller.abort();
	assert constraint.aborted == 1 && !controller.activated;
}

// dnd-kit abstract/tests/drag-lifecycle.test.ts "never reactivates a canceled sensor from delayed input"
test "an aborted controller never activates from delayed input" {
	const controller = new ActivationController(null, (event: unknown): void => {
		throw new Error("late activation");
	});
	controller.abort();
	controller.activate(new Tap(1));
	controller.onEvent(new Tap(1));
	assert !controller.activated;
}
