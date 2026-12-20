// dnd-kit packages/dom/src/plugins/debug/debug.ts @5fb553a. dnd-kit draws its debug boxes as DOM
// popovers; here the plugin reads them off the drag and DebugOverlay draws them in a Portal.
import { Accessor, accessor } from "../../../neon/src/core/signal";
import { createRoot } from "../../../neon/src/core/owner";
import { View, Text } from "../../../neon/src/components/primitives";
import { element } from "../../../neon/src/macros/ui/element";
import { For, Show } from "../../../neon/src/macros/ui/flow";
import { MockNode, mockHost, mockNode, render } from "../../../neon/src/render/host";
import { HostNode, NeonNode } from "../../../neon/src/render/hostTypes";
import { Portal } from "../../../neon/src/render/portal";
import { Style } from "../../../neon/src/render/style";
import { DragDropProvider, requireManager } from "../components/provider";
import { Draggable } from "../entities/draggable";
import { Droppable } from "../entities/droppable";
import { DragDropManager } from "../manager/manager";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { Plugin, descriptor } from "./plugin";

export enum DebugKind {
	Dragged,
	Droppable,
	Colliding,
	DropTarget,
}

export struct DebugBox {
	id: string;
	kind: DebugKind;
	rect: Rectangle;
}

export class Debug extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}

	// The drag's shape, then every measured droppable: the drop target, the next two collisions,
	// and the rest.
	get boxes(): DebugBox[] {
		const manager = this.manager;
		const operation = manager.dragOperation;
		const boxes: DebugBox[] = [];
		const source = operation.source;
		const shape = operation.shape;
		if (source !== null && shape !== null) {
			boxes.push({ id: source!.id, kind: DebugKind.Dragged, rect: shape!.current });
		}
		const colliding = manager.collisionObserver.collisions.slice(1, 3).map((c): string => c.id);
		for (const droppable of manager.registry.droppables.value) {
			const rect = droppable.shape;
			if (rect === null) { continue; }
			const kind = droppable.isDropTarget
				? DebugKind.DropTarget
				: colliding.includes(droppable.id) ? DebugKind.Colliding : DebugKind.Droppable;
			boxes.push({ id: droppable.id, kind, rect: rect! });
		}
		return boxes;
	}

	// The pointer while a drag runs.
	get pointer(): Point | null {
		const operation = this.manager.dragOperation;
		return operation.status.idle ? null : operation.position.current;
	}
}

export function debug(manager: DragDropManager, options: unknown): Plugin {
	return new Debug(manager, options);
}

export interface DebugColors {
	dragged: string;
	droppable: string;
	colliding: string;
	dropTarget: string;
	text: string;
	border: string;
	pointer: string;
}

export const DEBUG_COLORS: DebugColors = {
	dragged: "rgba(118, 190, 250, 0.5)",
	droppable: "rgba(0, 0, 0, 0.1)",
	colliding: "rgba(255, 193, 7, 0.5)",
	dropTarget: "rgba(13, 210, 36, 0.6)",
	text: "rgba(0, 0, 0, 0.5)",
	border: "rgba(0, 0, 0, 0.1)",
	pointer: "#000",
};

export const POINTER_CROSS_SIZE: float64 = 25;

export interface DebugOverlayProps {
	colors?: DebugColors;
	mount?: HostNode;
}

function colorOf(colors: DebugColors, kind: DebugKind): string {
	return match (kind) {
		DebugKind.Dragged => colors.dragged,
		DebugKind.Droppable => colors.droppable,
		DebugKind.Colliding => colors.colliding,
		DebugKind.DropTarget => colors.dropTarget,
	};
}

// Draws the Debug plugin's boxes over the app; the manager must list `debug` in its plugins.
export function DebugOverlay(props: DebugOverlayProps): NeonNode {
	const manager = requireManager("DebugOverlay");
	const found = manager.registry.plugins.get(debug);
	if (found === null) { throw new Error("DebugOverlay needs the debug plugin in the manager's plugins"); }
	const plugin = found! as Debug;
	const colors = props.colors ?? DEBUG_COLORS;
	const boxes = accessor<DebugBox[]>((): DebugBox[] => plugin.boxes);
	const box = (item: DebugBox): NeonNode => {
		const style: Style = {
			position: "absolute",
			left: item.rect.left,
			top: item.rect.top,
			width: item.rect.width,
			height: item.rect.height,
			alignItems: "center",
			justifyContent: "center",
			borderWidth: 1,
			borderColor: colors.border,
			backgroundColor: colorOf(colors, item.kind),
			pointerEvents: "none",
		};
		return element(<View style={style}><Text style={{ color: colors.text }}>{item.id}</Text></View>);
	};
	const line: Style = { position: "absolute", backgroundColor: colors.pointer, pointerEvents: "none" };
	const cross = (): NeonNode => element(
		<View style={{ position: "absolute", left: plugin.pointer?.x ?? 0, top: plugin.pointer?.y ?? 0, pointerEvents: "none" }}>
			<View style={{ ...line, width: POINTER_CROSS_SIZE, height: 1 }} />
			<View style={{ ...line, width: 1, height: POINTER_CROSS_SIZE }} />
		</View>
	);
	return Portal({
		mount: props.mount,
		style: accessor<Style>((): Style => ({ position: "absolute", left: 0, top: 0, pointerEvents: "none" })),
		children: element(
			<View>
				<For each={boxes()}>{(item: DebugBox, i: Accessor<number>): NeonNode => box(item)}</For>
				<Show when={plugin.pointer !== null}>{cross()}</Show>
			</View>
		),
	});
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function count(node: MockNode, tag: string): int32 {
	let n: int32 = node.tag == tag ? 1 : 0;
	for (const child of node.children) { n += count(child, tag); }
	return n;
}

test "the debug boxes mark the dragged shape, the drop target and the other droppables" {
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(debug)] });
	const plugin = manager.registry.plugins.get(debug)! as Debug;
	new Draggable({ id: "tab", register: false }, manager).register();
	const left = new Droppable({ id: "left", register: false }, manager);
	left.register();
	const right = new Droppable({ id: "right", register: false }, manager);
	right.register();
	const leftShape: Rectangle = { left: 0, top: 0, width: 100, height: 100 };
	const rightShape: Rectangle = { left: 100, top: 0, width: 100, height: 100 };
	left.shape = leftShape;
	right.shape = rightShape;
	assert plugin.pointer === null;
	manager.actions.start({ source: "tab", coordinates: { x: 10, y: 10 } });
	await settle();
	const shape: Rectangle = { left: 0, top: 0, width: 20, height: 20 };
	manager.dragOperation.shape = shape;
	await settle();
	const boxes = plugin.boxes;
	assert boxes.length == 3 && boxes[0].kind == DebugKind.Dragged && boxes[0].id == "tab";
	assert boxes[1].id == "left" && boxes[1].kind == DebugKind.DropTarget;
	assert boxes[2].kind == DebugKind.Droppable;
	assert plugin.pointer!.x == 10;
	manager.destroy();
}

test "DebugOverlay draws a box for each measured droppable" {
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(debug)] });
	const zone = new Droppable({ id: "zone", register: false }, manager);
	zone.register();
	const zoneShape: Rectangle = { left: 0, top: 0, width: 50, height: 50 };
	zone.shape = zoneShape;
	const host = mockHost();
	const root = mockNode("root");
	const mount = mockNode("mount");
	createRoot((): void => {
		render(element(
			<DragDropProvider manager={manager} plugins={[descriptor<Plugin>(debug)]}>
				<DebugOverlay mount={mount as unknown as HostNode} />
			</DragDropProvider>
		), host, root as unknown as HostNode);
	});
	assert count(mount, "text") >= 1;
	manager.destroy();
}
