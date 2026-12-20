// dnd-kit packages/abstract/src/core/plugins/registry.ts @5fb553a.
import { DragDropManager } from "../manager/manager";
import { CorePlugin, Plugin, PluginDescriptor, PluginFactory } from "./plugin";

export class PluginRegistry<P extends Plugin> {
	private manager: DragDropManager;
	private factories: PluginFactory<P>[] = [];
	private instances: P[] = [];
	private previous: PluginFactory<P>[] = [];

	constructor(manager: DragDropManager) {
		this.manager = manager;
	}

	private indexOf(plugin: PluginFactory<P>): int32 {
		for (let i: int32 = 0; i < this.factories.length; i += 1) {
			if (this.factories[i] === plugin) { return i; }
		}
		return -1;
	}

	get values(): P[] {
		return [...this.instances];
	}

	// A plugin listed twice keeps its first position and its last options;
	// a plugin no longer listed is destroyed unless it is a core plugin.
	set values(entries: PluginDescriptor<P>[]) {
		const descriptors: PluginDescriptor<P>[] = [];
		for (const entry of entries) {
			let found = false;
			for (let i: int32 = 0; i < descriptors.length; i += 1) {
				if (descriptors[i].plugin === entry.plugin) {
					descriptors[i] = { ...descriptors[i], options: entry.options };
					found = true;
				}
			}
			if (!found) { descriptors.push(entry); }
		}
		const listed = (plugin: PluginFactory<P>): boolean => {
			for (const d of descriptors) {
				if (d.plugin === plugin) { return true; }
			}
			return false;
		};
		for (const plugin of this.previous) {
			if (listed(plugin)) { continue; }
			const instance = this.get(plugin);
			if (instance !== null) {
				const existing: Plugin = instance!;
				if (existing instanceof CorePlugin) { continue; }
			}
			this.unregister(plugin);
		}
		for (const d of descriptors) { this.register(d.plugin, d.options); }
		this.previous = descriptors.map((d: PluginDescriptor<P>): PluginFactory<P> => d.plugin);
	}

	get(plugin: PluginFactory<P>): P | null {
		const at = this.indexOf(plugin);
		return at < 0 ? null : this.instances[at];
	}

	register(plugin: PluginFactory<P>, options: unknown = null): P {
		const at = this.indexOf(plugin);
		if (at >= 0) {
			const existing = this.instances[at];
			const plugin: Plugin = existing;
			if (plugin.options !== options) { plugin.options = options; }
			return existing;
		}
		const instance = plugin(this.manager, options);
		this.factories.push(plugin);
		this.instances.push(instance);
		return instance;
	}

	unregister(plugin: PluginFactory<P>): void {
		const at = this.indexOf(plugin);
		if (at < 0) { return; }
		const instance: Plugin = this.instances[at];
		instance.destroy();
		const factories: PluginFactory<P>[] = [];
		const instances: P[] = [];
		for (let i: int32 = 0; i < this.factories.length; i += 1) {
			if (i == at) { continue; }
			factories.push(this.factories[i]);
			instances.push(this.instances[i]);
		}
		this.factories = factories;
		this.instances = instances;
	}

	destroy(): void {
		for (const instance of this.instances) {
			const plugin: Plugin = instance;
			plugin.destroy();
		}
		this.factories = [];
		this.instances = [];
	}
}
