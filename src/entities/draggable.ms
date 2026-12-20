// dnd-kit packages/abstract/src/core/entities/draggable/draggable.ts @5fb553a.
import { Entity } from "./entity";
import { DragDropManager } from "../manager/manager";
import { Alignment } from "../geometry/rectangle";
import { ModifierDescriptor } from "../modifiers/modifier";
import { Plugin, PluginDescriptor, PluginFactory, configure, descriptor } from "../plugins/plugin";
import { SensorDescriptor } from "../sensors/sensor";
import { CleanupFunction, Derived, Effect, Reactive, effect } from "../state/reactive";

export interface DraggableInput {
	id: string;
	data?: unknown;
	disabled?: boolean;
	register?: boolean;
	effects?: () => Effect[];
	type?: string;
	sensors?: SensorDescriptor[];
	modifiers?: ModifierDescriptor[];
	alignment?: Alignment;
	plugins?: PluginDescriptor<Plugin>[];
}

export interface SortableIndices {
	initialIndex: int32;
	index: int32;
	initialGroup: string | null;
	group: string | null;
}

export enum DraggableStatus {
	Idle,
	Dragging,
	Dropping,
}

export class Draggable extends Entity {
	private typeCell: Reactive<string | null>;
	private modifiersCell: Reactive<ModifierDescriptor[] | null>;
	private statusCell: Reactive<DraggableStatus>;
	private dragSourceValue: Derived<boolean>;
	private draggingValue: Derived<boolean>;
	private droppingValue: Derived<boolean>;
	sensors: SensorDescriptor[] | null;
	alignment: Alignment | null;
	plugins: PluginDescriptor<Plugin>[] | null;

	constructor(input: DraggableInput, manager: DragDropManager | null) {
		super(
			{
				id: input.id,
				data: input.data,
				disabled: input.disabled,
				register: input.register,
				effects: input.effects,
			},
			manager,
		);
		this.typeCell = new Reactive<string | null>(input.type);
		this.modifiersCell = new Reactive<ModifierDescriptor[] | null>(input.modifiers);
		this.sensors = input.sensors;
		this.alignment = input.alignment;
		this.plugins = input.plugins;
		this.statusCell = new Reactive<DraggableStatus>(DraggableStatus.Idle);
		this.dragSourceValue = new Derived<boolean>((): boolean => {
			const manager = this.manager;
			if (manager === null) { return false; }
			const source = manager!.dragOperation.source;
			return source !== null && source!.id == this.id;
		});
		this.draggingValue = new Derived<boolean>(
			(): boolean => this.status == DraggableStatus.Dragging && this.isDragSource,
		);
		this.droppingValue = new Derived<boolean>(
			(): boolean => this.status == DraggableStatus.Dropping && this.isDragSource,
		);
		if (this.isDragSource) { this.statusCell.value = DraggableStatus.Dragging; }
	}

	sortableIndices(): SortableIndices | null {
		return null;
	}

	effects(): Effect[] {
		const list = super.effects();
		list.push((): CleanupFunction | null => {
			const manager = this.manager;
			const plugins = this.plugins;
			if (manager === null || plugins === null) { return null; }
			for (const entry of plugins!) { manager!.registry.plugins.register(entry.plugin); }
			return null;
		});
		return list;
	}

	get type(): string | null {
		return this.typeCell.value;
	}

	set type(value: string | null) {
		this.typeCell.value = value;
	}

	get modifiers(): ModifierDescriptor[] | null {
		return this.modifiersCell.value;
	}

	set modifiers(value: ModifierDescriptor[] | null) {
		this.modifiersCell.value = value;
	}

	get status(): DraggableStatus {
		return this.statusCell.value;
	}

	set status(value: DraggableStatus) {
		this.statusCell.value = value;
	}

	// This entity's own options for a plugin, null when it lists none.
	pluginConfig(plugin: PluginFactory<Plugin>): unknown {
		const plugins = this.plugins;
		if (plugins === null) { return null; }
		for (const entry of plugins!) {
			if (entry.plugin === plugin) { return entry.options; }
		}
		return null;
	}

	get isDragSource(): boolean {
		return this.dragSourceValue.value;
	}

	get isDragging(): boolean {
		return this.draggingValue.value;
	}

	get isDropping(): boolean {
		return this.droppingValue.value;
	}
}

class Card {
	title: string;
	constructor(title: string) { this.title = title; }
}

test "a draggable carries the app's data, and an effect reading it reruns when it changes" {
	const draggable = new Draggable({ id: "a", data: new Card("first") }, null);
	const seen: string[] = [];
	const dispose = effect((): CleanupFunction | null => {
		seen.push((draggable.data as Card).title);
		return null;
	});
	draggable.data = new Card("second");
	assert seen.join(",") == "first,second", seen.join(",");
	dispose();
}

class TestOptions {
	value: string;
	constructor(value: string) { this.value = value; }
}

class PluginA extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}
}

const pluginA: PluginFactory<Plugin> = (manager: DragDropManager, options: unknown): Plugin =>
	new PluginA(manager, options);

class Instances {
	count: int32 = 0;
}

function counted(instances: Instances): PluginFactory<Plugin> {
	return (manager: DragDropManager, options: unknown): Plugin => {
		instances.count += 1;
		return new Plugin(manager, options);
	};
}

function valueOf(options: unknown): string {
	return options === null ? "none" : (options as TestOptions).value;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "a registered draggable registers its plugins" {
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{ id: "d1", plugins: [descriptor<Plugin>(pluginA)], register: false },
		manager,
	);
	draggable.register();
	assert manager.registry.plugins.get(pluginA) instanceof PluginA;
	draggable.destroy();
	manager.destroy();
}

test "a draggable registers a configured plugin without giving it the draggable's options" {
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{
			id: "d1",
			plugins: [configure<Plugin>(pluginA, new TestOptions("entity-only"))],
			register: false,
		},
		manager,
	);
	draggable.register();
	const shared = manager.registry.plugins.get(pluginA);
	assert shared instanceof PluginA;
	assert shared!.options === null;
	draggable.destroy();
	manager.destroy();
}

test "a draggable does not register a plugin the manager already has" {
	const instances = new Instances();
	const tracked = counted(instances);
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(tracked)] });
	assert instances.count == 1;
	const draggable = new Draggable(
		{ id: "d1", plugins: [descriptor<Plugin>(tracked)], register: false },
		manager,
	);
	draggable.register();
	assert instances.count == 1;
	draggable.destroy();
	manager.destroy();
}

test "a plugin a draggable registered outlives the draggable destroyed mid-drag" {
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{ id: "d1", plugins: [descriptor<Plugin>(pluginA)], register: false },
		manager,
	);
	draggable.register();
	manager.actions.start({ source: draggable, coordinates: { x: 0, y: 0 } });
	assert manager.registry.plugins.get(pluginA) instanceof PluginA;
	draggable.destroy();
	assert manager.registry.plugins.get(pluginA) instanceof PluginA;
	manager.actions.stop();
	await settle();
	manager.destroy();
}

test "pluginConfig gives the draggable's own options for a configured plugin" {
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{
			id: "d1",
			plugins: [configure<Plugin>(pluginA, new TestOptions("custom"))],
			register: false,
		},
		manager,
	);
	assert valueOf(draggable.pluginConfig(pluginA)) == "custom";
	draggable.destroy();
	manager.destroy();
}

test "pluginConfig is null for a plugin the draggable does not list, even one the manager has" {
	for (const shared of [false, true]) {
		const manager = new DragDropManager({ plugins: shared ? [descriptor<Plugin>(pluginA)] : [] });
		const draggable = new Draggable({ id: "d1", register: false }, manager);
		assert (manager.registry.plugins.get(pluginA) instanceof PluginA) == shared, `${shared}`;
		assert draggable.pluginConfig(pluginA) === null, `${shared}`;
		draggable.destroy();
		manager.destroy();
	}
}

test "pluginConfig keeps each draggable's options apart" {
	const manager = new DragDropManager({});
	const a = new Draggable(
		{ id: "a", plugins: [configure<Plugin>(pluginA, new TestOptions("alpha"))], register: false },
		manager,
	);
	const b = new Draggable(
		{ id: "b", plugins: [configure<Plugin>(pluginA, new TestOptions("beta"))], register: false },
		manager,
	);
	a.register();
	b.register();
	assert valueOf(a.pluginConfig(pluginA)) == "alpha";
	assert valueOf(b.pluginConfig(pluginA)) == "beta";
	assert manager.registry.plugins.get(pluginA)!.options === null;
	a.destroy();
	b.destroy();
	manager.destroy();
}

test "pluginConfig gives the draggable's options when the manager configures the plugin otherwise" {
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(pluginA, new TestOptions("global"))],
	});
	const draggable = new Draggable(
		{
			id: "d1",
			plugins: [configure<Plugin>(pluginA, new TestOptions("entity"))],
			register: false,
		},
		manager,
	);
	assert valueOf(draggable.pluginConfig(pluginA)) == "entity";
	assert valueOf(manager.registry.plugins.get(pluginA)!.options) == "global";
	draggable.destroy();
	manager.destroy();
}

test "pluginConfig follows a reassigned plugin list" {
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{
			id: "d1",
			plugins: [configure<Plugin>(pluginA, new TestOptions("first"))],
			register: false,
		},
		manager,
	);
	assert valueOf(draggable.pluginConfig(pluginA)) == "first";
	draggable.plugins = [configure<Plugin>(pluginA, new TestOptions("second"))];
	assert valueOf(draggable.pluginConfig(pluginA)) == "second";
	draggable.destroy();
	manager.destroy();
}
