// dnd-kit packages/abstract/src/core/collision/state.ts @5fb553a.
import { DragDropManager } from "../manager/manager";
import { Point } from "../geometry/point";
import { untracked } from "../state/reactive";

export class AppliedCollision {
	input: int32;
	source: string | null;
	target: string | null;
	acknowledgment: string | null = null;

	constructor(input: int32, source: string | null, target: string | null) {
		this.input = input;
		this.source = source;
		this.target = target;
	}
}

export class CollisionState {
	private manager: DragDropManager;
	generation: int32 = 0;
	input: int32 = 0;
	dirty: boolean = false;
	position: Point | null = null;
	transform: Point | null = null;
	serial: int32 = 0;
	applied: AppliedCollision | null = null;
	flush: (() => void) | null = null;
	depth: int32 = 0;

	constructor(manager: DragDropManager) {
		this.manager = manager;
	}

	// A detector or collision listener can stop the drag before its result is
	// applied; nested passes share the outermost one.
	evaluate(callback: () => void): void {
		const generation = this.generation;
		this.depth += 1;
		try {
			untracked<void>(callback);
		} catch (error) {
			if (generation == this.generation && this.manager.actionState.onIdle !== null) {
				this.manager.actions.stop({ canceled: true });
			}
			throw error;
		} finally {
			this.depth -= 1;
		}
	}

	// An absolute move handler can change the layout while dragover renders:
	// recheck a conflicting hit once the move settles, keeping an explicit
	// sortable self-target.
	finishPointerMove(): void {
		const applied = this.applied;
		const target = this.manager.dragOperation.targetIdentifier;
		if (applied === null || applied!.input != this.input || target == applied!.source) { return; }
		if ((applied!.acknowledgment ?? applied!.target) != target) { return; }
		const observer = this.manager.collisionObserver;
		const collisions = observer.collisions;
		const first = collisions.length > 0 ? collisions[0].id : null;
		if (this.dirty || first != target) {
			this.applied = null;
			observer.forceUpdate(false);
		}
	}

	reset(): void {
		this.generation += 1;
		this.applied = null;
		this.position = null;
		this.transform = null;
	}
}
