// dnd-kit packages/solid/src/core/draggable/DragOverlay.tsx @5fb553a. While a drag has a source the
// children are drawn in Neon's top layer, a Portal, over the drag's shape: where the source was,
// moved by the drag. While mounted it tells the Feedback plugin, which then leaves the source View in
// place and animates the overlay at the drop. `mount` passes to the Portal, for a host with no top
// layer of its own.
import { onCleanup } from "../../../neon/src/core/cleanup";
import { createMemo } from "../../../neon/src/core/memo";
import { Accessor, accessor } from "../../../neon/src/core/signal";
import { ShowKeyedWith } from "../../../neon/src/macros/ui/flow";
import { HostNode, NeonNode } from "../../../neon/src/render/hostTypes";
import { Portal } from "../../../neon/src/render/portal";
import { Style } from "../../../neon/src/render/style";
import { inOverlay, requireManager } from "./provider";
import { Draggable } from "../entities/draggable";
import { Rectangle } from "../geometry/rectangle";
import { CleanupFunction, effect } from "../state/reactive";
import { DropAnimation, Feedback, feedback } from "../view/feedback";

export interface DragOverlayProps {
	children: (source: Draggable) => NeonNode;
	disabled?: Accessor<boolean>;
	style?: Accessor<Style>;
	mount?: HostNode;
	dropAnimation?: DropAnimation;
}

export function DragOverlay(props: DragOverlayProps): NeonNode {
	const manager = requireManager("DragOverlay");
	const operation = manager.dragOperation;
	const disabled = props.disabled;
	const dropAnimation = props.dropAnimation;
	const stop = effect((): CleanupFunction | null => {
		const plugin = manager.registry.plugins.get(feedback);
		if (plugin === null || (disabled !== null && disabled!())) { return null; }
		const shown = plugin! as Feedback;
		shown.overlay = true;
		shown.dropAnimation = dropAnimation;
		return () => {
			shown.overlay = false;
			shown.dropAnimation = null;
		};
	});
	onCleanup(() => { stop(); });
	const own = props.style;
	const shape = (): Rectangle | null => {
		const history = operation.shape;
		return history === null ? null : history!.current;
	};
	const shown = createMemo<boolean>((previous: boolean | null): boolean =>
		operation.source !== null && shape() !== null && (disabled === null || !disabled!()));
	const placed = accessor<Style>((): Style => {
		const r = shape()!;
		const base: Style = own === null ? {} : own!();
		return { ...base, position: "absolute", left: r.left, top: r.top, width: r.width, height: r.height };
	});
	return ShowKeyedWith<Draggable>({
		when: shown,
		value: accessor<Draggable>((): Draggable => operation.source!),
		children: (source: Draggable): NeonNode => Portal({ mount: props.mount, style: placed, children: inOverlay(props.children(source)) }),
	});
}
