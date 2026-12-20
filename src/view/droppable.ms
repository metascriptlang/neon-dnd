// dnd-kit packages/dom/src/core/entities/droppable/droppable.ts @5fb553a. dnd-kit's PositionObserver
// is the element's onLayout here: while a drag could land on the droppable, its shape is measured
// once and again each time Neon lays the View out.
import { DragElement, LAYOUT } from "./element";
import { Draggable } from "../entities/draggable";
import { Droppable, DroppableInput, acceptTypes } from "../entities/droppable";
import { MeasuredHost } from "./measuredHost";
import { neonEvent } from "../../../neon/src/render/event";
import { DragDropManager } from "../manager/manager";
import { Rectangle } from "../geometry/rectangle";
import { CleanupFunction, Effect, Reactive, untracked } from "../state/reactive";

export class ViewDroppable extends Droppable {
	private elementCell: Reactive<DragElement | null>;
	private observing: Reactive<boolean> = new Reactive<boolean>(false);

	constructor(input: DroppableInput, manager: DragDropManager | null, element: DragElement | null = null) {
		super(input, manager);
		this.elementCell = new Reactive<DragElement | null>(element);
	}

	effects(): Effect[] {
		const list = super.effects();
		list.push((): CleanupFunction | null => {
			const manager = this.manager;
			if (manager === null) { return null; }
			const operation = manager!.dragOperation;
			const source = operation.source;
			this.observing.value = source !== null && operation.status.initialized &&
				this.element !== null && !this.disabled && this.accepts(source!);
			return null;
		});
		list.push((): CleanupFunction | null => {
			const element = this.element;
			if (!this.observing.value || element === null) { return null; }
			untracked<Rectangle | null>((): Rectangle | null => this.refreshShape());
			const stop = element!.listen(LAYOUT, (): void => { this.refreshShape(); });
			return () => {
				stop();
				this.shape = null;
			};
		});
		list.push((): CleanupFunction | null => {
			const manager = this.manager;
			if (manager === null || !manager!.dragOperation.status.initialized) { return null; }
			return () => { this.shape = null; };
		});
		return list;
	}

	get element(): DragElement | null {
		return this.elementCell.value;
	}

	set element(value: DragElement | null) {
		this.elementCell.value = value;
	}

	refreshShape(): Rectangle | null {
		const element = this.element;
		if (element === null) {
			this.shape = null;
			return null;
		}
		if (this.manager === null) { return null; }
		const updated = element!.rectangle();
		if (updated === null) {
			this.shape = null;
			return null;
		}
		const shape = untracked<Rectangle | null>((): Rectangle | null => this.shape);
		if (shape !== null && shape!.sameAs(updated!)) { return shape; }
		this.shape = updated;
		return updated;
	}
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "a droppable is measured while a drag it accepts runs, again on each layout" {
	const measured = new MeasuredHost();
	const manager = new DragDropManager();
	new Draggable({ id: "a", register: false }, manager).register();
	const element = measured.element(10, 20, 30, 40);
	const target = new ViewDroppable({ id: "d", register: false }, manager, element);
	target.register();
	assert target.shape === null;
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert target.shape !== null && target.shape!.sameAs({ left: 10, top: 20, width: 30, height: 40 });
	measured.move(element, 50, 60);
	element.handlers.onLayout(neonEvent("layout"));
	assert target.shape!.sameAs({ left: 50, top: 60, width: 30, height: 40 });
	manager.actions.stop({});
	await settle();
	assert target.shape === null;
	manager.destroy();
}

test "a droppable that refuses the source is not measured" {
	const measured = new MeasuredHost();
	const manager = new DragDropManager();
	new Draggable({ id: "a", register: false, type: "tab" }, manager).register();
	const target = new ViewDroppable(
		{ id: "d", register: false, accept: acceptTypes(["pane"]) },
		manager,
		measured.element(0, 0, 10, 10),
	);
	target.register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert target.shape === null;
	manager.destroy();
}
