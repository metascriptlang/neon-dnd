// dnd-kit dom/tests/scrolling.test.ts @5fb553a. The scroll view is a ScrollElement registered with the
// Scroller (dnd-kit overrides getScrollableElements to return it); the frame is Neon's, driven by
// useManualFrames, and the reference's missing requestAnimationFrame is a frame driver that runs a
// frame as soon as one is asked for.
import { ScrollDirection, ScrollElement, canScroll } from "./scrollElement";
import { scrollerOf } from "./scroller";
import { autoScroller } from "./autoScroller";
import { ScrollIntentTracker } from "./scrollIntent";
import { KeyboardInput } from "../../view/keys";
import { MeasuredHost } from "../../view/measuredHost";
import { scheduler } from "../../view/scheduler";
import { ScrollViewHandle } from "../../../../neon/src/components/primitives";
import { setFrameDriver, useManualFrames } from "../../../../neon/src/animation/frame";
import { neonEvent } from "../../../../neon/src/render/event";
import { Draggable } from "../../entities/draggable";
import { DragDropManager } from "../../manager/manager";
import { DragEndEvent } from "../../manager/events";
import { Plugin, descriptor } from "../plugin";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function wait(ms: float64): Promise<void> {
	return new Promise<void>((resolve, reject) => { setTimeout((): void => { resolve(); }, ms); });
}

// dnd-kit's `scrollable()`: a 100 x 100 view at the origin over 300 x 300 content, scrolled to 50, 50.
function scrollable(measured: MeasuredHost): ScrollElement {
	const node = measured.host.createElement("scrollview");
	measured.place(node, 0, 0, 100, 100);
	const scroll = new ScrollElement();
	scroll.handlers.ref(new ScrollViewHandle(measured.host, node, (): boolean => true));
	const event = neonEvent("scroll");
	event.x = 50;
	event.y = 50;
	event.width = 100;
	event.height = 100;
	event.contentWidth = 300;
	event.contentHeight = 300;
	scroll.handlers.onScroll(event);
	return scroll;
}

function keydown(): KeyboardInput {
	return new KeyboardInput(neonEvent("keydown"));
}

function useSynchronousFrames(): void {
	setFrameDriver({
		now: (): number => 0,
		schedule: (fire: (target: number) => void): void => { fire(0); },
		wakeAt: (time: number, wake: () => void): (() => void) => (): void => {},
	});
}

test "checks scroll limits" {
	const element = scrollable(new MeasuredHost());
	const able = canScroll(element.position()!, { x: -50, y: 150 });
	assert !able.left && able.right && able.top && !able.bottom && able.x && able.y;
}

test "unlocks only observed directions and stops tracking on disposal" {
	const manager = new DragDropManager();
	new Draggable({ id: "source", register: false }, manager).register();
	const tracker = new ScrollIntentTracker(manager);
	manager.actions.start({ source: "source", coordinates: { x: 0, y: 0 } });
	await settle();
	assert tracker.current.isLocked();
	manager.actions.move({ to: { x: 1, y: 0 } });
	await settle();
	assert !tracker.current.x.isLocked(ScrollDirection.Forward);
	assert tracker.current.x.isLocked(ScrollDirection.Reverse);
	assert tracker.current.y.isLocked();
	manager.actions.move({ to: { x: 0, y: -1 } });
	await settle();
	assert !tracker.current.x.isLocked(ScrollDirection.Reverse);
	assert !tracker.current.y.isLocked(ScrollDirection.Reverse);
	manager.actions.stop({});
	await settle();
	manager.actions.start({ source: "source", coordinates: { x: 0, y: 0 } });
	await settle();
	assert tracker.current.isLocked();
	tracker.destroy();
	manager.actions.move({ to: { x: 1, y: 0 } });
	await settle();
	assert tracker.current.isLocked();
	manager.destroy();
}

test "preserves an accepted keyboard scroll during auto-scroll, a failed scroll, frame reentry and a synchronous fallback" {
	for (const scenario of ["auto-scroll", "failed scroll", "frame reentry", "synchronous fallback"]) {
		const frames = useManualFrames();
		const manager = new DragDropManager();
		try {
			new Draggable({ id: "source", register: false }, manager).register();
			const scroller = scrollerOf(manager);
			const element = scrollable(new MeasuredHost());
			scroller.register(element);
			const ends: float64[] = [];
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { ends.push(element.offset.y); });
			manager.actions.start({ source: "source", coordinates: { x: 50, y: 50 }, event: keydown() });
			await settle();
			// Unlock downward auto-scrolling at half depth into the edge zone.
			manager.actions.move({ to: { x: 50, y: 90 } });
			await wait(0);
			const synchronous = scenario == "synchronous fallback";
			if (synchronous) { useSynchronousFrames(); }
			const release = (): void => {
				manager.actions.move({ by: { x: 0, y: 2 }, event: keydown() });
				if (synchronous) { manager.actions.move({ by: { x: 0, y: 2 }, event: keydown() }); }
				manager.actions.stop({});
			};
			if (scenario == "frame reentry") {
				// The keyboard command schedules a second callback while the current frame still has a
				// coalesced automatic scroll to flush.
				scheduler.schedule(release);
				assert scroller.scroll(), scenario;
				frames.step(1);
			} else {
				release();
			}
			if (scenario == "auto-scroll") { manager.registry.plugins.register(autoScroller); }
			if (scenario == "failed scroll") { assert !scroller.scroll({ x: 1, y: 0 }), scenario; }
			if (!synchronous) { frames.step(1); }
			await wait(0);
			await settle();
			// Each accepted command scrolls 25 points, twice the automatic step.
			const expected = synchronous ? "100" : "75";
			assert ends.join(",") == expected, `${scenario}: ${ends.join(",")}`;
		} finally {
			manager.destroy();
			setFrameDriver(null);
		}
	}
}

test "handles keyboard scrolling on same-frame release (drop, cancel, unrelated task failure)" {
	for (const scenario of ["drop", "cancel", "unrelated task failure"]) {
		const canceled = scenario == "cancel";
		const frames = useManualFrames();
		const manager = new DragDropManager();
		try {
			new Draggable({ id: "source", register: false }, manager).register();
			const scroller = scrollerOf(manager);
			const element = scrollable(new MeasuredHost());
			scroller.register(element);
			const ends: float64[] = [];
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { ends.push(element.offset.x); });
			manager.actions.start({ source: "source", coordinates: { x: 0, y: 0 }, event: keydown() });
			await settle();
			if (scenario == "unrelated task failure") {
				scheduler.schedule((): void => { throw new Error("another manager"); });
			}
			manager.actions.move({ by: { x: -1, y: 0 }, event: keydown() });
			manager.actions.stop({ canceled });
			await wait(0);
			assert ends.join(",") == (canceled ? "50" : ""), `${scenario}: ${ends.join(",")}`;
			assert element.offset.x == 50, scenario;
			if (scenario == "unrelated task failure") {
				let thrown = "";
				try {
					frames.step(1);
				} catch (error) {
					thrown = error.message;
				}
				assert thrown == "another manager", `${scenario}: ${thrown}`;
			} else {
				frames.step(1);
			}
			await wait(0);
			await settle();
			const expected = canceled ? 50 : 25;
			assert ends.join(",") == expected.toString(), `${scenario}: ${ends.join(",")}`;
			assert element.offset.x == expected, `${scenario}: ${element.offset.x}`;
			assert manager.dragOperation.status.idle, scenario;
		} finally {
			manager.destroy();
			setFrameDriver(null);
		}
	}
}

test "discards queued writes when the drag ends before the next frame" {
	const frames = useManualFrames();
	const manager = new DragDropManager();
	try {
		new Draggable({ id: "source", register: false }, manager).register();
		const scroller = scrollerOf(manager);
		const element = scrollable(new MeasuredHost());
		scroller.register(element);
		manager.actions.start({ source: "source", coordinates: { x: 0, y: 0 } });
		await settle();
		assert scroller.scroll({ x: -1, y: 0 });
		manager.actions.stop({ canceled: true });
		frames.step(1);
		assert element.offset.x == 50, `${element.offset.x}`;
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}

test "discards a pending scroll when the scroller is destroyed" {
	const frames = useManualFrames();
	const manager = new DragDropManager();
	try {
		const scroller = scrollerOf(manager);
		const element = scrollable(new MeasuredHost());
		scroller.register(element);
		assert scroller.scroll({ x: -1, y: 0 });
		frames.step(1);
		assert element.offset.x == 25, `${element.offset.x}`;
		assert scroller.scroll({ x: -1, y: 0 });
		scroller.destroy();
		frames.step(1);
		assert element.offset.x == 25, `${element.offset.x}`;
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}

// dnd-kit counts the scroller's scroll() calls; here a scroll the queued interval restarted would
// move the view a second automatic step on the next frame.
test "does not restart scrolling from an interval queued before teardown" {
	const frames = useManualFrames();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(autoScroller)] });
	try {
		new Draggable({ id: "source", register: false }, manager).register();
		const scroller = scrollerOf(manager);
		const element = scrollable(new MeasuredHost());
		scroller.register(element);
		manager.actions.start({ source: "source", coordinates: { x: 50, y: 50 } });
		await settle();
		manager.actions.move({ to: { x: 50, y: 95 } });
		await settle();
		assert scroller.autoScrolling;
		await wait(30);
		manager.registry.plugins.get(autoScroller)!.destroy();
		frames.step(1);
		const first = element.offset.y;
		assert first == 68.75, `${first}`;
		await wait(30);
		frames.step(2);
		assert element.offset.y == first, `${element.offset.y}`;
	} finally {
		manager.destroy();
		setFrameDriver(null);
	}
}
