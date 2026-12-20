// dnd-kit packages/abstract/src/core/sensors/sensor.ts @5fb553a.
import { DragDropManager } from "../manager/manager";
import { Draggable } from "../entities/draggable";
import { Plugin, PluginDescriptor } from "../plugins/plugin";
import { CleanupFunction } from "../state/reactive";

export type SensorDescriptor = PluginDescriptor<Sensor>;

// Detects the input that starts a drag; a subclass binds it to a source.
export class Sensor extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	bind(source: Draggable, options: unknown): CleanupFunction {
		throw new Error("a Sensor subclass must implement bind");
	}
}
