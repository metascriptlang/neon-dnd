// dnd-kit packages/dom/src/core/plugins/selection/PreventSelection.ts @5fb553a. Text is not
// selectable under the app's root View while a drag runs; clearing a selection made before the drag
// waits on a Neon selection API.
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { Plugin, descriptor } from "./plugin";
import { styleInjectorOf } from "./styleInjector";
import { CleanupFunction } from "../state/reactive";

export class PreventSelection extends Plugin {
	private unregister: CleanupFunction;

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.unregister = styleInjectorOf(manager).register({ userSelect: "none" });
	}

	destroy(): void {
		this.unregister();
		super.destroy();
	}
}

export function preventSelection(manager: DragDropManager, options: unknown): Plugin {
	return new PreventSelection(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "text is not selectable while a drag runs" {
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(preventSelection)] });
	const injector = styleInjectorOf(manager);
	new Draggable({ id: "a", register: false }, manager).register();
	assert injector.style.userSelect === null;
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert injector.style.userSelect == "none";
	manager.actions.stop({});
	await settle();
	assert injector.style.userSelect === null;
	manager.destroy();
}
