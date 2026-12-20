// dnd-kit packages/dom/src/core/plugins/scrolling/{ScrollIntent,ScrollLock}.ts @5fb553a. Auto-scroll
// on an axis starts locked both ways; moving the pointer in a direction unlocks that direction.
import { ScrollDirection, directionOf } from "./scrollElement";
import { Draggable } from "../../entities/draggable";
import { DragDropManager } from "../../manager/manager";
import { Axis, Point } from "../../geometry/point";
import { Plugin } from "../plugin";
import { CleanupFunction, Reactive, batch } from "../../state/reactive";

export class ScrollLock {
	private forward: Reactive<boolean> = new Reactive<boolean>(true);
	private reverse: Reactive<boolean> = new Reactive<boolean>(true);

	isLocked(direction: ScrollDirection | null = null): boolean {
		if (direction === null) { return this.forward.value && this.reverse.value; }
		return match (direction!) {
			ScrollDirection.Idle => false,
			ScrollDirection.Forward => this.forward.value,
			ScrollDirection.Reverse => this.reverse.value,
		};
	}

	unlock(direction: ScrollDirection): void {
		match (direction) {
			ScrollDirection.Idle => {},
			ScrollDirection.Forward => { this.forward.value = false; },
			ScrollDirection.Reverse => { this.reverse.value = false; },
		}
	}
}

export class ScrollIntent {
	readonly x: ScrollLock = new ScrollLock();
	readonly y: ScrollLock = new ScrollLock();

	along(axis: Axis): ScrollLock {
		return axis == Axis.Horizontal ? this.x : this.y;
	}

	isLocked(): boolean {
		return this.x.isLocked() && this.y.isLocked();
	}
}

export class ScrollIntentTracker extends Plugin {
	current: ScrollIntent = new ScrollIntent();

	constructor(manager: DragDropManager) {
		super(manager, null);
		let previousDelta: Point | null = null;
		this.registerEffect((): CleanupFunction | null => {
			const operation = manager.dragOperation;
			if (!operation.status.initialized) {
				previousDelta = null;
				this.current = new ScrollIntent();
				return null;
			}
			const delta = operation.position.delta;
			const previous = previousDelta;
			if (previous !== null) {
				batch(() => {
					this.current.x.unlock(directionOf(delta.x - previous!.x));
					this.current.y.unlock(directionOf(delta.y - previous!.y));
				});
			}
			previousDelta = delta;
			return null;
		});
	}
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "moving the pointer unlocks auto-scroll in that direction only" {
	const manager = new DragDropManager();
	new Draggable({ id: "a", register: false }, manager).register();
	const tracker = new ScrollIntentTracker(manager);
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert tracker.current.isLocked();
	manager.actions.move({ to: { x: 0, y: 10 } });
	await settle();
	assert !tracker.current.y.isLocked(ScrollDirection.Forward);
	assert tracker.current.y.isLocked(ScrollDirection.Reverse);
	assert tracker.current.along(Axis.Horizontal).isLocked() && !tracker.current.isLocked();
	assert !tracker.current.y.isLocked(ScrollDirection.Idle);
	manager.actions.stop({});
	await settle();
	assert tracker.current.isLocked();
	tracker.destroy();
	manager.destroy();
}
