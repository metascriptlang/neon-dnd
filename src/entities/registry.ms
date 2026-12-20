// dnd-kit packages/abstract/src/core/entities/entity/registry.ts @5fb553a.
import { Entity } from "./entity";
import { Draggable } from "./draggable";
import { DragDropManager } from "../manager/manager";
import { CleanupFunction, Reactive, effect, effects } from "../state/reactive";

export class EntityRegistry<T extends Entity> {
	private map: Map<string, T> = new Map<string, T>();
	private keys: Map<T, string> = new Map<T, string>();
	private cleanups: Map<T, CleanupFunction> = new Map<T, CleanupFunction>();
	private version: Reactive<int32> = new Reactive<int32>(0);
	private snapshot: T[] | null = null;

	private entries(): T[] {
		const kept = this.snapshot;
		if (kept !== null) { return kept!; }
		const fresh: T[] = [];
		this.map.forEach((value: T, key: string): void => { fresh.push(value); });
		this.snapshot = fresh;
		return fresh;
	}

	private changed(): void {
		this.snapshot = null;
		this.version.value = this.version.peek() + 1;
	}

	private runCleanup(value: T): void {
		const cleanup = this.cleanups.get(value) ?? null;
		if (cleanup === null) { return; }
		this.cleanups.delete(value);
		cleanup!();
	}

	// The registered entities without subscribing to changes.
	peek(): T[] {
		return this.entries();
	}

	get value(): T[] {
		this.version.value;
		return this.entries();
	}

	has(id: string): boolean {
		this.version.value;
		return this.map.has(id);
	}

	get(id: string): T | null {
		this.version.value;
		return this.map.get(id) ?? null;
	}

	register(key: string, value: T): CleanupFunction {
		const unregister = (): void => { this.unregister(key, value); };
		const current: T | null = this.map.get(key) ?? null;
		if (current === value) { return unregister; }
		if (current !== null) {
			const entity: Entity = current!;
			if (entity.id == key) { this.runCleanup(current!); }
		}
		// A registration left under the entity's old id is a ghost: remove it.
		if (this.keys.has(value)) {
			const existing = this.keys.get(value) ?? key;
			if (existing != key && this.map.has(existing) && this.map.get(existing) === value) {
				this.map.delete(existing);
			}
		}
		this.map.set(key, value);
		this.keys.set(value, key);
		this.changed();
		const entity: Entity = value;
		this.cleanups.set(value, effects(entity.effects()));
		return unregister;
	}

	unregister(key: string, value: T): void {
		if (!this.map.has(key) || this.map.get(key) !== value) { return; }
		this.runCleanup(value);
		this.map.delete(key);
		this.keys.delete(value);
		this.changed();
	}

	destroy(): void {
		for (const entry of this.entries()) {
			this.runCleanup(entry);
			const entity: Entity = entry;
			entity.destroy();
		}
		this.map = new Map<string, T>();
		this.changed();
	}
}

function createDraggables(manager: DragDropManager, count: int32): Draggable[] {
	const list: Draggable[] = [];
	for (let i: int32 = 0; i < count; i += 1) {
		list.push(new Draggable({ id: `item-${i}`, register: false }, manager));
	}
	return list;
}

function timeToMountAndUnmount(count: int32): float64 {
	const manager = new DragDropManager();
	const registry = manager.registry.draggables;
	const draggables = createDraggables(manager, count);
	const start = performance.now();
	for (const draggable of draggables) { registry.register(draggable.id, draggable); }
	for (const draggable of draggables) { registry.unregister(draggable.id, draggable); }
	const elapsed = performance.now() - start;
	manager.destroy();
	return elapsed;
}

function fastest(count: int32): float64 {
	let best = timeToMountAndUnmount(count);
	for (let i: int32 = 1; i < 7; i += 1) { best = Math.min(best, timeToMountAndUnmount(count)); }
	return best;
}

test "registering and unregistering takes time linear in the number of entities" {
	fastest(1000);
	const ratio = fastest(8000) / fastest(1000);
	assert ratio < 24, `${ratio}`;
}

test "readers hear entities registered and unregistered" {
	const manager = new DragDropManager();
	const registry = manager.registry.draggables;
	const draggables = createDraggables(manager, 2);
	const first = draggables[0];
	const second = draggables[1];
	const sizes: int32[] = [];
	const dispose = effect((): CleanupFunction | null => {
		sizes.push(registry.value.length);
		return null;
	});
	registry.register(first.id, first);
	registry.register(second.id, second);
	registry.unregister(first.id, first);
	assert sizes.join(",") == "0,1,2,1", sizes.join(",");
	assert !registry.has(first.id);
	assert registry.get(second.id) === second;
	dispose();
	manager.destroy();
}

test "an entity registered under a new id leaves no entry under the old one" {
	const manager = new DragDropManager();
	const registry = manager.registry.draggables;
	const draggable = createDraggables(manager, 1)[0];
	registry.register("old", draggable);
	registry.register("new", draggable);
	assert !registry.has("old");
	assert registry.get("new") === draggable;
	assert registry.value.length == 1 && registry.value[0] === draggable;
	manager.destroy();
}
