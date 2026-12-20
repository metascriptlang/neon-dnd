// dnd-kit packages/abstract/src/modifiers/snap.ts @5fb553a. dnd-kit's `size` is a number or {x, y};
// here it is always the two sizes.
import { Modifier } from "./modifier";
import { Point } from "../geometry/point";
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { PluginFactory } from "../plugins/plugin";

export class SnapOptions {
	x: float64;
	y: float64;

	constructor(x: float64, y: float64) {
		this.x = x;
		this.y = y;
	}
}

const DEFAULT_SIZE: float64 = 20;

export class SnapModifier extends Modifier {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	apply(operation: DragOperationSnapshot): Point {
		const transform = operation.transform;
		const options = this.options === null ? null : this.options as SnapOptions;
		const x = options === null ? DEFAULT_SIZE : options!.x;
		const y = options === null ? DEFAULT_SIZE : options!.y;
		return {
			x: Math.ceil(transform.x / x) * x,
			y: Math.ceil(transform.y / y) * y,
		};
	}
}

export const snapModifier: PluginFactory<Modifier> = (
	manager: DragDropManager,
	options: unknown,
): Modifier => new SnapModifier(manager, options);
