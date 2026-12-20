// dnd-kit packages/dom/src/sortable/{sortable,utilities}.ts @5fb553a. A sortable is a draggable and a
// droppable under one id that know their index in a group. dnd-kit's store of each sortable's index
// and group when the drag started, a WeakStore keyed by manager, is the SortableState plugin here,
// one per manager. A sortable has no default plugins: optimistic sorting and keyboard sorting are
// opted into through `plugins`, so an app that does not use them does not carry them.
import { ViewDraggable } from "../view/draggable";
import { ViewDroppable } from "../view/droppable";
import { DragElement } from "../view/element";
import { FeedbackOptions, FeedbackType, feedback } from "../view/feedback";
import { Draggable, DraggableInput, DraggableStatus, SortableIndices } from "../entities/draggable";
import { Accept, Droppable, DroppableInput } from "../entities/droppable";
import { DragDropManager } from "../manager/manager";
import { DragOperation, DragOperationSnapshot } from "../manager/operation";
import { CollisionDetector } from "../collision/types";
import { defaultCollisionDetection } from "../collision/detectors";
import { Alignment, Rectangle } from "../geometry/rectangle";
import { ModifierDescriptor } from "../modifiers/modifier";
import { CorePlugin, Plugin, PluginDescriptor, configure } from "../plugins/plugin";
import { SensorDescriptor } from "../sensors/sensor";
import { CleanupFunction, Effect, Reactive, batch, untracked } from "../state/reactive";

export interface SortableDisabled {
	draggable?: boolean;
	droppable?: boolean;
}

export interface SortableInput {
	id: string;
	index: int32;
	group?: string;
	data?: unknown;
	type?: string;
	accept?: Accept;
	disabled?: boolean | SortableDisabled;
	handle?: DragElement;
	target?: DragElement;
	collisionPriority?: int32;
	collisionDetector?: CollisionDetector;
	sensors?: SensorDescriptor[];
	modifiers?: ModifierDescriptor[];
	plugins?: PluginDescriptor<Plugin>[];
	alignment?: Alignment;
	effects?: () => Effect[];
}

struct DisabledState {
	draggable: boolean;
	droppable: boolean;
}

function normalizeDisabled(disabled: boolean | SortableDisabled | null): DisabledState {
	if (disabled === null) { return { draggable: false, droppable: false }; }
	if (typeof disabled === "boolean") { return { draggable: disabled, droppable: disabled }; }
	return { draggable: disabled.draggable ?? false, droppable: disabled.droppable ?? false };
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
	private ownElement: DragElement | null;

	constructor(input: SortableInput, manager: DragDropManager | null, element: DragElement | null = null) {
		this.indexCell = new Reactive<int32>(input.index);
		this.groupCell = new Reactive<string | null>(input.group);
		this.ownElement = element;
		const disabled = normalizeDisabled(input.disabled);
		const own = input.effects;
		this.droppable = new SortableDroppable(
			{
				id: input.id,
				data: input.data,
				disabled: disabled.droppable,
				register: false,
				accept: input.accept,
				type: input.type,
				collisionPriority: input.collisionPriority,
				collisionDetector: input.collisionDetector ?? defaultCollisionDetection,
			},
			manager,
			input.target ?? element,
			this,
		);
		this.draggable = new SortableDraggable(
			{
				id: input.id,
				data: input.data,
				disabled: disabled.draggable,
				register: false,
				type: input.type,
				sensors: input.sensors,
				modifiers: input.modifiers,
				alignment: input.alignment,
				plugins: input.plugins,
				effects: (): Effect[] => {
					const list: Effect[] = [
						(): CleanupFunction | null => { this.recordStart(); return null; },
						(): CleanupFunction | null => { this.followMovedSource(); return null; },
					];
					if (own !== null) {
						for (const fn of own!()) { list.push(fn); }
					}
					return list;
				},
			},
			manager,
			element,
			input.handle,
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

	private followMovedSource(): void {
		const target = this.droppable.element;
		const isDragSource = this.draggable.isDragSource;
		const config = this.draggable.pluginConfig(feedback);
		const type = config === null ? FeedbackType.Default : (config as FeedbackOptions).feedback ?? FeedbackType.Default;
		if (type == FeedbackType.Move && isDragSource) { this.droppable.disabled = target === null; }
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
		return this.ownElement;
	}

	// The droppable and draggable follow the element unless they were given
	// their own target or source.
	set element(value: DragElement | null) {
		batch(() => {
			const previous = this.ownElement;
			const target = this.droppable.element;
			const source = this.draggable.element;
			if (target === null || target === previous) { this.droppable.element = value; }
			if (source === null || source === previous) { this.draggable.element = value; }
			this.ownElement = value;
		});
	}

	get target(): DragElement | null {
		return this.droppable.element;
	}

	set target(value: DragElement | null) {
		this.droppable.element = value;
	}

	get source(): DragElement | null {
		return this.draggable.element;
	}

	set source(value: DragElement | null) {
		this.draggable.element = value;
	}

	set handle(value: DragElement | null) {
		this.draggable.handle = value;
	}

	get id(): string {
		return this.droppable.id;
	}

	set id(value: string) {
		this.droppable.id = value;
		this.draggable.id = value;
	}

	get disabled(): boolean | SortableDisabled {
		const draggable = this.draggable.disabled;
		const droppable = this.droppable.disabled;
		if (draggable == droppable) { return draggable; }
		const both: SortableDisabled = { draggable, droppable };
		return both;
	}

	set disabled(value: boolean | SortableDisabled) {
		const disabled = normalizeDisabled(value);
		batch(() => {
			this.droppable.disabled = disabled.droppable;
			this.draggable.disabled = disabled.draggable;
		});
	}

	set data(value: unknown) {
		batch(() => {
			this.droppable.data = value;
			this.draggable.data = value;
		});
	}

	set plugins(value: PluginDescriptor<Plugin>[] | null) {
		this.draggable.plugins = value;
	}

	set sensors(value: SensorDescriptor[] | null) {
		this.draggable.sensors = value;
	}

	set modifiers(value: ModifierDescriptor[] | null) {
		this.draggable.modifiers = value;
	}

	set collisionPriority(value: int32 | null) {
		this.droppable.collisionPriority = value;
	}

	set collisionDetector(value: CollisionDetector | null) {
		this.droppable.collisionDetector = value ?? defaultCollisionDetection;
	}

	get alignment(): Alignment | null {
		return this.draggable.alignment;
	}

	set alignment(value: Alignment | null) {
		this.draggable.alignment = value;
	}

	get type(): string | null {
		return this.draggable.type;
	}

	set type(value: string | null) {
		batch(() => {
			this.droppable.type = value;
			this.draggable.type = value;
		});
	}

	get accept(): Accept | null {
		return this.droppable.accept;
	}

	set accept(value: Accept | null) {
		this.droppable.accept = value;
	}

	get status(): DraggableStatus {
		return this.draggable.status;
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

	constructor(
		input: DraggableInput,
		manager: DragDropManager | null,
		element: DragElement | null,
		handle: DragElement | null,
		sortable: Sortable,
	) {
		super(input, manager, element, handle);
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

	sortableIndices(): SortableIndices | null {
		return { initialIndex: this.initialIndex, index: this.index, initialGroup: this.initialGroup, group: this.group };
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

export function isSortable(entity: Draggable | null): boolean {
	return isSortableSource(entity);
}

export function isSortable(entity: Droppable | null): boolean {
	return isSortableTarget(entity);
}

export function isSortableOperation(operation: DragOperation): boolean {
	return isSortableSource(operation.source) && isSortableTarget(operation.target);
}

export function isSortableOperation(operation: DragOperationSnapshot): boolean {
	return isSortableSource(operation.source) && isSortableTarget(operation.target);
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
	const draggable: Draggable = a.draggable;
	const indices = draggable.sortableIndices()!;
	assert indices.initialIndex == 0 && indices.index == 1 && indices.initialGroup == "left" && indices.group == "right";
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

test "a sortable's disabled is one boolean, or separate for dragging and dropping" {
	const s = new Sortable({ id: "a", index: 0, disabled: { droppable: true } }, null);
	assert !s.draggable.disabled && s.droppable.disabled;
	const both = s.disabled;
	assert typeof both !== "boolean" && both.droppable == true && both.draggable == false;
	s.disabled = true;
	assert s.draggable.disabled && s.droppable.disabled && s.disabled == true;
	const dragOnly: SortableDisabled = { draggable: true };
	s.disabled = dragOnly;
	assert s.draggable.disabled && !s.droppable.disabled;
}

test "a sortable's element moves its draggable and droppable unless each has its own" {
	const first = new DragElement();
	const target = new DragElement();
	const s = new Sortable({ id: "a", index: 0, target }, null, first);
	assert s.element === first && s.source === first && s.target === target;
	const second = new DragElement();
	s.element = second;
	assert s.element === second && s.source === second && s.target === target;
	const source = new DragElement();
	s.source = source;
	s.element = new DragElement();
	assert s.source === source && s.target === target;
}

class Card {
	title: string;
	constructor(title: string) { this.title = title; }
}

test "a sortable passes its data, type and handle to both halves" {
	const handle = new DragElement();
	const card = new Card("first");
	const s = new Sortable({ id: "a", index: 0, data: card, type: "tab", handle }, null);
	assert s.draggable.data === card && s.droppable.data === card;
	assert s.draggable.handle === handle;
	s.type = "pane";
	assert s.type == "pane" && s.droppable.type == "pane";
	s.data = new Card("moved");
	assert (s.droppable.data as Card).title == "moved" && (s.draggable.data as Card).title == "moved";
}

test "a drag from one sortable over another is a sortable operation" {
	const manager = new DragDropManager();
	const a = new Sortable({ id: "a", index: 0 }, manager);
	const b = new Sortable({ id: "b", index: 1 }, manager);
	const plain = new Droppable({ id: "plain", register: false }, manager);
	a.register();
	b.register();
	plain.register();
	manager.actions.start({ source: a.draggable, coordinates: { x: 0, y: 0 } });
	await settle();
	assert isSortable(manager.dragOperation.source) && !isSortableOperation(manager.dragOperation);
	await manager.actions.setDropTarget("b");
	assert isSortableOperation(manager.dragOperation) && isSortableOperation(manager.dragOperation.snapshot());
	await manager.actions.setDropTarget("plain");
	assert !isSortable(manager.dragOperation.target) && !isSortableOperation(manager.dragOperation);
	manager.destroy();
}

test "a source whose own feedback moves it stops being a drop target unless it has a target" {
	const manager = new DragDropManager();
	const moved = configure<Plugin>(feedback, new FeedbackOptions({ feedback: FeedbackType.Move }));
	const bare = new Sortable({ id: "bare", index: 0, plugins: [moved] }, manager);
	const placed = new Sortable({ id: "placed", index: 1, plugins: [moved] }, manager, new DragElement());
	bare.register();
	placed.register();
	manager.actions.start({ source: "bare", coordinates: { x: 0, y: 0 } });
	await settle();
	assert bare.droppable.disabled;
	manager.actions.stop({});
	await settle();
	manager.actions.start({ source: "placed", coordinates: { x: 0, y: 0 } });
	await settle();
	assert !placed.droppable.disabled;
	manager.destroy();
}
