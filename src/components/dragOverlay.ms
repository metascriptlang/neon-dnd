// dnd-kit packages/solid/src/core/draggable/DragOverlay.tsx @5fb553a. While a drag has a source the
// children are drawn in Neon's top layer, a Portal, over the drag's shape: where the source was,
// moved by the drag. dnd-kit's Feedback plugin places its overlay the same way. `mount` passes to the
// Portal, for a host with no top layer of its own.
import { Accessor, accessor } from "../../../neon/src/core/signal";
import { ShowKeyedWith } from "../../../neon/src/macros/ui/flow";
import { HostNode, NeonNode } from "../../../neon/src/render/hostTypes";
import { Portal } from "../../../neon/src/render/portal";
import { Style } from "../../../neon/src/render/style";
import { requireManager } from "./provider";
import { Draggable } from "../entities/draggable";
import { Rectangle } from "../geometry/rectangle";

export interface DragOverlayProps {
	children: (source: Draggable) => NeonNode;
	disabled?: Accessor<boolean>;
	style?: Accessor<Style>;
	mount?: HostNode;
}

export function DragOverlay(props: DragOverlayProps): NeonNode {
	const operation = requireManager("DragOverlay").dragOperation;
	const disabled = props.disabled;
	const own = props.style;
	const shape = (): Rectangle | null => {
		const history = operation.shape;
		return history === null ? null : history!.current;
	};
	const shown = accessor<boolean>((): boolean =>
		operation.source !== null && shape() !== null && (disabled === null || !disabled!()));
	const placed = accessor<Style>((): Style => {
		const r = shape()!;
		const base: Style = own === null ? {} : own!();
		return { ...base, position: "absolute", left: r.left, top: r.top, width: r.width, height: r.height };
	});
	return ShowKeyedWith<Draggable>({
		when: shown,
		value: accessor<Draggable>((): Draggable => operation.source!),
		children: (source: Draggable): NeonNode => Portal({ mount: props.mount, style: placed, children: props.children(source) }),
	});
}
