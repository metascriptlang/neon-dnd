// dnd-kit packages/dom/src/core/plugins/accessibility/{Accessibility,defaults,types}.ts @5fb553a.
// dnd-kit writes the announcement into a live region and ARIA attributes onto each activator; here
// the announcement goes to the platform screen reader (AccessibilityInfo.announceForAccessibility,
// which is what a live region reaches), and the activator's View spreads `activatorProps`.
import { AccessibilityInfo } from "../../../neon/src/api/accessibilityInfo";
import { AccessibilityRole, AccessibilityState } from "../../../neon/src/components/primitives";
import { Accessor, accessor } from "../../../neon/src/core/signal";
import { setFrameDriver, useManualFrames } from "../../../neon/src/animation/frame";
import { scheduler } from "../view/scheduler";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragEndEvent, DragMoveEvent, DragOverEvent, DragStartEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { Plugin, configure } from "./plugin";
import { CleanupFunction, Reactive } from "../state/reactive";

export type Announce<E> = (event: E, manager: DragDropManager) => string | null;

export class Announcements {
	readonly dragStart: Announce<DragStartEvent>;
	readonly dragEnd: Announce<DragEndEvent>;
	readonly dragOver: Announce<DragOverEvent> | null;
	readonly dragMove: Announce<DragMoveEvent> | null;

	constructor(
		dragStart: Announce<DragStartEvent>,
		dragEnd: Announce<DragEndEvent>,
		dragOver: Announce<DragOverEvent> | null = null,
		dragMove: Announce<DragMoveEvent> | null = null,
	) {
		this.dragStart = dragStart;
		this.dragEnd = dragEnd;
		this.dragOver = dragOver;
		this.dragMove = dragMove;
	}
}

export const DEFAULT_ROLE: AccessibilityRole = "button";
export const DEFAULT_ROLE_DESCRIPTION = "draggable";
export const DEFAULT_DEBOUNCE_MS: float64 = 500;
export const DEFAULT_INSTRUCTIONS =
	"To pick up a draggable item, press the space bar. While dragging, use the arrow keys to move " +
	"the item in a given direction. Press space again to drop the item in its new position, or press " +
	"escape to cancel.";

export function defaultAnnouncements(): Announcements {
	return new Announcements(
		(event: DragStartEvent, manager: DragDropManager): string | null => {
			const source = event.operation.source;
			return source === null ? null : `Picked up draggable item ${source!.id}.`;
		},
		(event: DragEndEvent, manager: DragDropManager): string | null => {
			const source = event.operation.source;
			if (source === null) { return null; }
			if (event.canceled) { return `Dragging was cancelled. Draggable item ${source!.id} was dropped.`; }
			const target = event.operation.target;
			if (target !== null) { return `Draggable item ${source!.id} was dropped over droppable target ${target!.id}`; }
			return `Draggable item ${source!.id} was dropped.`;
		},
		(event: DragOverEvent, manager: DragDropManager): string | null => {
			const source = event.operation.source;
			const target = event.operation.target;
			if (source === null || (target !== null && source!.id == target!.id)) { return null; }
			if (target !== null) {
				return `Draggable item ${source!.id} was moved over droppable target ${target!.id}.`;
			}
			return `Draggable item ${source!.id} is no longer over a droppable target.`;
		},
	);
}

export interface AccessibilityInput {
	announcements?: Announcements;
	instructions?: string;
	debounce?: float64;
	announce?: (announcement: string) => void;
}

// `instructions` is dnd-kit's screenReaderInstructions.draggable; `announce` defaults to the
// platform screen reader.
export class AccessibilityOptions {
	readonly announcements: Announcements;
	readonly instructions: string;
	readonly debounce: float64;
	readonly announce: (announcement: string) => void;

	constructor(input: AccessibilityInput = {}) {
		this.announcements = input.announcements ?? defaultAnnouncements();
		this.instructions = input.instructions ?? DEFAULT_INSTRUCTIONS;
		this.debounce = input.debounce ?? DEFAULT_DEBOUNCE_MS;
		this.announce = input.announce ?? ((announcement: string): void => {
			AccessibilityInfo.announceForAccessibility(announcement);
		});
	}
}

// What dnd-kit sets on an activator that Neon's View props carry.
export interface ActivatorProps {
	accessible: Accessor<boolean>;
	accessibilityRole: Accessor<AccessibilityRole>;
	accessibilityHint: Accessor<string>;
	accessibilityState: Accessor<AccessibilityState>;
	tabIndex: Accessor<number>;
}

export class Accessibility extends Plugin {
	private settings: AccessibilityOptions;
	private announcementCell: Reactive<string> = new Reactive<string>("");
	private latest: string = "";
	private debounced: number | null = null;
	private stops: CleanupFunction[] = [];
	private readonly update: () => void;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		const settings = options === null ? new AccessibilityOptions() : options as AccessibilityOptions;
		this.settings = settings;
		this.update = (): void => {
			const value = this.latest;
			if (value == "" || this.announcementCell.value == value) { return; }
			this.announcementCell.value = value;
			settings.announce(value);
		};
		const announcements = settings.announcements;
		const monitor = manager.monitor;
		this.stops.push(monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => {
			this.heard(announcements.dragStart(event, m), false);
		}));
		this.stops.push(monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			this.heard(announcements.dragEnd(event, m), false);
		}));
		const over = announcements.dragOver;
		if (over !== null) {
			this.stops.push(monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
				this.heard(over!(event, m), true);
				return null;
			}));
		}
		const moved = announcements.dragMove;
		if (moved !== null) {
			this.stops.push(monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
				this.heard(moved!(event, m), true);
				return null;
			}));
		}
	}

	// The last announcement made.
	get announcement(): string {
		return this.announcementCell.value;
	}

	private heard(announcement: string | null, debounce: boolean): void {
		if (announcement === null || announcement! == this.announcementCell.peek()) { return; }
		this.latest = announcement!;
		this.cancelDebounce();
		if (debounce) {
			this.debounced = setTimeout((): void => {
				this.debounced = null;
				scheduler.schedule(this.update);
			}, this.settings.debounce);
		} else {
			scheduler.schedule(this.update);
		}
	}

	private cancelDebounce(): void {
		const pending = this.debounced;
		if (pending !== null) {
			clearTimeout(pending!);
			this.debounced = null;
		}
	}

	activatorProps(draggable: Draggable): ActivatorProps {
		const instructions = this.settings.instructions;
		return {
			accessible: accessor<boolean>((): boolean => true),
			accessibilityRole: accessor<AccessibilityRole>((): AccessibilityRole => DEFAULT_ROLE),
			accessibilityHint: accessor<string>((): string => instructions),
			accessibilityState: accessor<AccessibilityState>((): AccessibilityState => ({ disabled: draggable.disabled })),
			tabIndex: accessor<number>((): number => 0),
		};
	}

	destroy(): void {
		this.cancelDebounce();
		for (const stop of this.stops) { stop(); }
		this.stops = [];
		super.destroy();
	}
}

export function accessibility(manager: DragDropManager, options: unknown): Plugin {
	return new Accessibility(manager, options);
}

export function accessibilityOf(manager: DragDropManager): Accessibility {
	const plugin = manager.registry.plugins.get(accessibility);
	if (plugin === null) { throw new Error("activator props need the accessibility plugin in the manager's plugins"); }
	return plugin! as Accessibility;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

async function wait(ms: float64): Promise<void> {
	return new Promise<void>((resolve, reject) => { setTimeout((): void => { resolve(); }, ms); });
}

test "a drag is announced when it starts, moves over a target and ends" {
	const frames = useManualFrames();
	const heard: string[] = [];
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(accessibility, new AccessibilityOptions({
			debounce: 10,
			announce: (announcement: string): void => { heard.push(announcement); },
		}))],
	});
	try {
		const plugin = manager.registry.plugins.get(accessibility)! as Accessibility;
		new Draggable({ id: "tab", register: false }, manager).register();
		new Droppable({ id: "pane", register: false }, manager).register();
		manager.actions.start({ source: "tab", coordinates: { x: 0, y: 0 } });
		await settle();
		frames.step(1);
		assert plugin.announcement == "Picked up draggable item tab.";
		manager.actions.setDropTarget("pane");
		await settle();
		frames.step(1);
		assert plugin.announcement == "Picked up draggable item tab.";
		await wait(30);
		frames.step(1);
		assert plugin.announcement == "Draggable item tab was moved over droppable target pane.";
		manager.actions.stop({ canceled: true });
		await settle();
		frames.step(1);
		assert heard.join("|") == "Picked up draggable item tab.|" +
			"Draggable item tab was moved over droppable target pane.|" +
			"Dragging was cancelled. Draggable item tab was dropped.";
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}

test "an end announcement cancels a debounced one still waiting" {
	const frames = useManualFrames();
	const heard: string[] = [];
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(accessibility, new AccessibilityOptions({
			debounce: 10,
			announce: (announcement: string): void => { heard.push(announcement); },
		}))],
	});
	try {
		new Draggable({ id: "tab", register: false }, manager).register();
		new Droppable({ id: "pane", register: false }, manager).register();
		manager.actions.start({ source: "tab", coordinates: { x: 0, y: 0 } });
		await settle();
		manager.actions.setDropTarget("pane");
		await settle();
		manager.actions.stop({});
		await settle();
		await wait(30);
		frames.step(2);
		assert heard.join("|") == "Draggable item tab was dropped over droppable target pane";
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}

test "an activator is a focusable button described by the instructions" {
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(accessibility, new AccessibilityOptions({ instructions: "Hold to move." }))],
	});
	const plugin = accessibilityOf(manager);
	const draggable = new Draggable({ id: "tab", register: false }, manager);
	const props = plugin.activatorProps(draggable);
	assert props.accessibilityRole() == "button" && props.accessibilityHint() == "Hold to move.";
	assert props.accessible() && props.tabIndex() == 0;
	draggable.disabled = true;
	assert props.accessibilityState().disabled == true;
	manager.destroy();
}
