// dnd-kit packages/abstract/src/core/entities/entity/registry.ts @5fb553a.
import { Entity } from "./entity";
import { CleanupFunction, Reactive, effects } from "../state/reactive";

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
