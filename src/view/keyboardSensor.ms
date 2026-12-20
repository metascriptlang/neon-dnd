// dnd-kit packages/dom/src/core/sensors/keyboard/KeyboardSensor.ts @5fb553a, over the key and focus
// events of a draggable's DragElement (src/view/element.ms): keys reach the View that has focus and
// its ancestors, so a drag started from the focused source hears its keys there, where dnd-kit
// listens on the document.
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
import { ViewDraggable } from "./draggable";
import { DragElement } from "./element";
import { BLUR, FOCUS, KEY_DOWN, KeyboardInput, isKeyboardKey } from "./keys";
import { MeasuredHost } from "./measuredHost";
import { Direction } from "../collision/types";
import { Draggable } from "../entities/draggable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { DragEndEvent, DragMoveEvent } from "../manager/events";
import { configure, PluginDescriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";
import { CleanupFunction, effect } from "../state/reactive";

export struct KeyboardCodes {
	start: string[];
	cancel: string[];
	end: string[];
	up: string[];
	down: string[];
	left: string[];
	right: string[];
}

export function defaultKeyboardCodes(): KeyboardCodes {
	return {
		start: ["Space", "Enter"],
		cancel: ["Escape"],
		end: ["Space", "Enter", "Tab"],
		up: ["ArrowUp"],
		down: ["ArrowDown"],
		left: ["ArrowLeft"],
		right: ["ArrowRight"],
	};
}

export const DEFAULT_KEYBOARD_OFFSET: Point = { x: 10, y: 10 };

export type KeyboardPreventActivation = (event: NeonEvent, source: ViewDraggable) => boolean;

export class KeyboardSensorOptions {
	offset: Point | null;
	keyboardCodes: KeyboardCodes | null;
	preventActivation: KeyboardPreventActivation | null;

	constructor(
		offset: Point | null = null,
		keyboardCodes: KeyboardCodes | null = null,
		preventActivation: KeyboardPreventActivation | null = null,
	) {
		this.offset = offset;
		this.keyboardCodes = keyboardCodes;
		this.preventActivation = preventActivation;
	}
}

class Focus {
	on: boolean = false;
}

export class KeyboardSensor extends Sensor {
	private unbindKeyDown: CleanupFunction | null = null;
	private dragCleanups: CleanupFunction[] = [];

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	private settings(options: unknown): KeyboardSensorOptions | null {
		const chosen = options ?? this.options;
		return chosen === null ? null : chosen as KeyboardSensorOptions;
	}

	private codes(options: KeyboardSensorOptions | null): KeyboardCodes {
		const codes = options === null ? null : options!.keyboardCodes;
		return codes ?? defaultKeyboardCodes();
	}

	bind(source: Draggable, options: unknown): CleanupFunction {
		if (!(source instanceof ViewDraggable)) {
			throw new Error("KeyboardSensor binds a ViewDraggable, the draggable a View spreads");
		}
		const draggable = source as ViewDraggable;
		const settings = this.settings(options);
		return effect((): CleanupFunction | null => {
			const target: DragElement | null = draggable.handle ?? draggable.element;
			if (target === null) { return null; }
			const focus = new Focus();
			const unbinds = [
				target!.listen(FOCUS, (event: NeonEvent): void => { focus.on = true; }),
				target!.listen(BLUR, (event: NeonEvent): void => { focus.on = false; }),
				target!.listen(KEY_DOWN, (event: NeonEvent): void => {
					this.handleSourceKeyDown(event, draggable, target!, focus, settings);
				}),
			];
			return () => {
				for (const unbind of unbinds) { unbind(); }
			};
		});
	}

	private handleSourceKeyDown(
		event: NeonEvent,
		source: ViewDraggable,
		target: DragElement,
		focus: Focus,
		options: KeyboardSensorOptions | null,
	): void {
		if (this.disabled || source.disabled) { return; }
		if (!isKeyboardKey(event, this.codes(options).start)) { return; }
		if (!this.manager.dragOperation.status.idle) { return; }
		const prevent = options === null ? null : options!.preventActivation;
		// Keys bubble from the focused View: the source's own key is the one
		// that arrives while it has focus.
		const prevented = prevent === null ? !focus.on : prevent!(event, source);
		if (prevented) { return; }
		this.handleStart(event, source, target, options);
	}

	private handleStart(
		event: NeonEvent,
		source: ViewDraggable,
		target: DragElement,
		options: KeyboardSensorOptions | null,
	): void {
		const element = source.element;
		if (element === null) {
			throw new Error("Source draggable does not have an associated element");
		}
		const shape = element!.rectangle();
		if (shape === null) {
			throw new Error("KeyboardSensor starts a drag from a mounted View, and the source's View is not mounted");
		}
		event.stopPropagation();
		const center = shape!.center();
		const controller = this.manager.actions.start({
			event: new KeyboardInput(event),
			coordinates: { x: center.x, y: center.y },
			source: source.id,
		});
		// A synchronous rollback may already have started a replacement drag.
		if (controller.signal.aborted) { return; }
		this.unbindKeyDown = target.listen(KEY_DOWN, (key: NeonEvent): void => {
			this.handleKeyDown(key, options);
		});
		const signal = controller.signal;
		const aborted = (): void => { this.cleanup(); };
		signal.addEventListener("abort", aborted);
		this.dragCleanups.push(() => { signal.removeEventListener("abort", aborted); });
	}

	private handleKeyDown(event: NeonEvent, options: KeyboardSensorOptions | null): void {
		const codes = this.codes(options);
		if (isKeyboardKey(event, codes.end) || isKeyboardKey(event, codes.cancel)) {
			this.handleEnd(event, isKeyboardKey(event, codes.cancel));
			return;
		}
		if (isKeyboardKey(event, codes.up)) {
			this.handleMove(Direction.Up, event);
		} else if (isKeyboardKey(event, codes.down)) {
			this.handleMove(Direction.Down, event);
		}
		if (isKeyboardKey(event, codes.left)) {
			this.handleMove(Direction.Left, event);
		} else if (isKeyboardKey(event, codes.right)) {
			this.handleMove(Direction.Right, event);
		}
	}

	// Stops hearing keys before stop() can dispatch more events.
	private handleEnd(event: NeonEvent, canceled: boolean): void {
		this.releaseInput();
		this.manager.actions.stop({ event: new KeyboardInput(event), canceled });
	}

	private handleMove(direction: Direction, event: NeonEvent): void {
		if (this.manager.dragOperation.shape === null) { return; }
		const factor: float64 = event.shiftKey ? 5 : 1;
		const own = this.options === null ? null : (this.options as KeyboardSensorOptions).offset;
		const offset = own ?? DEFAULT_KEYBOARD_OFFSET;
		const by: Point = match (direction) {
			Direction.Up => ({ x: 0, y: -offset.y * factor }),
			Direction.Down => ({ x: 0, y: offset.y * factor }),
			Direction.Left => ({ x: -offset.x * factor, y: 0 }),
			Direction.Right => ({ x: offset.x * factor, y: 0 }),
		};
		if (by.x != 0 || by.y != 0) {
			this.manager.actions.move({ event: new KeyboardInput(event), by });
		}
	}

	private releaseInput(): void {
		const unbind = this.unbindKeyDown;
		this.unbindKeyDown = null;
		if (unbind !== null) { unbind!(); }
	}

	private cleanup(): void {
		this.releaseInput();
		const cleanups = this.dragCleanups;
		this.dragCleanups = [];
		for (const cleanup of cleanups) { cleanup(); }
	}

	destroy(): void {
		this.cleanup();
		super.destroy();
	}
}

export function keyboardSensor(manager: DragDropManager, options: unknown): Sensor {
	return new KeyboardSensor(manager, options);
}

export function configureKeyboardSensor(options: KeyboardSensorOptions): PluginDescriptor<Sensor> {
	return configure<Sensor>(keyboardSensor, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function key(name: string, shift: boolean = false): NeonEvent {
	const event = neonEvent(KEY_DOWN);
	event.key = name;
	event.shiftKey = shift;
	return event;
}

class Setup {
	readonly measured: MeasuredHost = new MeasuredHost();
	readonly manager: DragDropManager;
	readonly element: DragElement;
	readonly draggable: ViewDraggable;
	readonly unbind: CleanupFunction;
	readonly moves: Point[] = [];
	readonly ends: boolean[] = [];

	constructor(options: KeyboardSensorOptions | null = null) {
		this.manager = new DragDropManager();
		this.element = this.measured.element(100, 200, 40, 20);
		this.draggable = new ViewDraggable({ id: "draggable", register: false }, this.manager, this.element);
		this.draggable.register();
		const sensor = new KeyboardSensor(this.manager, options);
		this.unbind = sensor.bind(this.draggable, null);
		this.manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			this.moves.push(event.by!);
			return null;
		});
		this.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			this.ends.push(event.canceled);
		});
	}

	focus(): void { this.element.dispatch(FOCUS, neonEvent(FOCUS)); }
	press(name: string, shift: boolean = false): void { this.element.dispatch(KEY_DOWN, key(name, shift)); }

	async started(): Promise<boolean> {
		this.focus();
		this.press("Enter");
		await settle();
		const shape: Rectangle = { left: 100, top: 200, width: 40, height: 20 };
		this.manager.dragOperation.shape = shape;
		return this.manager.dragOperation.status.dragging;
	}

	done(): void {
		this.unbind();
		this.manager.destroy();
	}
}

test "a start key on the focused source starts a drag at the element's centre" {
	const s = new Setup();
	assert await s.started();
	const operation = s.manager.dragOperation;
	assert operation.position.initial.equals({ x: 120, y: 210 });
	assert operation.activatorEvent instanceof KeyboardInput;
	s.done();
}

test "a start key that bubbles from a focused descendant starts no drag" {
	const s = new Setup();
	s.press("Enter");
	s.press(" ");
	await settle();
	assert s.manager.dragOperation.status.idle;
	s.focus();
	s.element.dispatch(BLUR, neonEvent(BLUR));
	s.press("Enter");
	await settle();
	assert s.manager.dragOperation.status.idle;
	s.done();
}

test "arrows move by the offset, five times with Shift, then Enter drops" {
	const s = new Setup();
	assert await s.started();
	s.press("ArrowRight");
	await settle();
	s.press("ArrowUp", true);
	await settle();
	s.press("a");
	await settle();
	assert s.moves.length == 2;
	assert s.moves[0].equals({ x: 10, y: 0 }) && s.moves[1].equals({ x: 0, y: -50 });
	assert s.manager.dragOperation.position.current.equals({ x: 130, y: 160 });
	s.press("Enter");
	await settle();
	assert s.ends.length == 1 && !s.ends[0];
	s.done();
}

test "a configured offset and codes replace the defaults" {
	const codes: KeyboardCodes = { ...defaultKeyboardCodes(), start: ["g"], down: ["j"] };
	const s = new Setup(new KeyboardSensorOptions({ x: 1, y: 3 }, codes));
	s.focus();
	s.press("Enter");
	await settle();
	assert s.manager.dragOperation.status.idle;
	s.press("G");
	await settle();
	assert s.manager.dragOperation.status.dragging;
	const shape: Rectangle = { left: 0, top: 0, width: 1, height: 1 };
	s.manager.dragOperation.shape = shape;
	s.press("j");
	await settle();
	assert s.moves.length == 1 && s.moves[0].equals({ x: 0, y: 3 });
	s.done();
}

test "a move without a drag shape does nothing" {
	const s = new Setup();
	s.focus();
	s.press("Enter");
	await settle();
	s.press("ArrowDown");
	await settle();
	assert s.moves.length == 0;
	s.done();
}

// dnd-kit dom/tests/keyboard-sensor.test.ts "KeyboardSensor cleanup".
test "cleans up after Escape: later keys reach no drag" {
	const s = new Setup();
	assert await s.started();
	s.press("Escape");
	await settle();
	assert s.ends.length == 1 && s.ends[0];
	assert s.manager.dragOperation.status.idle;
	s.press("Tab");
	s.press("ArrowDown");
	await settle();
	assert s.ends.length == 1 && s.moves.length == 0;
	s.done();
}

test "cleans up after manager.actions.stop()" {
	const s = new Setup();
	assert await s.started();
	s.manager.actions.stop({});
	await settle();
	assert s.ends.length == 1 && s.manager.dragOperation.status.idle;
	s.press("Escape");
	await settle();
	assert s.ends.length == 1;
	assert await s.started();
	s.press("Tab");
	await settle();
	assert s.ends.length == 2 && !s.ends[1];
	s.done();
}

test "a disabled source starts no drag" {
	const s = new Setup();
	s.draggable.disabled = true;
	s.focus();
	s.press("Enter");
	await settle();
	assert s.manager.dragOperation.status.idle;
	s.done();
}
