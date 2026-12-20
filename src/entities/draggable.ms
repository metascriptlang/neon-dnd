// dnd-kit packages/abstract/src/core/entities/draggable/draggable.ts @5fb553a.
import { Entity } from "./entity";
import { DragDropManager } from "../manager/manager";
import { Alignment } from "../geometry/rectangle";
import { ModifierDescriptor } from "../modifiers/modifier";
import { Plugin, PluginDescriptor, PluginFactory } from "../plugins/plugin";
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
