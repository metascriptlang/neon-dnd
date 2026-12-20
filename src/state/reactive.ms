// dnd-kit packages/state/src/{decorators,effects}.ts @5fb553a over Neon signals. dnd-kit's classes
// read a value right after writing it and expect an effect to have run when a write returns, as
// Preact signals do; a Neon read outside a flush serves the committed value, so a read here serves
// the latest write and a write outside a batch flushes.
import { Signal, untrack } from "../../../neon/src/core/signal";
import { createEffect } from "../../../neon/src/core/effect";
import { createRoot, runWithOwner } from "../../../neon/src/core/owner";
import { flush, getOwner, isTracking } from "../../../neon/src/core/runtime";
import { Cleanup, Computation, Dispose } from "../../../neon/src/core/types";

export type CleanupFunction = () => void;
export type Effect = () => CleanupFunction | null;

let batchDepth: int32 = 0;

export function batch(fn: () => void): void {
	batchDepth += 1;
	try {
		fn();
	} finally {
		batchDepth -= 1;
		if (batchDepth == 0) { flush(); }
	}
}

export function untracked<T>(fn: () => T): T {
	return untrack<T>(fn);
}

export function microtask(fn: () => void): void {
	Promise.resolve(0).then((unused: int32): void => { fn(); });
}

export class Reactive<T> {
	private signal: Signal<T>;

	constructor(
		initial: T,
		equals: ((a: T, b: T) => boolean) | null = null,
		unobserved: (() => void) | null = null,
	) {
		this.signal = new Signal<T>(initial, equals, true, false, unobserved);
	}

	get value(): T {
		if (isTracking()) { this.signal.get(); }
		return this.signal.peek();
	}

	set value(next: T) {
		this.signal.set(next);
		if (batchDepth == 0) { flush(); }
	}

	peek(): T {
		return this.signal.peek();
	}
}

// A Preact computed (dnd-kit's @derived): a read always computes from the
// latest writes, and an effect that reads it reruns only when its value
// changes. While observed, an effect keeps the value current; it stops once
// nothing has observed the value for a turn.
export class Derived<T> {
	private compute: () => T;
	private cell: Reactive<T> | null = null;
	private stop: CleanupFunction | null = null;
	private releasing: boolean = false;

	constructor(compute: () => T) {
		this.compute = compute;
	}

	get value(): T {
		const fresh = untrack<T>(this.compute);
		if (!isTracking()) { return fresh; }
		this.releasing = false;
		if (this.cell === null) {
			const cell = new Reactive<T>(fresh, null, () => { this.unobserved(); });
			this.cell = cell;
			this.stop = effect((): CleanupFunction | null => {
				cell.value = this.compute();
				return null;
			});
		}
		this.cell!.value;
		return fresh;
	}

	private unobserved(): void {
		this.releasing = true;
		microtask(() => {
			if (!this.releasing) { return; }
			this.releasing = false;
			const stop = this.stop;
			this.stop = null;
			this.cell = null;
			if (stop !== null) { stop!(); }
		});
	}
}

class EffectSlot {
	fn: Effect;
	cleanup: CleanupFunction | null = null;
	disposed: boolean = false;
	running: boolean = false;

	constructor(fn: Effect) {
		this.fn = fn;
	}

	runCleanup(): void {
		const last = this.cleanup;
		this.cleanup = null;
		if (last !== null) { last!(); }
	}
}

// Preact effects that share one Neon root, so a group costs one owner however
// many effects it holds. Each function tracks what it reads, runs at once and
// flushes before the next is created, runs again after each change, and its
// returned cleanup runs before the next run and on dispose, including a
// dispose from inside its own run.
function effectGroup(list: Effect[]): CleanupFunction {
	const slots: EffectSlot[] = [];
	let disposed = false;
	let firstError: Error | null = null;
	let release: Dispose | null = null;
	const dispose = (): void => {
		if (disposed) { return; }
		disposed = true;
		let busy = false;
		for (const slot of slots) {
			slot.disposed = true;
			if (slot.running) { busy = true; } else { slot.runCleanup(); }
		}
		if (!busy && release !== null) { release!(); }
	};
	const owner = runWithOwner<Computation | null>(null, (): Computation | null =>
		createRoot<Computation | null>((root: Dispose): Computation | null => {
			release = root;
			return getOwner();
		}),
	);
	const root = release!;
	for (const fn of list) {
		if (firstError !== null) { break; }
		const slot = new EffectSlot(fn);
		slots.push(slot);
		batch(() => {
			runWithOwner<void>(owner, (): void => {
				createEffect<int32>(
					(prev: int32 | null): int32 => {
						slot.runCleanup();
						if (slot.disposed) { return 0; }
						slot.running = true;
						try {
							slot.cleanup = slot.fn();
						} catch (error) {
							if (prev === null) { firstError = error; } else { throw error; }
						} finally {
							slot.running = false;
						}
						if (slot.disposed) {
							slot.runCleanup();
							microtask(() => { root(); });
						}
						return (prev ?? 0) + 1;
					},
					(value: int32, prev: int32 | null): Cleanup | null => null,
				);
			});
		});
	}
	const failure = firstError;
	if (failure !== null) {
		dispose();
		throw failure;
	}
	return dispose;
}

export function effect(fn: Effect): CleanupFunction {
	return effectGroup([fn]);
}

export function effects(list: Effect[]): CleanupFunction {
	return effectGroup(list);
}

test "a read serves the latest write and an effect runs before the write returns" {
	const count = new Reactive<int32>(0);
	const seen: int32[] = [];
	const dispose = effect(() => {
		seen.push(count.value);
		return null;
	});
	count.value = 1;
	assert count.value == 1;
	assert seen.length == 2 && seen[1] == 1;
	batch(() => {
		count.value = 2;
		assert count.value == 2;
		count.value = 3;
	});
	assert seen.length == 3 && seen[2] == 3;
	dispose();
	count.value = 4;
	assert seen.length == 3;
}

test "an effect's cleanup runs before its next run and on dispose" {
	const count = new Reactive<int32>(0);
	const log: string[] = [];
	const dispose = effect(() => {
		const n = count.value;
		log.push("run " + n.toString());
		return () => { log.push("clean " + n.toString()); };
	});
	count.value = 1;
	dispose();
	assert log.join(",") == "run 0,clean 0,run 1,clean 1";
}

test "effects in a list run in order, each flushed before the next, and one dispose cleans up all" {
	const count = new Reactive<int32>(0);
	const log: string[] = [];
	const watch = effect(() => {
		log.push("saw " + count.value.toString());
		return null;
	});
	const dispose = effects([
		(): CleanupFunction | null => {
			count.value = 1;
			return () => { log.push("clean a"); };
		},
		(): CleanupFunction | null => {
			log.push("b");
			return () => { log.push("clean b"); };
		},
	]);
	dispose();
	count.value = 2;
	assert log.join(",") == "saw 0,saw 1,b,clean a,clean b,saw 2", log.join(",");
	watch();
}

test "an effect can dispose itself while it runs" {
	const count = new Reactive<int32>(0);
	let runs: int32 = 0;
	let dispose: CleanupFunction | null = null;
	dispose = effect(() => {
		runs += 1;
		if (count.value == 1 && dispose !== null) { dispose!(); }
		return null;
	});
	count.value = 1;
	count.value = 2;
	assert runs == 2;
}

test "an effect reading a derived value reruns only when that value changes" {
	const n = new Reactive<int32>(0);
	const even = new Derived<boolean>((): boolean => n.value % 2 == 0);
	let runs: int32 = 0;
	const dispose = effect(() => {
		even.value;
		runs += 1;
		return null;
	});
	n.value = 2;
	assert runs == 1;
	n.value = 3;
	assert runs == 2 && !even.value;
	batch(() => {
		n.value = 4;
		assert even.value;
	});
	assert runs == 3;
	dispose();
}

test "untracked reads do not subscribe" {
	const a = new Reactive<int32>(0);
	const b = new Reactive<int32>(0);
	let runs: int32 = 0;
	const dispose = effect(() => {
		a.value;
		untracked<int32>((): int32 => b.value);
		runs += 1;
		return null;
	});
	b.value = 1;
	assert runs == 1;
	a.value = 1;
	assert runs == 2;
	dispose();
}
