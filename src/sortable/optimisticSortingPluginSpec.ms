// dnd-kit dom/tests/optimistic-sorting-plugin.test.ts @5fb553a.
import { SortableInstances, groupKey, hasChanged, indicesOf } from "./optimisticSorting";
import { Sortable } from "./sortable";

function createSortable(id: string, index: int32, group: string | null = null): Sortable {
	return new Sortable({ id, index, group }, null);
}

function buildInstances(sortables: Sortable[]): SortableInstances {
	const instances: SortableInstances = new Map<string, Sortable[]>();
	for (const sortable of sortables) {
		const key = groupKey(sortable.group);
		const group = instances.get(key);
		if (group === null) {
			instances.set(key, [sortable]);
		} else {
			group!.push(sortable);
		}
	}
	return instances;
}

test "hasChanged: false when nothing changed" {
	const instances = buildInstances([createSortable("a", 0), createSortable("b", 1), createSortable("c", 2)]);
	const snapshot = indicesOf(instances);
	assert !hasChanged(snapshot, instances, instances);
}

test "hasChanged: false when indices are non-contiguous and unchanged" {
	const instances = buildInstances([createSortable("a", 0), createSortable("b", 2), createSortable("c", 5)]);
	const snapshot = indicesOf(instances);
	assert !hasChanged(snapshot, instances, instances);
}

test "hasChanged: true when a sortable index changes after the snapshot" {
	const b = createSortable("b", 2);
	const instances = buildInstances([createSortable("a", 0), b, createSortable("c", 5)]);
	const snapshot = indicesOf(instances);
	b.index = 3;
	assert hasChanged(snapshot, instances, instances);
}

test "hasChanged: true when a sortable group changes after the snapshot" {
	const a = createSortable("a", 0, "g1");
	const b = createSortable("b", 1, "g1");
	const instances = buildInstances([a, b]);
	const snapshot = indicesOf(instances);
	b.group = "g2";
	const newInstances = buildInstances([a, b]);
	assert hasChanged(snapshot, instances, newInstances);
}

test "hasChanged: true when a sortable is missing from newInstances" {
	const a = createSortable("a", 0);
	const b = createSortable("b", 1);
	const instances = buildInstances([a, b]);
	const snapshot = indicesOf(instances);
	const newInstances = buildInstances([a]);
	assert hasChanged(snapshot, instances, newInstances);
}
