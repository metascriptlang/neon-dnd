// dnd-kit packages/dom/src/core/plugins/feedback/{Feedback,dropAnimation,observers,types}.ts @5fb553a.
// Where dnd-kit writes styles onto the dragged element, this plugin publishes the source's translate
// and the drag's shape; the source View takes `feedbackStyle`, a DragOverlay draws over the shape.
import { cancelFrame, requestFrame, setFrameDriver, useManualFrames } from "../../../neon/src/animation/frame";
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
import { Style } from "../../../neon/src/render/style";
import { Easing, EasingFunction } from "pulse/src/easing";
import { ViewDraggable } from "./draggable";
import { ViewDroppable } from "./droppable";
import { DragElement, LAYOUT } from "./element";
import { MeasuredHost } from "./measuredHost";
import { Draggable, DraggableStatus } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { Point } from "../geometry/point";
import { CENTERED, Rectangle } from "../geometry/rectangle";
import { Plugin, configure, descriptor } from "../plugins/plugin";
import { CleanupFunction, Reactive, effect, untracked } from "../state/reactive";

export enum FeedbackType {
	Default,
	Move,
	Clone,
	None,
}

export type FeedbackResolver = (source: Draggable, manager: DragDropManager) => FeedbackType;

export struct DropAnimationContext {
	source: Draggable;
	element: DragElement;
	overlay: boolean;
	translate: Point;
	moved: boolean;
}

export type DropAnimationFunction = (context: DropAnimationContext) => Promise<void> | null;

export const DEFAULT_DROP_DURATION: float64 = 250;

// dnd-kit's `DropAnimation | null`: `none()` is its null, `custom` its function form.
export class DropAnimation {
	readonly disabled: boolean;
	readonly duration: float64;
	readonly easing: EasingFunction;
	readonly run: DropAnimationFunction | null;

	constructor(
		duration: float64 = DEFAULT_DROP_DURATION,
		easing: EasingFunction = Easing.ease,
		run: DropAnimationFunction | null = null,
		disabled: boolean = false,
	) {
		this.duration = duration;
		this.easing = easing;
		this.run = run;
		this.disabled = disabled;
	}

	static none(): DropAnimation {
		return new DropAnimation(0, Easing.linear, null, true);
	}

	static custom(run: DropAnimationFunction): DropAnimation {
		return new DropAnimation(0, Easing.linear, run, false);
	}
}

export interface FeedbackInput {
	feedback?: FeedbackType;
	resolve?: FeedbackResolver;
	dropAnimation?: DropAnimation;
}

// The plugin's options, and a draggable's own through `configure(feedback, …)` in its plugins.
// `resolve` is dnd-kit's function form of `feedback`; a null field defers to the next level.
export class FeedbackOptions {
	readonly feedback: FeedbackType | null;
	readonly resolve: FeedbackResolver | null;
	readonly dropAnimation: DropAnimation | null;

	constructor(input: FeedbackInput = {}) {
		this.feedback = input.feedback;
		this.resolve = input.resolve;
		this.dropAnimation = input.dropAnimation;
	}
}

export const DRAGGING_Z_INDEX: float64 = 2147483647;

const ORIGIN: Point = { x: 0, y: 0 };

struct Initial {
	rectangle: Rectangle;
	origin: Point;
}

function optionsOf(value: unknown): FeedbackOptions | null {
	return value === null ? null : value as FeedbackOptions;
}

export class Feedback extends Plugin {
	private overlayCell: Reactive<boolean> = new Reactive<boolean>(false);
	private translateCell: Reactive<Point | null> = new Reactive<Point | null>(null);
	private initial: Initial | null = null;
	private moved: Point | null = null;
	dropAnimation: DropAnimation | null = null;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.registerEffect((): CleanupFunction | null => this.render());
	}

	// Set while a DragOverlay draws the drag; the source View then stays in place.
	get overlay(): boolean {
		return this.overlayCell.value;
	}

	set overlay(value: boolean) {
		this.overlayCell.value = value;
	}

	// The offset from the source View's place in its layout to where the drag draws it, null while
	// it is drawn in place.
	get translate(): Point | null {
		return this.translateCell.value;
	}

	typeFor(source: Draggable): FeedbackType {
		const own = optionsOf(source.pluginConfig(feedback));
		const shared = optionsOf(this.options);
		const resolve = own?.resolve ?? shared?.resolve ?? null;
		if (resolve !== null) { return resolve!(source, this.manager); }
		return own?.feedback ?? shared?.feedback ?? FeedbackType.Default;
	}

	private dropAnimationFor(source: Draggable): DropAnimation {
		const own = optionsOf(source.pluginConfig(feedback));
		return own?.dropAnimation ?? this.dropAnimation ?? optionsOf(this.options)?.dropAnimation ??
			new DropAnimation();
	}

	private render(): CleanupFunction | null {
		const manager = this.manager;
		const operation = manager.dragOperation;
		const status = operation.status;
		if (status.idle) {
			this.initial = null;
			this.moved = null;
			return null;
		}
		const source = operation.source;
		if (source === null || !(source! instanceof ViewDraggable)) { return null; }
		const draggable = source!;
		const element = (draggable as ViewDraggable).element;
		const type = this.typeFor(draggable);
		if (element === null || type == FeedbackType.None || !status.initialized || status.initializing) {
			return null;
		}
		const overlay = this.overlay;
		const carries = !overlay && type != FeedbackType.Clone;
		// Hosts measure a View with its transform; the source's place in its layout is without it.
		const measureSlot = (): Rectangle | null => {
			const shown = element!.rectangle();
			if (shown === null) { return null; }
			const applied = this.translateCell.peek();
			return applied === null ? shown! : shown!.translated(-applied!.x, -applied!.y);
		};
		const measured = untracked<Rectangle | null>(measureSlot);
		if (measured === null) { return null; }
		const base = measured!;
		if (this.initial === null) {
			const pointer = untracked<Point>((): Point => operation.position.current);
			this.initial = {
				rectangle: base,
				origin: { x: (pointer.x - base.left) / base.width, y: (pointer.y - base.top) / base.height },
			};
		}
		const initial = this.initial!;
		const origin = initial.origin;
		const delta: Point = {
			x: initial.rectangle.left - base.left + (initial.rectangle.width - base.width) * origin.x,
			y: initial.rectangle.top - base.top + (initial.rectangle.height - base.height) * origin.y,
		};
		let placed: Rectangle = base.translated(delta.x, delta.y);
		let slot: Rectangle = base;
		const show = (shape: Rectangle): void => {
			operation.shape = shape;
			if (carries) { this.translateCell.value = { x: shape.left - slot.left, y: shape.top - slot.top }; }
		};
		untracked<boolean>((): boolean => {
			const transform = operation.transform;
			show(placed.translated(transform.x, transform.y));
			return true;
		});
		let disposed = false;
		let frame: int32 = -1;
		if (untracked<DraggableStatus>((): DraggableStatus => draggable.status) == DraggableStatus.Idle) {
			// A quick release can start or finish dropping before the first frame.
			requestFrame((time: number): void => {
				if (!disposed && status.dragging) { draggable.status = DraggableStatus.Dragging; }
			});
		}
		let dropping = false;
		const stopLayout = overlay ? null : element!.listen(LAYOUT, (event: NeonEvent): void => {
			if (disposed || dropping) { return; }
			const next = measureSlot();
			if (next === null) { return; }
			slot = next!;
			if (slot.width != placed.width || slot.height != placed.height) {
				placed = {
					left: base.left + delta.x + (base.width - slot.width) * origin.x,
					top: base.top + delta.y + (base.height - slot.height) * origin.y,
					width: slot.width,
					height: slot.height,
				};
			}
			const moved = this.moved ?? ORIGIN;
			show(placed.translated(moved.x, moved.y));
		});
		const cleanup = (): void => {
			if (disposed) { return; }
			disposed = true;
			if (frame >= 0) { cancelFrame(frame); }
			if (stopLayout !== null) { stopLayout!(); }
			if (carries) { this.translateCell.value = null; }
			draggable.status = DraggableStatus.Idle;
		};
		const animate = (
			from: Point,
			to: Point,
			size: Rectangle,
			target: Rectangle,
			animation: DropAnimation,
			duration: float64,
		): Promise<void> => new Promise<void>((resolve, reject) => {
			const apply = (progress: float64): void => {
				const k = animation.easing(progress);
				const moved: Point = { x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k };
				const width = Math.round(size.width) == Math.round(target.width)
					? size.width : size.width + (target.width - size.width) * k;
				const height = Math.round(size.height) == Math.round(target.height)
					? size.height : size.height + (target.height - size.height) * k;
				show({ left: placed.left + moved.x, top: placed.top + moved.y, width, height });
			};
			if (duration <= 0) {
				apply(1);
				resolve();
				return;
			}
			let start = -1.0;
			let step: (time: number) => void = (time: number): void => {};
			step = (time: number): void => {
				frame = -1;
				if (disposed) {
					resolve();
					return;
				}
				if (start < 0) { start = time; }
				const progress = Math.min(1, (time - start) / duration);
				apply(progress);
				if (progress < 1) {
					frame = requestFrame(step);
				} else {
					resolve();
				}
			};
			frame = requestFrame(step);
		});
		const drop = async (): Promise<void> => {
			draggable.status = DraggableStatus.Dropping;
			const animation = this.dropAnimationFor(draggable);
			const moved = this.moved !== null;
			const translate: Point | null = this.moved ?? (overlay ? ORIGIN : null);
			if (translate === null || animation.disabled) {
				cleanup();
				return;
			}
			const from = translate!;
			try {
				await manager.renderer();
				if (!disposed) {
					const run = animation.run;
					if (run !== null) {
						const work = run!({ source: draggable, element: element!, overlay, translate: from, moved });
						if (work !== null) { await work!; }
					} else if (element!.view !== null) {
						const target = measureSlot();
						if (target !== null) {
							const current = placed.translated(from.x, from.y);
							const delta = Rectangle.alignedDelta(current, target!, draggable.alignment ?? CENTERED);
							const to: Point = { x: from.x - delta.x, y: from.y - delta.y };
							const duration = moved || overlay ? animation.duration : 0;
							await animate(from, to, current, target!, animation, duration);
						}
					}
				}
			} catch (error) {
				// A canceled animation or a failed render must still release the source.
			}
			cleanup();
		};
		const stopEffects = effect((): CleanupFunction | null => {
			const transform = operation.transform;
			if (operation.status.dropped) {
				if (!dropping) {
					dropping = true;
					untracked<boolean>((): boolean => {
						drop();
						return true;
					});
				}
				return null;
			}
			if (transform.x == 0 && transform.y == 0 && this.moved === null) { return null; }
			if (operation.status.dragging) {
				this.moved = transform;
				untracked<boolean>((): boolean => {
					show(placed.translated(transform.x, transform.y));
					return true;
				});
			}
			return null;
		});
		return () => {
			stopEffects();
			cleanup();
		};
	}
}

export function feedback(manager: DragDropManager, options: unknown): Plugin {
	return new Feedback(manager, options);
}

export function feedbackPlugin(manager: DragDropManager): Feedback {
	const plugin = manager.registry.plugins.get(feedback);
	if (plugin === null) { throw new Error("feedbackStyle needs the feedback plugin in the manager's plugins"); }
	return plugin! as Feedback;
}

// dnd-kit's `[data-dnd-dragging]` rules as a Style for the source View: drawn at the drag's
// translate and over its siblings while it is the source.
export function feedbackStyle(manager: DragDropManager, draggable: Draggable): Style {
	const translate = feedbackPlugin(manager).translate;
	if (translate === null || !draggable.isDragSource) { return {}; }
	return { transform: `translate(${translate!.x}px, ${translate!.y}px)`, zIndex: DRAGGING_Z_INDEX };
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function layout(width: float64, height: float64): NeonEvent {
	const event = neonEvent(LAYOUT);
	event.width = width;
	event.height = height;
	return event;
}

// The mock host measures without transforms; a real one measures the View where it is drawn.
function drawn(measured: MeasuredHost, manager: DragDropManager, element: DragElement, x: float64, y: float64): void {
	const translate = feedbackPlugin(manager).translate ?? ORIGIN;
	measured.move(element, x + translate.x, y + translate.y);
}

test "the drag's shape starts on the source and follows the pointer into a droppable" {
	useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const source = new ViewDraggable({ id: "tab", register: false }, manager, measured.element(0, 0, 40, 20));
	source.register();
	new ViewDroppable({ id: "left", register: false }, manager, measured.element(0, 0, 100, 100)).register();
	new ViewDroppable({ id: "right", register: false }, manager, measured.element(100, 0, 100, 100)).register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	const operation = manager.dragOperation;
	assert operation.shape!.current.sameAs({ left: 0, top: 0, width: 40, height: 20 });
	assert operation.target!.id == "left";
	manager.actions.move({ to: { x: 150, y: 30 } });
	await settle();
	assert operation.shape!.current.sameAs({ left: 140, top: 20, width: 40, height: 20 });
	assert operation.target!.id == "right";
	manager.destroy();
	setFrameDriver(null);
}

test "the source is dragging from the frame after the drag starts until the drop" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const source = new ViewDraggable({ id: "tab", register: false }, manager, measured.element(0, 0, 40, 20));
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	assert manager.dragOperation.status.dragging && !source.isDragging;
	frames.step(1);
	assert source.isDragging;
	manager.actions.stop({});
	await settle();
	assert !source.isDragging && source.status == DraggableStatus.Idle;
	assert manager.dragOperation.status.idle;
	manager.destroy();
	setFrameDriver(null);
}

test "the source View follows the drag and animates into its place after the drop" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const element = measured.element(0, 0, 40, 20);
	const source = new ViewDraggable({ id: "tab", register: false }, manager, element);
	source.register();
	const other = new ViewDraggable({ id: "other", register: false }, manager, measured.element(0, 40, 40, 20));
	other.register();
	assert feedbackStyle(manager, source).transform === null;
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	manager.actions.move({ to: { x: 110, y: 10 } });
	await settle();
	assert feedbackStyle(manager, source).transform == "translate(100px, 0px)";
	assert feedbackStyle(manager, source).zIndex == DRAGGING_Z_INDEX;
	assert feedbackStyle(manager, other).transform === null;
	drawn(measured, manager, element, 0, 0);
	manager.actions.stop({});
	await settle();
	assert source.status == DraggableStatus.Dropping && source.isDropping;
	assert !manager.dragOperation.status.idle;
	frames.step(4);
	const halfway = feedbackPlugin(manager).translate!;
	assert halfway.x > 0 && halfway.x < 100;
	frames.step(20);
	await settle();
	assert source.status == DraggableStatus.Idle;
	assert manager.dragOperation.status.idle;
	assert feedbackStyle(manager, source).transform === null;
	manager.destroy();
	setFrameDriver(null);
}

test "a source whose place moves stays under the pointer and drops into its new place" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const element = measured.element(0, 0, 40, 20);
	const source = new ViewDraggable({ id: "tab", register: false }, manager, element);
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	manager.actions.move({ to: { x: 70, y: 10 } });
	await settle();
	drawn(measured, manager, element, 40, 0);
	element.handlers.onLayout(layout(40, 20));
	assert feedbackPlugin(manager).translate!.x == 20;
	assert manager.dragOperation.shape!.current.left == 60;
	drawn(measured, manager, element, 40, 0);
	manager.actions.stop({});
	await settle();
	frames.step(30);
	await settle();
	assert manager.dragOperation.status.idle && feedbackPlugin(manager).translate === null;
	const plugin = feedbackPlugin(manager);
	plugin.dropAnimation = DropAnimation.none();
	measured.move(element, 0, 0);
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	manager.actions.move({ to: { x: 70, y: 10 } });
	await settle();
	manager.actions.stop({});
	await settle();
	assert source.status == DraggableStatus.Idle && manager.dragOperation.status.idle;
	manager.destroy();
	setFrameDriver(null);
}

test "with an overlay the source stays in place and the shape animates to it after the drop" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	feedbackPlugin(manager).overlay = true;
	const element = measured.element(0, 0, 40, 20);
	const source = new ViewDraggable({ id: "tab", register: false }, manager, element);
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	manager.actions.move({ to: { x: 210, y: 10 } });
	await settle();
	assert feedbackPlugin(manager).translate === null;
	measured.move(element, 100, 0);
	manager.actions.stop({});
	await settle();
	const lefts: float64[] = [];
	const stopRecording = effect((): CleanupFunction | null => {
		const shape = manager.dragOperation.shape;
		if (shape !== null) { lefts.push(shape!.current.left); }
		return null;
	});
	frames.step(20);
	stopRecording();
	assert lefts.length > 2 && lefts[2] < 200 && lefts[2] > 100;
	assert lefts[lefts.length - 1] == 100;
	await settle();
	assert manager.dragOperation.status.idle;
	manager.destroy();
	setFrameDriver(null);
}

test "a custom drop animation runs with the drop's translate" {
	useManualFrames();
	const measured = new MeasuredHost();
	let seen: Point | null = null;
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(feedback, new FeedbackOptions({
			dropAnimation: DropAnimation.custom((context: DropAnimationContext): Promise<void> | null => {
				seen = context.translate;
				return null;
			}),
		}))],
	});
	const source = new ViewDraggable({ id: "tab", register: false }, manager, measured.element(0, 0, 40, 20));
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	manager.actions.move({ to: { x: 40, y: 30 } });
	await settle();
	manager.actions.stop({});
	await settle();
	assert seen!.x == 30 && seen!.y == 20;
	assert manager.dragOperation.status.idle;
	manager.destroy();
	setFrameDriver(null);
}

test "the options pick a source's feedback, and None leaves the drag without a shape" {
	useManualFrames();
	const measured = new MeasuredHost();
	const pick = (source: Draggable, manager: DragDropManager): FeedbackType =>
		source.id == "none" ? FeedbackType.None : FeedbackType.Clone;
	const manager = new DragDropManager({
		plugins: [configure<Plugin>(feedback, new FeedbackOptions({ resolve: pick }))],
	});
	const none = new ViewDraggable({ id: "none", register: false }, manager, measured.element(0, 0, 40, 20));
	none.register();
	const clone = new ViewDraggable({ id: "clone", register: false }, manager, measured.element(0, 40, 40, 20));
	clone.register();
	const plugin = feedbackPlugin(manager);
	assert plugin.typeFor(none) == FeedbackType.None && plugin.typeFor(clone) == FeedbackType.Clone;
	manager.actions.start({ source: "none", coordinates: { x: 10, y: 10 } });
	await settle();
	assert manager.dragOperation.shape === null;
	manager.actions.stop({});
	await settle();
	manager.actions.start({ source: "clone", coordinates: { x: 10, y: 50 } });
	await settle();
	manager.actions.move({ to: { x: 60, y: 50 } });
	await settle();
	assert manager.dragOperation.shape!.current.left == 50;
	assert plugin.translate === null;
	manager.actions.stop({ canceled: true });
	await settle();
	const own = new ViewDraggable(
		{
			id: "own",
			register: false,
			plugins: [configure<Plugin>(feedback, new FeedbackOptions({ feedback: FeedbackType.Move }))],
		},
		manager,
		measured.element(0, 80, 40, 20),
	);
	own.register();
	assert plugin.typeFor(own) == FeedbackType.Move;
	manager.destroy();
	setFrameDriver(null);
}

test "a source laid out at a new size keeps the pointer at the same place on the shape" {
	useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const element = measured.element(0, 0, 40, 20);
	const source = new ViewDraggable({ id: "tab", register: false }, manager, element);
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 30, y: 10 } });
	await settle();
	measured.place(element.view!.node, 0, 0, 80, 20);
	element.handlers.onLayout(layout(80, 20));
	const shape = manager.dragOperation.shape!.current;
	assert shape.width == 80 && shape.left == -30;
	manager.destroy();
	setFrameDriver(null);
}
