// dnd-kit packages/dom/src/core/manager/manager.ts @5fb553a: the abstract manager with the View
// layer's defaults, each list replaceable as a whole.
import { feedback } from "./feedback";
import { pointerSensor } from "./pointerSensor";
import { DragDropManager, DragDropManagerInput } from "../manager/manager";
import { Plugin, PluginDescriptor, descriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";

export function defaultPlugins(): PluginDescriptor<Plugin>[] {
	return [descriptor<Plugin>(feedback)];
}

export function defaultSensors(): PluginDescriptor<Sensor>[] {
	return [descriptor<Sensor>(pointerSensor)];
}

export function createManager(input: DragDropManagerInput = {}): DragDropManager {
	return new DragDropManager({
		plugins: input.plugins ?? defaultPlugins(),
		sensors: input.sensors ?? defaultSensors(),
		modifiers: input.modifiers,
		renderer: input.renderer,
	});
}
