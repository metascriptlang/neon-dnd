// dnd-kit packages/helpers/tests/move.test.ts @5fb553a, the cases src/helpers/move.ms does not
// already pin. Numeric ids and group keys are written as strings (ids are strings here); a list
// of numbers is found through `idOf`.
import { move, swap } from "./move";
import { Draggable, SortableIndices } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragEndEvent, DragOverEvent, Suspension } from "../manager/events";
import { DragOperationSnapshot } from "../manager/operation";
import { StatusSnapshot, StatusValue } from "../manager/status";
import { DragDropManager } from "../manager/manager";

function operationOf(source: Draggable | null, target: Droppable | null, canceled: boolean): DragOperationSnapshot {
	return {
		source, target, activatorEvent: null, transform: { x: 0, y: 0 }, shape: null,
		position: {
			current: { x: 0, y: 0 }, initial: { x: 0, y: 0 }, previous: null,
			delta: { x: 0, y: 0 }, direction: null, velocity: { x: 0, y: 0 },
		},
		status: StatusSnapshot.snapshot(StatusValue.Dragging), canceled,
	};
}

function over(source: Draggable | null, target: Droppable | null, canceled: boolean = false): DragOverEvent {
	return new DragOverEvent(operationOf(source, target, canceled));
}

function end(source: Draggable | null, target: Droppable | null, canceled: boolean = false): DragEndEvent {
	return new DragEndEvent(operationOf(source, target, canceled), null, canceled, (): Suspension => ({ resume: () => {}, abort: () => {} }));
}

function draggable(id: string): Draggable {
	return new Draggable({ id }, null);
}

function droppable(id: string): Droppable {
	return new Droppable({ id }, null);
}

// The reference's mockSortableSource.
class MockSortable extends Draggable {
	indices: SortableIndices;

	constructor(id: string, indices: SortableIndices, manager: DragDropManager | null) {
		super({ id, register: false }, manager);
		this.indices = indices;
	}

	sortableIndices(): SortableIndices | null {
		return this.indices;
	}
}

function sortable(id: string, initialIndex: int32, index: int32): Draggable {
	return new MockSortable(id, { initialIndex, index, initialGroup: null, group: null }, null);
}

function grouped(
	id: string,
	initialIndex: int32,
	index: int32,
	initialGroup: string | null,
	group: string | null,
	manager: DragDropManager | null = null,
): Draggable {
	return new MockSortable(id, { initialIndex, index, initialGroup, group }, manager);
}

class Item {
	id: string;
	constructor(id: string) { this.id = id; }
}

function items(...ids: string[]): Item[] {
	return ids.map((id: string): Item => new Item(id));
}

function itemId(item: Item): string {
	return item.id;
}

function idsOf(list: Item[]): string {
	return list.map(itemId).join(",");
}

function record(a: string[], b: string[], keys: string[] = ["A", "B"]): Map<string, string[]> {
	const result = new Map<string, string[]>();
	result.set(keys[0], a);
	result.set(keys[1], b);
	return result;
}

function shown(value: Map<string, string[]>): string {
	const parts: string[] = [];
	value.forEach((list: string[], id: string): void => { parts.push(`${id}:${list.join(",")}`); });
	return parts.join(" ");
}

function shownItems(value: Map<string, Item[]>): string {
	const parts: string[] = [];
	value.forEach((list: Item[], id: string): void => { parts.push(`${id}:${idsOf(list)}`); });
	return parts.join(" ");
}

function numberText(n: int32): string {
	return n.toString();
}

function nullableText(item: string | null): string {
	return item ?? "";
}

function shownNullable(list: (string | null)[]): string {
	return list.map((item: string | null): string => item ?? "null").join(",");
}

// describe "move – flat array, ID-based fallback"
test "move with number items" {
	const moved = move<int32>([1, 2, 3, 4], over(draggable("1"), droppable("3")), numberText);
	assert moved.map(numberText).join(",") == "2,3,1,4";
}

// describe "move – flat array, optimistic reconciliation"
test "move reconciles when the sortable's index differs from its place, the target being the source" {
	const event = over(sortable("a", 0, 2), droppable("a"));
	assert move<string>(["a", "b", "c", "d"], event).join("") == "bcad";
}

test "move does not reconcile when the sortable's index matches its place" {
	const list = ["b", "c", "a", "d"];
	assert move<string>(list, over(sortable("a", 0, 2), droppable("a"))) === list;
}

test "move reconciles with dragend events" {
	const event = end(sortable("a", 0, 3), droppable("a"));
	assert move<string>(["a", "b", "c", "d"], event).join("") == "bcda";
}

// describe "move – flat array, sortable fallback (computed IDs)"
test "move of id objects with computed ids uses the sortable's indices" {
	const event = over(sortable("sortable-1", 0, 2), droppable("sortable-1"));
	assert idsOf(move<Item>(items("1", "2", "3"), event, itemId)) == "2,3,1";
}

test "move keeps the items and prevents the dragover when the initial index is out of bounds" {
	const list = ["a", "b", "c"];
	const negative = over(sortable("sortable-x", -1, 2), droppable("sortable-x"));
	assert move<string>(list, negative) === list && negative.defaultPrevented;
	const large = over(sortable("sortable-x", 10, 1), droppable("sortable-x"));
	assert move<string>(list, large) === list && large.defaultPrevented;
}

test "move of computed ids works with dragend events" {
	const event = end(sortable("sortable-0", 0, 3), droppable("sortable-0"));
	const list = ["apple", "banana", "cherry", "date"];
	assert move<string>(list, event).join(",") == "banana,cherry,date,apple";
}

// describe "move – grouped record, sortable fallback (computed IDs)"; the source has no manager.
test "move of grouped id objects with computed ids reorders within a group" {
	const groups = new Map<string, Item[]>();
	groups.set("col1", items("1", "2", "3"));
	groups.set("col2", items("4", "5"));
	const source = grouped("sortable-1", 0, 2, "col1", "col1");
	const moved = move<Item>(groups, over(source, droppable("sortable-1")), itemId);
	assert shownItems(moved) == "col1:2,3,1 col2:4,5", shownItems(moved);
}

test "move of grouped id objects with computed ids transfers across groups" {
	const groups = new Map<string, Item[]>();
	groups.set("col1", items("1", "2"));
	groups.set("col2", items("3", "4"));
	const source = grouped("sortable-1", 0, 1, "col1", "col2");
	const moved = move<Item>(groups, over(source, droppable("sortable-1")), itemId);
	assert shownItems(moved) == "col1:2 col2:3,1,4", shownItems(moved);
}

// describe "swap – flat array"
test "swap reconciles optimistic sorting" {
	const event = over(sortable("a", 0, 3), droppable("a"));
	assert swap<string>(["a", "b", "c", "d"], event).join("") == "dbca";
}

test "swap with computed ids uses the sortable's indices" {
	const event = over(sortable("sortable-0", 0, 2), droppable("sortable-0"));
	assert swap<string>(["apple", "banana", "cherry"], event).join(",") == "cherry,banana,apple";
}

// describe "swap – grouped record"
test "swap of a grouped record with computed ids exchanges within the group" {
	const source = grouped("sortable-a1", 0, 2, "A", "A");
	const swapped = swap<string>(record(["a1", "a2", "a3"], ["b1"]), over(source, droppable("sortable-a1")));
	assert shown(swapped) == "A:a3,a2,a1 B:b1", shown(swapped);
}

// describe "move – edge cases"
test "move of a single-element array is a no-op" {
	const list = ["a"];
	assert move<string>(list, over(sortable("sortable-a", 0, 0), droppable("sortable-a"))) === list;
}

test "move to the beginning of a flat array" {
	const event = over(sortable("sortable-c", 2, 0), droppable("sortable-c"));
	assert move<string>(["a", "b", "c"], event).join("") == "cab";
}

test "move to an adjacent place" {
	const event = over(sortable("sortable-b", 1, 2), droppable("sortable-b"));
	assert move<string>(["a", "b", "c", "d"], event).join("") == "acbd";
}

test "move does not mutate the original items array" {
	const list = ["a", "b", "c"];
	move<string>(list, over(sortable("sortable-a", 0, 2), droppable("sortable-a")));
	assert list.join("") == "abc";
}

test "move does not mutate the original items record" {
	const groups = record(["a1", "a2"], ["b1"]);
	const source = grouped("sortable-a1", 0, 0, "A", "B");
	const moved = move<string>(groups, over(source, droppable("sortable-a1")));
	assert shown(moved) == "A:a2 B:a1,b1", shown(moved);
	assert shown(groups) == "A:a1,a2 B:b1", shown(groups);
}

test "move of number items in a record keyed by numbers transfers with the sortable's indices" {
	const groups = new Map<string, int32[]>();
	groups.set("1", [10, 20, 30]);
	groups.set("2", [40, 50]);
	const source = grouped("sortable-10", 0, 1, "1", "2");
	const moved = move<int32>(groups, over(source, droppable("sortable-10")), numberText);
	assert moved.get("1")!.map(numberText).join(",") == "20,30";
	assert moved.get("2")!.map(numberText).join(",") == "40,10,50";
}

test "move takes the id path when the ids match, even with sortable indices" {
	const event = over(sortable("b", 1, 1), droppable("d"));
	assert move<string>(["a", "b", "c", "d"], event).join("") == "acdb";
}

// describe "move / swap – null items in array"; a null entry matches no id.
test "move and swap reorder a flat array holding null entries" {
	const list: (string | null)[] = [null, "a", "b"];
	const moved = move<string | null>(list, over(draggable("a"), droppable("b")), nullableText);
	assert shownNullable(moved) == "null,b,a";
	const swapped = swap<string | null>(list, over(draggable("a"), droppable("b")), nullableText);
	assert shownNullable(swapped) == "null,b,a";
}

test "move treats an id no entry beside nulls carries as not found" {
	const list: (string | null)[] = [null, "a", "b"];
	assert move<string | null>(list, over(draggable("z"), droppable("a")), nullableText) === list;
}

test "move reorders id objects beside null entries" {
	const list: (Item | null)[] = [new Item("a"), null, new Item("b")];
	const idOf = (item: Item | null): string => item?.id ?? "";
	const moved = move<Item | null>(list, over(draggable("a"), droppable("b")), idOf);
	assert moved.map((item: Item | null): string => item?.id ?? "null").join(",") == "null,b,a";
}

test "move reorders a grouped record holding null entries" {
	const manager = new DragDropManager();
	const groups = new Map<string, (string | null)[]>();
	groups.set("A", [null, "a1", "a2"]);
	groups.set("B", ["b1", null]);
	const source = new Draggable({ id: "a1", register: false }, manager);
	const moved = move<string | null>(groups, over(source, droppable("a2")), nullableText);
	assert shownNullable(moved.get("A")!) == "null,a2,a1";
	assert shownNullable(moved.get("B")!) == "b1,null";
	manager.destroy();
}
