// dnd-kit packages/abstract/src/core/manager/completion.ts @5fb553a. dnd-kit keeps this state in a
// WeakMap keyed by manager; here the manager holds it. dnd-kit's input queue doubles as a generation
// token; here the generation is a counter.
import { DragSession } from "./lifecycle";
import { Renderer } from "./renderer";
import { Reactive, microtask } from "../state/reactive";

export struct ActionHandle {
	applied: () => void;
	complete: () => void;
}

export class ActionState {
	session: DragSession | null = null;
	renderer: Renderer | null = null;
	// A normal drop drains all accepted work. Collision delivery waits only for
	// placement, relative commands and an absolute move's queued write.
	pending: int32 = 0;
	readonly pendingUpdates: Reactive<int32> = new Reactive<int32>(0);
	onIdle: (() => void) | null = null;
	sequence: int32 = 0;
	lastApplied: int32 = 0;
	writes: (() => void)[] = [];
	private inputs: (() => void)[] = [];
	private generation: int32 = 0;

	input(callback: (complete: () => void, applied: () => void) => void, sequential: boolean): void {
		const action = this.begin();
		if (!sequential) {
			callback(action.complete, action.applied);
			return;
		}
		const generation = this.generation;
		let start: () => void = () => {};
		start = () => {
			callback(
				() => {
					action.complete();
					if (this.generation != generation) { return; }
					if (this.inputs.length == 0 || this.inputs[0] !== start) { return; }
					this.inputs.shift();
					if (this.inputs.length == 0) { return; }
					const next = this.inputs[0];
					microtask(() => {
						if (this.generation != generation) { return; }
						if (this.inputs.length == 0 || this.inputs[0] !== next) { return; }
						// A deferred input has no caller left; its failure still
						// cancels its default movement and completes its action.
						try {
							next();
						} catch (error) {}
					});
				},
				() => {},
			);
		};
		this.inputs.push(start);
		if (this.inputs.length == 1) { start(); }
	}

	// A late completion from a canceled session cannot release work belonging
	// to its successor.
	begin(): ActionHandle {
		const generation = this.generation;
		this.pending += 1;
		this.pendingUpdates.value = this.pendingUpdates.peek() + 1;
		let updating = true;
		let done = false;
		const applied = (): void => {
			if (updating && this.generation == generation) {
				updating = false;
				this.pendingUpdates.value = this.pendingUpdates.peek() - 1;
			}
		};
		return {
			applied,
			complete: (): void => {
				applied();
				if (done || this.generation != generation) { return; }
				done = true;
				this.pending -= 1;
				const idle = this.onIdle;
				if (this.pending == 0 && idle !== null) { microtask(idle!); }
			},
		};
	}

	reset(): void {
		this.generation += 1;
		this.inputs = [];
		this.pending = 0;
		this.sequence = 0;
		this.lastApplied = 0;
		this.onIdle = null;
		this.pendingUpdates.value = 0;
	}
}

function rejected(error: Error): Promise<void> {
	return new Promise<void>((resolve, reject) => { reject(error); });
}

function settled(work: Promise<void>): Promise<Error | null> {
	return work.then(
		(value: void): Error | null => null,
		(error: Error): Error | null => error,
	);
}

// Waits for every sibling and the render together, then for a render that
// replaced it, and reports the first failure in listener order.
export async function finishAction(
	work: Promise<void>[] | null,
	render: () => Promise<void>,
): Promise<void> {
	const all: Promise<void>[] = work ?? [];
	try {
		all.push(render());
	} catch (error) {
		all.push(rejected(error));
	}
	const outcomes = await Promise.all(all.map(settled));
	let failure: Error | null = null;
	for (const outcome of outcomes) {
		if (failure === null && outcome !== null) { failure = outcome; }
	}
	try {
		await render();
	} catch (error) {
		if (failure === null) { failure = error; }
	}
	const reported = failure;
	if (reported !== null) { throw reported; }
}
