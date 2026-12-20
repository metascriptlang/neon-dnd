// dnd-kit packages/abstract/src/core/collision/notifier.ts @5fb553a.
import { AppliedCollision } from "./state";
import { Collision } from "./types";
import { idChangesPending } from "../entities/entity";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { CollisionEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { CorePlugin, Plugin, PluginFactory } from "../plugins/plugin";
import { CleanupFunction, effect, microtask } from "../state/reactive";

export class CollisionNotifier extends CorePlugin {
	private destroyed: boolean = false;
	private reconcile: () => void = () => {};
	private stopWatching: CleanupFunction | null = null;

	constructor(manager: DragDropManager) {
		super(manager, null);
		const state = manager.collisionState;
		let previous: Collision[] | null = null;
		let scheduled = false;
		const canNotify = (): boolean => {
			const operation = manager.dragOperation;
			const controller = operation.controller;
			return !this.destroyed && operation.status.dragging &&
				!(controller !== null && controller!.signal.aborted) &&
				!manager.collisionObserver.disabled &&
				manager.actionState.pendingUpdates.value == 0 &&
				!idChangesPending();
		};
		const reconcile = (): void => {
			state.evaluate(() => {
				scheduled = false;
				if (!canNotify()) { return; }
				const observer = manager.collisionObserver;
				const operation = manager.dragOperation;
				if (state.dirty) {
					observer.forceUpdate();
					if (!canNotify()) { return; }
				}
				const collisions = observer.collisions;
				if (previous !== null && collisions === previous!) { return; }
				previous = collisions;
				const generation = state.generation;
				const serial = state.serial;
				const input = state.input;
				const event = new CollisionEvent(collisions);
				manager.monitor.dispatchCollision(event);
				// A listener may cancel, retarget, disable or invalidate the drag.
				if (observer.disabled) { previous = null; }
				const controller = operation.controller;
				if (
					event.defaultPrevented || this.destroyed ||
					state.generation != generation || state.serial != serial ||
					state.dirty || observer.disabled || !operation.status.dragging ||
					(controller !== null && controller!.signal.aborted)
				) {
					return;
				}
				const id = collisions.length > 0 ? collisions[0].id : null;
				const targetId = operation.targetIdentifier;
				const applied = state.applied;
				if (id == targetId) {
					// Confirming the same placement for newer input keeps a sorting
					// receipt whose self-target was measured.
					if (applied === null || applied!.acknowledgment != id || applied!.input != input) {
						state.applied = new AppliedCollision(input, operation.sourceIdentifier, id);
					}
					return;
				}
				// Measuring the committed layout again cannot request another
				// placement; new input or a later change of candidate can.
				const target = operation.target;
				const source = operation.source;
				if (
					applied !== null && applied!.input == input && applied!.target == id &&
					applied!.acknowledgment == targetId && target !== null &&
					!target!.disabled && source !== null && target!.accepts(source!)
				) {
					return;
				}
				state.applied = new AppliedCollision(input, operation.sourceIdentifier, id);
				manager.actions.setDropTarget(id).then(
					(prevented: boolean): void => {},
					(error: Error): void => {},
				);
			});
		};
		this.reconcile = reconcile;
		const schedule = (): void => {
			if (scheduled || this.destroyed) { return; }
			scheduled = true;
			microtask(reconcile);
		};
		state.flush = reconcile;
		this.stopWatching = effect((): CleanupFunction | null => {
			manager.collisionObserver.collisions;
			manager.collisionObserver.disabled;
			manager.dragOperation.status.dragging;
			manager.actionState.pendingUpdates.value;
			schedule();
			return null;
		});
	}

	destroy(): void {
		this.destroyed = true;
		const stop = this.stopWatching;
		if (stop !== null) { stop!(); }
		const state = this.manager.collisionState;
		if (state.flush === this.reconcile) { state.flush = null; }
	}
}

export const collisionNotifier: PluginFactory<Plugin> = (
	manager: DragDropManager,
	options: unknown,
): Plugin => new CollisionNotifier(manager);

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

// dnd-kit's observer answers "no collisions" with one shared empty list, so a
// drag without a measured shape reports it once, not on every move.
test "a drag with no shape reports its empty collisions once" {
	const manager = new DragDropManager();
	new Draggable({ id: "A", register: false }, manager).register();
	new Droppable({ id: "zone", register: false }, manager).register();
	let events: int32 = 0;
	manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => { events += 1; });
	manager.actions.start({ source: "A", coordinates: { x: 0, y: 0 } });
	await settle();
	for (let i: int32 = 1; i <= 3; i += 1) {
		manager.actions.move({ to: { x: (i * 10) as float64, y: 0 } });
		await settle();
	}
	assert manager.dragOperation.status.dragging;
	assert events == 1;
	manager.destroy();
}
