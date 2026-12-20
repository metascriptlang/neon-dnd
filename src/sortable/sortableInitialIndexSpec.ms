// dnd-kit dom/tests/sortable-initial-index.test.ts @5fb553a.
import { Sortable } from "./sortable";
import { DragDropManager } from "../manager/manager";
import { BeforeDragStartEvent, DragEndEvent } from "../manager/events";

function flush(): Promise<void> {
	return new Promise<void>((resolve, reject) => { setTimeout((): void => { resolve(); }, 10); });
}

function createSortable(manager: DragDropManager, group: string | null = null): Sortable {
	const sortable = new Sortable({ id: "s1", index: 0, group, plugins: [] }, manager);
	sortable.register();
	return sortable;
}

async function drag(manager: DragDropManager, sortable: Sortable): Promise<void> {
	manager.actions.start({ source: sortable.draggable, coordinates: { x: 0, y: 0 } });
	await flush();
}

async function drop(manager: DragDropManager): Promise<void> {
	manager.actions.stop({});
	await flush();
}

test "reports the current index in beforedragstart after the item has moved" {
	const manager = new DragDropManager();
	const sortable = createSortable(manager);
	const initialIndices: int32[] = [];
	manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		initialIndices.push(sortable.initialIndex);
	});
	await drag(manager, sortable);
	sortable.index = 2;
	await drop(manager);
	await drag(manager, sortable);
	await drop(manager);
	assert initialIndices.join(",") == "0,2", initialIndices.join(",");
	sortable.destroy();
	manager.destroy();
}

test "keeps the initial index for dragend while the item is being moved" {
	const manager = new DragDropManager();
	const sortable = createSortable(manager);
	let initialIndexAtDragEnd: int32 = -1;
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		initialIndexAtDragEnd = sortable.initialIndex;
	});
	await drag(manager, sortable);
	sortable.index = 2;
	await drop(manager);
	assert initialIndexAtDragEnd == 0, `${initialIndexAtDragEnd}`;
	sortable.destroy();
	manager.destroy();
}

test "reports the current index in beforedragstart after a suspended drag is aborted" {
	const manager = new DragDropManager();
	const sortable = createSortable(manager);
	const initialIndices: int32[] = [];
	manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		initialIndices.push(sortable.initialIndex);
	});
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		const suspension = event.suspend();
		setTimeout((): void => { suspension.abort(); }, 0);
	});
	await drag(manager, sortable);
	sortable.index = 2;
	await drop(manager);
	await drag(manager, sortable);
	await drop(manager);
	assert initialIndices.join(",") == "0,2", initialIndices.join(",");
	sortable.destroy();
	manager.destroy();
}

test "reports the current group in beforedragstart after the item has changed groups" {
	const manager = new DragDropManager();
	const sortable = createSortable(manager, "a");
	const initialGroups: string[] = [];
	manager.monitor.onBeforeDragStart((event: BeforeDragStartEvent, m: DragDropManager): void => {
		initialGroups.push(sortable.initialGroup ?? "null");
	});
	await drag(manager, sortable);
	sortable.group = "b";
	await drop(manager);
	await drag(manager, sortable);
	await drop(manager);
	assert initialGroups.join(",") == "a,b", initialGroups.join(",");
	sortable.destroy();
	manager.destroy();
}
