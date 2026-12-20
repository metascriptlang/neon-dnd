// dnd-kit dom/tests/sortable-utilities.test.ts @5fb553a. Ids and groups are strings here, so the
// reference's numeric group 0 is "0".
import { Sortable, SortableDisabled, SortableDraggable, SortableDroppable, isSortable, isSortableOperation } from "./sortable";
import { ViewDraggable } from "../view/draggable";
import { ViewDroppable } from "../view/droppable";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { batch, effect } from "../state/reactive";

function createSortable(
	id: string = "s1",
	index: int32 = 0,
	group: string | null = null,
	disabled: boolean | SortableDisabled | null = null,
): Sortable {
	return new Sortable({ id, index, group, disabled }, null);
}

function mockOperation(source: Draggable | null, target: Droppable | null): DragOperationSnapshot {
	const manager = new DragDropManager();
	const operation = manager.dragOperation.snapshot();
	manager.destroy();
	return { ...operation, source, target };
}

function split(sortable: Sortable): string {
	const disabled = sortable.disabled;
	if (typeof disabled === "boolean") { return disabled ? "true" : "false"; }
	return `${disabled.draggable ?? false},${disabled.droppable ?? false}`;
}

class Adapter extends Draggable {
	constructor(id: string) {
		super({ id }, null);
	}
}

test "accepts DOM adapters built on the abstract draggable" {
	const source: Draggable = new Adapter("adapter");
	assert !isSortable(source);
	source.destroy();
}

test "keeps sortable group and index reactive" {
	const sortable = createSortable("s1", 1, "a");
	const seen: string[] = [];
	const dispose = effect(() => {
		seen.push(`${sortable.group},${sortable.index}`);
		return null;
	});
	const beforeGroup = sortable.group;
	const beforeIndex = sortable.index;
	batch(() => {
		sortable.group = "0";
		sortable.index = 0;
	});
	sortable.index = 0;
	dispose();
	assert seen.join("|") == "a,1|0,0", seen.join("|");
	assert beforeGroup == "a" && beforeIndex == 1 && sortable.group == "0";
	sortable.destroy();
}

test "isSortable: true for a SortableDraggable" {
	const sortable = createSortable("s1", 0);
	assert isSortable(sortable.draggable);
	assert sortable.draggable instanceof SortableDraggable;
}

test "isSortable: true for a SortableDroppable" {
	const sortable = createSortable("s1", 0);
	assert isSortable(sortable.droppable);
	assert sortable.droppable instanceof SortableDroppable;
}

test "isSortable: false for a plain Draggable" {
	assert !isSortable(new ViewDraggable({ id: "d1" }, null));
}

test "isSortable: false for a plain Droppable" {
	assert !isSortable(new ViewDroppable({ id: "d1" }, null));
}

test "isSortable: false for null" {
	assert !isSortable(null as Draggable | null);
	assert !isSortable(null as Droppable | null);
}

test "isSortableOperation: true when source and target are both sortable" {
	const s1 = createSortable("s1", 0);
	const s2 = createSortable("s2", 1);
	assert isSortableOperation(mockOperation(s1.draggable, s2.droppable));
}

test "isSortableOperation: false when source is a plain Draggable" {
	const sortable = createSortable("s1", 0);
	assert !isSortableOperation(mockOperation(new ViewDraggable({ id: "d1" }, null), sortable.droppable));
}

test "isSortableOperation: false when target is a plain Droppable" {
	const sortable = createSortable("s1", 0);
	assert !isSortableOperation(mockOperation(sortable.draggable, new ViewDroppable({ id: "d1" }, null)));
}

test "isSortableOperation: false when source is null" {
	const sortable = createSortable("s1", 0);
	assert !isSortableOperation(mockOperation(null, sortable.droppable));
}

test "isSortableOperation: false when target is null" {
	const sortable = createSortable("s1", 0);
	assert !isSortableOperation(mockOperation(sortable.draggable, null));
}

test "isSortableOperation: false when both are null" {
	assert !isSortableOperation(mockOperation(null, null));
}

test "isSortableOperation: false when both are plain" {
	const op = mockOperation(new ViewDraggable({ id: "d1" }, null), new ViewDroppable({ id: "d2" }, null));
	assert !isSortableOperation(op);
}

test "isSortableOperation: the narrowed source and target expose sortable properties" {
	const s1 = createSortable("s1", 2, "groupA");
	const s2 = createSortable("s2", 5, "groupA");
	const op = mockOperation(s1.draggable, s2.droppable);
	assert isSortableOperation(op);
	const source = op.source! as SortableDraggable;
	const target = op.target! as SortableDroppable;
	assert source.index == 2 && source.initialIndex == 2;
	assert source.group == "groupA" && source.initialGroup == "groupA";
	assert target.index == 5 && target.group == "groupA";
}

test "Sortable disabled: sets sortable.disabled when disabled is true" {
	assert split(createSortable("s1", 0, null, true)) == "true";
}

test "Sortable disabled: disables dragging when disabled is true" {
	assert createSortable("s1", 0, null, true).draggable.disabled;
}

test "Sortable disabled: disables dropping when disabled is true" {
	assert createSortable("s1", 0, null, true).droppable.disabled;
}

test "Sortable disabled: clears sortable.disabled when disabled is false" {
	assert split(createSortable("s1", 0, null, false)) == "false";
}

test "Sortable disabled: keeps dragging enabled when disabled is false" {
	assert !createSortable("s1", 0, null, false).draggable.disabled;
}

test "Sortable disabled: keeps dropping enabled when disabled is false" {
	assert !createSortable("s1", 0, null, false).droppable.disabled;
}

test "Sortable disabled: disables dragging when disabled.draggable is true" {
	const disabled: SortableDisabled = { draggable: true };
	assert createSortable("s1", 0, null, disabled).draggable.disabled;
}

test "Sortable disabled: returns split disabled state when disabled.draggable is true" {
	const disabled: SortableDisabled = { draggable: true };
	assert split(createSortable("s1", 0, null, disabled)) == "true,false";
}

test "Sortable disabled: keeps dropping enabled when disabled.draggable is true" {
	const disabled: SortableDisabled = { draggable: true };
	assert !createSortable("s1", 0, null, disabled).droppable.disabled;
}

test "Sortable disabled: keeps dragging enabled when disabled.droppable is true" {
	const disabled: SortableDisabled = { droppable: true };
	assert !createSortable("s1", 0, null, disabled).draggable.disabled;
}

test "Sortable disabled: returns split disabled state when disabled.droppable is true" {
	const disabled: SortableDisabled = { droppable: true };
	assert split(createSortable("s1", 0, null, disabled)) == "false,true";
}

test "Sortable disabled: disables dropping when disabled.droppable is true" {
	const disabled: SortableDisabled = { droppable: true };
	assert createSortable("s1", 0, null, disabled).droppable.disabled;
}

test "Sortable disabled: disables dragging when both disabled flags are true" {
	const disabled: SortableDisabled = { draggable: true, droppable: true };
	assert createSortable("s1", 0, null, disabled).draggable.disabled;
}

test "Sortable disabled: disables dropping when both disabled flags are true" {
	const disabled: SortableDisabled = { draggable: true, droppable: true };
	assert createSortable("s1", 0, null, disabled).droppable.disabled;
}

test "Sortable disabled: clears sortable.disabled when disabled is reset to false" {
	const disabled: SortableDisabled = { draggable: true, droppable: true };
	const sortable = createSortable("s1", 0, null, disabled);
	sortable.disabled = false;
	assert split(sortable) == "false";
}

test "Sortable disabled: re-enables dragging when disabled is reset to false" {
	const disabled: SortableDisabled = { draggable: true, droppable: true };
	const sortable = createSortable("s1", 0, null, disabled);
	sortable.disabled = false;
	assert !sortable.draggable.disabled;
}

test "Sortable disabled: re-enables dropping when disabled is reset to false" {
	const disabled: SortableDisabled = { draggable: true, droppable: true };
	const sortable = createSortable("s1", 0, null, disabled);
	sortable.disabled = false;
	assert !sortable.droppable.disabled;
}
