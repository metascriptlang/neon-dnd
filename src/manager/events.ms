// dnd-kit packages/abstract/src/core/manager/events.ts @5fb553a. Each event has its own class and
// its own listener list; dnd-kit keys one map by event name. A dragmove or dragover listener returns
// its asynchronous work, or null, so the action that dispatched it can wait for it.
import { DragDropManager } from "./manager";
import { DragOperationSnapshot } from "./operation";
import { Collision } from "../collision/types";
import { Point } from "../geometry/point";

export class Preventable {
	readonly cancelable: boolean;
	private prevented: boolean = false;

	constructor(cancelable: boolean) {
		this.cancelable = cancelable;
	}

	get defaultPrevented(): boolean {
		return this.prevented;
	}

	preventDefault(): void {
		if (!this.cancelable) { return; }
		this.prevented = true;
	}
}

export class CollisionEvent extends Preventable {
	collisions: Collision[];

	constructor(collisions: Collision[]) {
		super(true);
		this.collisions = collisions;
	}
}

export class BeforeDragStartEvent extends Preventable {
	operation: DragOperationSnapshot;
	nativeEvent: unknown;

	constructor(operation: DragOperationSnapshot, nativeEvent: unknown) {
		super(true);
		this.operation = operation;
		this.nativeEvent = nativeEvent;
	}
}

export class DragStartEvent {
	readonly cancelable: boolean = false;
	operation: DragOperationSnapshot;
	nativeEvent: unknown;

	constructor(operation: DragOperationSnapshot, nativeEvent: unknown) {
		this.operation = operation;
		this.nativeEvent = nativeEvent;
	}
}

export class DragMoveEvent extends Preventable {
	operation: DragOperationSnapshot;
	to: Point | null;
	by: Point | null;
	nativeEvent: unknown;

	constructor(
		operation: DragOperationSnapshot,
		to: Point | null,
		by: Point | null,
		nativeEvent: unknown,
		cancelable: boolean,
	) {
		super(cancelable);
		this.operation = operation;
		this.to = to;
		this.by = by;
		this.nativeEvent = nativeEvent;
	}
}

export class DragOverEvent extends Preventable {
	operation: DragOperationSnapshot;

	constructor(operation: DragOperationSnapshot) {
		super(true);
		this.operation = operation;
	}
}

// Holds a drop until every suspension resumes; one abort cancels the hold.
export struct Suspension {
	resume: () => void;
	abort: () => void;
}

export class DragEndEvent {
	operation: DragOperationSnapshot;
	nativeEvent: unknown;
	canceled: boolean;
	private suspender: () => Suspension;

	constructor(
		operation: DragOperationSnapshot,
		nativeEvent: unknown,
		canceled: boolean,
		suspender: () => Suspension,
	) {
		this.operation = operation;
		this.nativeEvent = nativeEvent;
		this.canceled = canceled;
		this.suspender = suspender;
	}

	suspend(): Suspension {
		return this.suspender();
	}
}

export type Listener<E> = (event: E, manager: DragDropManager) => void;
export type WorkListener<E> = (event: E, manager: DragDropManager) => Promise<void> | null;

class Listeners<H> {
	list: H[] = [];

	add(handler: H): () => void {
		if (!this.list.includes(handler)) { this.list = [...this.list, handler]; }
		return () => { this.remove(handler); };
	}

	remove(handler: H): void {
		this.list = this.list.filter((h: H): boolean => h !== handler);
	}
}

export class DragDropMonitor {
	private manager: DragDropManager;
	private collision: Listeners<Listener<CollisionEvent>> = new Listeners<Listener<CollisionEvent>>();
	private beforeDragStart: Listeners<Listener<BeforeDragStartEvent>> = new Listeners<Listener<BeforeDragStartEvent>>();
	private dragStart: Listeners<Listener<DragStartEvent>> = new Listeners<Listener<DragStartEvent>>();
	private dragMove: Listeners<WorkListener<DragMoveEvent>> = new Listeners<WorkListener<DragMoveEvent>>();
	private dragOver: Listeners<WorkListener<DragOverEvent>> = new Listeners<WorkListener<DragOverEvent>>();
	private dragEnd: Listeners<Listener<DragEndEvent>> = new Listeners<Listener<DragEndEvent>>();

	constructor(manager: DragDropManager) {
		this.manager = manager;
	}

	onCollision(listener: Listener<CollisionEvent>): () => void {
		return this.collision.add(listener);
	}

	onBeforeDragStart(listener: Listener<BeforeDragStartEvent>): () => void {
		return this.beforeDragStart.add(listener);
	}

	onDragStart(listener: Listener<DragStartEvent>): () => void {
		return this.dragStart.add(listener);
	}

	onDragMove(listener: WorkListener<DragMoveEvent>): () => void {
		return this.dragMove.add(listener);
	}

	onDragOver(listener: WorkListener<DragOverEvent>): () => void {
		return this.dragOver.add(listener);
	}

	onDragEnd(listener: Listener<DragEndEvent>): () => void {
		return this.dragEnd.add(listener);
	}

	offCollision(listener: Listener<CollisionEvent>): void {
		this.collision.remove(listener);
	}

	offBeforeDragStart(listener: Listener<BeforeDragStartEvent>): void {
		this.beforeDragStart.remove(listener);
	}

	offDragStart(listener: Listener<DragStartEvent>): void {
		this.dragStart.remove(listener);
	}

	offDragMove(listener: WorkListener<DragMoveEvent>): void {
		this.dragMove.remove(listener);
	}

	offDragOver(listener: WorkListener<DragOverEvent>): void {
		this.dragOver.remove(listener);
	}

	offDragEnd(listener: Listener<DragEndEvent>): void {
		this.dragEnd.remove(listener);
	}

	// A listener can tear down the manager or start a replacement drag; the
	// rest of the listeners then stop. dragend runs after abort, so an abort
	// alone does not stop it.
	private run<H>(list: H[], dragend: boolean, call: (listener: H) => void): void {
		const operation = this.manager.dragOperation;
		const controller = operation.controller;
		for (const listener of list) {
			call(listener);
			if (controller === null) { continue; }
			if (operation.controller !== controller) { break; }
			if (!dragend && controller!.signal.aborted) { break; }
		}
	}

	dispatchCollision(event: CollisionEvent): void {
		this.run<Listener<CollisionEvent>>(
			this.collision.list,
			false,
			(listener: Listener<CollisionEvent>): void => { listener(event, this.manager); },
		);
	}

	dispatchBeforeDragStart(event: BeforeDragStartEvent): void {
		this.run<Listener<BeforeDragStartEvent>>(
			this.beforeDragStart.list,
			false,
			(listener: Listener<BeforeDragStartEvent>): void => { listener(event, this.manager); },
		);
	}

	dispatchDragStart(event: DragStartEvent): void {
		this.run<Listener<DragStartEvent>>(
			this.dragStart.list,
			false,
			(listener: Listener<DragStartEvent>): void => { listener(event, this.manager); },
		);
	}

	// Returned work is collected into `work` when the caller waits on it.
	dispatchDragMove(event: DragMoveEvent, work: Promise<void>[] | null = null): void {
		this.run<WorkListener<DragMoveEvent>>(
			this.dragMove.list,
			false,
			(listener: WorkListener<DragMoveEvent>): void => {
				const result = listener(event, this.manager);
				if (result !== null && work !== null) { work!.push(result!); }
			},
		);
	}

	dispatchDragOver(event: DragOverEvent, work: Promise<void>[] | null = null): void {
		this.run<WorkListener<DragOverEvent>>(
			this.dragOver.list,
			false,
			(listener: WorkListener<DragOverEvent>): void => {
				const result = listener(event, this.manager);
				if (result !== null && work !== null) { work!.push(result!); }
			},
		);
	}

	dispatchDragEnd(event: DragEndEvent): void {
		this.run<Listener<DragEndEvent>>(
			this.dragEnd.list,
			true,
			(listener: Listener<DragEndEvent>): void => { listener(event, this.manager); },
		);
	}
}

test "a listener removed by its off method hears no more events" {
	const manager = new DragDropManager();
	const heard: string[] = [];
	const listener = (event: CollisionEvent, m: DragDropManager): void => { heard.push("collision"); };
	manager.monitor.onCollision(listener);
	manager.monitor.dispatchCollision(new CollisionEvent([]));
	manager.monitor.offCollision(listener);
	manager.monitor.dispatchCollision(new CollisionEvent([]));
	assert heard.length == 1;
	manager.destroy();
}
