// dnd-kit packages/solid/src/core/hooks/useDragDropMonitor.ts @5fb553a: a component under a
// DragDropProvider hears the manager's events while it is mounted.
import { onCleanup } from "../../../neon/src/core/cleanup";
import { createRoot } from "../../../neon/src/core/owner";
import { createSignal } from "../../../neon/src/core/signal";
import { flush } from "../../../neon/src/core/runtime";
import { Text } from "../../../neon/src/components/primitives";
import { element } from "../../../neon/src/macros/ui/element";
import { Show } from "../../../neon/src/macros/ui/flow";
import { mockHost, mockNode, render } from "../../../neon/src/render/host";
import { HostNode, NeonNode } from "../../../neon/src/render/hostTypes";
import { DragDropProvider, Handler, requireManager } from "./provider";
import {
	BeforeDragStartEvent,
	CollisionEvent,
	DragEndEvent,
	DragMoveEvent,
	DragOverEvent,
	DragStartEvent,
} from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { Draggable } from "../entities/draggable";

export interface DragDropEventHandlers {
	onBeforeDragStart?: Handler<BeforeDragStartEvent>;
	onCollision?: Handler<CollisionEvent>;
	onDragStart?: Handler<DragStartEvent>;
	onDragMove?: Handler<DragMoveEvent>;
	onDragOver?: Handler<DragOverEvent>;
	onDragEnd?: Handler<DragEndEvent>;
}

export function useDragDropMonitor(handlers: DragDropEventHandlers): void {
	const monitor = requireManager("useDragDropMonitor").monitor;
	const stops: (() => void)[] = [];
	const beforeDragStart = handlers.onBeforeDragStart;
	if (beforeDragStart !== null) { stops.push(monitor.onBeforeDragStart(beforeDragStart!)); }
	const collision = handlers.onCollision;
	if (collision !== null) { stops.push(monitor.onCollision(collision!)); }
	const dragStart = handlers.onDragStart;
	if (dragStart !== null) { stops.push(monitor.onDragStart(dragStart!)); }
	const dragMove = handlers.onDragMove;
	if (dragMove !== null) {
		stops.push(monitor.onDragMove((event: DragMoveEvent, manager: DragDropManager): Promise<void> | null => {
			dragMove!(event, manager);
			return null;
		}));
	}
	const dragOver = handlers.onDragOver;
	if (dragOver !== null) {
		stops.push(monitor.onDragOver((event: DragOverEvent, manager: DragDropManager): Promise<void> | null => {
			dragOver!(event, manager);
			return null;
		}));
	}
	const dragEnd = handlers.onDragEnd;
	if (dragEnd !== null) { stops.push(monitor.onDragEnd(dragEnd!)); }
	onCleanup(() => {
		for (const stop of stops) { stop(); }
	});
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function Watcher(props: { log: string[] }): NeonNode {
	useDragDropMonitor({
		onDragStart: (event: DragStartEvent, m: DragDropManager): void => {
			props.log.push(`start ${event.operation.source!.id}`);
		},
		onDragEnd: (event: DragEndEvent, m: DragDropManager): void => {
			props.log.push(`end ${event.operation.source!.id} ${event.canceled}`);
		},
	});
	return element(<Text>watching</Text>);
}

test "a mounted monitor hears the drag's events, and an unmounted one does not" {
	const manager = new DragDropManager();
	new Draggable({ id: "a", register: false }, manager).register();
	const log: string[] = [];
	const [shown, setShown] = createSignal<boolean>(true);
	createRoot((): void => {
		render(element(
			<DragDropProvider manager={manager}>
				<Show when={shown()}><Watcher log={log} /></Show>
			</DragDropProvider>
		), mockHost(), mockNode("root") as unknown as HostNode);
	});
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	manager.actions.stop({ canceled: true });
	await settle();
	assert log.join(",") == "start a,end a true", log.join(",");
	setShown(false);
	flush();
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	manager.actions.stop({});
	await settle();
	assert log.join(",") == "start a,end a true", log.join(",");
	manager.destroy();
}

test "a monitor outside a DragDropProvider is an error that names it" {
	let message = "";
	try {
		createRoot((): void => { useDragDropMonitor({}); });
	} catch (error) {
		message = (error as Error).message;
	}
	assert message.includes("useDragDropMonitor"), message;
}
