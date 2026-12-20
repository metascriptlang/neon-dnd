// dnd-kit packages/state/src/history.ts @5fb553a. A value is "unset" when it is null, where dnd-kit
// tests a falsy value.
import { Reactive, batch, effect } from "./reactive";

export class ValueHistory<T> {
	private equals: (a: T, b: T) => boolean;
	private initialCell: Reactive<T | null>;
	private previousCell: Reactive<T | null>;
	private currentCell: Reactive<T | null>;

	constructor(defaultValue: T | null, equals: (a: T, b: T) => boolean) {
		this.equals = equals;
		// dnd-kit writes a fresh object each time, so every write of a value
		// notifies; writing "unset" over "unset" does not.
		const bothUnset = (a: T | null, b: T | null): boolean => a === null && b === null;
		this.initialCell = new Reactive<T | null>(defaultValue, bothUnset);
		this.previousCell = new Reactive<T | null>(null, bothUnset);
		this.currentCell = new Reactive<T | null>(defaultValue, bothUnset);
	}

	get current(): T | null {
		return this.currentCell.value;
	}

	get initial(): T | null {
		return this.initialCell.value;
	}

	get previous(): T | null {
		return this.previousCell.value;
	}

	set current(value: T | null) {
		const current = this.currentCell.peek();
		if (value !== null && current !== null && this.equals(current!, value!)) {
			return;
		}
		batch(() => {
			if (this.initialCell.value === null) { this.initialCell.value = value; }
			this.previousCell.value = current;
			this.currentCell.value = value;
		});
	}

	reset(value: T | null): void {
		batch(() => {
			this.previousCell.value = null;
			this.initialCell.value = value;
			this.currentCell.value = value;
		});
	}
}

class Count {
	n: int32;
	constructor(n: int32) { this.n = n; }
}

// dnd-kit state/tests/history.test.ts "publishes history atomically and retains enumerable snapshots"
test "history publishes initial, previous and current together" {
	const history = new ValueHistory<Count>(
		new Count(1),
		(a: Count, b: Count): boolean => a.n == b.n,
	);
	const seen: string[] = [];
	const read = (c: Count | null): string => c === null ? "-" : c!.n.toString();
	const dispose = effect(() => {
		seen.push(read(history.initial) + read(history.previous) + read(history.current));
		return null;
	});
	history.current = new Count(2);
	history.current = new Count(2);
	history.current = new Count(3);
	history.reset(new Count(1));
	dispose();
	assert seen.join(",") == "1-1,112,123,1-1";
}
