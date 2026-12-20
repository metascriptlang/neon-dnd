// dnd-kit packages/dom/src/sortable/plugins/OptimisticSortingPlugin{,.helpers}.ts @5fb553a. When the drag
// passes over another sortable and no listener reordered the items, the sortables take their new indices
// and groups before the app commits, and a canceled drag puts them back. dnd-kit also moves the DOM nodes
// into the new order; Neon owns its tree, so the app draws the order from the sortables' indices or
// commits it with `move` at the drop. Opt in per sortable: `plugins: [descriptor(optimisticSorting)]`.
import { Sortable, SortableDraggable, SortableDroppable, isSortableSource, isSortableTarget } from "./sortable";
import { move } from "../helpers/move";
import { DragElement } from "../view/element";
import { DragDropManager } from "../manager/manager";
import { DragEndEvent, DragOverEvent } from "../manager/events";
import { Plugin } from "../plugins/plugin";
import { DragTask, DragTasks } from "../utilities/dragTasks";
import { batch, microtask } from "../state/reactive";

const DEFAULT_GROUP = "__default__";

export function groupKey(group: string | null): string {
	return group ?? DEFAULT_GROUP;
}

export type SortableInstances = Map<string, Sortable[]>;

function instancesOf(manager: DragDropManager): SortableInstances {
	const instances: SortableInstances = new Map<string, Sortable[]>();
	for (const droppable of manager.registry.droppables.value) {
		if (!(droppable instanceof SortableDroppable)) { continue; }
		const sortable = (droppable as SortableDroppable).sortable;
		const key = groupKey(sortable.group);
		const group = instances.get(key);
		if (group === null) {
			instances.set(key, [sortable]);
		} else if (!group!.includes(sortable)) {
			group!.push(sortable);
		}
	}
	return instances;
}

export function indicesOf(instances: SortableInstances): Map<string, int32> {
	const indices = new Map<string, int32>();
	instances.forEach((group: Sortable[], key: string): void => {
		for (const sortable of group) { indices.set(sortable.id, sortable.index); }
	});
	return indices;
}

// Whether a listener or the app moved, regrouped, added or removed a
// sortable since the snapshot.
export function hasChanged(indices: Map<string, int32>, instances: SortableInstances, latest: SortableInstances): boolean {
	let changed = false;
	instances.forEach((group: Sortable[], key: string): void => {
		for (const sortable of group) {
			const now = latest.get(key);
			if (
				!indices.has(sortable.id) ||
				sortable.index != indices.get(sortable.id)! ||
				groupKey(sortable.group) != key ||
				now === null ||
				!now!.includes(sortable)
			) {
				changed = true;
			}
		}
	});
	return changed;
}

function byIndex(group: Sortable[]): Sortable[] {
	return group.slice().sort((a: Sortable, b: Sortable): float64 => (a.index - b.index) as float64);
}

function byInitialIndex(group: Sortable[]): Sortable[] {
	return group.slice().sort((a: Sortable, b: Sortable): float64 => (a.initialIndex - b.initialIndex) as float64);
}

function idOf(sortable: Sortable): string {
	return sortable.id;
}

export class OptimisticSortingPlugin extends Plugin {
	private tasks: DragTasks;
	private destroyed: boolean = false;
	private stops: (() => void)[];

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.tasks = new DragTasks(manager, (): boolean => !this.disabled);
		this.stops = [
			manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => this.sortOver(event)),
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { this.rollBack(event); }),
		];
	}

	private sortOver(event: DragOverEvent): Promise<void> | null {
		if (this.disabled) { return null; }
		const manager = this.manager;
		const operation = manager.dragOperation;
		const sourceEntity = operation.source;
		const targetEntity = operation.target;
		if (!isSortableSource(sourceEntity) || !isSortableTarget(targetEntity)) { return null; }
		const source = (sourceEntity! as SortableDraggable).sortable;
		const target = (targetEntity! as SortableDroppable).sortable;
		if (source === target) { return null; }
		const instances = instancesOf(manager);
		const indices = indicesOf(instances);
		const sameGroup = source.group == target.group;
		const sourceInstances = instances.get(groupKey(source.group));
		const targetInstances = sameGroup ? sourceInstances : instances.get(groupKey(target.group));
		if (sourceInstances === null || targetInstances === null) { return null; }
		const targetId = target.id;
		return this.tasks.run(async (task: DragTask): Promise<void> => {
			const current = (): boolean => {
				const now = operation.target;
				return task.current && now !== null && now!.id == targetId;
			};
			if (!current() || event.defaultPrevented) { return; }
			// Give controlled sorting its commit before attempting a fallback.
			if (!(await task.waitFor(manager.renderer()))) { return; }
			if (!current() || event.defaultPrevented) { return; }
			if (hasChanged(indices, instances, instancesOf(manager))) { return; }
			if (source.element === null || target.element === null) { return; }
			if (!sameGroup && targetId == source.group) { return; }
			const sourceGroup = groupKey(source.group);
			const targetGroup = groupKey(target.group);
			const state = new Map<string, Sortable[]>();
			const orderedSource = byIndex(sourceInstances!);
			state.set(sourceGroup, orderedSource);
			state.set(targetGroup, sameGroup ? orderedSource : byIndex(targetInstances!));
			const next = move<Sortable>(state, event, idOf);
			if (next === state) { return; }
			batch(() => {
				const sourceOrder = next.get(sourceGroup)!;
				for (let i: int32 = 0; i < sourceOrder.length; i += 1) { sourceOrder[i].index = i; }
				if (!sameGroup) {
					const targetOrder = next.get(targetGroup)!;
					for (let i: int32 = 0; i < targetOrder.length; i += 1) {
						targetOrder[i].group = target.group;
						targetOrder[i].index = i;
					}
				}
			});
			if (!current()) { return; }
			await task.waitFor(manager.actions.setDropTarget(source.id).then((prevented: boolean): void => {}));
		});
	}

	private rollBack(event: DragEndEvent): void {
		if (!event.canceled) { return; }
		const manager = this.manager;
		const operation = manager.dragOperation;
		const sourceEntity = operation.source;
		const controller = operation.controller;
		if (controller === null || !isSortableSource(sourceEntity)) { return; }
		const source = (sourceEntity! as SortableDraggable).sortable;
		if (source.initialIndex == source.index && source.initialGroup == source.group) { return; }
		const sourceId = source.id;
		// Cancellation has already aborted the controller; the rollback may
		// finish for that controller only, never for a later drag.
		const current = (): boolean => {
			const now = operation.source;
			return !this.destroyed && operation.controller === controller &&
				now !== null && now!.id == sourceId && operation.canceled;
		};
		microtask(() => {
			if (!current()) { return; }
			const instances = instancesOf(manager);
			const indices = indicesOf(instances);
			const initialGroup = instances.get(groupKey(source.initialGroup));
			if (initialGroup === null) { return; }
			manager.renderer().then(
				(value: void): void => {
					if (!current() || hasChanged(indices, instances, instancesOf(manager))) { return; }
					const initialPosition = byInitialIndex(initialGroup!).indexOf(source);
					const currentOrder = byIndex(initialGroup!);
					if (initialPosition < 0 || initialPosition >= currentOrder.length) { return; }
					const target = currentOrder[initialPosition];
					if (target.element === null || source.element === null) { return; }
					batch(() => {
						instances.forEach((group: Sortable[], key: string): void => {
							for (const sortable of group) {
								sortable.index = sortable.initialIndex;
								sortable.group = sortable.initialGroup;
							}
						});
					});
				},
				(error: Error): void => {},
			);
		});
	}

	destroy(): void {
		this.destroyed = true;
		for (const stop of this.stops) { stop(); }
		this.tasks.destroy();
		super.destroy();
	}
}

export function optimisticSorting(manager: DragDropManager, options: unknown): OptimisticSortingPlugin {
	return new OptimisticSortingPlugin(manager, options);
}

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};
	reject: (error: Error) => void = (error: Error) => {};

	constructor() {
		this.promise = new Promise<void>((resolve, reject) => {
			this.resolve = () => { resolve(); };
			this.reject = (error: Error) => { reject(error); };
		});
	}
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

class Setup {
	readonly manager: DragDropManager;
	readonly plugin: OptimisticSortingPlugin;
	readonly items: Sortable[] = [];
	readonly calls: string[] = [];
	render: Promise<void> | null = null;

	constructor(count: int32 = 3) {
		this.manager = new DragDropManager({
			renderer: (): Promise<void> => this.render ?? Promise.resolve(0).then((n: int32): void => {}),
		});
		this.plugin = new OptimisticSortingPlugin(this.manager, null);
		for (let i: int32 = 0; i < count; i += 1) {
			const item = new Sortable({ id: i.toString(), index: i }, this.manager, new DragElement());
			item.register();
			this.items.push(item);
		}
		this.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			const target = event.operation.target;
			this.calls.push(target === null ? "null" : target!.id);
			return null;
		});
	}

	async start(): Promise<void> {
		this.manager.actions.start({ source: "0", coordinates: { x: 0, y: 0 } });
		await settle();
	}

	indices(): string {
		return this.items.map((item: Sortable): string => item.index.toString()).join(",");
	}
}

// dnd-kit dom/src/sortable/plugins/__tests__/sorting-lifecycle.test.ts, optimistic sorting completion.
test "a sortable dragged over another takes its index, and the drag re-aims at the source" {
	const setup = new Setup();
	await setup.start();
	const render = new Deferred();
	setup.render = render.promise;
	let done = false;
	setup.manager.actions.setDropTarget("1").then((prevented: boolean): void => { done = true; });
	await settle();
	assert setup.indices() == "0,1,2" && !done;
	render.resolve();
	await settle();
	assert setup.indices() == "1,0,2", setup.indices();
	assert setup.calls.join(",") == "1,0", setup.calls.join(",");
	assert done;
	setup.manager.destroy();
}

test "a prevented dragover is released without reordering" {
	const setup = new Setup();
	await setup.start();
	setup.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		event.preventDefault();
		return null;
	});
	await setup.manager.actions.setDropTarget("1");
	await settle();
	assert setup.indices() == "0,1,2" && setup.calls.join(",") == "1";
	setup.manager.destroy();
}

test "a rejected render releases without reordering" {
	const setup = new Setup();
	await setup.start();
	const render = new Deferred();
	setup.render = render.promise;
	setup.manager.actions.setDropTarget("1").then(
		(prevented: boolean): void => {},
		(error: Error): void => {},
	);
	await settle();
	render.reject(new Error("render failed"));
	await settle();
	assert setup.indices() == "0,1,2";
	setup.manager.destroy();
}

test "a controlled commit during the render is kept, with no optimistic fallback" {
	const setup = new Setup();
	await setup.start();
	const render = new Deferred();
	setup.render = render.promise;
	setup.manager.actions.setDropTarget("1");
	await settle();
	setup.items[0].index = 1;
	setup.items[1].index = 0;
	render.resolve();
	await settle();
	assert setup.calls.join(",") == "1", setup.calls.join(",");
	setup.manager.destroy();
}

test "no stale sorting after the drag is aborted or replaced, or the plugin destroyed" {
	for (const action of ["abort", "replace", "destroy"]) {
		const setup = new Setup();
		await setup.start();
		const render = new Deferred();
		setup.render = render.promise;
		setup.manager.actions.setDropTarget("1").then(
			(prevented: boolean): void => {},
			(error: Error): void => {},
		);
		await settle();
		const operation = setup.manager.dragOperation;
		if (action == "abort") { operation.controller!.abort(); }
		if (action == "replace") { operation.controller = new AbortController(); }
		if (action == "destroy") { setup.plugin.destroy(); }
		render.resolve();
		await settle();
		assert setup.indices() == "0,1,2", `${action}: ${setup.indices()}`;
		assert setup.calls.join(",") == "1", `${action}: ${setup.calls.join(",")}`;
		setup.manager.destroy();
	}
}

test "a canceled drag puts the sortables back before the drop resets the drag" {
	const setup = new Setup(2);
	await setup.start();
	await setup.manager.actions.setDropTarget("1");
	await settle();
	assert setup.indices() == "1,0", setup.indices();
	setup.manager.actions.stop({ canceled: true });
	await settle();
	assert setup.manager.dragOperation.status.idle;
	assert setup.indices() == "0,1", setup.indices();
	setup.manager.destroy();
}

test "a rollback is not applied once the drag has another controller" {
	const setup = new Setup();
	await setup.start();
	await setup.manager.actions.setDropTarget("1");
	await settle();
	assert setup.indices() == "1,0,2", setup.indices();
	const render = new Deferred();
	setup.render = render.promise;
	setup.manager.actions.stop({ canceled: true });
	await settle();
	setup.manager.dragOperation.controller = new AbortController();
	render.resolve();
	await settle();
	assert setup.indices() == "1,0,2", setup.indices();
	setup.manager.destroy();
}

test "the plugin sorts nothing while disabled" {
	const setup = new Setup();
	setup.plugin.disable();
	await setup.start();
	await setup.manager.actions.setDropTarget("1");
	await settle();
	assert setup.indices() == "0,1,2" && setup.calls.join(",") == "1";
	setup.manager.destroy();
}

test "a sortable dragged into another group joins it" {
	const manager = new DragDropManager();
	const plugin = new OptimisticSortingPlugin(manager, null);
	const a0 = new Sortable({ id: "a0", index: 0, group: "A" }, manager, new DragElement());
	const a1 = new Sortable({ id: "a1", index: 1, group: "A" }, manager, new DragElement());
	const b0 = new Sortable({ id: "b0", index: 0, group: "B" }, manager, new DragElement());
	a0.register();
	a1.register();
	b0.register();
	manager.actions.start({ source: "a0", coordinates: { x: 0, y: 0 } });
	await settle();
	await manager.actions.setDropTarget("b0");
	await settle();
	assert a0.group == "B" && a0.index == 0 && b0.index == 1 && a1.index == 0, `${a0.group} ${a0.index} ${b0.index} ${a1.index}`;
	assert a0.initialGroup == "A" && a0.initialIndex == 0;
	manager.destroy();
	plugin.destroy();
}
