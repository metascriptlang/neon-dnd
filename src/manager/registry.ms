// dnd-kit packages/abstract/src/core/manager/registry.ts @5fb553a. Plugins, sensors and modifiers
// register through their own registries; register and unregister here take entities.
import { DragDropManager } from "./manager";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { Entity } from "../entities/entity";
import { EntityRegistry } from "../entities/registry";
import { Modifier } from "../modifiers/modifier";
import { Plugin } from "../plugins/plugin";
import { PluginRegistry } from "../plugins/registry";
import { Sensor } from "../sensors/sensor";
import { CleanupFunction } from "../state/reactive";

export class DragDropRegistry {
	readonly draggables: EntityRegistry<Draggable> = new EntityRegistry<Draggable>();
	readonly droppables: EntityRegistry<Droppable> = new EntityRegistry<Droppable>();
	readonly plugins: PluginRegistry<Plugin>;
	readonly sensors: PluginRegistry<Sensor>;
	readonly modifiers: PluginRegistry<Modifier>;

	constructor(manager: DragDropManager) {
		this.plugins = new PluginRegistry<Plugin>(manager);
		this.sensors = new PluginRegistry<Sensor>(manager);
		this.modifiers = new PluginRegistry<Modifier>(manager);
	}

	register(entity: Entity): CleanupFunction {
		if (entity instanceof Draggable) {
			return this.draggables.register(entity.id, entity as Draggable);
		}
		if (entity instanceof Droppable) {
			return this.droppables.register(entity.id, entity as Droppable);
		}
		throw new Error("Invalid instance type");
	}

	unregister(entity: Entity): void {
		if (entity instanceof Draggable) {
			this.draggables.unregister(entity.id, entity as Draggable);
		} else if (entity instanceof Droppable) {
			this.droppables.unregister(entity.id, entity as Droppable);
		}
	}

	destroy(): void {
		this.draggables.destroy();
		this.droppables.destroy();
		this.plugins.destroy();
		this.sensors.destroy();
		this.modifiers.destroy();
	}
}
