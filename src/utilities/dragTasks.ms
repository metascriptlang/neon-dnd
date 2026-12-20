// dnd-kit packages/abstract/src/utilities/dragTasks.ts @5fb553a. dnd-kit's createDragTasks returns an
// object literal; here it is a class.
import { DragDropManager } from "../manager/manager";

export class DragTask {
	private tasks: DragTasks;
	private controller: AbortController;
	private sourceId: string | null;
	active: boolean = true;
	readonly canceled: Promise<boolean>;
	readonly cancel: () => void;

	constructor(tasks: DragTasks, controller: AbortController, sourceId: string | null) {
		this.tasks = tasks;
		this.controller = controller;
		this.sourceId = sourceId;
		let cancel: () => void = () => {};
		this.canceled = new Promise<boolean>((resolve, reject) => {
			cancel = () => {
				this.active = false;
				resolve(false);
			};
		});
		this.cancel = cancel;
	}

	get current(): boolean {
		const operation = this.tasks.manager.dragOperation;
		const source = operation.source;
		return this.active && !this.tasks.destroyed && this.tasks.enabled() &&
			(source === null ? null : source!.id) == this.sourceId &&
			operation.controller === this.controller &&
			!this.controller.signal.aborted &&
			operation.status.dragging &&
			!operation.canceled;
	}

	// Whether the task is still current once the work settles; false as soon
	// as the task is canceled.
	waitFor(work: Promise<void>): Promise<boolean> {
		return Promise.race([
			work.then(
				(value: void): boolean => this.current,
				(error: Error): boolean => false,
			),
			this.canceled,
		]);
	}
}

// Lifetime guards for the asynchronous work a plugin's event handler returns.
export class DragTasks {
	readonly manager: DragDropManager;
	readonly enabled: () => boolean;
	destroyed: boolean = false;
	private cancellations: (() => void)[] = [];

	constructor(manager: DragDropManager, enabled: () => boolean = (): boolean => true) {
		this.manager = manager;
		this.enabled = enabled;
	}

	run(callback: (task: DragTask) => Promise<void>): Promise<void> {
		const operation = this.manager.dragOperation;
		const controller = operation.controller;
		const source = operation.source;
		if (this.destroyed || controller === null || controller!.signal.aborted) {
			return Promise.resolve(0).then((unused: int32): void => {});
		}
		const task = new DragTask(this, controller!, source === null ? null : source!.id);
		const cancel = task.cancel;
		this.cancellations.push(cancel);
		controller!.signal.addEventListener("abort", cancel);
		// Starts after the whole dispatch, so later listeners can prevent the
		// event or begin a controlled render before a plugin's fallback.
		const work: Promise<boolean> = Promise.resolve(0).then(
			(unused: int32): Promise<boolean> => {
				if (!task.current) { return Promise.resolve(true); }
				return callback(task).then((value: void): boolean => true);
			},
		);
		const finish = (): void => {
			task.active = false;
			this.cancellations = this.cancellations.filter((c: () => void): boolean => c !== cancel);
			controller!.signal.removeEventListener("abort", cancel);
		};
		return Promise.race([work, task.canceled]).then(
			(value: boolean): void => { finish(); },
			(error: Error): void => {
				finish();
				throw error;
			},
		);
	}

	destroy(): void {
		this.destroyed = true;
		for (const cancel of this.cancellations) { cancel(); }
	}
}
