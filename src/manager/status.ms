// dnd-kit packages/abstract/src/core/manager/status.ts @5fb553a.
import { CleanupFunction, Derived, Reactive, effect } from "../state/reactive";

export enum StatusValue {
	Idle,
	InitializationPending,
	Initializing,
	Dragging,
	Dropped,
}

// The flags of a status at one moment, as an event's operation carries them.
export struct StatusSnapshot {
	current: StatusValue;
	idle: boolean;
	initializationPending: boolean;
	initializing: boolean;
	initialized: boolean;
	dragging: boolean;
	dropped: boolean;
}

export function snapshot(this typeof StatusSnapshot, value: StatusValue): StatusSnapshot {
	return {
		current: value,
		idle: value == StatusValue.Idle,
		initializationPending: value == StatusValue.InitializationPending,
		initializing: value == StatusValue.Initializing,
		initialized: value != StatusValue.Idle && value != StatusValue.InitializationPending,
		dragging: value == StatusValue.Dragging,
		dropped: value == StatusValue.Dropped,
	};
}

export class Status {
	private cell: Reactive<StatusValue> = new Reactive<StatusValue>(StatusValue.Idle);
	private currentValue: Derived<StatusValue>;
	private idleValue: Derived<boolean>;
	private pendingValue: Derived<boolean>;
	private initializingValue: Derived<boolean>;
	private initializedValue: Derived<boolean>;
	private draggingValue: Derived<boolean>;
	private droppedValue: Derived<boolean>;

	constructor() {
		const cell = this.cell;
		this.currentValue = new Derived<StatusValue>((): StatusValue => cell.value);
		this.idleValue = new Derived<boolean>((): boolean => cell.value == StatusValue.Idle);
		this.pendingValue = new Derived<boolean>((): boolean => cell.value == StatusValue.InitializationPending);
		this.initializingValue = new Derived<boolean>((): boolean => cell.value == StatusValue.Initializing);
		// Past the pending stage: initializing, dragging or dropped.
		this.initializedValue = new Derived<boolean>((): boolean => {
			const value = cell.value;
			return value != StatusValue.Idle && value != StatusValue.InitializationPending;
		});
		this.draggingValue = new Derived<boolean>((): boolean => cell.value == StatusValue.Dragging);
		this.droppedValue = new Derived<boolean>((): boolean => cell.value == StatusValue.Dropped);
	}

	get current(): StatusValue {
		return this.currentValue.value;
	}

	get idle(): boolean {
		return this.idleValue.value;
	}

	get initializationPending(): boolean {
		return this.pendingValue.value;
	}

	get initializing(): boolean {
		return this.initializingValue.value;
	}

	get initialized(): boolean {
		return this.initializedValue.value;
	}

	get dragging(): boolean {
		return this.draggingValue.value;
	}

	get dropped(): boolean {
		return this.droppedValue.value;
	}

	set(value: StatusValue): void {
		this.cell.value = value;
	}

	snapshot(): StatusSnapshot {
		return StatusSnapshot.snapshot(this.current);
	}
}

// dnd-kit's status getters are @derived: an effect that reads one reruns only
// when that value changes.
test "an effect reading idle does not rerun when the drag moves past initializing" {
	const status = new Status();
	let runs: int32 = 0;
	const dispose = effect((): CleanupFunction | null => {
		status.idle;
		runs += 1;
		return null;
	});
	status.set(StatusValue.InitializationPending);
	status.set(StatusValue.Initializing);
	status.set(StatusValue.Dragging);
	assert runs == 2;
	status.set(StatusValue.Idle);
	assert runs == 3;
	dispose();
}

test "a status snapshot keeps the flags of the moment it was taken" {
	const status = new Status();
	status.set(StatusValue.Dragging);
	const taken = status.snapshot();
	status.set(StatusValue.Dropped);
	assert taken.dragging && taken.initialized && !taken.idle && taken.current == StatusValue.Dragging;
	assert status.snapshot().dropped && !status.snapshot().dragging;
}
