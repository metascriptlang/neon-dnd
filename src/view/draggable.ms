// dnd-kit packages/dom/src/core/entities/draggable/draggable.ts @5fb553a. The element and handle are
// DragElements (src/view/element.ms) a View spreads, where dnd-kit holds DOM Elements.
import { DragElement } from "./element";
import { Draggable, DraggableInput } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { CleanupFunction, Effect, Reactive } from "../state/reactive";

export class ViewDraggable extends Draggable {
	private elementCell: Reactive<DragElement | null>;
	private handleCell: Reactive<DragElement | null>;

	constructor(
		input: DraggableInput,
		manager: DragDropManager | null,
		element: DragElement | null = null,
		handle: DragElement | null = null,
	) {
		super(input, manager);
		this.elementCell = new Reactive<DragElement | null>(element);
		this.handleCell = new Reactive<DragElement | null>(handle);
	}

	// Binds the draggable's own sensors, or else the manager's, while it is
	// registered.
	effects(): Effect[] {
		const list = super.effects();
		list.push((): CleanupFunction | null => {
			const manager = this.manager;
			if (manager === null) { return null; }
			const unbinds: CleanupFunction[] = [];
			const own = this.sensors;
			if (own !== null) {
				for (const entry of own!) {
					const sensor = manager!.registry.sensors.register(entry.plugin);
					unbinds.push(sensor.bind(this, entry.options));
				}
			} else {
				for (const sensor of manager!.sensors) { unbinds.push(sensor.bind(this, null)); }
			}
			return () => {
				for (const unbind of unbinds) { unbind(); }
			};
		});
		return list;
	}

	get element(): DragElement | null {
		return this.elementCell.value;
	}

	set element(value: DragElement | null) {
		this.elementCell.value = value;
	}

	get handle(): DragElement | null {
		return this.handleCell.value;
	}

	set handle(value: DragElement | null) {
		this.handleCell.value = value;
	}
}
