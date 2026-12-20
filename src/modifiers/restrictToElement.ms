// dnd-kit packages/dom/src/modifiers/RestrictToElement.ts @5fb553a. The bounds are a DragElement's
// View, measured when the drag starts and whenever Neon lays that View out.
import { restrictShapeToBoundingRectangle } from "./boundingRectangle";
import { Modifier } from "./modifier";
import { DragElement, LAYOUT } from "../view/element";
import { MeasuredHost } from "../view/measuredHost";
import { neonEvent } from "../../../neon/src/render/event";
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { DragOperation, DragOperationSnapshot } from "../manager/operation";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { PluginFactory, configure } from "../plugins/plugin";
import { CleanupFunction, Reactive } from "../state/reactive";

export type BoundsElement = (operation: DragOperation) => DragElement | null;

export class RestrictToElementOptions {
	readonly element: BoundsElement;

	constructor(element: BoundsElement) {
		this.element = element;
	}

	static of(element: DragElement): RestrictToElementOptions {
		return new RestrictToElementOptions((operation: DragOperation): DragElement | null => element);
	}
}

// The shape centred on where the drag started, at its current size: what dnd-kit's restricting
// modifiers hold inside their bounds.
export function restrictedShape(operation: DragOperationSnapshot): Rectangle | null {
	const shape = operation.shape;
	if (shape === null) { return null; }
	const width = shape!.current.width;
	const height = shape!.current.height;
	const center = shape!.initial.center();
	return { left: center.x - width / 2, top: center.y - height / 2, width, height };
}

export class RestrictToElement extends Modifier {
	private bounds: Reactive<Rectangle | null> = new Reactive<Rectangle | null>(null);

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.registerEffect((): CleanupFunction | null => {
			if (this.options === null) { return null; }
			const operation = manager.dragOperation;
			if (!operation.status.initialized) { return null; }
			const target = (this.options as RestrictToElementOptions).element(operation);
			if (target === null) { return null; }
			const measure = (): void => { this.bounds.value = target!.rectangle(); };
			measure();
			const stop = target!.listen(LAYOUT, (): void => { measure(); });
			return () => {
				stop();
				this.bounds.value = null;
			};
		});
	}

	apply(operation: DragOperationSnapshot): Point {
		const bounds = this.bounds.value;
		const shape = restrictedShape(operation);
		if (bounds === null || shape === null) { return operation.transform; }
		return restrictShapeToBoundingRectangle(shape!, operation.transform, bounds!);
	}
}

export const restrictToElement: PluginFactory<Modifier> = (
	manager: DragDropManager,
	options: unknown,
): Modifier => new RestrictToElement(manager, options);

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "the drag stays inside the element's View, and follows it when it is laid out again" {
	const measured = new MeasuredHost();
	const bounds = measured.element(0, 0, 100, 100);
	const manager = new DragDropManager({
		modifiers: [configure<Modifier>(restrictToElement, RestrictToElementOptions.of(bounds))],
	});
	new Draggable({ id: "a", register: false }, manager).register();
	const operation = manager.dragOperation;
	manager.actions.start({ source: "a", coordinates: { x: 20, y: 20 } });
	await settle();
	const shape: Rectangle = { left: 10, top: 10, width: 20, height: 20 };
	operation.shape = shape;
	manager.actions.move({ to: { x: 300, y: 50 } });
	await settle();
	assert operation.transform.x == 70 && operation.transform.y == 30;
	measured.place(bounds.view!.node, 0, 0, 200, 100);
	bounds.handlers.onLayout(neonEvent(LAYOUT));
	assert operation.transform.x == 170;
	manager.destroy();
}

test "with no element the drag is not restricted" {
	const manager = new DragDropManager({
		modifiers: [configure<Modifier>(
			restrictToElement,
			new RestrictToElementOptions((operation: DragOperation): DragElement | null => null),
		)],
	});
	new Draggable({ id: "a", register: false }, manager).register();
	const operation = manager.dragOperation;
	manager.actions.start({ source: "a", coordinates: { x: 20, y: 20 } });
	await settle();
	const shape: Rectangle = { left: 10, top: 10, width: 20, height: 20 };
	operation.shape = shape;
	manager.actions.move({ to: { x: 300, y: 50 } });
	await settle();
	assert operation.transform.x == 280;
	manager.destroy();
}
