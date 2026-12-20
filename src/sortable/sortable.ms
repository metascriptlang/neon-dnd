// dnd-kit packages/dom/src/sortable/{sortable,utilities}.ts @5fb553a. A sortable is a draggable and a
// droppable under one id that know their index in a group. dnd-kit's store of each sortable's index
// and group when the drag started, a WeakStore keyed by manager, is the SortableState plugin here,
// one per manager.
import { ViewDraggable } from "../view/draggable";
import { ViewDroppable } from "../view/droppable";
import { DragElement } from "../view/element";
import { Draggable, DraggableInput } from "../entities/draggable";
import { Accept, Droppable, DroppableInput } from "../entities/droppable";
import { DragDropManager } from "../manager/manager";
import { CollisionDetector } from "../collision/types";
import { defaultCollisionDetection } from "../collision/detectors";
import { Alignment, Rectangle } from "../geometry/rectangle";
import { ModifierDescriptor } from "../modifiers/modifier";
import { CorePlugin, Plugin, PluginDescriptor } from "../plugins/plugin";
import { SensorDescriptor } from "../sensors/sensor";
import { CleanupFunction, Effect, Reactive, batch, untracked } from "../state/reactive";

export interface SortableInput {
	id: string;
	index: int32;
	group?: string;
	type?: string;
	accept?: Accept;
	disabled?: boolean;
	collisionPriority?: int32;
	collisionDetector?: CollisionDetector;
	sensors?: SensorDescriptor[];
	modifiers?: ModifierDescriptor[];
	plugins?: PluginDescriptor<Plugin>[];
	alignment?: Alignment;
	effects?: () => Effect[];
}

class Start {
	index: int32;
	group: string | null;
	constructor(index: int32, group: string | null) {
		this.index = index;
		this.group = group;
	}
}

export class SortableState extends CorePlugin {
	starts: Map<string, Start> = new Map<string, Start>();

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}
}

function sortableState(manager: DragDropManager, options: unknown): SortableState {
	return new SortableState(manager, options);
}

function startsOf(manager: DragDropManager): Map<string, Start> {
	const plugins = manager.registry.plugins;
	const plugin: Plugin = plugins.get(sortableState) ?? plugins.register(sortableState);
	return (plugin as SortableState).starts;
}

function startOf(manager: DragDropManager | null, id: string): Start | null {
	return manager === null ? null : startsOf(manager!).get(id) ?? null;
}

export class Sortable {
	readonly draggable: SortableDraggable;
	readonly droppable: SortableDroppable;
	private indexCell: Reactive<int32>;
	private groupCell: Reactive<string | null>;

	constructor(input: SortableInput, manager: DragDropManager | null, element: DragElement | null = null) {
		this.indexCell = new Reactive<int32>(input.index);
		this.groupCell = new Reactive<string | null>(input.group);
		const disabled = input.disabled ?? false;
		const own = input.effects;
		this.droppable = new SortableDroppable(
			{
				id: input.id,
				disabled,
				register: false,
				accept: input.accept,
				type: input.type,
				collisionPriority: input.collisionPriority,
				collisionDetector: input.collisionDetector ?? defaultCollisionDetection,
			},
			manager,
			element,
			this,
		);
		this.draggable = new SortableDraggable(
			{
				id: input.id,
				disabled,
				register: false,
				type: input.type,
				sensors: input.sensors,
				modifiers: input.modifiers,
				alignment: input.alignment,
				plugins: input.plugins,
				effects: (): Effect[] => {
					const list: Effect[] = [(): CleanupFunction | null => { this.recordStart(); return null; }];
					if (own !== null) {
						for (const fn of own!()) { list.push(fn); }
					}
					return list;
				},
			},
			manager,
			element,
			this,
		);
	}

	// Each sortable keeps its index and group from when the drag started.
	private recordStart(): void {
		const manager = this.manager;
		if (manager === null) { return; }
		const operation = manager!.dragOperation;
		const status = operation.status;
		const starts = startsOf(manager!);
		if (status.initializationPending) {
			const source = operation.source;
			if (source !== null && source!.id == this.id) { starts.clear(); }
		}
		if (status.dragging) {
			untracked<void>((): void => {
				starts.set(this.id, new Start(this.index, this.group));
			});
		}
	}

	get index(): int32 {
		return this.indexCell.value;
	}

	set index(value: int32) {
		this.indexCell.value = value;
	}

	get group(): string | null {
		return this.groupCell.value;
	}

	set group(value: string | null) {
		this.groupCell.value = value;
	}

	get initialIndex(): int32 {
		const start = startOf(this.manager, this.id);
		return start === null ? this.index : start!.index;
	}

	get initialGroup(): string | null {
		const start = startOf(this.manager, this.id);
		return start === null ? this.group : start!.group;
	}

	get manager(): DragDropManager | null {
		return this.draggable.manager;
	}

	set manager(value: DragDropManager | null) {
		batch(() => {
			this.draggable.manager = value;
			this.droppable.manager = value;
		});
	}

	get element(): DragElement | null {
		return this.draggable.element;
	}

	set element(value: DragElement | null) {
		batch(() => {
			this.draggable.element = value;
			this.droppable.element = value;
		});
	}

	get id(): string {
		return this.droppable.id;
	}

	set id(value: string) {
		this.droppable.id = value;
		this.draggable.id = value;
	}

	get disabled(): boolean {
		return this.draggable.disabled;
	}

	set disabled(value: boolean) {
		batch(() => {
			this.droppable.disabled = value;
			this.draggable.disabled = value;
		});
	}

	get isDropTarget(): boolean {
		return this.droppable.isDropTarget;
	}

	get isDragSource(): boolean {
		return this.draggable.isDragSource;
	}

	get isDragging(): boolean {
		return this.draggable.isDragging;
	}

	get isDropping(): boolean {
		return this.draggable.isDropping;
	}

	refreshShape(): Rectangle | null {
		return this.droppable.refreshShape();
	}

	accepts(draggable: Draggable): boolean {
		return this.droppable.accepts(draggable);
	}

	register(): CleanupFunction {
		batch(() => {
			const manager = this.manager;
			if (manager === null) { return; }
			manager!.registry.register(this.droppable);
			manager!.registry.register(this.draggable);
		});
		return () => { this.unregister(); };
	}

	unregister(): void {
		batch(() => {
			const manager = this.manager;
			if (manager === null) { return; }
			manager!.registry.unregister(this.droppable);
			manager!.registry.unregister(this.draggable);
		});
	}

	destroy(): void {
		batch(() => {
			this.droppable.destroy();
			this.draggable.destroy();
		});
	}
}

export class SortableDraggable extends ViewDraggable {
	readonly sortable: Sortable;

	constructor(input: DraggableInput, manager: DragDropManager | null, element: DragElement | null, sortable: Sortable) {
		super(input, manager, element);
		this.sortable = sortable;
	}

	get index(): int32 {
		return this.sortable.index;
	}

	get initialIndex(): int32 {
		return this.sortable.initialIndex;
	}

	get group(): string | null {
		return this.sortable.group;
	}

	get initialGroup(): string | null {
		return this.sortable.initialGroup;
	}
}

export class SortableDroppable extends ViewDroppable {
	readonly sortable: Sortable;

	constructor(input: DroppableInput, manager: DragDropManager | null, element: DragElement | null, sortable: Sortable) {
		super(input, manager, element);
		this.sortable = sortable;
	}

	get index(): int32 {
		return this.sortable.index;
	}

	get group(): string | null {
		return this.sortable.group;
	}
}

export function isSortableSource(source: Draggable | null): boolean {
	return source !== null && source! instanceof SortableDraggable;
}

export function isSortableTarget(target: Droppable | null): boolean {
	return target !== null && target! instanceof SortableDroppable;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

// dnd-kit dom/tests/sortable-initial-index.test.ts.
test "a sortable keeps the index and group it had when the drag started" {
	const manager = new DragDropManager();
	const a = new Sortable({ id: "a", index: 0, group: "left" }, manager);
	const b = new Sortable({ id: "b", index: 1, group: "left" }, manager);
	a.register();
	b.register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert manager.dragOperation.status.dragging;
	a.index = 1;
	a.group = "right";
	b.index = 0;
	assert a.initialIndex == 0 && a.index == 1 && a.initialGroup == "left";
	assert b.initialIndex == 1 && (a.draggable as SortableDraggable).initialIndex == 0;
	manager.actions.stop({});
	await settle();
	assert manager.dragOperation.status.idle;
	manager.actions.start({ source: "b", coordinates: { x: 0, y: 0 } });
	await settle();
	assert a.initialIndex == 1 && a.initialGroup == "right";
	manager.destroy();
}

test "a sortable registers its draggable and droppable under one id" {
	const manager = new DragDropManager();
	const s = new Sortable({ id: "a", index: 0 }, manager);
	const unregister = s.register();
	assert manager.registry.draggables.get("a") === s.draggable;
	assert manager.registry.droppables.get("a") === s.droppable;
	unregister();
	assert manager.registry.draggables.get("a") === null;
	manager.destroy();
}
