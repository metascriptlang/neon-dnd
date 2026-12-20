// dnd-kit packages/dom/src/core/plugins/scrolling/AutoScroller.ts @5fb553a.
import { ScrollOptions, scrollView, scrollerOf } from "./scroller";
import { KeyboardInput } from "../../view/keys";
import { scheduler } from "../../view/scheduler";
import { MeasuredHost } from "../../view/measuredHost";
import { setFrameDriver, useManualFrames } from "../../../../neon/src/animation/frame";
import { neonEvent } from "../../../../neon/src/render/event";
import { Draggable } from "../../entities/draggable";
import { DragDropManager } from "../../manager/manager";
import { Point } from "../../geometry/point";
import { Plugin, configure, descriptor } from "../plugin";
import { CleanupFunction } from "../../state/reactive";

export const AUTOSCROLL_INTERVAL: float64 = 10;

// `threshold` is the share of a ScrollView's size, per axis, that scrolls near each edge; 0 turns
// an axis off. `uniform` is dnd-kit's single-number threshold.
export class AutoScrollerOptions {
	readonly acceleration: float64 | null;
	readonly threshold: Point | null;

	constructor(acceleration: float64 | null = null, threshold: Point | null = null) {
		this.acceleration = acceleration;
		this.threshold = threshold;
	}

	static uniform(threshold: float64, acceleration: float64 | null = null): AutoScrollerOptions {
		return new AutoScrollerOptions(acceleration, { x: threshold, y: threshold });
	}
}

export class AutoScroller extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		const scroller = scrollerOf(manager);
		// dnd-kit's KeyboardSensor turns auto-scroll off for its drag; the rule lives here so the
		// keyboard sensor does not import this plugin.
		this.registerEffect((): CleanupFunction | null => {
			const operation = manager.dragOperation;
			const controller = operation.controller;
			if (
				operation.status.idle || controller === null || controller!.signal.aborted ||
				!(operation.activatorEvent instanceof KeyboardInput) || this.isDisabled()
			) {
				return null;
			}
			this.disable();
			let held = true;
			const release = (): void => {
				if (!held) { return; }
				held = false;
				controller!.signal.removeEventListener("abort", release);
				this.enable();
			};
			controller!.signal.addEventListener("abort", release);
			return release;
		});
		this.registerEffect((): CleanupFunction | null => {
			if (this.disabled) { return null; }
			const operation = manager.dragOperation;
			operation.position.current;
			if (!operation.status.dragging) { return null; }
			const own = this.options === null ? null : this.options as AutoScrollerOptions;
			const scrollOptions: ScrollOptions = {
				acceleration: own === null ? null : own!.acceleration,
				threshold: own === null ? null : own!.threshold,
			};
			if (!scroller.scroll(null, scrollOptions)) {
				scroller.autoScrolling = false;
				return null;
			}
			scroller.autoScrolling = true;
			// Clearing the interval does not cancel a frame it already queued.
			let active = true;
			const scroll = (): void => {
				if (active) { scroller.scroll(null, scrollOptions); }
			};
			const interval = setInterval((): void => { scheduler.schedule(scroll); }, AUTOSCROLL_INTERVAL);
			return () => {
				active = false;
				clearInterval(interval);
			};
		});
	}
}

export function autoScroller(manager: DragDropManager, options: unknown): Plugin {
	return new AutoScroller(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

async function wait(ms: float64): Promise<void> {
	return new Promise<void>((resolve, reject) => { setTimeout((): void => { resolve(); }, ms); });
}

test "dragging near an edge keeps scrolling until the pointer leaves it" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(autoScroller)] });
	try {
		const scroller = scrollerOf(manager);
		const list = scrollView(measured, 0, 0, 100, 100, 500);
		scroller.register(list);
		new Draggable({ id: "a", register: false }, manager).register();
		manager.actions.start({ source: "a", coordinates: { x: 50, y: 50 } });
		await settle();
		assert !scroller.autoScrolling;
		manager.actions.move({ to: { x: 50, y: 95 } });
		await settle();
		assert scroller.autoScrolling;
		frames.step(1);
		const first = list.offset.y;
		assert first > 0;
		await wait(30);
		frames.step(2);
		assert list.offset.y > first;
		manager.actions.move({ to: { x: 50, y: 50 } });
		await settle();
		assert !scroller.autoScrolling;
		await wait(30);
		frames.step(2);
		const stopped = list.offset.y;
		await wait(30);
		frames.step(2);
		assert list.offset.y == stopped;
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}

test "a keyboard drag turns auto-scroll off until it ends" {
	useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(autoScroller)] });
	const plugin = manager.registry.plugins.get(autoScroller)!;
	const scroller = scrollerOf(manager);
	scroller.register(scrollView(measured, 0, 0, 100, 100, 500));
	new Draggable({ id: "a", register: false }, manager).register();
	const key = new KeyboardInput(neonEvent("keydown"));
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 50 }, event: key });
	await settle();
	assert plugin.disabled;
	manager.actions.move({ to: { x: 50, y: 95 }, event: key });
	await settle();
	assert !scroller.autoScrolling;
	manager.actions.stop({});
	await settle();
	assert !plugin.disabled;
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 50 } });
	await settle();
	assert !plugin.disabled;
	manager.destroy();
	setFrameDriver(null);
}

test "a zero threshold turns auto-scroll off on that axis" {
	useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(autoScroller, new AutoScrollerOptions(null, { x: 0.2, y: 0 }))],
	});
	const scroller = scrollerOf(manager);
	scroller.register(scrollView(measured, 0, 0, 100, 100, 500));
	new Draggable({ id: "a", register: false }, manager).register();
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 50 } });
	await settle();
	manager.actions.move({ to: { x: 50, y: 95 } });
	await settle();
	assert !scroller.autoScrolling;
	manager.destroy();
	setFrameDriver(null);
}
