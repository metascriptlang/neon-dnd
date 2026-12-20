// dnd-kit packages/abstract/src/core/collision/observer.ts @5fb553a.
import { Collision, CollisionDetector, CollisionInput, DragShape } from "./types";
import { sortCollisions } from "./utilities";
import { Point } from "../geometry/point";
import { Droppable } from "../entities/droppable";
import { DragDropManager } from "../manager/manager";
import { Plugin } from "../plugins/plugin";
import { CleanupFunction, Reactive, effect, microtask, untracked } from "../state/reactive";

// The one answer for "no collisions": an unchanged empty result notifies no one.
const NONE: Collision[] = [];

export class CollisionObserver extends Plugin {
	private collisionsCell: Reactive<Collision[]>;
	private destroyed: boolean = false;
	private scheduled: boolean = false;
	private stopObserving: CleanupFunction | null = null;

	constructor(manager: DragDropManager) {
		super(manager, null);
		this.collisionsCell = new Reactive<Collision[]>(NONE);
		const state = manager.collisionState;
		this.stopObserving = effect((): CleanupFunction | null => {
			const operation = manager.dragOperation;
			const source = operation.source;
			const shape = operation.shape;
			const status = operation.status;
			const position: Point = operation.position.current;
			const transform: Point = operation.transform;
			const lastPosition = state.position;
			const lastTransform = state.transform;
			if (
				lastPosition === null || !lastPosition!.equals(position) ||
				lastTransform === null || !lastTransform!.equals(transform)
			) {
				state.input += 1;
				state.position = position;
				state.transform = transform;
			}
			// Subscribe without running detectors: they run once after the
			// batch, when feedback and every changed rectangle agree.
			if (status.initialized && shape !== null) {
				for (const entry of manager.registry.droppables.value) {
					entry.id;
					if (entry.disabled || (source !== null && !entry.accepts(source!))) { continue; }
					entry.collisionDetector;
					entry.collisionPriority;
					entry.shape;
				}
			}
			this.invalidate();
			return null;
		});
	}

	private invalidate(): void {
		const state = this.manager.collisionState;
		state.dirty = true;
		if (this.scheduled || this.destroyed) { return; }
		this.scheduled = true;
		microtask(() => {
			this.scheduled = false;
			const controller = this.manager.dragOperation.controller;
			if (state.dirty && !this.destroyed && !(controller !== null && controller!.signal.aborted)) {
				this.forceUpdate();
			}
		});
	}

	// Immediate updates synchronously; otherwise coalesces one update at the
	// end of the turn.
	forceUpdate(immediate: boolean = true): void {
		const state = this.manager.collisionState;
		state.evaluate(() => {
			if (this.destroyed) { return; }
			if (immediate) {
				state.dirty = false;
				const collisions = this.computeCollisions();
				if (!this.destroyed) { this.collisionsCell.value = collisions; }
			} else {
				this.invalidate();
			}
		});
	}

	computeCollisions(
		entries: Droppable[] | null = null,
		collisionDetector: CollisionDetector | null = null,
	): Collision[] {
		const manager = this.manager;
		const operation = manager.dragOperation;
		const source = operation.source;
		const shape = operation.shape;
		const controller = operation.controller;
		// An explicit query from dragend is valid; only a pass that a detector
		// aborts stops early.
		const signal = controller === null || controller!.signal.aborted ? null : controller!.signal;
		if (!operation.status.initialized || shape === null) { return NONE; }
		const collisions: Collision[] = [];
		let hasTargets = false;
		const dragShape: DragShape = { initial: shape!.initial, current: shape!.current };
		const position = operation.position;
		for (const entry of entries ?? manager.registry.droppables.value) {
			if (entry.disabled) { continue; }
			if (source !== null && !entry.accepts(source!)) { continue; }
			const detect = collisionDetector ?? entry.collisionDetector;
			hasTargets = true;
			const droppableShape = entry.shape;
			const found = untracked<Collision | null>((): Collision | null => {
				const input: CollisionInput = {
					droppableId: entry.id,
					droppableShape,
					position: position.current,
					direction: position.direction,
					dragShape,
					transform: operation.transform,
				};
				return detect(input);
			});
			if (this.destroyed || (signal !== null && signal!.aborted)) { return NONE; }
			if (found !== null) {
				const priority = entry.collisionPriority;
				collisions.push(priority === null ? found! : { ...found!, priority: priority! });
			}
		}
		if (!hasTargets) { return NONE; }
		collisions.sort(sortCollisions);
		return collisions;
	}

	get collisions(): Collision[] {
		return this.collisionsCell.value;
	}

	destroy(): void {
		this.destroyed = true;
		const stop = this.stopObserving;
		if (stop !== null) { stop!(); }
		const state = this.manager.collisionState;
		state.dirty = false;
		state.reset();
	}
}
