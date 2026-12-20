// dnd-kit packages/abstract/src/core/entities/entity/{entity,types}.ts @5fb553a.
import { DragDropManager } from "../manager/manager";
import { CleanupFunction, Effect, Reactive, batch, microtask } from "../state/reactive";

export type UniqueIdentifier = string;
export type Type = string;

export interface EntityInput {
	id: string;
	data?: unknown;
	disabled?: boolean;
	register?: boolean;
	effects?: () => Effect[];
}

let pendingIdChanges: Map<Entity, string> | null = null;

// An id written to an entity reaches the registry a microtask later, all ids
// written in the same turn together, so two entities can swap ids atomically.
export function idChangesPending(): boolean {
	return pendingIdChanges !== null;
}

function flushIdChanges(): void {
	const changes = pendingIdChanges;
	pendingIdChanges = null;
	if (changes === null) { return; }
	batch(() => {
		changes!.forEach((id: string, entity: Entity): void => {
			entity.commitId(id);
		});
	});
}

export class Entity {
	private managerCell: Reactive<DragDropManager | null>;
	private idCell: Reactive<string>;
	private disabledCell: Reactive<boolean>;
	private dataCell: Reactive<unknown>;
	private inputEffects: (() => Effect[]) | null;
	private previousId: string;

	constructor(input: EntityInput, manager: DragDropManager | null) {
		this.managerCell = new Reactive<DragDropManager | null>(manager);
		this.idCell = new Reactive<string>(input.id);
		this.disabledCell = new Reactive<boolean>(input.disabled ?? false);
		this.dataCell = new Reactive<unknown>(input.data);
		this.inputEffects = input.effects ?? null;
		this.previousId = input.id;
		if (manager !== null && (input.register ?? true)) {
			microtask(() => { this.register(); });
		}
	}

	get manager(): DragDropManager | null {
		return this.managerCell.value;
	}

	set manager(value: DragDropManager | null) {
		this.managerCell.value = value;
	}

	get id(): string {
		const committed = this.idCell.value;
		const changes = pendingIdChanges;
		if (changes !== null && changes!.has(this)) { return changes!.get(this)!; }
		return committed;
	}

	set id(value: string) {
		const changes = pendingIdChanges;
		const current = changes !== null && changes!.has(this)
			? changes!.get(this)!
			: this.idCell.peek();
		if (value == current) { return; }
		if (changes === null) {
			pendingIdChanges = new Map<Entity, string>();
			microtask(() => { flushIdChanges(); });
		}
		pendingIdChanges!.set(this, value);
	}

	commitId(id: string): void {
		this.idCell.value = id;
	}

	get data(): unknown {
		return this.dataCell.value;
	}

	set data(value: unknown) {
		this.dataCell.value = value;
	}

	get disabled(): boolean {
		return this.disabledCell.value;
	}

	set disabled(value: boolean) {
		this.disabledCell.value = value;
	}

	// Set up when the entity is registered and cleaned up when it is
	// unregistered; the first re-registers the entity when its id changes.
	effects(): Effect[] {
		const list: Effect[] = [
			(): CleanupFunction | null => {
				const id = this.id;
				const manager = this.manager;
				if (id == this.previousId) { return null; }
				this.previousId = id;
				if (manager !== null) { manager!.registry.register(this); }
				return () => {
					if (manager !== null) { manager!.registry.unregister(this); }
				};
			},
		];
		const extra = this.inputEffects;
		if (extra !== null) {
			for (const fn of extra!()) { list.push(fn); }
		}
		return list;
	}

	register(): CleanupFunction | null {
		const manager = this.manager;
		return manager === null ? null : manager!.registry.register(this);
	}

	unregister(): void {
		const manager = this.manager;
		if (manager !== null) { manager!.registry.unregister(this); }
	}

	destroy(): void {
		this.unregister();
	}
}
