// dnd-kit packages/abstract/src/core/plugins/{plugin,types,utilities}.ts @5fb553a. A plugin class is
// passed as a factory; the factory's identity is what dnd-kit's constructor identity was. Options are
// a class instance a plugin casts back, since dnd-kit's options are an untyped record.
import { DragDropManager } from "../manager/manager";
import { CleanupFunction, Effect, Reactive, effect, untracked } from "../state/reactive";

export type PluginFactory<P> = (manager: DragDropManager, options: unknown) => P;

export struct PluginDescriptor<P> {
	plugin: PluginFactory<P>;
	options: unknown;
}

export function descriptor<P>(plugin: PluginFactory<P>): PluginDescriptor<P> {
	return { plugin, options: null };
}

export function configure<P>(plugin: PluginFactory<P>, options: unknown): PluginDescriptor<P> {
	return { plugin, options };
}

export class Plugin {
	manager: DragDropManager;
	options: unknown;
	private disabledCell: Reactive<boolean> = new Reactive<boolean>(false);
	private cleanups: CleanupFunction[] = [];

	constructor(manager: DragDropManager, options: unknown) {
		this.manager = manager;
		this.options = options;
	}

	get disabled(): boolean {
		return this.disabledCell.value;
	}

	set disabled(value: boolean) {
		this.disabledCell.value = value;
	}

	enable(): void {
		this.disabled = false;
	}

	disable(): void {
		this.disabled = true;
	}

	isDisabled(): boolean {
		return untracked<boolean>((): boolean => this.disabled);
	}

	configure(options: unknown): void {
		this.options = options;
	}

	protected registerEffect(callback: Effect): CleanupFunction {
		const dispose = effect(callback);
		this.cleanups.push(dispose);
		return dispose;
	}

	destroy(): void {
		for (const cleanup of this.cleanups) { cleanup(); }
	}
}

// A plugin the library ships; replacing the manager's plugin list keeps it.
export class CorePlugin extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}
}
