// dnd-kit packages/dom/src/core/plugins/scrolling/ScrollListener.ts @5fb553a. A scroll of a
// registered ScrollView during a drag measures the droppables again, since a View moved by a
// scroll is not laid out again and reports no onLayout.
import { ScrollElement } from "./scrollElement";
import { scrollView, scrollerOf } from "./scroller";
import { refreshCollisionGeometry } from "../collisionGeometry";
import { ViewDroppable } from "../../view/droppable";
import { MeasuredHost } from "../../view/measuredHost";
import { neonEvent } from "../../../../neon/src/render/event";
import { Draggable } from "../../entities/draggable";
import { DragDropManager } from "../../manager/manager";
import { Rectangle } from "../../geometry/rectangle";
import { CorePlugin, Plugin, descriptor } from "../plugin";
import { CleanupFunction } from "../../state/reactive";

export class ScrollListener extends CorePlugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		const scroller = scrollerOf(manager);
		const handleScroll = (): void => {
			refreshCollisionGeometry(manager);
			manager.collisionObserver.forceUpdate(false);
		};
		this.registerEffect((): CleanupFunction | null => {
			if (!manager.dragOperation.status.dragging) { return null; }
			const stops = scroller.elements.map((element: ScrollElement): CleanupFunction => element.onScrolled(handleScroll));
			return () => {
				for (const stop of stops) { stop(); }
			};
		});
	}
}

export function scrollListener(manager: DragDropManager, options: unknown): Plugin {
	return new ScrollListener(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "scrolling a registered ScrollView during a drag moves the drop target" {
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(scrollListener)] });
	const list = scrollView(measured, 0, 0, 100, 100, 500);
	scrollerOf(manager).register(list);
	new Draggable({ id: "a", register: false }, manager).register();
	const first = measured.element(0, 0, 100, 50);
	const second = measured.element(0, 50, 100, 50);
	new ViewDroppable({ id: "first", register: false }, manager, first).register();
	new ViewDroppable({ id: "second", register: false }, manager, second).register();
	const operation = manager.dragOperation;
	manager.actions.start({ source: "a", coordinates: { x: 50, y: 20 } });
	await settle();
	const shape: Rectangle = { left: 45, top: 15, width: 10, height: 10 };
	operation.shape = shape;
	await settle();
	assert operation.target!.id == "first";
	measured.move(first, 0, -50);
	measured.move(second, 0, 0);
	list.handlers.onScroll(neonEvent("scroll"));
	await settle();
	assert operation.target!.id == "second";
	manager.destroy();
}
