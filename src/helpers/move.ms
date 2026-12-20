// dnd-kit packages/helpers/src/move.ts @5fb553a, the flat-array forms. An item is found by the id
// `idOf` reads from it, where dnd-kit accepts an id or an object with an `id` field. dnd-kit finds a
// sortable source by duck typing; here it is a SortableDraggable.
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragEndEvent, DragOverEvent, Suspension } from "../manager/events";
import { DragOperationSnapshot } from "../manager/operation";
import { StatusValue } from "../manager/status";
import { Sortable, SortableDraggable } from "../sortable/sortable";
import { DragDropManager } from "../manager/manager";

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
	const sortable: SortableDraggable | null = source! instanceof SortableDraggable
		? source! as SortableDraggable
		: null;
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

export function move<T>(items: T[], event: DragOverEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, () => { event.preventDefault(); }, idOf, arrayMove);
}

export function move<T>(items: T[], event: DragEndEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, () => {}, idOf, arrayMove);
}

export function swap<T>(items: T[], event: DragOverEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, () => { event.preventDefault(); }, idOf, arraySwap);
}

export function swap<T>(items: T[], event: DragEndEvent, idOf: IdOf<T>): T[] {
	return mutate<T>(items, event.operation, () => {}, idOf, arraySwap);
}

function same(id: string): string {
	return id;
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
		status: StatusValue.Dragging, canceled,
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
