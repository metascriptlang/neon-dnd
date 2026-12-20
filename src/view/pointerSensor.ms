// dnd-kit packages/dom/src/core/sensors/pointer/PointerSensor.ts @5fb553a, over the touch stream of
// a draggable's DragElement (src/view/element.ms): it follows the press that started on the element
// past the element's edge, as dnd-kit's document listeners follow one pointer id.
import { NeonEvent, neonEvent, stopPropagation } from "../../../neon/src/render/event";
import { ManualFrames, setFrameDriver, useManualFrames } from "../../../neon/src/animation/frame";
import { DelayConstraint, DistanceConstraint } from "./pointerConstraints";
import { DragElement, POINTER_CANCEL, POINTER_DOWN, POINTER_MOVE, POINTER_UP, PointerInput } from "./element";
import { ViewDraggable } from "./draggable";
import { KEY_DOWN, KeyboardInput } from "./keys";
import { scheduler } from "./scheduler";
import { Draggable } from "../entities/draggable";
import { Distance } from "../geometry/distance";
import { Point } from "../geometry/point";
import { DragDropManager } from "../manager/manager";
import { DragEndEvent, DragMoveEvent, DragStartEvent } from "../manager/events";
import { configure, PluginDescriptor } from "../plugins/plugin";
import { ActivationConstraint, ActivationController } from "../sensors/activation";
import { Sensor } from "../sensors/sensor";
import { CleanupFunction, effect } from "../state/reactive";

export type ActivationConstraints = (event: NeonEvent, source: ViewDraggable) => ActivationConstraint[] | null;
export type ActivatorElements = (source: ViewDraggable) => (DragElement | null)[];

export class PointerSensorOptions {
	activationConstraints: ActivationConstraints | null;
	preventActivation: ((event: NeonEvent, source: ViewDraggable) => boolean) | null;
	activatorElements: ActivatorElements | null;

	constructor(
		activationConstraints: ActivationConstraints | null = null,
		preventActivation: ((event: NeonEvent, source: ViewDraggable) => boolean) | null = null,
		activatorElements: ActivatorElements | null = null,
	) {
		this.activationConstraints = activationConstraints;
		this.preventActivation = preventActivation;
		this.activatorElements = activatorElements;
	}
}

// A press on a handle starts at once; anywhere else it waits for a hold or a
// move, so a press and a scroll still reach the element.
export function defaultActivationConstraints(event: NeonEvent, source: ViewDraggable): ActivationConstraint[] | null {
	if (source.handle !== null) { return null; }
	return [
		new DelayConstraint({ value: 200, tolerance: Distance.radius(10) }),
		new DistanceConstraint({ value: 5 }),
	];
}

// The innermost sensor takes a press; the elements around it hear the same
// event bubble and leave it.
let capturedDown: NeonEvent | null = null;

class Latest {
	event: NeonEvent | null = null;
	coordinates: Point | null = null;
}

export class PointerSensor extends Sensor {
	private pending: CleanupFunction[] = [];
	private drag: AbortController | null = null;
	private initialCoordinates: Point | null = null;
	private controller: ActivationController | null = null;
	private latest: Latest = new Latest();
	private readonly handleMove: () => void;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.handleMove = () => {
			const latest = this.latest;
			const event = latest.event;
			const to = latest.coordinates;
			if (event === null || to === null || !this.manager.dragOperation.status.dragging) { return; }
			latest.event = null;
			this.manager.actions.move({ event: new PointerInput(event!), to: to! });
		};
	}

	private settings(options: unknown): PointerSensorOptions | null {
		const chosen = options ?? this.options;
		return chosen === null ? null : chosen as PointerSensorOptions;
	}

	bind(source: Draggable, options: unknown): CleanupFunction {
		if (!(source instanceof ViewDraggable)) {
			throw new Error("PointerSensor binds a ViewDraggable, the draggable a View spreads");
		}
		const draggable = source as ViewDraggable;
		const settings = this.settings(options);
		return effect((): CleanupFunction | null => {
			const activators = settings === null ? null : settings!.activatorElements;
			const targets: (DragElement | null)[] = activators === null
				? [draggable.handle ?? draggable.element]
				: activators!(draggable);
			const unbinds: CleanupFunction[] = [];
			for (const target of targets) {
				if (target === null) { continue; }
				unbinds.push(target!.listen(POINTER_DOWN, (event: NeonEvent): void => {
					this.handlePointerDown(event, draggable, target!, settings);
				}));
			}
			return () => {
				for (const unbind of unbinds) { unbind(); }
			};
		});
	}

	private handlePointerDown(
		event: NeonEvent,
		source: ViewDraggable,
		target: DragElement,
		options: PointerSensorOptions | null,
	): void {
		if (
			this.disabled ||
			this.controller !== null ||
			event.button > 1 ||
			source.disabled ||
			capturedDown === event ||
			!this.manager.dragOperation.status.idle
		) {
			return;
		}
		const prevent = options === null ? null : options!.preventActivation;
		if (prevent !== null && prevent!(event, source)) { return; }
		this.initialCoordinates = { x: event.x, y: event.y };
		const choose = options === null ? null : options!.activationConstraints;
		const constraints = (choose ?? defaultActivationConstraints)(event, source);
		capturedDown = event;
		const controller = new ActivationController(constraints, (input: unknown): void => {
			this.handleStart(source, target, (input as PointerInput).event);
		});
		controller.signal.addEventListener("abort", () => {
			if (this.controller === controller) { this.handleCancel(new PointerInput(event)); }
		});
		this.controller = controller;
		const unbinds = [
			target.listen(POINTER_MOVE, (move: NeonEvent): void => {
				if (this.controller === controller) { this.handlePointerMove(move); }
			}),
			target.listen(POINTER_UP, (up: NeonEvent): void => {
				if (this.controller === controller) { this.handlePointerUp(up); }
			}),
			target.listen(POINTER_CANCEL, (cancel: NeonEvent): void => {
				if (this.controller === controller) { this.handleCancel(new PointerInput(cancel)); }
			}),
		];
		this.pending.push(() => {
			for (const unbind of unbinds) { unbind(); }
			this.initialCoordinates = null;
		});
		// An immediate activation can synchronously prevent the drag and clean up.
		controller.onEvent(new PointerInput(event));
	}

	private handlePointerMove(event: NeonEvent): void {
		const activation = this.controller;
		if (activation !== null && !activation!.activated) { activation!.onEvent(new PointerInput(event)); }
		const operation = this.manager.dragOperation;
		const drag = this.drag;
		if (activation !== this.controller || drag === null || drag !== operation.controller) { return; }
		const status = operation.status;
		if (status.initializing || status.dragging) {
			event.stopPropagation();
			this.latest.event = event;
			this.latest.coordinates = { x: event.x, y: event.y };
			if (status.dragging) { scheduler.schedule(this.handleMove); }
		}
	}

	private handlePointerUp(event: NeonEvent): void {
		const operation = this.manager.dragOperation;
		const actions = this.manager.actions;
		const drag = this.drag;
		if (drag === null || drag !== operation.controller) {
			this.cleanup();
			return;
		}
		event.stopPropagation();
		const canceled = !operation.status.initialized;
		try {
			// A release can arrive before the scheduled frame: the last move is
			// applied once, so the drop drains its handlers and final placement.
			this.handleMove();
		} finally {
			this.cleanup();
			if (drag === operation.controller) {
				actions.stop({ event: new PointerInput(event), canceled });
			}
		}
	}

	private handleStart(source: ViewDraggable, target: DragElement, event: NeonEvent): void {
		const manager = this.manager;
		const initial = this.initialCoordinates;
		const controller = this.controller;
		if (initial === null || !manager.dragOperation.status.idle) {
			this.cleanup();
			return;
		}
		try {
			const drag = manager.actions.start({
				coordinates: initial!,
				event: new PointerInput(event),
				source: source.id,
			});
			// A beforedragstart listener can abort activation before start returns.
			if (controller !== this.controller) {
				drag.abort();
				return;
			}
			if (drag.signal.aborted) {
				this.cleanup();
				return;
			}
			this.drag = drag;
			drag.signal.addEventListener("abort", () => {
				if (this.drag === drag) { this.cleanup(); }
			});
		} catch (error) {
			this.cleanup();
			throw error;
		}
		this.pending.push(target.capture());
		this.pending.push(target.listen(KEY_DOWN, (key: NeonEvent): void => {
			if (key.key == "Escape") { this.handleCancel(new KeyboardInput(key)); }
		}));
		// Moves that arrived while the drag initialized apply once it starts.
		this.pending.push(manager.monitor.onDragStart((started: DragStartEvent, m: DragDropManager): void => {
			if (this.latest.event !== null) { scheduler.schedule(this.handleMove); }
		}));
	}

	private handleCancel(event: unknown): void {
		const drag = this.drag;
		if (drag !== null && drag === this.manager.dragOperation.controller) {
			this.manager.actions.stop({ event, canceled: true });
		}
		this.cleanup();
	}

	private cleanup(): void {
		const controller = this.controller;
		this.controller = null;
		this.drag = null;
		// Releasing constraints must not cancel a drop draining accepted work.
		if (controller !== null) { controller!.abort(); }
		this.latest = new Latest();
		const pending = this.pending;
		this.pending = [];
		for (const cleanup of pending) { cleanup(); }
	}

	destroy(): void {
		const drag = this.drag;
		if (drag !== null) { drag!.abort(); }
		this.cleanup();
		super.destroy();
	}
}

export function pointerSensor(manager: DragDropManager, options: unknown): Sensor {
	return new PointerSensor(manager, options);
}

export function configurePointerSensor(options: PointerSensorOptions): PluginDescriptor<Sensor> {
	return configure<Sensor>(pointerSensor, options);
}

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};

	constructor() {
		let resolve: () => void = () => {};
		this.promise = new Promise<void>((done, fail) => { resolve = () => { done(); }; });
		this.resolve = resolve;
	}
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function pointer(type: string, x: float64, y: float64): NeonEvent {
	const event = neonEvent(type);
	event.x = x;
	event.y = y;
	event.button = 1;
	event.pressed = type != POINTER_UP;
	return event;
}

class Setup {
	readonly frames: ManualFrames = useManualFrames();
	readonly rendering: Deferred = new Deferred();
	readonly manager: DragDropManager;
	readonly element: DragElement = new DragElement();
	readonly draggable: ViewDraggable;
	readonly unbind: CleanupFunction;
	moves: int32 = 0;

	constructor(constraints: ActivationConstraints, activators: ActivatorElements | null = null) {
		const rendering = this.rendering;
		this.manager = new DragDropManager({ renderer: (): Promise<void> => rendering.promise });
		this.draggable = new ViewDraggable({ id: "draggable", register: false }, this.manager, this.element);
		this.draggable.register();
		const sensor = new PointerSensor(this.manager, new PointerSensorOptions(constraints, null, activators));
		this.unbind = sensor.bind(this.draggable, null);
		this.manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
			this.moves += 1;
			return null;
		});
	}

	down(x: float64, y: float64): void { this.element.handlers.onTouchStart(pointer(POINTER_DOWN, x, y)); }
	move(x: float64, y: float64): void { this.element.handlers.onTouchMove(pointer(POINTER_MOVE, x, y)); }
	up(x: float64, y: float64): void { this.element.handlers.onTouchEnd(pointer(POINTER_UP, x, y)); }

	async flush(): Promise<void> {
		await settle();
		this.frames.step(1);
		await settle();
	}

	done(): void {
		this.unbind();
		this.manager.destroy();
		setFrameDriver(null);
	}
}

function immediately(event: NeonEvent, source: ViewDraggable): ActivationConstraint[] | null {
	return [];
}

// dnd-kit dom/tests/pointer-sensor.test.ts.
test "records pointer moves received while the drag operation is initializing" {
	const s = new Setup(immediately);
	s.down(10, 10);
	assert s.manager.dragOperation.status.initializing;
	s.move(30, 40);
	s.rendering.resolve();
	await s.flush();
	const operation = s.manager.dragOperation;
	assert operation.status.dragging && s.moves > 0;
	assert operation.position.current.equals({ x: 30, y: 40 });
	s.done();
}

test "records the pointer move that activates the drag operation" {
	const s = new Setup((event: NeonEvent, source: ViewDraggable): ActivationConstraint[] | null =>
		[new DistanceConstraint({ value: 5 })]);
	s.down(10, 10);
	assert s.manager.dragOperation.status.idle;
	s.move(30, 40);
	assert s.manager.dragOperation.status.initializing;
	s.rendering.resolve();
	await s.flush();
	assert s.moves > 0;
	assert s.manager.dragOperation.position.current.equals({ x: 30, y: 40 });
	s.done();
}

test "a release drops the drag at the last pointer position and frees the element" {
	const s = new Setup(immediately);
	s.down(0, 0);
	s.rendering.resolve();
	await s.flush();
	assert s.element.captured;
	s.move(5, 6);
	const ends: boolean[] = [];
	s.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		ends.push(event.canceled);
		assert event.operation.position.current.equals({ x: 5, y: 6 });
	});
	s.up(5, 6);
	await s.flush();
	assert ends.length == 1 && !ends[0];
	assert s.manager.dragOperation.status.idle && !s.element.captured;
	s.done();
}

test "a cancel from the host ends the drag canceled" {
	const s = new Setup(immediately);
	s.down(0, 0);
	s.rendering.resolve();
	await s.flush();
	const ends: boolean[] = [];
	s.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		ends.push(event.canceled);
	});
	s.element.handlers.onTouchCancel(pointer(POINTER_CANCEL, 0, 0));
	await s.flush();
	assert ends.length == 1 && ends[0];
	assert s.manager.dragOperation.status.idle;
	s.done();
}

test "a press released before it activates starts no drag and leaves no listener" {
	const s = new Setup((event: NeonEvent, source: ViewDraggable): ActivationConstraint[] | null =>
		[new DistanceConstraint({ value: 5 })]);
	s.down(0, 0);
	s.move(2, 0);
	s.up(2, 0);
	s.move(40, 0);
	await s.flush();
	assert s.manager.dragOperation.status.idle && s.moves == 0;
	s.done();
}

test "the innermost element takes a press its ancestors also hear" {
	const outer = new Setup(immediately);
	const inner = new Setup(immediately);
	const down = pointer(POINTER_DOWN, 0, 0);
	inner.element.handlers.onTouchStart(down);
	outer.element.handlers.onTouchStart(down);
	assert inner.manager.dragOperation.status.initializing;
	assert outer.manager.dragOperation.status.idle;
	inner.done();
	outer.done();
}

test "a press with a secondary button starts no drag" {
	const s = new Setup(immediately);
	const down = pointer(POINTER_DOWN, 0, 0);
	down.button = 2;
	s.element.handlers.onTouchStart(down);
	assert s.manager.dragOperation.status.idle;
	s.done();
}

function key(name: string): NeonEvent {
	const event = neonEvent(KEY_DOWN);
	event.key = name;
	return event;
}

test "Escape cancels a pointer drag and frees the element" {
	const s = new Setup(immediately);
	s.down(0, 0);
	s.rendering.resolve();
	await s.flush();
	const ends: boolean[] = [];
	s.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		ends.push(event.canceled);
		assert event.nativeEvent instanceof KeyboardInput;
	});
	s.element.dispatch(KEY_DOWN, key("Enter"));
	assert ends.length == 0;
	s.element.dispatch(KEY_DOWN, key("Escape"));
	await s.flush();
	assert ends.length == 1 && ends[0];
	assert s.manager.dragOperation.status.idle && !s.element.captured;
	s.move(9, 9);
	s.element.dispatch(KEY_DOWN, key("Escape"));
	assert ends.length == 1 && s.moves == 0;
	s.done();
}

test "activator elements take the press in place of the element" {
	const activator = new DragElement();
	const s = new Setup(immediately, (source: ViewDraggable): (DragElement | null)[] => [null, activator]);
	s.down(0, 0);
	assert s.manager.dragOperation.status.idle;
	activator.handlers.onTouchStart(pointer(POINTER_DOWN, 0, 0));
	assert s.manager.dragOperation.status.initializing;
	s.rendering.resolve();
	await s.flush();
	assert activator.captured && !s.element.captured;
	activator.handlers.onTouchEnd(pointer(POINTER_UP, 0, 0));
	await s.flush();
	assert s.manager.dragOperation.status.idle;
	s.done();
}
