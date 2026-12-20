// dnd-kit packages/dom/src/core/plugins/cursor/Cursor.ts @5fb553a.
import { Cursor as CursorStyle } from "../../../neon/src/render/style";
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { Plugin, configure, descriptor } from "./plugin";
import { styleInjectorOf } from "./styleInjector";
import { CleanupFunction } from "../state/reactive";

export const DEFAULT_DRAG_CURSOR: CursorStyle = "grabbing";

export class CursorOptions {
	readonly cursor: CursorStyle;

	constructor(cursor: CursorStyle = DEFAULT_DRAG_CURSOR) {
		this.cursor = cursor;
	}
}

// The cursor shown over the app's root View while a drag runs.
export class Cursor extends Plugin {
	private unregister: CleanupFunction;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		const cursor = options === null ? DEFAULT_DRAG_CURSOR : (options as CursorOptions).cursor;
		this.unregister = styleInjectorOf(manager).register({ cursor });
	}

	destroy(): void {
		this.unregister();
		super.destroy();
	}
}

export function cursor(manager: DragDropManager, options: unknown): Plugin {
	return new Cursor(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "the drag cursor shows while a drag runs and goes with the plugin" {
	const manager = new DragDropManager({ plugins: [configure<Plugin>(cursor, new CursorOptions("move"))] });
	const injector = styleInjectorOf(manager);
	new Draggable({ id: "a", register: false }, manager).register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert injector.style.cursor == "move";
	manager.plugins = [];
	assert injector.style.cursor === null;
	manager.destroy();
}

test "the default drag cursor is grabbing" {
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(cursor)] });
	new Draggable({ id: "a", register: false }, manager).register();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert styleInjectorOf(manager).style.cursor == "grabbing";
	manager.destroy();
}
