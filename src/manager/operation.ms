// dnd-kit packages/abstract/src/core/manager/operation.ts @5fb553a.
import { DragDropManager } from "./manager";
import { Status, StatusSnapshot, StatusValue } from "./status";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Direction } from "../collision/types";
import { Point } from "../geometry/point";
import { Position } from "../geometry/position";
import { Rectangle } from "../geometry/rectangle";
import { Modifier } from "../modifiers/modifier";
import { ValueHistory } from "../state/history";
import { CleanupFunction, Derived, Reactive, batch, effect, untracked } from "../state/reactive";

export struct ShapeHistory {
	current: Rectangle;
	initial: Rectangle;
	previous: Rectangle | null;
}

export struct PositionSnapshot {
	current: Point;
	initial: Point;
	previous: Point | null;
	delta: Point;
	direction: Direction | null;
	velocity: Point;
}

export struct DragOperationSnapshot {
	source: Draggable | null;
	target: Droppable | null;
	activatorEvent: unknown;
	transform: Point;
	shape: ShapeHistory | null;
	position: PositionSnapshot;
	status: StatusSnapshot;
	canceled: boolean;
}

export class DragOperation {
	private manager: DragDropManager;
	private previousSource: Draggable | null = null;
	private shapeHistory: ValueHistory<Rectangle>;
	private canceledCell: Reactive<boolean> = new Reactive<boolean>(false);
	private activatorCell: Reactive<unknown> = new Reactive<unknown>(null);
	private sourceCell: Reactive<string | null> = new Reactive<string | null>(null);
	private targetCell: Reactive<string | null> = new Reactive<string | null>(null);
	private modifiersCell: Reactive<Modifier[]> = new Reactive<Modifier[]>([]);
	private lastTransform: Point = { x: 0, y: 0 };
	readonly status: Status = new Status();
	readonly position: Position = new Position({ x: 0, y: 0 });
	controller: AbortController | null = null;
	private sourceValue: Derived<Draggable | null>;
	private targetValue: Derived<Droppable | null>;

	constructor(manager: DragDropManager) {
		this.manager = manager;
		this.sourceValue = new Derived<Draggable | null>((): Draggable | null => this.findSource());
		this.targetValue = new Derived<Droppable | null>((): Droppable | null => this.findTarget());
		this.shapeHistory = new ValueHistory<Rectangle>(
			null,
			(a: Rectangle, b: Rectangle): boolean => a.sameAs(b),
		);
	}

	get shape(): ShapeHistory | null {
		const current = this.shapeHistory.current;
		const initial = this.shapeHistory.initial;
		if (current === null || initial === null) { return null; }
		return { current: current!, initial: initial!, previous: this.shapeHistory.previous };
	}

	set shape(value: Rectangle | null) {
		if (value === null) {
			this.shapeHistory.reset(null);
		} else {
			this.shapeHistory.current = value;
		}
	}

	get canceled(): boolean {
		return this.canceledCell.value;
	}

	set canceled(value: boolean) {
		this.canceledCell.value = value;
	}

	get activatorEvent(): unknown {
		return this.activatorCell.value;
	}

	set activatorEvent(value: unknown) {
		this.activatorCell.value = value;
	}

	get sourceIdentifier(): string | null {
		return this.sourceCell.value;
	}

	set sourceIdentifier(value: string | null) {
		this.sourceCell.value = value;
	}

	get targetIdentifier(): string | null {
		return this.targetCell.value;
	}

	set targetIdentifier(value: string | null) {
		this.targetCell.value = value;
	}

	get modifiers(): Modifier[] {
		return this.modifiersCell.value;
	}

	set modifiers(value: Modifier[]) {
		this.modifiersCell.value = value;
	}

	get source(): Draggable | null {
		return this.sourceValue.value;
	}

	get target(): Droppable | null {
		return this.targetValue.value;
	}

	// Falls back to the last draggable seen under the source id, bridging a
	// source that unmounts and remounts while it is dragged.
	private findSource(): Draggable | null {
		const id = this.sourceIdentifier;
		if (id === null) { return null; }
		const value = this.manager.registry.draggables.get(id!);
		if (value !== null) { this.previousSource = value; }
		return value ?? this.previousSource;
	}

	private findTarget(): Droppable | null {
		const id = this.targetIdentifier;
		return id === null ? null : this.manager.registry.droppables.get(id!);
	}

	// The movement since the start, after every modifier.
	get transform(): Point {
		const delta = this.position.delta;
		let transform: Point = { x: delta.x, y: delta.y };
		for (const modifier of this.modifiers) {
			transform = modifier.apply({ ...this.snapshot(), transform });
		}
		this.lastTransform = transform;
		return transform;
	}

	snapshot(): DragOperationSnapshot {
		return untracked<DragOperationSnapshot>((): DragOperationSnapshot => {
			const position = this.position;
			return {
				source: this.source,
				target: this.target,
				activatorEvent: this.activatorEvent,
				transform: this.lastTransform,
				shape: this.shape,
				position: {
					current: position.current,
					initial: position.initial,
					previous: position.previous,
					delta: position.delta,
					direction: position.direction,
					velocity: position.velocity,
				},
				status: this.status.snapshot(),
				canceled: this.canceled,
			};
		});
	}

	reset(): void {
		batch(() => {
			this.status.set(StatusValue.Idle);
			this.previousSource = null;
			this.sourceIdentifier = null;
			this.targetIdentifier = null;
			this.shapeHistory.reset(null);
			this.position.reset({ x: 0, y: 0 });
			this.lastTransform = { x: 0, y: 0 };
			this.modifiers = [];
		});
	}
}

// dnd-kit's source is @derived: registering another draggable mid-drag leaves
// an effect that reads the source alone.
test "an effect reading the source does not rerun when another draggable registers" {
	const manager = new DragDropManager();
	new Draggable({ id: "A", register: false }, manager).register();
	const operation = manager.dragOperation;
	operation.sourceIdentifier = "A";
	let runs: int32 = 0;
	const dispose = effect((): CleanupFunction | null => {
		operation.source;
		runs += 1;
		return null;
	});
	new Draggable({ id: "B", register: false }, manager).register();
	assert runs == 1;
	operation.sourceIdentifier = "B";
	assert runs == 2 && operation.source!.id == "B";
	dispose();
	manager.destroy();
}
