// dnd-kit packages/dom/src/utilities/scroll/{getScrollPosition,canScroll,detectScrollIntent}.ts
// @5fb553a over a Neon ScrollView: the app spreads a ScrollElement's handlers on it
// (`<ScrollView {...scroll.handlers}>`) and registers it with the Scroller, since Neon gives a
// library no scrollable ancestors to find.
import { ScrollViewHandle } from "../../../../neon/src/components/primitives";
import { NeonEvent, neonEvent } from "../../../../neon/src/render/event";
import { mockHost } from "../../../../neon/src/render/host";
import { Point } from "../../geometry/point";
import { Rectangle } from "../../geometry/rectangle";
import { CleanupFunction, Reactive } from "../../state/reactive";

export enum ScrollDirection {
	Idle,
	Forward,
	Reverse,
}

export function step(this direction: ScrollDirection): float64 {
	return match (direction) {
		ScrollDirection.Idle => 0,
		ScrollDirection.Forward => 1,
		ScrollDirection.Reverse => -1,
	};
}

export function directionOf(value: float64): ScrollDirection {
	if (value > 0) { return ScrollDirection.Forward; }
	if (value < 0) { return ScrollDirection.Reverse; }
	return ScrollDirection.Idle;
}

export struct ScrollDirections {
	x: ScrollDirection;
	y: ScrollDirection;
}

export struct ScrollPosition {
	rect: Rectangle;
	current: Point;
	min: Point;
	max: Point;
	isTop: boolean;
	isLeft: boolean;
	isBottom: boolean;
	isRight: boolean;
}

export struct ScrollAbility {
	top: boolean;
	bottom: boolean;
	left: boolean;
	right: boolean;
	x: boolean;
	y: boolean;
}

export struct ScrollIntentResult {
	direction: ScrollDirections;
	speed: Point;
}

export const DEFAULT_ACCELERATION: float64 = 25;
export const DEFAULT_THRESHOLD: Point = { x: 0.2, y: 0.2 };
export const DEFAULT_TOLERANCE: Point = { x: 10, y: 10 };

export function canScroll(position: ScrollPosition, by: Point | null = null): ScrollAbility {
	const nextX = position.current.x + (by === null ? 0 : by!.x);
	const nextY = position.current.y + (by === null ? 0 : by!.y);
	const top = !position.isTop && nextY > position.min.y;
	const bottom = !position.isBottom && nextY < position.max.y;
	const left = !position.isLeft && nextX > position.min.x;
	const right = !position.isRight && nextX < position.max.x;
	return { top, bottom, left, right, x: left || right, y: top || bottom };
}

// When the thresholds overlap, the top and right edges win.
export function detectScrollIntent(
	position: ScrollPosition,
	coordinates: Point,
	intent: ScrollDirections | null = null,
	acceleration: float64 = DEFAULT_ACCELERATION,
	threshold: Point = DEFAULT_THRESHOLD,
	tolerance: Point = DEFAULT_TOLERANCE,
): ScrollIntentResult {
	const x = coordinates.x;
	const y = coordinates.y;
	const rect = position.rect;
	const right = rect.left + rect.width;
	const bottom = rect.top + rect.height;
	const thresholdX = rect.width * threshold.x;
	const thresholdY = rect.height * threshold.y;
	let directionX = ScrollDirection.Idle;
	let directionY = ScrollDirection.Idle;
	let speedX: float64 = 0;
	let speedY: float64 = 0;
	if (thresholdY > 0 && x >= rect.left - tolerance.x && x <= right + tolerance.x) {
		if (!position.isTop && y <= rect.top + thresholdY && (intent === null || intent!.y != ScrollDirection.Forward)) {
			directionY = ScrollDirection.Reverse;
			speedY = acceleration * Math.abs((rect.top + thresholdY - y) / thresholdY);
		} else if (!position.isBottom && y >= bottom - thresholdY && (intent === null || intent!.y != ScrollDirection.Reverse)) {
			directionY = ScrollDirection.Forward;
			speedY = acceleration * Math.abs((bottom - thresholdY - y) / thresholdY);
		}
	}
	if (thresholdX > 0 && y >= rect.top - tolerance.y && y <= bottom + tolerance.y) {
		if (!position.isRight && x >= right - thresholdX && (intent === null || intent!.x != ScrollDirection.Reverse)) {
			directionX = ScrollDirection.Forward;
			speedX = acceleration * Math.abs((right - thresholdX - x) / thresholdX);
		} else if (!position.isLeft && x <= rect.left + thresholdX && (intent === null || intent!.x != ScrollDirection.Forward)) {
			directionX = ScrollDirection.Reverse;
			speedX = acceleration * Math.abs((rect.left + thresholdX - x) / thresholdX);
		}
	}
	return { direction: { x: directionX, y: directionY }, speed: { x: speedX, y: speedY } };
}

export interface ScrollElementHandlers {
	ref: (view: ScrollViewHandle) => void;
	onScroll: (event: NeonEvent) => void;
	onLayout: (event: NeonEvent) => void;
	onContentSizeChange: (width: number, height: number) => void;
}

export class ScrollElement {
	private viewCell: Reactive<ScrollViewHandle | null> = new Reactive<ScrollViewHandle | null>(null);
	private listeners: (() => void)[] = [];
	offset: Point = { x: 0, y: 0 };
	viewportWidth: float64 = 0;
	viewportHeight: float64 = 0;
	contentWidth: float64 = 0;
	contentHeight: float64 = 0;
	readonly handlers: ScrollElementHandlers;

	constructor() {
		this.handlers = {
			ref: (view: ScrollViewHandle): void => { this.view = view; },
			onScroll: (event: NeonEvent): void => {
				this.offset = { x: event.x, y: event.y };
				this.viewportWidth = event.width;
				this.viewportHeight = event.height;
				this.contentWidth = event.contentWidth;
				this.contentHeight = event.contentHeight;
				for (const listener of this.listeners) { listener(); }
			},
			onLayout: (event: NeonEvent): void => {
				this.viewportWidth = event.width;
				this.viewportHeight = event.height;
			},
			onContentSizeChange: (width: number, height: number): void => {
				this.contentWidth = width;
				this.contentHeight = height;
			},
		};
	}

	get view(): ScrollViewHandle | null {
		return this.viewCell.value;
	}

	set view(value: ScrollViewHandle | null) {
		this.viewCell.value = value;
	}

	// dnd-kit's document-level scroll listener, for this ScrollView.
	onScrolled(listener: () => void): CleanupFunction {
		this.listeners = [...this.listeners, listener];
		return () => {
			this.listeners = this.listeners.filter((l: () => void): boolean => l !== listener);
		};
	}

	rectangle(): Rectangle | null {
		const view = this.view;
		if (view === null) { return null; }
		const r = view!.getBoundingClientRect();
		return { left: r.x, top: r.y, width: r.width, height: r.height };
	}

	position(): ScrollPosition | null {
		const rect = this.rectangle();
		if (rect === null) { return null; }
		const width = this.viewportWidth > 0 ? this.viewportWidth : rect!.width;
		const height = this.viewportHeight > 0 ? this.viewportHeight : rect!.height;
		const max: Point = {
			x: Math.max(0, this.contentWidth - width),
			y: Math.max(0, this.contentHeight - height),
		};
		const x = this.offset.x;
		const y = this.offset.y;
		return {
			rect: rect!,
			current: { x, y },
			min: { x: 0, y: 0 },
			max,
			isTop: y <= 0,
			isLeft: x <= 0,
			isBottom: y >= max.y,
			isRight: x >= max.x,
		};
	}

	// dnd-kit's `scrollLeft += x; scrollTop += y`, which the browser clamps to the scroll range.
	scrollBy(by: Point): void {
		const view = this.view;
		if (view === null) { throw new Error("ScrollElement.scrollBy was called before its ScrollView mounted"); }
		const position = this.position()!;
		const x = Math.min(position.max.x, Math.max(position.min.x, position.current.x + by.x));
		const y = Math.min(position.max.y, Math.max(position.min.y, position.current.y + by.y));
		view!.scrollTo({ x, y, animated: false });
		this.offset = { x, y };
	}
}

function scrolled(x: float64, y: float64, width: float64, height: float64, contentWidth: float64, contentHeight: float64): NeonEvent {
	const event = neonEvent("scroll");
	event.x = x;
	event.y = y;
	event.width = width;
	event.height = height;
	event.contentWidth = contentWidth;
	event.contentHeight = contentHeight;
	return event;
}

const AT_TOP: ScrollPosition = {
	rect: { left: 0, top: 0, width: 100, height: 100 },
	current: { x: 0, y: 0 },
	min: { x: 0, y: 0 },
	max: { x: 0, y: 400 },
	isTop: true,
	isLeft: true,
	isBottom: false,
	isRight: true,
};

test "near the bottom edge the intent is forward, faster closer to the edge" {
	const slow = detectScrollIntent(AT_TOP, { x: 50, y: 85 });
	const fast = detectScrollIntent(AT_TOP, { x: 50, y: 99 });
	assert slow.direction.y == ScrollDirection.Forward && fast.direction.y == ScrollDirection.Forward;
	assert slow.speed.y > 0 && fast.speed.y > slow.speed.y;
	assert detectScrollIntent(AT_TOP, { x: 50, y: 50 }).direction.y == ScrollDirection.Idle;
	assert detectScrollIntent(AT_TOP, { x: 50, y: 5 }).direction.y == ScrollDirection.Idle;
	const against = detectScrollIntent(AT_TOP, { x: 50, y: 99 }, { x: ScrollDirection.Idle, y: ScrollDirection.Reverse });
	assert against.direction.y == ScrollDirection.Idle;
	assert detectScrollIntent(AT_TOP, { x: 200, y: 99 }).direction.y == ScrollDirection.Idle;
}

test "a scroll position can move only inside its range" {
	const able = canScroll(AT_TOP);
	assert able.bottom && !able.top && able.y && !able.x;
	const end: ScrollPosition = { ...AT_TOP, current: { x: 0, y: 400 }, isTop: false, isBottom: true };
	assert canScroll(end).top && !canScroll(end).bottom;
	assert !canScroll(AT_TOP, { x: 0, y: -10 }).top;
}

test "a ScrollElement reads its ScrollView's events and scrolls it within its range" {
	const host = mockHost();
	const node = host.createElement("scrollview");
	const scroll = new ScrollElement();
	scroll.handlers.ref(new ScrollViewHandle(host, node, (): boolean => true));
	scroll.handlers.onScroll(scrolled(0, 30, 100, 100, 100, 500));
	let heard: int32 = 0;
	const stop = scroll.onScrolled((): void => { heard += 1; });
	scroll.handlers.onScroll(scrolled(0, 40, 100, 100, 100, 500));
	stop();
	assert heard == 1 && scroll.offset.y == 40;
	scroll.scrollBy({ x: 0, y: 1000 });
	assert scroll.offset.y == 400;
}
