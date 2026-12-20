// dnd-kit packages/abstract/src/core/modifiers/modifier.ts @5fb553a.
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { Plugin, PluginDescriptor } from "../plugins/plugin";
import { Point } from "../geometry/point";

export type ModifierDescriptor = PluginDescriptor<Modifier>;

// Transforms the drag's movement; the base leaves it unchanged.
export class Modifier extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	apply(operation: DragOperationSnapshot): Point {
		return operation.transform;
	}
}
