// dnd-kit packages/solid/src/{core/draggable/useDraggable,core/droppable/useDroppable,
// sortable/useSortable,core/hooks/useInstance,core/hooks/useDragOperation}.ts @5fb553a. A hook
// returns DragElements whose handlers the app spreads on its Views (`<View {...drag.element.handlers}>`)
// where dnd-kit returns ref setters. Entities read Neon signals already, so dnd-kit's useDeepSignal
// bridge is not needed: an accessor here tracks what it reads.
import { onCleanup } from "../../../neon/src/core/cleanup";
import { createRoot } from "../../../neon/src/core/owner";
import { Accessor, Setter, accessor, createSignal, untrack } from "../../../neon/src/core/signal";
import { ManualFrames, setFrameDriver, useManualFrames } from "../../../neon/src/animation/frame";
import { View, Text } from "../../../neon/src/components/primitives";
import { element } from "../../../neon/src/macros/ui/element";
import { For } from "../../../neon/src/macros/ui/flow";
import { MockNode, fireEvent, fireTouch, mockHost, mockNode, render } from "../../../neon/src/render/host";
import { Host, HostNode, MeasureError, MeasureRect, NeonNode } from "../../../neon/src/render/hostTypes";
import { Style } from "../../../neon/src/render/style";
import { DragDropProvider, insideOverlay, requireManager } from "./provider";
import { DragOverlay } from "./dragOverlay";
import { move } from "../helpers/move";
import { DragEndEvent, DragOverEvent, DragStartEvent } from "../manager/events";
import { ViewDraggable } from "../view/draggable";
import { ViewDroppable } from "../view/droppable";
import { DragElement } from "../view/element";
import { feedback, feedbackPlugin, feedbackStyle } from "../view/feedback";
import { Sortable } from "../sortable/sortable";
import { Draggable } from "../entities/draggable";
import { Accept, Droppable } from "../entities/droppable";
import { CollisionDetector } from "../collision/types";
import { Alignment } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { StatusValue } from "../manager/status";
import { ModifierDescriptor } from "../modifiers/modifier";
import { Plugin, PluginDescriptor } from "../plugins/plugin";
import { SensorDescriptor } from "../sensors/sensor";
import { CleanupFunction, effect } from "../state/reactive";

// dnd-kit's useInstance: the entity is registered while the component is.
function registered(register: () => CleanupFunction): void {
	if (insideOverlay()) { return; }
	const unregister = register();
	onCleanup(() => { unregister(); });
}

function watch(fn: () => void): void {
	const dispose = effect((): CleanupFunction | null => {
		fn();
		return null;
	});
	onCleanup(() => { dispose(); });
}

// A handle takes the press only once its View mounts, as dnd-kit's handle
// takes it once its ref is set.
function handleWhenMounted(draggable: ViewDraggable, handle: DragElement): void {
	watch(() => { draggable.handle = handle.view === null ? null : handle; });
}

// What dnd-kit's Feedback plugin writes on the source element, for the app's View to take; none
// when the manager has no Feedback plugin.
function sourceStyle(manager: DragDropManager, draggable: Draggable): Accessor<Style> {
	return accessor<Style>((): Style =>
		manager.registry.plugins.get(feedback) === null ? {} : feedbackStyle(manager, draggable));
}

export interface UseDraggableInput {
	id: string;
	data?: unknown;
	disabled?: Accessor<boolean>;
	type?: string;
	sensors?: SensorDescriptor[];
	modifiers?: ModifierDescriptor[];
	alignment?: Alignment;
	plugins?: PluginDescriptor<Plugin>[];
}

export class UseDraggable {
	readonly draggable: ViewDraggable;
	readonly element: DragElement;
	readonly handle: DragElement;
	readonly isDragging: Accessor<boolean>;
	readonly isDropping: Accessor<boolean>;
	readonly isDragSource: Accessor<boolean>;
	readonly style: Accessor<Style>;

	constructor(draggable: ViewDraggable, element: DragElement, handle: DragElement, style: Accessor<Style>) {
		this.draggable = draggable;
		this.element = element;
		this.handle = handle;
		this.style = style;
		this.isDragging = accessor<boolean>((): boolean => draggable.isDragging);
		this.isDropping = accessor<boolean>((): boolean => draggable.isDropping);
		this.isDragSource = accessor<boolean>((): boolean => draggable.isDragSource);
	}
}

export function useDraggable(input: UseDraggableInput): UseDraggable {
	const manager = requireManager("useDraggable");
	const element = new DragElement();
	const handle = new DragElement();
	const draggable = new ViewDraggable(
		{
			id: input.id,
			data: input.data,
			register: false,
			type: input.type,
			sensors: input.sensors,
			modifiers: input.modifiers,
			alignment: input.alignment,
			plugins: input.plugins,
		},
		manager,
		element,
	);
	const disabled = input.disabled;
	if (disabled !== null) { watch(() => { draggable.disabled = disabled!(); }); }
	handleWhenMounted(draggable, handle);
	registered((): CleanupFunction => draggable.register() ?? (() => {}));
	return new UseDraggable(draggable, element, handle, sourceStyle(manager, draggable));
}

export interface UseDroppableInput {
	id: string;
	data?: unknown;
	disabled?: Accessor<boolean>;
	type?: string;
	accept?: Accept;
	collisionPriority?: int32;
	collisionDetector?: CollisionDetector;
}

export class UseDroppable {
	readonly droppable: ViewDroppable;
	readonly element: DragElement;
	readonly isDropTarget: Accessor<boolean>;

	constructor(droppable: ViewDroppable, element: DragElement) {
		this.droppable = droppable;
		this.element = element;
		this.isDropTarget = accessor<boolean>((): boolean => droppable.isDropTarget);
	}
}

export function useDroppable(input: UseDroppableInput): UseDroppable {
	const manager = requireManager("useDroppable");
	const element = new DragElement();
	const droppable = new ViewDroppable(
		{
			id: input.id,
			data: input.data,
			register: false,
			type: input.type,
			accept: input.accept,
			collisionPriority: input.collisionPriority,
			collisionDetector: input.collisionDetector,
		},
		manager,
		element,
	);
	const disabled = input.disabled;
	if (disabled !== null) { watch(() => { droppable.disabled = disabled!(); }); }
	registered((): CleanupFunction => droppable.register() ?? (() => {}));
	return new UseDroppable(droppable, element);
}

export interface UseSortableInput {
	id: string;
	index: Accessor<int32>;
	group?: string;
	data?: unknown;
	disabled?: Accessor<boolean>;
	type?: string;
	accept?: Accept;
	collisionPriority?: int32;
	collisionDetector?: CollisionDetector;
	sensors?: SensorDescriptor[];
	modifiers?: ModifierDescriptor[];
	alignment?: Alignment;
	plugins?: PluginDescriptor<Plugin>[];
}

// `source` and `target`, when their Views mount, take the drag and the drop
// from `element`, as dnd-kit's sourceRef and targetRef do.
export class UseSortable {
	readonly sortable: Sortable;
	readonly element: DragElement;
	readonly handle: DragElement;
	readonly source: DragElement;
	readonly target: DragElement;
	readonly isDragging: Accessor<boolean>;
	readonly isDropping: Accessor<boolean>;
	readonly isDragSource: Accessor<boolean>;
	readonly isDropTarget: Accessor<boolean>;
	readonly style: Accessor<Style>;

	constructor(
		sortable: Sortable,
		element: DragElement,
		handle: DragElement,
		source: DragElement,
		target: DragElement,
		style: Accessor<Style>,
	) {
		this.sortable = sortable;
		this.style = style;
		this.element = element;
		this.handle = handle;
		this.source = source;
		this.target = target;
		this.isDragging = accessor<boolean>((): boolean => sortable.isDragging);
		this.isDropping = accessor<boolean>((): boolean => sortable.isDropping);
		this.isDragSource = accessor<boolean>((): boolean => sortable.isDragSource);
		this.isDropTarget = accessor<boolean>((): boolean => sortable.isDropTarget);
	}
}

export function useSortable(input: UseSortableInput): UseSortable {
	const manager = requireManager("useSortable");
	const element = new DragElement();
	const handle = new DragElement();
	const source = new DragElement();
	const target = new DragElement();
	const index = input.index;
	const sortable = new Sortable(
		{
			id: input.id,
			index: untrack<int32>(index),
			group: input.group,
			data: input.data,
			type: input.type,
			accept: input.accept,
			collisionPriority: input.collisionPriority,
			collisionDetector: input.collisionDetector,
			sensors: input.sensors,
			modifiers: input.modifiers,
			alignment: input.alignment,
			plugins: input.plugins,
		},
		manager,
		element,
	);
	watch(() => { sortable.index = index(); });
	const disabled = input.disabled;
	if (disabled !== null) { watch(() => { sortable.disabled = disabled!(); }); }
	handleWhenMounted(sortable.draggable, handle);
	watch(() => {
		if (source.view !== null) { sortable.source = source; }
	});
	watch(() => {
		if (target.view !== null) { sortable.target = target; }
	});
	registered((): CleanupFunction => sortable.register());
	return new UseSortable(sortable, element, handle, source, target, sourceStyle(manager, sortable.draggable));
}

export class DragOperationState {
	readonly source: Accessor<Draggable | null>;
	readonly target: Accessor<Droppable | null>;
	readonly status: Accessor<StatusValue>;

	constructor(manager: DragDropManager) {
		const operation = manager.dragOperation;
		this.source = accessor<Draggable | null>((): Draggable | null => operation.source);
		this.target = accessor<Droppable | null>((): Droppable | null => operation.target);
		this.status = accessor<StatusValue>((): StatusValue => operation.status.current);
	}
}

export function useDragOperation(): DragOperationState {
	return new DragOperationState(requireManager("useDragOperation"));
}

function same(id: string): string {
	return id;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

// A horizontal strip: each child of a strip View is 100 points wide.
function stripHost(): Host {
	const host = mockHost();
	host.measureInWindow = (node: HostNode): Result<MeasureRect, MeasureError> => {
		const n = node as unknown as MockNode;
		const parent = n.parent;
		if (parent === null || parent!.tag != "view" || parent!.attrs.length == 0) { return Result.ok({ x: 0, y: 0, width: 0, height: 0 }); }
		return Result.ok({ x: parent!.children.indexOf(n) * 100, y: 0, width: 100, height: 30 });
	};
	return host;
}

function Tab(props: { id: string; index: Accessor<int32> }): NeonNode {
	const tab = useSortable({ id: props.id, index: props.index });
	return element(<View {...tab.element.handlers}><Text>{props.id}</Text></View>);
}

class Strip {
	readonly items: Accessor<string[]>;
	readonly setItems: Setter<string[]>;
	readonly log: string[] = [];
	readonly root: MockNode = mockNode("root");
	readonly host: Host = stripHost();
	readonly frames: ManualFrames = useManualFrames();
	private time: number = 0;
	manager: DragDropManager | null = null;

	constructor(items: string[]) {
		const [read, write] = createSignal<string[]>(items);
		this.items = read;
		this.setItems = write;
		createRoot((): void => {
			render(element(
				<DragDropProvider
					onDragOver={(event: DragOverEvent, m: DragDropManager): void => { this.setItems(move<string>(this.items(), event, same)); }}
					onDragStart={(event: DragStartEvent, m: DragDropManager): void => { this.manager = m; }}
					onDragEnd={(event: DragEndEvent, m: DragDropManager): void => { this.log.push(`end ${event.operation.source!.id} ${event.canceled}`); }}>
					<View accessibilityLabel="strip">
						<For each={this.items()}>{(id: string, i: Accessor<number>): NeonNode => element(<Tab id={id} index={i() as int32} />)}</For>
					</View>
					<DragOverlay>{(source: Draggable): NeonNode => element(<Text>{source.id}</Text>)}</DragOverlay>
				</DragDropProvider>
			), this.host, this.root as unknown as HostNode);
		});
	}

	tab(id: string): MockNode {
		for (const tab of this.root.children[0].children) {
			if (tab.children[0].children[0].text == id) { return tab; }
		}
		throw new Error(`no tab ${id}`);
	}

	touch(id: string, name: string, x: float64): void {
		this.time += 16;
		fireTouch(this.tab(id).children[0], name, x, 10, this.time);
	}

	laidOut(): void {
		for (const tab of this.root.children[0].children) { fireEvent(tab, "onLayout"); }
	}

	async frame(): Promise<void> {
		await settle();
		this.frames.step(1);
		await settle();
	}

	order(): string {
		return this.items().join("");
	}

	overlay(): string {
		const layer = (this.host.overlayRoot!(this.root as unknown as HostNode)) as unknown as MockNode;
		if (layer.children.length == 0) { return "none"; }
		const shown = layer.children[0];
		const style = shown.style!;
		return `${shown.children[0].children[0].text}@${style.left}`;
	}

	overlayLeft(): float64 {
		const layer = (this.host.overlayRoot!(this.root as unknown as HostNode)) as unknown as MockNode;
		return layer.children.length == 0 ? -1 : layer.children[0].style!.left as float64;
	}
}

test "a tab dragged over its neighbour takes its place, and the overlay drops into it" {
	const strip = new Strip(["a", "b", "c"]);
	strip.touch("a", "onTouchStart", 10);
	strip.touch("a", "onTouchMove", 30);
	await strip.frame();
	strip.touch("a", "onTouchMove", 150);
	await strip.frame();
	assert strip.order() == "bac", strip.order();
	assert strip.overlay() == "a@140", strip.overlay();
	assert feedbackPlugin(strip.manager!).translate === null, "with a DragOverlay the source stays in place";
	strip.laidOut();
	strip.touch("a", "onTouchMove", 160);
	await strip.frame();
	assert strip.order() == "bac", strip.order();
	strip.touch("a", "onTouchEnd", 160);
	await strip.frame();
	assert strip.log.join(",") == "end a false", strip.log.join(",");
	assert strip.order() == "bac";
	const lefts: float64[] = [];
	for (let i: int32 = 0; i < 30 && strip.overlayLeft() >= 0; i += 1) {
		lefts.push(strip.overlayLeft());
		await strip.frame();
	}
	assert lefts[0] == 150 && lefts.length > 3 && lefts[lefts.length - 1] < 110, lefts.join(",");
	assert strip.overlay() == "none", strip.overlay();
	setFrameDriver(null);
}

function HandledTab(props: { id: string }): NeonNode {
	const tab = useDraggable({ id: props.id });
	return element(
		<View {...tab.element.handlers} style={tab.style()}>
			<View {...tab.handle.handlers}><Text>{tab.isDragging() ? "dragging" : "grip"}</Text></View>
		</View>
	);
}

function Pane(props: { id: string }): NeonNode {
	const pane = useDroppable({ id: props.id });
	return element(<View {...pane.element.handlers}><Text>{pane.isDropTarget() ? "over" : "idle"}</Text></View>);
}

test "a tab dragged by its handle onto a pane drops on the pane" {
	const frames = useManualFrames();
	const root = mockNode("root");
	const log: string[] = [];
	createRoot((): void => {
		render(element(
			<DragDropProvider onDragEnd={(event: DragEndEvent, m: DragDropManager): void => {
				log.push(`${event.operation.source!.id} on ${event.operation.target!.id}`);
			}}>
				<View accessibilityLabel="strip">
					<HandledTab id="tab" />
					<Pane id="pane" />
				</View>
			</DragDropProvider>
		), stripHost(), root as unknown as HostNode);
	});
	const tab = root.children[0].children[0];
	const grip = tab.children[0];
	const paneText = root.children[0].children[1].children[0].children[0];
	fireTouch(tab, "onTouchStart", 10, 10, 1);
	fireTouch(tab, "onTouchMove", 60, 10, 2);
	await settle();
	frames.step(1);
	await settle();
	const gripText = grip.children[0].children[0];
	assert gripText.text == "grip" && paneText.text == "idle", "a press off the handle starts no drag";
	fireTouch(tab, "onTouchEnd", 60, 10, 3);
	fireTouch(grip.children[0], "onTouchStart", 10, 10, 4);
	await settle();
	fireTouch(grip.children[0], "onTouchMove", 150, 10, 5);
	await settle();
	frames.step(1);
	await settle();
	assert gripText.text == "dragging" && paneText.text == "over", gripText.text + " " + paneText.text;
	assert tab.style!.transform == "translate(140px, 0px)", `${tab.style!.transform}`;
	fireTouch(grip.children[0], "onTouchEnd", 150, 10, 6);
	await settle();
	frames.step(1);
	await settle();
	assert log.join(",") == "tab on pane", log.join(",");
	setFrameDriver(null);
}

function TrackedTab(props: { id: string; seen: Draggable[] }): NeonNode {
	const tab = useDraggable({ id: props.id });
	props.seen.push(tab.draggable);
	return element(<View {...tab.element.handlers}><Text>{props.id}</Text></View>);
}

test "a hook drawn in the DragOverlay registers no second entity" {
	const frames = useManualFrames();
	const root = mockNode("root");
	const host = stripHost();
	const seen: Draggable[] = [];
	const managers: DragDropManager[] = [];
	createRoot((): void => {
		render(element(
			<DragDropProvider onDragStart={(event: DragStartEvent, m: DragDropManager): void => { managers.push(m); }}>
				<View accessibilityLabel="strip"><TrackedTab id="tab" seen={seen} /></View>
				<DragOverlay>{(source: Draggable): NeonNode => element(<TrackedTab id={source.id} seen={seen} />)}</DragOverlay>
			</DragDropProvider>
		), host, root as unknown as HostNode);
	});
	const text = root.children[0].children[0].children[0];
	fireTouch(text, "onTouchStart", 10, 10, 1);
	fireTouch(text, "onTouchMove", 30, 10, 2);
	await settle();
	frames.step(1);
	await settle();
	fireTouch(text, "onTouchMove", 150, 10, 3);
	await settle();
	frames.step(1);
	await settle();
	assert seen.length == 2, `${seen.length} draggables drawn`;
	assert managers[0].registry.draggables.get("tab") === seen[0], "the tab's own draggable stays registered";
	fireTouch(text, "onTouchEnd", 150, 10, 4);
	await settle();
	setFrameDriver(null);
}

class TabData {
	readonly title: string = "split";
}

function SplitTab(props: { log: string[] }): NeonNode {
	const data = new TabData();
	const tab = useSortable({ id: "split", index: accessor<int32>((): int32 => 0), data });
	props.log.push(tab.sortable.source === tab.element && tab.sortable.target === tab.element ? "element" : "split");
	onCleanup(() => {
		const s = tab.sortable;
		props.log.push(s.source === tab.source && s.target === tab.target && s.draggable.data === data && s.droppable.data === data ? "split" : "element");
	});
	return element(
		<View {...tab.target.handlers}>
			<View {...tab.source.handlers}><Text>split</Text></View>
		</View>
	);
}

test "a sortable's own source and target take the drag and the drop once their Views mount" {
	const log: string[] = [];
	const dispose = createRoot((disposeRoot: () => void): () => void => {
		render(element(
			<DragDropProvider><SplitTab log={log} /></DragDropProvider>
		), mockHost(), mockNode("root") as unknown as HostNode);
		return disposeRoot;
	});
	dispose();
	assert log.join(",") == "element,split", log.join(",");
}
