// The geometry and status half of dnd-kit packages/dom/src/core/plugins/feedback/Feedback.ts @5fb553a:
// the drag's shape starts as the source element's rectangle and moves with the drag's transform, which
// is what collision detection reads, and the source is dragging from the next frame until the drop. Drawing the dragged item is the app's, through DragOverlay
// (src/components/dragOverlay.ms) or the source's own transform.
import { requestFrame, setFrameDriver, useManualFrames } from "../../../neon/src/animation/frame";
import { ViewDraggable } from "./draggable";
import { ViewDroppable } from "./droppable";
import { MeasuredHost } from "./measuredHost";
import { DraggableStatus } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { Rectangle } from "../geometry/rectangle";
import { Plugin, descriptor } from "../plugins/plugin";
import { CleanupFunction, effect, untracked } from "../state/reactive";

export class Feedback extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.registerEffect((): CleanupFunction | null => {
			const operation = manager.dragOperation;
			const source = operation.source;
			if (!operation.status.dragging || source === null || !(source! instanceof ViewDraggable)) {
				return null;
			}
			const element = (source! as ViewDraggable).element;
			if (element === null) { return null; }
			const initial = untracked<Rectangle | null>((): Rectangle | null => element!.rectangle());
			if (initial === null) { return null; }
			const draggable = source!;
			let disposed = false;
			if (untracked<DraggableStatus>((): DraggableStatus => draggable.status) == DraggableStatus.Idle) {
				// A quick release can start or finish dropping before the first frame.
				requestFrame((time: number): void => {
					if (!disposed && operation.status.dragging) { draggable.status = DraggableStatus.Dragging; }
				});
			}
			const stop = effect((): CleanupFunction | null => {
				const transform = operation.transform;
				operation.shape = initial!.translated(transform.x, transform.y);
				return null;
			});
			return () => {
				disposed = true;
				stop();
				draggable.status = DraggableStatus.Idle;
			};
		});
	}
}

export function feedback(manager: DragDropManager, options: unknown): Plugin {
	return new Feedback(manager, options);
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "the drag's shape starts on the source and follows the pointer into a droppable" {
	useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const source = new ViewDraggable({ id: "tab", register: false }, manager, measured.element(0, 0, 40, 20));
	source.register();
	new ViewDroppable({ id: "left", register: false }, manager, measured.element(0, 0, 100, 100)).register();
	new ViewDroppable({ id: "right", register: false }, manager, measured.element(100, 0, 100, 100)).register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	const operation = manager.dragOperation;
	assert operation.shape!.current.sameAs({ left: 0, top: 0, width: 40, height: 20 });
	assert operation.target!.id == "left";
	manager.actions.move({ to: { x: 150, y: 30 } });
	await settle();
	assert operation.shape!.current.sameAs({ left: 140, top: 20, width: 40, height: 20 });
	assert operation.target!.id == "right";
	manager.destroy();
	setFrameDriver(null);
}

test "the source is dragging from the frame after the drag starts until the drop" {
	const frames = useManualFrames();
	const measured = new MeasuredHost();
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(feedback)] });
	const source = new ViewDraggable({ id: "tab", register: false }, manager, measured.element(0, 0, 40, 20));
	source.register();
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	assert manager.dragOperation.status.dragging && !source.isDragging;
	frames.step(1);
	assert source.isDragging;
	manager.actions.stop({});
	await settle();
	assert !source.isDragging && source.status == DraggableStatus.Idle;
	assert manager.dragOperation.status.idle;
	manager.destroy();
	setFrameDriver(null);
}
