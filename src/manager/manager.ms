// dnd-kit packages/abstract/src/core/manager/manager.ts @5fb553a.
import { DragActions } from "./actions";
import { ActionState } from "./completion";
import { DragDropMonitor } from "./events";
import { DragOperation } from "./operation";
import { DragDropRegistry } from "./registry";
import { Renderer, defaultRenderer } from "./renderer";
import { CollisionObserver } from "../collision/observer";
import { collisionNotifier } from "../collision/notifier";
import { CollisionState } from "../collision/state";
import { Modifier } from "../modifiers/modifier";
import { Plugin, PluginDescriptor, descriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";
import { CleanupFunction, effect, untracked } from "../state/reactive";

export interface DragDropManagerInput {
	plugins?: PluginDescriptor<Plugin>[];
	sensors?: PluginDescriptor<Sensor>[];
	modifiers?: PluginDescriptor<Modifier>[];
	renderer?: Renderer;
}

export class DragDropManager {
	readonly actionState: ActionState;
	readonly collisionState: CollisionState;
	readonly registry: DragDropRegistry;
	readonly monitor: DragDropMonitor;
	renderer: Renderer;
	readonly actions: DragActions;
	readonly dragOperation: DragOperation;
	readonly collisionObserver: CollisionObserver;
	private stopModifiers: CleanupFunction | null = null;

	constructor(config: DragDropManagerInput = {}) {
		this.actionState = new ActionState();
		this.collisionState = new CollisionState(this);
		this.registry = new DragDropRegistry(this);
		this.monitor = new DragDropMonitor(this);
		this.renderer = config.renderer ?? defaultRenderer;
		this.actions = new DragActions(this);
		this.dragOperation = new DragOperation(this);
		this.collisionObserver = new CollisionObserver(this);
		const plugins: PluginDescriptor<Plugin>[] = [descriptor<Plugin>(collisionNotifier)];
		const extra = config.plugins;
		if (extra !== null) {
			for (const entry of extra!) { plugins.push(entry); }
		}
		this.plugins = plugins;
		const modifiers = config.modifiers;
		this.modifiers = modifiers === null ? [] : modifiers!;
		const sensors = config.sensors;
		this.sensors = sensors === null ? [] : sensors!;
		this.stopModifiers = effect((): CleanupFunction | null => {
			const operation = this.dragOperation;
			const current = untracked<Modifier[]>((): Modifier[] => operation.modifiers);
			const shared = this.modifiers;
			for (const modifier of current) {
				if (!shared.includes(modifier)) { modifier.destroy(); }
			}
			const source = operation.source;
			const own = source === null ? null : source!.modifiers;
			operation.modifiers = own === null
				? shared
				: own!.map((entry: PluginDescriptor<Modifier>): Modifier => entry.plugin(this, entry.options));
			return null;
		});
	}

	get plugins(): Plugin[] {
		return this.registry.plugins.values;
	}

	set plugins(entries: PluginDescriptor<Plugin>[]) {
		this.registry.plugins.values = entries;
	}

	get modifiers(): Modifier[] {
		return this.registry.modifiers.values;
	}

	set modifiers(entries: PluginDescriptor<Modifier>[]) {
		this.registry.modifiers.values = entries;
	}

	get sensors(): Sensor[] {
		return this.registry.sensors.values;
	}

	set sensors(entries: PluginDescriptor<Sensor>[]) {
		this.registry.sensors.values = entries;
	}

	setActionRenderer(renderer: Renderer | null): void {
		this.actionState.renderer = renderer;
	}

	destroy(): void {
		const stopModifiers = this.stopModifiers;
		if (stopModifiers !== null) { stopModifiers!(); }
		try {
			if (!this.dragOperation.status.idle) { this.actions.stop({ canceled: true }); }
		} finally {
			for (const modifier of this.dragOperation.modifiers) { modifier.destroy(); }
			this.registry.destroy();
			this.collisionObserver.destroy();
			const session = this.actionState.session;
			if (session !== null) { session!.reset(); }
		}
	}
}
