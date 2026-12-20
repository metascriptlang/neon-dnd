// dnd-kit packages/dom/src/core/plugins/scrolling/Scroller.ts @5fb553a. dnd-kit scrolls the
// scrollable ancestors of the element under the pointer; Neon gives a library neither, so the
// ScrollViews are the ScrollElements registered here, and those whose rectangle holds the pointer
// are tried smallest first, innermost first when nested ScrollViews fit inside each other.
import {
	DEFAULT_ACCELERATION, DEFAULT_THRESHOLD, ScrollDirection, ScrollDirections, ScrollElement,
	canScroll, detectScrollIntent, directionOf, step,
} from "./scrollElement";
import { ScrollIntent, ScrollIntentTracker } from "./scrollIntent";
import { KeyboardInput } from "../../view/keys";
import { scheduler } from "../../view/scheduler";
import { ScrollViewHandle } from "../../../../neon/src/components/primitives";
import { useManualFrames, setFrameDriver } from "../../../../neon/src/animation/frame";
import { neonEvent } from "../../../../neon/src/render/event";
import { MeasuredHost } from "../../view/measuredHost";
import { Draggable } from "../../entities/draggable";
import { DragMoveEvent } from "../../manager/events";
import { DragDropManager } from "../../manager/manager";
import { Point } from "../../geometry/point";
import { area, containsPoint } from "../../geometry/rectangle";
import { CorePlugin, Plugin } from "../plugin";
import { CleanupFunction, Reactive, untracked } from "../../state/reactive";

export struct ScrollOptions {
	acceleration: float64 | null;
	threshold: Point | null;
}

enum MetaState {
	Queued,
	Accepted,
	Applied,
}

class ScrollMeta {
	state: MetaState = MetaState.Queued;
	readonly element: ScrollElement;
	readonly by: Point;
	completion: Promise<void> | null = null;

	constructor(element: ScrollElement, by: Point) {
		this.element = element;
		this.by = by;
	}
}

export class Scroller extends CorePlugin {
	private elementsCell: Reactive<ScrollElement[]> = new Reactive<ScrollElement[]>([]);
	private autoScrollingCell: Reactive<boolean> = new Reactive<boolean>(false);
	private intentTracker: ScrollIntentTracker;
	private meta: ScrollMeta | null = null;
	private previousScrollables: ScrollElement[] | null = null;
	private stopEnd: CleanupFunction;
	private stopMove: CleanupFunction;
	private readonly applyScroll: () => void;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.intentTracker = new ScrollIntentTracker(manager);
		// A request made during a flush can schedule this for the next frame while the current
		// frame still holds it.
		this.applyScroll = (): void => {
			const meta = this.meta;
			if (meta === null || meta!.state == MetaState.Applied) { return; }
			meta!.state = MetaState.Applied;
			meta!.element.scrollBy(meta!.by);
		};
		this.stopEnd = manager.monitor.onDragEnd((): void => { this.reset(); });
		// A keyboard move that can scroll scrolls instead of moving the drag.
		this.stopMove = manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			const by = event.by;
			if (
				this.disabled || event.defaultPrevented || by === null ||
				!(manager.dragOperation.activatorEvent instanceof KeyboardInput)
			) {
				return null;
			}
			if (!this.scroll(by!)) { return null; }
			event.preventDefault();
			const meta = this.meta;
			if (meta === null) { return null; }
			if (meta!.state == MetaState.Queued) { meta!.state = MetaState.Accepted; }
			return meta!.completion;
		});
	}

	get elements(): ScrollElement[] {
		return this.elementsCell.value;
	}

	register(element: ScrollElement): CleanupFunction {
		untracked<boolean>((): boolean => {
			this.elementsCell.value = [...this.elementsCell.value, element];
			return true;
		});
		return () => {
			untracked<boolean>((): boolean => {
				this.elementsCell.value = this.elementsCell.value.filter((e: ScrollElement): boolean => e !== element);
				return true;
			});
		};
	}

	get autoScrolling(): boolean {
		return this.autoScrollingCell.value;
	}

	set autoScrolling(value: boolean) {
		this.autoScrollingCell.value = value;
	}

	scrollableElements(): ScrollElement[] | null {
		const point = this.manager.dragOperation.position.current;
		const under: ScrollElement[] = [];
		const areas: float64[] = [];
		for (const element of this.elements) {
			const rect = element.rectangle();
			if (rect === null || !rect!.containsPoint(point)) { continue; }
			let at: int32 = under.length;
			while (at > 0 && areas[at - 1] > rect!.area()) { at -= 1; }
			under.splice(at, 0, element);
			areas.splice(at, 0, rect!.area());
		}
		const previous = this.previousScrollables;
		if (this.autoScrolling && previous !== null && under.length < previous!.length) { return previous; }
		this.previousScrollables = under.length == 0 ? null : under;
		return this.previousScrollables;
	}

	scroll(by: Point | null = null, options: ScrollOptions | null = null): boolean {
		const operation = this.manager.dragOperation;
		const controller = operation.controller;
		if (
			this.disabled || (this.meta !== null && this.meta!.state == MetaState.Accepted) ||
			(controller !== null && controller!.signal.aborted)
		) {
			return false;
		}
		const elements = this.scrollableElements();
		if (elements === null) {
			this.meta = null;
			return false;
		}
		const current = operation.position.current;
		const intent: ScrollDirections | null = by === null ? null : { x: directionOf(by!.x), y: directionOf(by!.y) };
		const tracked: ScrollIntent | null = intent === null ? this.intentTracker.current : null;
		if (tracked !== null && tracked!.isLocked()) { return false; }
		const acceleration = options === null ? DEFAULT_ACCELERATION : options!.acceleration ?? DEFAULT_ACCELERATION;
		const threshold = options === null ? DEFAULT_THRESHOLD : options!.threshold ?? DEFAULT_THRESHOLD;
		for (const element of elements!) {
			const position = element.position();
			if (position === null) { continue; }
			const able = canScroll(position!, by);
			if (!able.x && !able.y) { continue; }
			const detected = detectScrollIntent(position!, current, intent, acceleration, threshold);
			let directionX = detected.direction.x;
			let directionY = detected.direction.y;
			let speedX = detected.speed.x;
			let speedY = detected.speed.y;
			if (tracked !== null) {
				if (tracked!.x.isLocked(directionX)) {
					speedX = 0;
					directionX = ScrollDirection.Idle;
				}
				if (tracked!.y.isLocked(directionY)) {
					speedY = 0;
					directionY = ScrollDirection.Idle;
				}
			}
			if (directionX == ScrollDirection.Idle && directionY == ScrollDirection.Idle) { continue; }
			const x = by === null ? directionX.step() : by!.x;
			const y = by === null ? directionY.step() : by!.y;
			const scrollLeftBy = x * speedX;
			const scrollTopBy = y * speedY;
			if (scrollLeftBy == 0 && scrollTopBy == 0) { continue; }
			const previous = this.meta;
			if (this.autoScrolling && previous !== null) {
				const mismatch = (previous!.by.x != 0 && scrollLeftBy == 0) || (previous!.by.y != 0 && scrollTopBy == 0);
				if (mismatch) { continue; }
			}
			const meta = new ScrollMeta(element, { x: scrollLeftBy, y: scrollTopBy });
			this.meta = meta;
			meta.completion = scheduler.schedule(this.applyScroll);
			return true;
		}
		this.meta = null;
		return false;
	}

	private reset(): void {
		this.meta = null;
		this.previousScrollables = null;
		this.autoScrolling = false;
	}

	destroy(): void {
		this.stopEnd();
		this.stopMove();
		this.intentTracker.destroy();
		super.destroy();
		this.reset();
	}
}

export function scroller(manager: DragDropManager, options: unknown): Plugin {
	return new Scroller(manager, options);
}

// dnd-kit's DOM manager always carries a Scroller; here a plugin that needs one adds it.
export function scrollerOf(manager: DragDropManager): Scroller {
	return manager.registry.plugins.register(scroller) as Scroller;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

// A ScrollView at (x, y) whose content is `contentHeight` tall, on a host that measures it there.
export function scrollView(
	measured: MeasuredHost,
	x: float64,
	y: float64,
	width: float64,
	height: float64,
	contentHeight: float64,
): ScrollElement {
	const node = measured.host.createElement("scrollview");
	measured.place(node, x, y, width, height);
	const scroll = new ScrollElement();
	scroll.handlers.ref(new ScrollViewHandle(measured.host, node, (): boolean => true));
	const event = neonEvent("scroll");
	event.width = width;
	event.height = height;
	event.contentWidth = width;
	event.contentHeight = contentHeight;
	scroll.handlers.onScroll(event);
	return scroll;
}

test "the pointer near a ScrollView's bottom edge scrolls it down once the pointer has moved down" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager();
	const plugin = scrollerOf(manager);
	const list = scrollView(measured, 0, 0, 100, 100, 500);
	plugin.register(list);
	new Draggable({ id: "a", register: false }, manager).register();
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 50 } });
	await settle();
	manager.actions.move({ to: { x: 50, y: 95 } });
	await settle();
	assert plugin.scroll();
	frames.step(1);
	assert list.offset.y > 0;
	manager.actions.move({ to: { x: 50, y: 50 } });
	await settle();
	assert !plugin.scroll();
	manager.destroy();
	setFrameDriver(null);
}

test "a keyboard move near an edge scrolls the ScrollView and leaves the drag where it is" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager();
	const plugin = scrollerOf(manager);
	const list = scrollView(measured, 0, 0, 100, 100, 500);
	plugin.register(list);
	new Draggable({ id: "a", register: false }, manager).register();
	const key = new KeyboardInput(neonEvent("keydown"));
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 95 }, event: key });
	await settle();
	manager.actions.move({ by: { x: 0, y: 10 }, event: key });
	await settle();
	frames.step(1);
	await settle();
	assert list.offset.y > 0, `${list.offset.y}`;
	assert manager.dragOperation.position.current.y == 95;
	plugin.disable();
	manager.actions.move({ by: { x: 0, y: 10 }, event: key });
	await settle();
	assert manager.dragOperation.position.current.y == 105;
	manager.destroy();
	setFrameDriver(null);
}

test "a drag that has not moved toward an edge does not scroll, and the innermost ScrollView goes first" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager();
	const plugin = scrollerOf(manager);
	const outer = scrollView(measured, 0, 0, 200, 200, 1000);
	const inner = scrollView(measured, 0, 100, 100, 100, 500);
	plugin.register(outer);
	plugin.register(inner);
	new Draggable({ id: "a", register: false }, manager).register();
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 195 } });
	await settle();
	assert !plugin.scroll();
	assert plugin.scrollableElements()![0] === inner;
	manager.actions.move({ to: { x: 50, y: 198 } });
	await settle();
	assert plugin.scroll();
	frames.step(1);
	assert inner.offset.y > 0 && outer.offset.y == 0;
	manager.destroy();
	setFrameDriver(null);
}
