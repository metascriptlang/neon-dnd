// dnd-kit packages/abstract/src/core/entities/droppable/droppable.ts @5fb553a.
import { Entity } from "./entity";
import { Draggable } from "./draggable";
import { DragDropManager } from "../manager/manager";
import { CollisionDetector } from "../collision/types";
import { defaultCollisionDetection } from "../collision/detectors";
import { Rectangle } from "../geometry/rectangle";
import { Derived, Effect, Reactive } from "../state/reactive";

export type Accept = (draggable: Draggable) => boolean;

export interface DroppableInput {
	id: string;
	data?: unknown;
	disabled?: boolean;
	register?: boolean;
	effects?: () => Effect[];
	accept?: Accept;
	collisionPriority?: int32;
	collisionDetector?: CollisionDetector;
	type?: string;
}

// dnd-kit's `accept` given a type or a list of types: a draggable with no
// type is refused, one with a listed type accepted.
export function acceptTypes(types: string[]): Accept {
	return (draggable: Draggable): boolean => {
		const type = draggable.type;
		return type !== null && types.includes(type!);
	};
}

export class Droppable extends Entity {
	private acceptCell: Reactive<Accept | null>;
	private typeCell: Reactive<string | null>;
	private detectorCell: Reactive<CollisionDetector>;
	private priorityCell: Reactive<int32 | null>;
	private shapeCell: Reactive<Rectangle | null>;
	private dropTargetValue: Derived<boolean>;

	constructor(input: DroppableInput, manager: DragDropManager | null) {
		super(
			{
				id: input.id,
				data: input.data,
				disabled: input.disabled,
				register: input.register,
				effects: input.effects,
			},
			manager,
		);
		this.acceptCell = new Reactive<Accept | null>(input.accept);
		this.typeCell = new Reactive<string | null>(input.type);
		this.detectorCell = new Reactive<CollisionDetector>(
			input.collisionDetector ?? defaultCollisionDetection,
		);
		this.priorityCell = new Reactive<int32 | null>(input.collisionPriority);
		this.shapeCell = new Reactive<Rectangle | null>(
			null,
			(a: Rectangle | null, b: Rectangle | null): boolean => false,
		);
		this.dropTargetValue = new Derived<boolean>((): boolean => {
			const manager = this.manager;
			if (manager === null) { return false; }
			const target = manager!.dragOperation.target;
			return target !== null && target!.id == this.id;
		});
	}

	get accept(): Accept | null {
		return this.acceptCell.value;
	}

	set accept(value: Accept | null) {
		this.acceptCell.value = value;
	}

	get type(): string | null {
		return this.typeCell.value;
	}

	set type(value: string | null) {
		this.typeCell.value = value;
	}

	get collisionDetector(): CollisionDetector {
		return this.detectorCell.value;
	}

	set collisionDetector(value: CollisionDetector) {
		this.detectorCell.value = value;
	}

	get collisionPriority(): int32 | null {
		return this.priorityCell.value;
	}

	set collisionPriority(value: int32 | null) {
		this.priorityCell.value = value;
	}

	get shape(): Rectangle | null {
		return this.shapeCell.value;
	}

	set shape(value: Rectangle | null) {
		this.shapeCell.value = value;
	}

	accepts(draggable: Draggable): boolean {
		const accept = this.accept;
		return accept === null ? true : accept!(draggable);
	}

	get isDropTarget(): boolean {
		return this.dropTargetValue.value;
	}
}
