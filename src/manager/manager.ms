// dnd-kit packages/abstract/src/core/manager/manager.ts @5fb553a.
import { DragActions } from "./actions";
import { ActionState } from "./completion";
import { DragDropMonitor } from "./events";
import { DragOperation, DragOperationSnapshot } from "./operation";
import { DragDropRegistry } from "./registry";
import { Renderer, defaultRenderer } from "./renderer";
import { CollisionObserver } from "../collision/observer";
import { collisionNotifier } from "../collision/notifier";
import { CollisionState } from "../collision/state";
import { Modifier } from "../modifiers/modifier";
import { Plugin, PluginDescriptor, PluginFactory, configure, descriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";
import { Draggable } from "../entities/draggable";
import { Point } from "../geometry/point";
import { CleanupFunction, batch, effect, untracked } from "../state/reactive";

export interface DragDropManagerInput {
	plugins?: PluginDescriptor<Plugin>[];
	sensors?: PluginDescriptor<Sensor>[];
	modifiers?: PluginDescriptor<Modifier>[];
	renderer?: Renderer;
}

export class DragDropManager {
	readonly actionState: ActionState;
	readonly collisionState: CollisionState;
	readonly registry: DragDropRegistry;
	readonly monitor: DragDropMonitor;
	renderer: Renderer;
	readonly actions: DragActions;
	readonly dragOperation: DragOperation;
	readonly collisionObserver: CollisionObserver;
	private stopModifiers: CleanupFunction | null = null;

	constructor(config: DragDropManagerInput = {}) {
		this.actionState = new ActionState();
		this.collisionState = new CollisionState(this);
		this.registry = new DragDropRegistry(this);
		this.monitor = new DragDropMonitor(this);
		this.renderer = config.renderer ?? defaultRenderer;
		this.actions = new DragActions(this);
		this.dragOperation = new DragOperation(this);
		this.collisionObserver = new CollisionObserver(this);
		const plugins: PluginDescriptor<Plugin>[] = [descriptor<Plugin>(collisionNotifier)];
		const extra = config.plugins;
		if (extra !== null) {
			for (const entry of extra!) { plugins.push(entry); }
		}
		this.plugins = plugins;
		const modifiers = config.modifiers;
		this.modifiers = modifiers === null ? [] : modifiers!;
		const sensors = config.sensors;
		this.sensors = sensors === null ? [] : sensors!;
		this.stopModifiers = effect((): CleanupFunction | null => {
			const operation = this.dragOperation;
			const current = untracked<Modifier[]>((): Modifier[] => operation.modifiers);
			const shared = this.modifiers;
			for (const modifier of current) {
				if (!shared.includes(modifier)) { modifier.destroy(); }
			}
			const source = operation.source;
			const own = source === null ? null : source!.modifiers;
			operation.modifiers = own === null
				? shared
				: own!.map((entry: PluginDescriptor<Modifier>): Modifier => entry.plugin(this, entry.options));
			return null;
		});
	}

	get plugins(): Plugin[] {
		return this.registry.plugins.values;
	}

	set plugins(entries: PluginDescriptor<Plugin>[]) {
		this.registry.plugins.values = entries;
	}

	get modifiers(): Modifier[] {
		return this.registry.modifiers.values;
	}

	set modifiers(entries: PluginDescriptor<Modifier>[]) {
		this.registry.modifiers.values = entries;
	}

	get sensors(): Sensor[] {
		return this.registry.sensors.values;
	}

	set sensors(entries: PluginDescriptor<Sensor>[]) {
		this.registry.sensors.values = entries;
	}

	setActionRenderer(renderer: Renderer | null): void {
		this.actionState.renderer = renderer;
	}

	destroy(): void {
		const stopModifiers = this.stopModifiers;
		if (stopModifiers !== null) { stopModifiers!(); }
		try {
			if (!this.dragOperation.status.idle) { this.actions.stop({ canceled: true }); }
		} finally {
			for (const modifier of this.dragOperation.modifiers) { modifier.destroy(); }
			this.registry.destroy();
			this.collisionObserver.destroy();
			const session = this.actionState.session;
			if (session !== null) { session!.reset(); }
		}
	}
}

class ClampXModifier extends Modifier {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	apply(operation: DragOperationSnapshot): Point {
		return { x: 0, y: operation.transform.y };
	}
}

class ClampYModifier extends Modifier {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	apply(operation: DragOperationSnapshot): Point {
		return { x: operation.transform.x, y: 0 };
	}
}

const clampX: PluginFactory<Modifier> = (manager: DragDropManager, options: unknown): Modifier =>
	new ClampXModifier(manager, options);

const clampY: PluginFactory<Modifier> = (manager: DragDropManager, options: unknown): Modifier =>
	new ClampYModifier(manager, options);

class Destroys {
	count: int32 = 0;
}

class TrackedModifier extends ClampXModifier {
	private destroys: Destroys;

	constructor(manager: DragDropManager, options: unknown, destroys: Destroys) {
		super(manager, options);
		this.destroys = destroys;
	}

	destroy(): void {
		this.destroys.count += 1;
		super.destroy();
	}
}

function tracked(destroys: Destroys): PluginFactory<Modifier> {
	return (manager: DragDropManager, options: unknown): Modifier =>
		new TrackedModifier(manager, options, destroys);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function dragTo(manager: DragDropManager, source: Draggable, to: Point): void {
	manager.actions.start({ source, coordinates: { x: 0, y: 0 } });
	batch(() => { manager.dragOperation.position.current = to; });
}

test "the manager's modifiers apply when the draggable has none" {
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(clampX)] });
	const draggable = new Draggable({ id: "d1", register: false }, manager);
	draggable.register();
	dragTo(manager, draggable, { x: 100, y: 50 });
	assert manager.dragOperation.transform.equals({ x: 0, y: 50 });
	draggable.destroy();
	manager.destroy();
}

test "the manager's configured modifiers apply" {
	const manager = new DragDropManager({ modifiers: [configure<Modifier>(clampX, null)] });
	const draggable = new Draggable({ id: "d1", register: false }, manager);
	draggable.register();
	dragTo(manager, draggable, { x: 100, y: 50 });
	assert manager.dragOperation.transform.equals({ x: 0, y: 50 });
	draggable.destroy();
	manager.destroy();
}

test "a draggable's modifiers take precedence over the manager's" {
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(clampX)] });
	const draggable = new Draggable(
		{ id: "d1", modifiers: [descriptor<Modifier>(clampY)], register: false },
		manager,
	);
	draggable.register();
	dragTo(manager, draggable, { x: 100, y: 50 });
	assert manager.dragOperation.transform.equals({ x: 100, y: 0 });
	draggable.destroy();
	manager.destroy();
}

test "starting a drag does not destroy the manager's modifiers" {
	const destroys = new Destroys();
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(tracked(destroys))] });
	const draggable = new Draggable({ id: "d1", register: false }, manager);
	draggable.register();
	manager.actions.start({ source: draggable, coordinates: { x: 0, y: 0 } });
	assert destroys.count == 0;
	draggable.destroy();
	manager.destroy();
}

test "stopping a drag does not destroy the manager's modifiers" {
	const destroys = new Destroys();
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(tracked(destroys))] });
	const draggable = new Draggable({ id: "d1", register: false }, manager);
	draggable.register();
	manager.actions.start({ source: draggable, coordinates: { x: 0, y: 0 } });
	manager.actions.stop();
	await settle();
	assert destroys.count == 0;
	draggable.destroy();
	manager.destroy();
}

test "the manager's modifiers keep working across drags" {
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(clampX)] });
	const draggable = new Draggable({ id: "d1", register: false }, manager);
	draggable.register();
	dragTo(manager, draggable, { x: 100, y: 50 });
	assert manager.dragOperation.transform.equals({ x: 0, y: 50 });
	manager.actions.stop();
	await settle();
	dragTo(manager, draggable, { x: 200, y: 75 });
	assert manager.dragOperation.transform.equals({ x: 0, y: 75 });
	draggable.destroy();
	manager.destroy();
}

test "changing a draggable's modifiers mid-drag destroys the drag's own instances" {
	const destroys = new Destroys();
	const manager = new DragDropManager({});
	const draggable = new Draggable(
		{ id: "d1", modifiers: [descriptor<Modifier>(tracked(destroys))], register: false },
		manager,
	);
	draggable.register();
	manager.actions.start({ source: draggable, coordinates: { x: 0, y: 0 } });
	assert destroys.count == 0;
	draggable.modifiers = [descriptor<Modifier>(clampY)];
	assert destroys.count == 1;
	draggable.destroy();
	manager.destroy();
}

test "clearing a draggable's modifiers mid-drag destroys its instances for the manager's" {
	const destroys = new Destroys();
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(clampY)] });
	const draggable = new Draggable(
		{ id: "d1", modifiers: [descriptor<Modifier>(tracked(destroys))], register: false },
		manager,
	);
	draggable.register();
	manager.actions.start({ source: draggable, coordinates: { x: 0, y: 0 } });
	assert destroys.count == 0;
	draggable.modifiers = null;
	assert destroys.count == 1;
	const to: Point = { x: 100, y: 50 };
	batch(() => { manager.dragOperation.position.current = to; });
	assert manager.dragOperation.transform.equals({ x: 100, y: 0 });
	draggable.destroy();
	manager.destroy();
}

test "dragging another draggable does not destroy the manager's modifiers" {
	const destroys = new Destroys();
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(tracked(destroys))] });
	const a = new Draggable({ id: "a", register: false }, manager);
	const b = new Draggable({ id: "b", register: false }, manager);
	a.register();
	b.register();
	manager.actions.start({ source: a, coordinates: { x: 0, y: 0 } });
	manager.actions.stop();
	await settle();
	assert destroys.count == 0;
	dragTo(manager, b, { x: 100, y: 50 });
	assert manager.dragOperation.transform.equals({ x: 0, y: 50 });
	assert destroys.count == 0;
	a.destroy();
	b.destroy();
	manager.destroy();
}
