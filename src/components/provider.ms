// dnd-kit packages/solid/src/core/{context/context,context/DragDropProvider,hooks/useDragDropManager}.ts
// @5fb553a. Neon renders a signal write when flush() runs, so dnd-kit's renderer, which waits for
// Solid to render what a listener wrote, is a flush after the listener.
import { flush } from "../../../neon/src/core/runtime";
import { onCleanup } from "../../../neon/src/core/cleanup";
import { accessor } from "../../../neon/src/core/signal";
import { Context, createContext, useContext } from "../../../neon/src/render/context";
import { NeonNode } from "../../../neon/src/render/hostTypes";
import { createManager, defaultPlugins, defaultSensors } from "../view/manager";
import {
	BeforeDragStartEvent,
	CollisionEvent,
	DragEndEvent,
	DragMoveEvent,
	DragOverEvent,
	DragStartEvent,
} from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { Modifier } from "../modifiers/modifier";
import { Plugin, PluginDescriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";

export const DragDropContext: Context<DragDropManager | null> = createContext<DragDropManager | null>(null);

const OverlayContext: Context<boolean> = createContext<boolean>(false);

// dnd-kit's DragOverlay gives its children a manager whose registry ignores registration, so a hook
// drawn in the overlay registers no second entity under the source's id.
export function inOverlay(children: NeonNode): NeonNode {
	return OverlayContext.provider({ value: accessor<boolean>((): boolean => true), children });
}

export function insideOverlay(): boolean {
	return useContext<boolean>(OverlayContext);
}

export function useDragDropManager(): DragDropManager | null {
	return useContext<DragDropManager | null>(DragDropContext);
}

// The manager the component is under; a hook outside a provider is an error.
export function requireManager(caller: string): DragDropManager {
	const manager = useDragDropManager();
	if (manager === null) { throw new Error(`${caller} must be inside a DragDropProvider`); }
	return manager!;
}

export type Handler<E> = (event: E, manager: DragDropManager) => void;

export interface DragDropProviderProps {
	manager?: DragDropManager;
	plugins?: PluginDescriptor<Plugin>[];
	sensors?: PluginDescriptor<Sensor>[];
	modifiers?: PluginDescriptor<Modifier>[];
	onBeforeDragStart?: Handler<BeforeDragStartEvent>;
	onCollision?: Handler<CollisionEvent>;
	onDragStart?: Handler<DragStartEvent>;
	onDragMove?: Handler<DragMoveEvent>;
	onDragOver?: Handler<DragOverEvent>;
	onDragEnd?: Handler<DragEndEvent>;
	children: NeonNode;
}

function rendered<E>(handler: Handler<E> | null, event: E, manager: DragDropManager): void {
	if (handler === null) { return; }
	handler!(event, manager);
	flush();
}

export function DragDropProvider(props: DragDropProviderProps): NeonNode {
	const given = props.manager;
	let manager: DragDropManager;
	if (given === null) {
		manager = createManager({ plugins: props.plugins, sensors: props.sensors, modifiers: props.modifiers });
		onCleanup(() => { manager.destroy(); });
	} else {
		manager = given!;
		manager.plugins = props.plugins ?? defaultPlugins();
		manager.sensors = props.sensors ?? defaultSensors();
		const modifiers = props.modifiers;
		if (modifiers !== null) { manager.modifiers = modifiers!; }
	}
	const monitor = manager.monitor;
	const stops = [
		monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
			rendered<BeforeDragStartEvent>(props.onBeforeDragStart, event, m);
		}),
		monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => {
			const handler = props.onDragStart;
			if (handler !== null) { handler!(event, m); }
		}),
		monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			rendered<DragOverEvent>(props.onDragOver, event, m);
			return null;
		}),
		monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			rendered<DragMoveEvent>(props.onDragMove, event, m);
			return null;
		}),
		monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			rendered<DragEndEvent>(props.onDragEnd, event, m);
		}),
		monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
			const handler = props.onCollision;
			if (handler !== null) { handler!(event, m); }
		}),
	];
	onCleanup(() => {
		for (const stop of stops) { stop(); }
	});
	return DragDropContext.provider({ value: accessor<DragDropManager | null>((): DragDropManager | null => manager), children: props.children });
}
