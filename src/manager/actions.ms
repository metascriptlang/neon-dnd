// dnd-kit packages/abstract/src/core/manager/actions.ts @5fb553a.
import { DragDropManager } from "./manager";
import { finishAction } from "./completion";
import { DragMoveEvent, DragOverEvent } from "./events";
import { DragSession } from "./lifecycle";
import { resolved } from "./renderer";
import { StatusValue } from "./status";
import { Draggable } from "../entities/draggable";
import { Point } from "../geometry/point";
import { batch, microtask, untracked } from "../state/reactive";

export interface StartArgs {
	event?: unknown;
	source?: string | Draggable;
	coordinates: Point;
}

export interface MoveArgs {
	by?: Point;
	to?: Point;
	event?: unknown;
	cancelable?: boolean;
	propagate?: boolean;
}

export interface StopArgs {
	event?: unknown;
	canceled?: boolean;
}

export class DragActions {
	private manager: DragDropManager;

	constructor(manager: DragDropManager) {
		this.manager = manager;
	}

	private render(controller: AbortController | null, source: string | null): Promise<void> {
		const operation = this.manager.dragOperation;
		if (
			operation.controller !== controller ||
			(controller !== null && controller!.signal.aborted) ||
			operation.sourceIdentifier != source
		) {
			return resolved();
		}
		const renderer = this.manager.actionState.renderer ?? this.manager.renderer;
		return renderer();
	}

	setDragSource(source: string | Draggable): void {
		this.manager.dragOperation.sourceIdentifier = typeof source === "string"
			? source
			: source.id;
	}

	// Resolves to whether a dragover listener prevented the drop.
	setDropTarget(identifier: string | null): Promise<boolean> {
		return untracked<Promise<boolean>>((): Promise<boolean> => {
			const manager = this.manager;
			const operation = manager.dragOperation;
			const id = identifier;
			const controller = operation.controller;
			if (operation.targetIdentifier == id || (controller !== null && controller!.signal.aborted)) {
				return Promise.resolve(false);
			}
			const state = manager.collisionState;
			const sourceIdentifier = operation.sourceIdentifier;
			const receipt = state.applied;
			const consumesCollision = receipt !== null &&
				receipt!.target == id && receipt!.acknowledgment === null;
			const release = manager.actionState.begin().complete;
			state.serial += 1;
			const applied = state.applied;
			if (
				id !== null && id == sourceIdentifier && applied !== null &&
				applied!.source == id && applied!.target != id
			) {
				applied!.acknowledgment = id;
			}
			try {
				operation.targetIdentifier = id;
				const event = new DragOverEvent(operation.snapshot());
				let work: Promise<void>[] | null = null;
				if (operation.status.dragging && !(controller !== null && controller!.signal.aborted)) {
					const pending: Promise<void>[] = [];
					try {
						manager.monitor.dispatchDragOver(event, pending);
					} catch (error) {
						pending.push(new Promise<void>((resolve, reject) => { reject(error); }));
					}
					if (pending.length > 0) { work = pending; }
				}
				const completion = finishAction(
					work,
					(): Promise<void> => this.render(controller, sourceIdentifier),
				);
				const finalize = (): void => {
					// A placement consumes the collision result its own layout
					// produced as well as the one that requested it, but never
					// newer input.
					try {
						if (
							consumesCollision && state.applied === receipt &&
							state.input == receipt!.input &&
							operation.sourceIdentifier == receipt!.source
						) {
							const observer = manager.collisionObserver;
							if (state.dirty) { observer.forceUpdate(); }
							const collisions = observer.collisions;
							receipt!.target = collisions.length > 0 ? collisions[0].id : null;
							receipt!.acknowledgment = operation.targetIdentifier;
						}
					} finally {
						release();
					}
				};
				return completion.then(
					(value: void): boolean => {
						finalize();
						return event.defaultPrevented;
					},
					(error: Error): boolean => {
						finalize();
						throw error;
					},
				);
			} catch (error) {
				release();
				throw error;
			}
		});
	}

	// Returns the drag's controller, already aborted when startup was prevented.
	start(args: StartArgs): AbortController {
		return untracked<AbortController>((): AbortController => {
			const manager = this.manager;
			const operation = manager.dragOperation;
			if (!operation.status.idle) {
				throw new Error("Cannot start a drag operation while another is active");
			}
			const actions = manager.actionState;
			const session = new DragSession(manager);
			actions.session = session;
			const controller = session.controller;
			operation.controller = controller;
			controller.signal.addEventListener("abort", () => {
				untracked<void>((): void => { session.stop(true, null); });
			});
			manager.collisionState.reset();
			actions.reset();
			try {
				batch(() => {
					const given = args.source;
					if (given !== null) { this.setDragSource(given!); }
					// The remount fallback may still name a preselected source.
					const source = operation.source;
					if (source === null || source!.id != operation.sourceIdentifier) {
						throw new Error("Cannot start a drag operation without a drag source");
					}
					operation.status.set(StatusValue.InitializationPending);
					operation.shape = null;
					operation.canceled = false;
					operation.activatorEvent = args.event;
					operation.position.reset(args.coordinates);
				});
				if (!controller.signal.aborted) { session.start(args.event); }
				return controller;
			} catch (error) {
				session.reset();
				throw error;
			}
		});
	}

	// Relative commands wait for the previous command's committed position;
	// absolute pointer input stays independent and immediately observable.
	move(args: MoveArgs): void {
		untracked<void>((): void => {
			const manager = this.manager;
			const operation = manager.dragOperation;
			const status = operation.status;
			const controller = operation.controller;
			const actions = manager.actionState;
			const session = actions.session;
			if (
				!status.dragging || controller === null || controller!.signal.aborted ||
				session === null || !session!.acceptsInput
			) {
				return;
			}
			const sourceId = operation.sourceIdentifier;
			actions.sequence += 1;
			const sequence = actions.sequence;
			const to = args.to;
			const by = args.by;
			const stale = (): boolean =>
				controller!.signal.aborted ||
				operation.controller !== controller ||
				operation.sourceIdentifier != sourceId;
			actions.input((release: () => void, appliedInput: () => void): void => {
				// A queued command may have been overtaken while its predecessor
				// settled; listeners can move items before the default write.
				if (sequence < actions.lastApplied || stale() || !status.dragging) {
					release();
					return;
				}
				const event = new DragMoveEvent(
					operation.snapshot(),
					to,
					by,
					args.event,
					args.cancelable ?? true,
				);
				let failure: Error | null = null;
				let failed = false;
				let work: Promise<void> | null = null;
				const apply = (): void => {
					try {
						if (failed || event.defaultPrevented || stale() || sequence < actions.lastApplied) {
							return;
						}
						const current = operation.position.current;
						const coordinates: Point = to ?? {
							x: current.x + (by === null ? 0 : by!.x),
							y: current.y + (by === null ? 0 : by!.y),
						};
						// A deferred relative command may predate a newer pointer write.
						if (to !== null) { actions.lastApplied = sequence; }
						operation.position.current = coordinates;
					} finally {
						// Absolute input can select a target while its listeners
						// finish; relative commands hold the gate until they complete.
						appliedInput();
						const pendingWork = work;
						if (pendingWork === null) {
							release();
						} else if (to === null) {
							pendingWork!.then((value: void): void => { release(); }, (error: Error): void => { release(); });
						} else {
							const done = (): void => {
								try {
									if (
										operation.controller === controller &&
										operation.sourceIdentifier == sourceId &&
										!controller!.signal.aborted &&
										sequence == actions.lastApplied
									) {
										manager.collisionState.finishPointerMove();
									}
								} finally {
									release();
								}
							};
							pendingWork!.then((value: void): void => { done(); }, (error: Error): void => { done(); });
						}
					}
				};
				// Reserve the write before dispatch: a listener may move again, and
				// every write waits until listeners could prevent the default.
				actions.writes.push(apply);
				const outermost = actions.writes.length == 1;
				let returned: Promise<void>[] | null = null;
				if (args.propagate ?? true) {
					const pending: Promise<void>[] = [];
					try {
						manager.monitor.dispatchDragMove(event, pending);
					} catch (error) {
						pending.push(new Promise<void>((resolve, reject) => { reject(error); }));
						failure = error;
						failed = true;
					}
					if (pending.length > 0) { returned = pending; }
				}
				if (returned !== null) {
					work = finishAction(
						returned,
						(): Promise<void> => this.render(controller, sourceId),
					);
				}
				if (outermost) {
					const writes = actions.writes;
					actions.writes = [];
					for (const write of writes) { microtask(write); }
				}
				// Keep a synchronous listener error while earlier listeners' work
				// is retained until it settles.
				const thrown = failure;
				if (thrown !== null) { throw thrown; }
			}, to === null);
		});
	}

	stop(args: StopArgs = {}): void {
		untracked<void>((): void => {
			const session = this.manager.actionState.session;
			if (session !== null) { session!.stop(args.canceled ?? false, args.event); }
		});
	}
}
