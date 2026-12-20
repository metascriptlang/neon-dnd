// A Neon mock host whose Views measure where a test puts them, for tests that read layout.
import { DragElement } from "./element";
import { ViewHandle } from "../../../neon/src/components/primitives";
import { mockHost } from "../../../neon/src/render/host";
import { Host, HostNode, MeasureError, MeasureRect } from "../../../neon/src/render/hostTypes";

export class MeasuredHost {
	readonly host: Host = mockHost();
	rects: Map<HostNode, MeasureRect> = new Map<HostNode, MeasureRect>();

	constructor() {
		this.host.measureInWindow = (node: HostNode): Result<MeasureRect, MeasureError> => {
			const rect = this.rects.get(node) ?? null;
			return rect === null ? Result.err(MeasureError.NotMounted) : Result.ok(rect!);
		};
	}

	element(x: float64, y: float64, width: float64, height: float64): DragElement {
		const node = this.host.createElement("view");
		this.rects.set(node, { x, y, width, height });
		const element = new DragElement();
		element.view = new ViewHandle(this.host, node, (): boolean => true);
		return element;
	}

	move(element: DragElement, x: float64, y: float64): void {
		const node = element.view!.node;
		const rect = this.rects.get(node)!;
		this.rects.set(node, { ...rect, x, y });
	}

	// Places the View a DragElement's handlers were spread on.
	place(node: HostNode, x: float64, y: float64, width: float64, height: float64): void {
		this.rects.set(node, { x, y, width, height });
	}
}
