// dnd-kit packages/dom/src/core/plugins/collision/geometry.ts @5fb553a. On the Void host a View has
// its new rectangle only once the next frame lays it out; the measurement here then reads the last
// layout, and the droppable's onLayout measures it again.
import { ViewDroppable } from "../view/droppable";
import { MeasuredHost } from "../view/measuredHost";
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { CorePlugin, Plugin, descriptor } from "./plugin";
import { batch, microtask, untracked } from "../state/reactive";

// One measurement pass for a change that can move several droppables.
export function refreshCollisionGeometry(manager: DragDropManager): void {
	untracked<boolean>((): boolean => {
		const operation = manager.dragOperation;
		const source = operation.source;
		const controller = operation.controller;
		if (!operation.status.dragging || source === null || (controller !== null && controller!.signal.aborted)) {
			return false;
		}
		batch(() => {
			for (const entry of manager.registry.droppables.value) {
				if (entry.disabled || !entry.accepts(source!) || !(entry instanceof ViewDroppable)) { continue; }
				const droppable = entry as ViewDroppable;
				const element = droppable.element;
				if (element !== null && element!.view !== null) { droppable.refreshShape(); }
			}
		});
		return true;
	});
}

class Pending {
	readonly controller: AbortController;
	readonly source: string;
	work: Promise<void> | null = null;

	constructor(controller: AbortController, source: string) {
		this.controller = controller;
		this.source = source;
	}
}

// The action renderer dnd-kit's DOM manager installs: an action completes once its render and a
// measurement after it have run.
export class CollisionGeometry extends CorePlugin {
	private destroyed: boolean = false;
	private pending: Pending | null = null;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		manager.setActionRenderer((): Promise<void> => this.rendering());
	}

	rendering(): Promise<void> {
		const operation = this.manager.dragOperation;
		const controller = operation.controller;
		const source = operation.source;
		const rendering = this.manager.renderer();
		if (controller === null || source === null || !operation.status.dragging || this.destroyed) {
			return rendering;
		}
		return this.measureAfter(rendering, controller!, source!.id);
	}

	private async measureAfter(rendering: Promise<void>, controller: AbortController, source: string): Promise<void> {
		await rendering;
		const work = this.measure(controller, source);
		if (work !== null) { await work!; }
	}

	private current(controller: AbortController, source: string): boolean {
		const operation = this.manager.dragOperation;
		const dragged = operation.source;
		return !this.destroyed && !controller.signal.aborted && operation.controller === controller &&
			dragged !== null && dragged!.id == source && operation.status.dragging && !operation.canceled;
	}

	private measure(controller: AbortController, source: string): Promise<void> | null {
		if (!this.current(controller, source)) { return null; }
		const pending = this.pending;
		if (pending !== null && pending!.controller === controller && pending!.source == source) {
			return pending!.work;
		}
		const entry = new Pending(controller, source);
		entry.work = new Promise<void>((resolve, reject) => {
			microtask(() => {
				// Requests ready together share it; a later one measures any layout written after it.
				if (this.pending === entry) { this.pending = null; }
				if (this.current(controller, source)) { refreshCollisionGeometry(this.manager); }
				resolve();
			});
		});
		this.pending = entry;
		return entry.work;
	}

	destroy(): void {
		this.destroyed = true;
		this.pending = null;
		super.destroy();
	}
}

export function collisionGeometry(manager: DragDropManager, options: unknown): Plugin {
	return new CollisionGeometry(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "an action's render is followed by measuring the droppables a drag can land on" {
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(collisionGeometry)] });
	new Draggable({ id: "a", register: false }, manager).register();
	const element = measured.element(0, 0, 50, 50);
	const droppable = new ViewDroppable({ id: "zone", register: false }, manager, element);
	droppable.register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert droppable.shape!.left == 0;
	measured.move(element, 30, 0);
	assert droppable.shape!.left == 0;
	const plugin = manager.registry.plugins.get(collisionGeometry)! as CollisionGeometry;
	await plugin.rendering();
	assert droppable.shape!.left == 30;
	manager.destroy();
}

test "a destroyed plugin renders without measuring" {
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(collisionGeometry)] });
	new Draggable({ id: "a", register: false }, manager).register();
	const element = measured.element(0, 0, 50, 50);
	const droppable = new ViewDroppable({ id: "zone", register: false }, manager, element);
	droppable.register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	const plugin = manager.registry.plugins.get(collisionGeometry)! as CollisionGeometry;
	plugin.destroy();
	measured.move(element, 30, 0);
	await plugin.rendering();
	assert droppable.shape!.left == 0;
	manager.destroy();
}
