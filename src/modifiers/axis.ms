// dnd-kit packages/abstract/src/modifiers/axis.ts @5fb553a. dnd-kit's axis 'x' is Axis.Horizontal here.
import { Modifier, ModifierDescriptor } from "./modifier";
import { Axis, Point } from "../geometry/point";
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { PluginFactory, configure } from "../plugins/plugin";

export class AxisOptions {
	axis: Axis;
	value: float64;

	constructor(axis: Axis, value: float64) {
		this.axis = axis;
		this.value = value;
	}
}

export class AxisModifier extends Modifier {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	apply(operation: DragOperationSnapshot): Point {
		const transform = operation.transform;
		if (this.options === null) { return transform; }
		const options = this.options as AxisOptions;
		return match (options.axis) {
			Axis.Horizontal => ({ ...transform, x: options.value }),
			Axis.Vertical => ({ ...transform, y: options.value }),
		};
	}
}

export const axisModifier: PluginFactory<Modifier> = (
	manager: DragDropManager,
	options: unknown,
): Modifier => new AxisModifier(manager, options);

export const restrictToVerticalAxis: ModifierDescriptor =
	configure<Modifier>(axisModifier, new AxisOptions(Axis.Horizontal, 0));

export const restrictToHorizontalAxis: ModifierDescriptor =
	configure<Modifier>(axisModifier, new AxisOptions(Axis.Vertical, 0));
