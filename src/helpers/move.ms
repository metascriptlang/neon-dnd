// dnd-kit packages/helpers/src/move.ts @5fb553a. An item is found by the id `idOf` reads from it,
// where dnd-kit accepts an id or an object with an `id` field; a list of ids needs no `idOf`. dnd-kit's
// grouped record is a Map from group id to its items. dnd-kit finds a sortable source by duck typing;
// here it is a SortableDraggable.
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragEndEvent, DragOverEvent, Suspension } from "../manager/events";
import { DragOperationSnapshot } from "../manager/operation";
import { StatusSnapshot, StatusValue, snapshot } from "../manager/status";
import { Sortable, SortableDraggable } from "../sortable/sortable";
import { DragDropManager } from "../manager/manager";
import { Point } from "../geometry/point";
import { Rectangle, center } from "../geometry/rectangle";

export type IdOf<T> = (item: T) => string;

// A new array with the item at `from` moved to `to`; the same array when
// they are equal.
export function arrayMove<T>(array: T[], from: int32, to: int32): T[] {
	if (from == to) { return array; }
	const next = array.slice();
	const item = next[from];
	next.splice(from, 1);
	next.splice(to, 0, item);
	return next;
}

// A new array with the items at `from` and `to` exchanged; the same array
// when they are equal.
export function arraySwap<T>(array: T[], from: int32, to: int32): T[] {
	if (from == to) { return array; }
	const next = array.slice();
	const item = next[from];
	next[from] = next[to];
	next[to] = item;
	return next;
}

function indexOf<T>(items: T[], idOf: IdOf<T>, id: string): int32 {
	for (let i: int32 = 0; i < items.length; i += 1) {
		if (idOf(items[i]) == id) { return i; }
	}
	return -1;
}

function sortableOf(source: Draggable): SortableDraggable | null {
	return source instanceof SortableDraggable ? source as SortableDraggable : null;
}

function mutate<T>(
	items: T[],
	operation: DragOperationSnapshot,
	prevent: () => void,
	idOf: IdOf<T>,
	mutation: (array: T[], from: int32, to: int32) => T[],
): T[] {
	const source = operation.source;
	const target = operation.target;
	if (source === null || target === null || operation.canceled) {
		prevent();
		return items;
	}
	const sortable = sortableOf(source!);
	const sourceIndex = indexOf<T>(items, idOf, source!.id);
	const targetIndex = indexOf<T>(items, idOf, target!.id);
	if (sourceIndex == -1 || targetIndex == -1) {
		// Ids that match no item (computed ids) fall back to the sortable's indices.
		if (sortable === null) { return items; }
		const from = sortable!.initialIndex;
		const to = sortable!.index;
		if (from == to || from < 0 || from >= items.length) {
			prevent();
			return items;
		}
		return mutation(items, from, to);
	}
	if (sortable !== null) {
		const projected = sortable!.index;
		if (projected != sourceIndex) { return mutation(items, sourceIndex, projected); }
	}
	return mutation(items, sourceIndex, targetIndex);
}

function keyOf<T>(groups: Map<string, T[]>, id: string | null): string | null {
	return id !== null && groups.has(id!) ? id : null;
}

function replaced<T>(groups: Map<string, T[]>, key: string, items: T[]): Map<string, T[]> {
	const next = new Map<string, T[]>();
	groups.forEach((value: T[], id: string): void => { next.set(id, value); });
	next.set(key, items);
	return next;
}

function transferred<T>(
	groups: Map<string, T[]>,
	from: string,
	fromIndex: int32,
	to: string,
	toIndex: int32,
): Map<string, T[]> {
	const source = groups.get(from)!;
	const item = source[fromIndex];
	const left = source.slice(0, fromIndex).concat(source.slice(fromIndex + 1));
	const destination = groups.get(to)!;
	const right = destination.slice();
	right.splice(toIndex, 0, item);
	return replaced<T>(replaced<T>(groups, from, left), to, right);
}

function mutateGroups<T>(
	groups: Map<string, T[]>,
	operation: DragOperationSnapshot,
	prevent: () => void,
	idOf: IdOf<T>,
	mutation: (array: T[], from: int32, to: int32) => T[],
): Map<string, T[]> {
	const source = operation.source;
	const target = operation.target;
	if (source === null || target === null || operation.canceled) {
		prevent();
		return groups;
	}
	let sourceIndex: int32 = -1;
	let sourceParent: string | null = null;
	let targetIndex: int32 = -1;
	let targetParent: string | null = null;
	for (const id of groups.keys()) {
		const children = groups.get(id)!;
		if (sourceIndex == -1) {
			sourceIndex = indexOf<T>(children, idOf, source!.id);
			if (sourceIndex != -1) { sourceParent = id; }
		}
		if (targetIndex == -1) {
			targetIndex = indexOf<T>(children, idOf, target!.id);
			if (targetIndex != -1) { targetParent = id; }
		}
		if (sourceIndex != -1 && targetIndex != -1) { break; }
	}
	const sortable = sortableOf(source!);
	if (sourceIndex == -1 && sortable !== null) {
		// Ids that match no item (computed ids) fall back to the sortable's indices.
		const from = keyOf<T>(groups, sortable!.initialGroup);
		const fromIndex = sortable!.initialIndex;
		const to = keyOf<T>(groups, sortable!.group);
		const toIndex = sortable!.index;
		if (from === null || to === null || (from == to && fromIndex == toIndex)) {
			prevent();
			return groups;
		}
		if (from == to) {
			return replaced<T>(groups, from!, mutation(groups.get(from!)!, fromIndex, toIndex));
		}
		return transferred<T>(groups, from!, fromIndex, to!, toIndex);
	}
	const manager = source!.manager;
	if (manager === null) { return groups; }
	const live = manager!.dragOperation;
	const shape = live.shape;
	const position: Point = shape === null ? live.position.current : shape!.current.center();
	const targetShape = target!.shape;
	if (targetParent === null) {
		const targetKey = keyOf<T>(groups, target!.id);
		if (targetKey !== null) {
			// A group that is itself the target takes the item at its end when
			// the drag is below the group's centre, at its start otherwise.
			targetParent = targetKey;
			targetIndex = targetShape !== null && position.y > targetShape!.center().y
				? groups.get(targetKey!)!.length as int32
				: 0;
		}
	}
	if (sourceParent === null || targetParent === null || (sourceParent == targetParent && sourceIndex == targetIndex)) {
		// Optimistic sorting leaves the target on the source itself; the
		// sortable's index and group say where it went.
		if (sourceParent !== null && sourceParent == targetParent && sortable !== null) {
			const group = sortable!.group;
			const groupParent = keyOf<T>(groups, group);
			const groupChanged = group !== null && groupParent != sourceParent;
			const projected = sortable!.index;
			if (groupChanged || projected != sourceIndex) {
				const reconciled = group === null ? sourceParent : groupParent;
				if (reconciled !== null) {
					if (sourceParent == reconciled) {
						return replaced<T>(
							groups,
							sourceParent!,
							mutation(groups.get(sourceParent!)!, sourceIndex, projected),
						);
					}
					return transferred<T>(groups, sourceParent!, sourceIndex, reconciled!, projected);
				}
			}
		}
		prevent();
		return groups;
	}
	if (sourceParent == targetParent) {
		return replaced<T>(
			groups,
			sourceParent!,
			mutation(groups.get(sourceParent!)!, sourceIndex, targetIndex),
		);
	}
	const below = targetShape !== null && Math.round(position.y) > Math.round(targetShape!.center().y);
	return transferred<T>(groups, sourceParent!, sourceIndex, targetParent!, targetIndex + (below ? 1 : 0));
}

function preventing(event: DragOverEvent): () => void {
	return () => { event.preventDefault(); };
}

function ended(): void {}

function same(id: string): string {
	return id;
}

export function move<T>(items: T[], event: DragOverEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, preventing(event), idOf, arrayMove);
}

export function move<T>(items: T[], event: DragEndEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, ended, idOf, arrayMove);
}

export function move<T extends string>(items: T[], event: DragOverEvent): T[] {
	return mutate<T>(items, event.operation, preventing(event), (id: T): string => id, arrayMove);
}

export function move<T extends string>(items: T[], event: DragEndEvent): T[] {
	return mutate<T>(items, event.operation, ended, (id: T): string => id, arrayMove);
}

export function move<T>(groups: Map<string, T[]>, event: DragOverEvent, idOf: IdOf<T>): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, preventing(event), idOf, arrayMove);
}

export function move<T>(groups: Map<string, T[]>, event: DragEndEvent, idOf: IdOf<T>): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, ended, idOf, arrayMove);
}

export function move<T extends string>(groups: Map<string, T[]>, event: DragOverEvent): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, preventing(event), (id: T): string => id, arrayMove);
}

export function move<T extends string>(groups: Map<string, T[]>, event: DragEndEvent): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, ended, (id: T): string => id, arrayMove);
}

export function swap<T>(items: T[], event: DragOverEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, preventing(event), idOf, arraySwap);
}

export function swap<T>(items: T[], event: DragEndEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, ended, idOf, arraySwap);
}

export function swap<T extends string>(items: T[], event: DragOverEvent): T[] {
	return mutate<T>(items, event.operation, preventing(event), (id: T): string => id, arraySwap);
}

export function swap<T extends string>(items: T[], event: DragEndEvent): T[] {
	return mutate<T>(items, event.operation, ended, (id: T): string => id, arraySwap);
}

export function swap<T>(groups: Map<string, T[]>, event: DragOverEvent, idOf: IdOf<T>): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, preventing(event), idOf, arraySwap);
}

export function swap<T>(groups: Map<string, T[]>, event: DragEndEvent, idOf: IdOf<T>): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, ended, idOf, arraySwap);
}

export function swap<T extends string>(groups: Map<string, T[]>, event: DragOverEvent): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, preventing(event), (id: T): string => id, arraySwap);
}

export function swap<T extends string>(groups: Map<string, T[]>, event: DragEndEvent): Map<string, T[]> {
	return mutateGroups<T>(groups, event.operation, ended, (id: T): string => id, arraySwap);
}

function over(source: Draggable | null, target: Droppable | null, canceled: boolean = false): DragOverEvent {
	return new DragOverEvent(snapshot(source, target, canceled));
}

function end(source: Draggable | null, target: Droppable | null, canceled: boolean = false): DragEndEvent {
	return new DragEndEvent(snapshot(source, target, canceled), null, canceled, (): Suspension => ({ resume: () => {}, abort: () => {} }));
}

function snapshot(source: Draggable | null, target: Droppable | null, canceled: boolean): DragOperationSnapshot {
	return {
		source, target, activatorEvent: null, transform: { x: 0, y: 0 }, shape: null,
		position: {
			current: { x: 0, y: 0 }, initial: { x: 0, y: 0 }, previous: null,
			delta: { x: 0, y: 0 }, direction: null, velocity: { x: 0, y: 0 },
		},
		status: StatusSnapshot.snapshot(StatusValue.Dragging), canceled,
	};
}

function draggable(id: string): Draggable {
	return new Draggable({ id }, null);
}

function droppable(id: string): Droppable {
	return new Droppable({ id }, null);
}

function sortable(id: string, index: int32): Sortable {
	return new Sortable({ id, index }, null);
}

class Item {
	id: string;
	constructor(id: string) { this.id = id; }
}

// dnd-kit helpers/tests/move.test.ts.
test "arrayMove moves forward and backward, keeps the array when from equals to, and copies" {
	assert arrayMove<string>(["a", "b", "c", "d"], 0, 2).join("") == "bcad";
	assert arrayMove<string>(["a", "b", "c", "d"], 3, 1).join("") == "adbc";
	const items = ["a", "b", "c"];
	assert arrayMove<string>(items, 1, 1) === items;
	arrayMove<string>(items, 0, 2);
	assert items.join("") == "abc";
}

test "arraySwap swaps, keeps the array when from equals to, and copies" {
	assert arraySwap<string>(["a", "b", "c", "d"], 0, 2).join("") == "cbad";
	const items = ["a", "b", "c"];
	assert arraySwap<string>(items, 1, 1) === items;
	arraySwap<string>(items, 0, 2);
	assert items.join("") == "abc";
}

test "move finds the source and target by id, for ids and for items" {
	assert move<string>(["a", "b", "c", "d"], over(draggable("a"), droppable("c")), same).join("") == "bcad";
	const items = [new Item("a"), new Item("b"), new Item("c")];
	const moved = move<Item>(items, over(draggable("c"), droppable("a")), (item: Item): string => item.id);
	assert moved.map((item: Item): string => item.id).join("") == "cab";
}

test "move returns the items when the source or target is not found" {
	const items = ["a", "b", "c"];
	assert move<string>(items, over(draggable("z"), droppable("a")), same) === items;
	assert move<string>(items, over(draggable("a"), droppable("z")), same) === items;
}

test "move returns the items and prevents the dragover when canceled or missing an end" {
	const items = ["a", "b", "c"];
	const canceled = over(draggable("a"), droppable("c"), true);
	assert move<string>(items, canceled, same) === items && canceled.defaultPrevented;
	const noSource = over(null, droppable("c"));
	assert move<string>(items, noSource, same) === items && noSource.defaultPrevented;
	const noTarget = over(draggable("a"), null);
	assert move<string>(items, noTarget, same) === items && noTarget.defaultPrevented;
}

test "move reconciles a sortable whose index differs from its place in the items" {
	const source = sortable("a", 2);
	const items = ["a", "b", "c", "d"];
	assert move<string>(items, over(source.draggable, droppable("b")), same).join("") == "bcad";
	assert move<string>(items, end(source.draggable, droppable("b")), same).join("") == "bcad";
	const settled = sortable("a", 0);
	assert move<string>(items, over(settled.draggable, droppable("c")), same).join("") == "bcad";
}

test "move of a canceled drop returns the items" {
	const items = ["a", "b"];
	assert move<string>(items, end(sortable("a", 1).draggable, droppable("b"), true), same) === items;
}

test "swap exchanges the source and target" {
	assert swap<string>(["a", "b", "c", "d"], over(draggable("a"), droppable("c")), same).join("") == "cbad";
	assert swap<string>(["a", "b", "c", "d"], end(draggable("d"), droppable("a")), same).join("") == "dbca";
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "move falls back to the sortable's indices when its id matches no item" {
	const manager = new DragDropManager();
	const source = new Sortable({ id: "computed-a", index: 0 }, manager);
	source.register();
	manager.actions.start({ source: "computed-a", coordinates: { x: 0, y: 0 } });
	await settle();
	source.index = 2;
	const items = ["a", "b", "c"];
	assert move<string>(items, over(source.draggable, droppable("c")), same).join("") == "bca";
	source.index = 0;
	const still = over(source.draggable, droppable("c"));
	assert move<string>(items, still, same) === items && still.defaultPrevented;
	manager.destroy();
}

test "move and swap of a list of ids need no idOf" {
	assert move<string>(["a", "b", "c", "d"], over(draggable("a"), droppable("c"))).join("") == "bcad";
	assert swap<string>(["a", "b", "c", "d"], end(draggable("d"), droppable("a"))).join("") == "dbca";
}

const HIGH: Rectangle = { left: 0, top: -100, width: 10, height: 10 };

function groups(a: string[], b: string[]): Map<string, string[]> {
	const result = new Map<string, string[]>();
	result.set("A", a);
	result.set("B", b);
	return result;
}

function shown(value: Map<string, string[]>): string {
	const parts: string[] = [];
	value.forEach((items: string[], id: string): void => { parts.push(`${id}:${items.join(",")}`); });
	return parts.join(" ");
}

function managed(id: string, manager: DragDropManager): Draggable {
	return new Draggable({ id, register: false }, manager);
}

function grouped(id: string, index: int32, group: string | null, manager: DragDropManager | null): Sortable {
	return new Sortable({ id, index, group }, manager);
}

// Starts a drag of a sortable whose id matches no item, then moves it to
// `index` in `group`, as optimistic sorting would.
async function computed(
	manager: DragDropManager,
	initialIndex: int32,
	initialGroup: string | null,
	index: int32,
	group: string | null,
): Promise<Sortable> {
	const source = grouped("computed", initialIndex, initialGroup, manager);
	source.register();
	manager.actions.start({ source: "computed", coordinates: { x: 0, y: 0 } });
	await settle();
	source.index = index;
	source.group = group;
	return source;
}

// dnd-kit helpers/tests/move.test.ts, the grouped record.
test "move reorders within a group, and keeps the groups when the source is in none" {
	const manager = new DragDropManager();
	const items = groups(["a1", "a2", "a3"], ["b1", "b2"]);
	assert shown(move<string>(items, over(managed("a1", manager), droppable("a3")))) == "A:a2,a3,a1 B:b1,b2";
	assert move<string>(items, over(managed("z", manager), droppable("a1"))) === items;
	manager.destroy();
}

test "move into another group by id inserts before the target, after it when below its centre" {
	const manager = new DragDropManager();
	const items = groups(["a1", "a2"], ["b1", "b2"]);
	assert shown(move<string>(items, over(managed("a1", manager), droppable("b2")))) == "A:a2 B:b1,a1,b2";
	const above = droppable("b2");
	above.shape = HIGH;
	assert shown(move<string>(items, over(managed("a1", manager), above))) == "A:a2 B:b1,b2,a1";
	manager.destroy();
}

test "move onto a group itself puts the item at its start, or its end when below the group's centre" {
	const manager = new DragDropManager();
	const items = groups(["a1", "a2", "a3"], ["b1"]);
	const group = droppable("A");
	assert shown(move<string>(items, over(managed("a3", manager), group))) == "A:a3,a1,a2 B:b1";
	group.shape = HIGH;
	assert shown(move<string>(items, over(managed("a1", manager), group))) == "A:a2,a3,a1 B:b1";
	manager.destroy();
}

test "move reconciles optimistic sorting within a group and across groups" {
	const manager = new DragDropManager();
	const items = groups(["a1", "a2", "a3"], ["b1", "b2"]);
	const within = grouped("a1", 2, "A", manager);
	assert shown(move<string>(items, over(within.draggable, droppable("a1")))) == "A:a2,a3,a1 B:b1,b2";
	const across = grouped("a2", 0, "B", manager);
	assert shown(move<string>(items, over(across.draggable, droppable("a2")))) == "A:a1,a3 B:a2,b1,b2";
	const settled = groups(["a2", "a3", "a1"], ["b1", "b2"]);
	const event = over(within.draggable, droppable("a1"));
	assert move<string>(settled, event) === settled && event.defaultPrevented;
	manager.destroy();
}

test "move of a computed id within a group and across groups uses the sortable's indices" {
	const items = groups(["a1", "a2", "a3"], ["b1", "b2"]);
	const first = new DragDropManager();
	const within = await computed(first, 0, "A", 2, "A");
	assert shown(move<string>(items, over(within.draggable, droppable("computed")))) == "A:a2,a3,a1 B:b1,b2";
	first.destroy();
	const second = new DragDropManager();
	const across = await computed(second, 0, "A", 1, "B");
	assert shown(move<string>(items, over(across.draggable, droppable("computed")))) == "A:a2,a3 B:b1,a1,b2";
	second.destroy();
}

test "move of a computed id keeps the groups when it did not move or names no group" {
	const items = groups(["a1", "a2"], ["b1"]);
	const cases: (string | null)[][] = [["A", "A"], ["INVALID", "A"], ["A", "INVALID"], [null, "A"], ["A", null]];
	for (const pair of cases) {
		const manager = new DragDropManager();
		const index: int32 = pair[0] == "A" && pair[1] == "A" ? 0 : 1;
		const source = await computed(manager, 0, pair[0], index, pair[1]);
		const event = over(source.draggable, droppable("computed"));
		assert move<string>(items, event) === items && event.defaultPrevented, `${pair[0]} ${pair[1]}`;
		manager.destroy();
	}
}

test "swap exchanges within a group, and moves across groups" {
	const manager = new DragDropManager();
	const items = groups(["a1", "a2", "a3"], ["b1"]);
	assert shown(swap<string>(items, over(grouped("a1", 2, "A", manager).draggable, droppable("a1")))) == "A:a3,a2,a1 B:b1";
	manager.destroy();
	const computedSwap = new DragDropManager();
	const source = await computed(computedSwap, 0, "A", 1, "B");
	assert shown(swap<string>(groups(["a1", "a2"], ["b1", "b2"]), over(source.draggable, droppable("computed")))) == "A:a2 B:b1,a1,b2";
	computedSwap.destroy();
}

test "move of grouped items with idOf finds items by their id" {
	const manager = new DragDropManager();
	const items = new Map<string, Item[]>();
	items.set("col1", [new Item("1"), new Item("2"), new Item("3")]);
	const moved = move<Item>(items, end(managed("1", manager), droppable("3")), (item: Item): string => item.id);
	assert moved.get("col1")!.map((item: Item): string => item.id).join("") == "231";
	assert items.get("col1")!.map((item: Item): string => item.id).join("") == "123";
	manager.destroy();
}
