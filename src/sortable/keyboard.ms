// dnd-kit packages/dom/src/sortable/plugins/SortableKeyboardPlugin.ts @5fb553a: an arrow key on a
// keyboard drag of a sortable moves it to the nearest sortable that way, instead of by the sensor's
// offset, and lines the drag up on where it lands.
import {
	Sortable,
	SortableDraggable,
	SortableDroppable,
	isSortableSource,
	isSortableTarget,
} from "./sortable";
import { ViewDroppable } from "../view/droppable";
import { KeyboardInput } from "../view/keys";
import { MeasuredHost } from "../view/measuredHost";
import { neonEvent } from "../../../neon/src/render/event";
import { closestCorners } from "../collision/detectors";
import { Collision, Direction } from "../collision/types";
import { Droppable } from "../entities/droppable";
import { Point } from "../geometry/point";
import { CENTERED, Rectangle } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { DragMoveEvent, DragOverEvent } from "../manager/events";
import { Plugin } from "../plugins/plugin";
import { scroller, scrollerOf } from "../plugins/scrolling/scroller";
import { CleanupFunction, batch } from "../state/reactive";
import { DragTask, DragTasks } from "../utilities/dragTasks";

const TOLERANCE = 10;

function directionOf(delta: Point): Direction | null {
	if (delta.x > 0) { return Direction.Right; }
	if (delta.x < 0) { return Direction.Left; }
	if (delta.y > 0) { return Direction.Down; }
	if (delta.y < 0) { return Direction.Up; }
	return null;
}

function lies(direction: Direction, center: Point, shape: Rectangle): boolean {
	const other = shape.center();
	return match (direction) {
		Direction.Down => center.y + TOLERANCE < other.y,
		Direction.Up => center.y - TOLERANCE > other.y,
		Direction.Left => center.x - TOLERANCE > other.x,
		Direction.Right => center.x + TOLERANCE < other.x,
	};
}

function settled(work: Promise<boolean>): Promise<void> {
	return work.then((prevented: boolean): void => {});
}

export class SortableKeyboardPlugin extends Plugin {
	private readonly tasks: DragTasks;
	private readonly unsubscribe: CleanupFunction;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.tasks = new DragTasks(manager, (): boolean => !this.disabled);
		this.registerEffect((): CleanupFunction | null => {
			const operation = manager.dragOperation;
			if (!(operation.activatorEvent instanceof KeyboardInput) || !isSortableSource(operation.source)) {
				return null;
			}
			if (!operation.status.initialized) { return null; }
			const found = manager.registry.plugins.get(scroller);
			if (found === null) { return null; }
			const plugin = found!;
			plugin.disable();
			return () => { plugin.enable(); };
		});
		this.unsubscribe = manager.monitor.onDragMove(
			(event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
				const operation = manager.dragOperation;
				const by = event.by;
				if (operation.controller === null || by === null || !(event.nativeEvent instanceof KeyboardInput)) {
					return null;
				}
				if (!isSortableSource(operation.source)) { return null; }
				const direction = directionOf(by!);
				if (direction === null) { return null; }
				return this.tasks.run((task: DragTask): Promise<void> => this.reorder(task, event, direction!));
			},
		);
	}

	private async reorder(task: DragTask, event: DragMoveEvent, direction: Direction): Promise<void> {
		const manager = this.manager;
		const operation = manager.dragOperation;
		if (!task.current || event.defaultPrevented || operation.shape === null) { return; }
		event.preventDefault();
		const actions = manager.actions;
		const registry = manager.registry;
		const start = operation.source;
		const target = operation.target;
		const shape = operation.shape;
		if (!isSortableSource(start) || shape === null) { return; }
		const source = start! as SortableDraggable;
		const center = shape!.current.center();
		let collisions: Collision[] = [];
		// Neither reactive observers nor the automatic collision pass may see
		// the query's temporary rectangles.
		batch(() => {
			const potentialTargets: Droppable[] = [];
			const restores: (() => void)[] = [];
			try {
				for (const droppable of registry.droppables.value) {
					if (
						droppable.disabled ||
						!droppable.accepts(source) ||
						droppable.id == source.id ||
						(target !== null && droppable.id == target!.id && isSortableTarget(droppable)) ||
						!(droppable instanceof ViewDroppable)
					) {
						continue;
					}
					const element = (droppable as ViewDroppable).element;
					if (element === null) { continue; }
					const measured = element!.rectangle();
					if (measured === null || measured!.width == 0 || measured!.height == 0) { continue; }
					if (lies(direction, center, measured!)) {
						potentialTargets.push(droppable);
						const previous = droppable.shape;
						restores.push(() => { droppable.shape = previous; });
						droppable.shape = measured;
					}
				}
				collisions = manager.collisionObserver.computeCollisions(potentialTargets, closestCorners);
			} finally {
				for (const restore of restores) { restore(); }
			}
		});
		// Keep reordering within the current group when a sibling lies that
		// way; a nested child's nearer corners must not take a reversal across
		// its parent. A higher collision priority still wins.
		let first: Collision | null = collisions.length > 0 ? collisions[0] : null;
		for (const collision of collisions) {
			if (collision.priority != collisions[0].priority) { continue; }
			const peer = registry.droppables.get(collision.id);
			if (peer !== null && isSortableTarget(peer) && (peer! as SortableDroppable).group == source.group) {
				first = collision;
				break;
			}
		}
		if (first === null || !task.current) { return; }
		const id = first!.id;
		const index = source.index;
		const group = source.group;
		if (!(await task.waitFor(settled(actions.setDropTarget(id))))) { return; }
		if (!task.current) { return; }
		const updatedSource = operation.source;
		const updatedTarget = operation.target;
		const updatedDragShape = operation.shape;
		if (!isSortableSource(updatedSource) || updatedSource!.id != source.id || updatedDragShape === null) {
			return;
		}
		if (updatedTarget === null || (updatedTarget!.id != id && updatedTarget!.id != updatedSource!.id)) {
			return;
		}
		if (updatedTarget!.disabled || !updatedTarget!.accepts(updatedSource!)) { return; }
		const sortable: Sortable = (updatedSource! as SortableDraggable).sortable;
		const updated = index != sortable.index || group != sortable.group;
		const landing = updated
			? sortable.element
			: updatedTarget! instanceof ViewDroppable ? (updatedTarget! as ViewDroppable).element : null;
		if (landing === null) { return; }
		const updatedShape = landing!.rectangle();
		if (updatedShape === null) { return; }
		const delta = Rectangle.alignedDelta(
			updatedShape!,
			updatedDragShape!.current,
			updatedSource!.alignment ?? CENTERED,
		);
		if (!task.current) { return; }
		// Finish the accepted move here: a second action would be new input
		// after a stop and dispatch an artificial dragmove.
		const current = operation.position.current;
		operation.position.current = { x: current.x + delta.x, y: current.y + delta.y };
		if (updated) {
			await task.waitFor(settled(actions.setDropTarget(updatedSource!.id)));
		} else {
			await task.waitFor(manager.renderer());
		}
	}

	destroy(): void {
		this.unsubscribe();
		this.tasks.destroy();
		super.destroy();
	}
}

export function sortableKeyboardPlugin(manager: DragDropManager, options: unknown): Plugin {
	return new SortableKeyboardPlugin(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 60; i += 1) { await Promise.resolve(0); }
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

class Setup {
	readonly measured: MeasuredHost = new MeasuredHost();
	readonly manager: DragDropManager;
	readonly plugin: SortableKeyboardPlugin;
	readonly items: Sortable[] = [];
	readonly calls: string[] = [];
	render: Promise<void> | null = null;

	constructor(groups: (string | null)[], priorities: (int32 | null)[] = []) {
		this.manager = new DragDropManager({
			renderer: (): Promise<void> => this.render ?? Promise.resolve(0).then((n: int32): void => {}),
		});
		this.plugin = new SortableKeyboardPlugin(this.manager, null);
		for (let i: int32 = 0; i < groups.length; i += 1) {
			const item = new Sortable(
				{
					id: i.toString(),
					index: i,
					group: groups[i],
					collisionPriority: i < priorities.length ? priorities[i] : null,
				},
				this.manager,
				this.measured.element(0, (i * 60) as float64, 100, 50),
			);
			item.register();
			this.items.push(item);
		}
		this.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			const target = event.operation.target;
			this.calls.push(target === null ? "null" : target!.id);
			return null;
		});
	}

	async start(): Promise<boolean> {
		this.manager.actions.start({
			source: "0",
			coordinates: { x: 50, y: 25 },
			event: new KeyboardInput(neonEvent("keydown")),
		});
		await settle();
		const shape: Rectangle = { left: 0, top: 0, width: 100, height: 50 };
		this.manager.dragOperation.shape = shape;
		await settle();
		this.calls.length = 0;
		return this.manager.dragOperation.status.dragging;
	}

	key(by: Point = { x: 0, y: 10 }): void {
		this.manager.actions.move({ by, event: new KeyboardInput(neonEvent("keydown")) });
	}

	done(): void {
		this.plugin.destroy();
		this.manager.destroy();
	}
}

test "a keyboard drag of a sortable turns the Scroller off until it ends" {
	const s = new Setup([null, null]);
	const plugin = scrollerOf(s.manager);
	assert await s.start();
	assert plugin.disabled;
	s.manager.actions.stop({});
	await settle();
	assert !plugin.disabled;
	s.done();
}

// dnd-kit sortable/plugins/__tests__/sorting-lifecycle.test.ts "keyboard sorting completion".
test "an arrow moves the drag to the next sortable that way and lines it up there" {
	const s = new Setup([null, null, null]);
	assert await s.start();
	s.key();
	await settle();
	assert s.calls.length > 0 && s.calls[0] == "1";
	const position = s.manager.dragOperation.position.current;
	assert position.equals({ x: 50, y: 85 });
	s.done();
}

test "prefers group peers while respecting a sibling" {
	const s = new Setup([null, "nested", null]);
	assert await s.start();
	s.key();
	await settle();
	assert s.calls[0] == "2";
	s.done();
}

test "prefers group peers while respecting no sibling" {
	const s = new Setup([null, "nested", null]);
	s.items[2].disabled = true;
	assert await s.start();
	s.key();
	await settle();
	assert s.calls[0] == "1";
	s.done();
}

test "prefers group peers while respecting a higher priority" {
	const s = new Setup([null, "nested", null], [null, 5, null]);
	assert await s.start();
	s.key();
	await settle();
	assert s.calls[0] == "1";
	s.done();
}

test "restores the droppables' shapes after the query" {
	const s = new Setup([null, null, null]);
	assert await s.start();
	const original = s.items[2].droppable.shape;
	s.key();
	await settle();
	assert s.items[2].droppable.shape === original;
	s.done();
}

test "a move by the pointer or with no sortable that way is left to the sensor" {
	const s = new Setup([null, null]);
	assert await s.start();
	s.manager.actions.move({ by: { x: 0, y: 10 } });
	await settle();
	assert s.calls.length == 0;
	assert s.manager.dragOperation.position.current.equals({ x: 50, y: 35 });
	s.key({ x: 0, y: -10 });
	await settle();
	assert s.calls.length == 0;
	s.done();
}

test "a reorder lines the drag up on the source's new place" {
	const s = new Setup([null, null, null]);
	assert await s.start();
	s.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		const target = event.operation.target;
		if (target !== null && target!.id == "1") {
			s.items[0].index = 1;
			s.items[1].index = 0;
			s.measured.move(s.items[0].element!, 0, 70);
		}
		return null;
	});
	s.key();
	await settle();
	assert s.calls[0] == "1" && s.calls.includes("0");
	assert s.manager.dragOperation.position.current.equals({ x: 50, y: 95 });
	s.done();
}

test "does not align a stale command after the plugin is destroyed during rendering" {
	const s = new Setup([null, null, null]);
	assert await s.start();
	const render = new Deferred();
	s.render = render.promise;
	s.key();
	await settle();
	assert s.calls[0] == "1";
	s.plugin.destroy();
	render.resolve();
	await settle();
	assert s.manager.dragOperation.position.current.equals({ x: 50, y: 25 });
	s.manager.destroy();
}
