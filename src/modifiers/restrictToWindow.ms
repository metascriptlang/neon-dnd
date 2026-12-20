// dnd-kit packages/dom/src/modifiers/RestrictToWindow.ts @5fb553a. The bounds are Neon's main
// window, in the window points shapes are measured in.
import { restrictShapeToBoundingRectangle } from "./boundingRectangle";
import { Modifier } from "./modifier";
import { restrictedShape } from "./restrictToElement";
import { publishWindow, useMainWindowDimensions } from "../../../neon/src/render/environment";
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { PluginFactory, descriptor } from "../plugins/plugin";
import { CleanupFunction, Reactive } from "../state/reactive";

export class RestrictToWindow extends Modifier {
	private bounds: Reactive<Rectangle | null> = new Reactive<Rectangle | null>(null);

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		const size = useMainWindowDimensions();
		this.registerEffect((): CleanupFunction | null => {
			if (manager.dragOperation.status.idle) { return null; }
			const window = size();
			const bounds: Rectangle = { left: 0, top: 0, width: window.width, height: window.height };
			this.bounds.value = bounds;
			return null;
		});
	}

	apply(operation: DragOperationSnapshot): Point {
		const bounds = this.bounds.value;
		const shape = restrictedShape(operation);
		if (bounds === null || shape === null) { return operation.transform; }
		return restrictShapeToBoundingRectangle(shape!, operation.transform, bounds!);
	}
}

export const restrictToWindow: PluginFactory<Modifier> = (
	manager: DragDropManager,
	options: unknown,
): Modifier => new RestrictToWindow(manager, options);

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "the drag stays inside the window, and follows it when it is resized" {
	publishWindow(100, 100);
	const manager = new DragDropManager({ modifiers: [descriptor<Modifier>(restrictToWindow)] });
	new Draggable({ id: "a", register: false }, manager).register();
	const operation = manager.dragOperation;
	manager.actions.start({ source: "a", coordinates: { x: 20, y: 20 } });
	await settle();
	const shape: Rectangle = { left: 10, top: 10, width: 20, height: 20 };
	operation.shape = shape;
	manager.actions.move({ to: { x: -300, y: 500 } });
	await settle();
	assert operation.transform.x == -10 && operation.transform.y == 70;
	publishWindow(100, 300);
	assert operation.transform.y == 270;
	manager.destroy();
}
