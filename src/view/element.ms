// What dnd-kit's DOM layer reads from an Element, over a Neon View: the listeners a sensor adds, fed
// by the handlers the View spreads (`<View {...element.handlers}>`, as PanResponder's panHandlers
// are), and the View's rectangle in window points. A press's touch stream is the one Neon follows
// past the View's edge on every host, so it stands for dnd-kit's document-level pointer listeners.
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
import { ViewHandle } from "../../../neon/src/components/primitives";
import { Rectangle } from "../geometry/rectangle";
import { CleanupFunction, Reactive } from "../state/reactive";
import { BLUR, FOCUS, KEY_DOWN } from "./keys";

export type ElementListener = (event: NeonEvent) => void;

export const POINTER_DOWN = "touchstart";
export const POINTER_MOVE = "touchmove";
export const POINTER_UP = "touchend";
export const POINTER_CANCEL = "touchcancel";
export const LAYOUT = "layout";

// A Neon event as the `unknown` an activation constraint, activatorEvent or
// nativeEvent carries: NeonEvent is an interface, with no runtime identity to
// cast back to.
export class PointerInput {
	readonly event: NeonEvent;
	constructor(event: NeonEvent) { this.event = event; }
}

export interface ElementHandlers {
	ref: (view: ViewHandle) => void;
	onTouchStart: (event: NeonEvent) => void;
	onTouchMove: (event: NeonEvent) => void;
	onTouchEnd: (event: NeonEvent) => void;
	onTouchCancel: (event: NeonEvent) => void;
	onMoveShouldSetResponder: (event: NeonEvent) => boolean;
	onResponderTerminationRequest: (event: NeonEvent) => boolean;
	onResponderTerminate: (event: NeonEvent) => void;
	onLayout: (event: NeonEvent) => void;
	onKeyDown: (event: NeonEvent) => void;
	onFocus: (event: NeonEvent) => void;
	onBlur: (event: NeonEvent) => void;
}

class Entry {
	type: string;
	listener: ElementListener;
	constructor(type: string, listener: ElementListener) {
		this.type = type;
		this.listener = listener;
	}
}

export class DragElement {
	private viewCell: Reactive<ViewHandle | null> = new Reactive<ViewHandle | null>(null);
	private entries: Entry[] = [];
	private captures: int32 = 0;
	readonly handlers: ElementHandlers;

	constructor() {
		this.handlers = {
			ref: (view: ViewHandle): void => { this.view = view; },
			onTouchStart: (event: NeonEvent): void => { this.dispatch(POINTER_DOWN, event); },
			onTouchMove: (event: NeonEvent): void => { this.dispatch(POINTER_MOVE, event); },
			onTouchEnd: (event: NeonEvent): void => { this.dispatch(POINTER_UP, event); },
			onTouchCancel: (event: NeonEvent): void => { this.dispatch(POINTER_CANCEL, event); },
			onMoveShouldSetResponder: (event: NeonEvent): boolean => this.captured,
			onResponderTerminationRequest: (event: NeonEvent): boolean => !this.captured,
			onResponderTerminate: (event: NeonEvent): void => { this.dispatch(POINTER_CANCEL, event); },
			onLayout: (event: NeonEvent): void => { this.dispatch(LAYOUT, event); },
			onKeyDown: (event: NeonEvent): void => { this.dispatch(KEY_DOWN, event); },
			onFocus: (event: NeonEvent): void => { this.dispatch(FOCUS, event); },
			onBlur: (event: NeonEvent): void => { this.dispatch(BLUR, event); },
		};
	}

	get view(): ViewHandle | null {
		return this.viewCell.value;
	}

	set view(value: ViewHandle | null) {
		this.viewCell.value = value;
	}

	listen(type: string, listener: ElementListener): CleanupFunction {
		const entry = new Entry(type, listener);
		this.entries = [...this.entries, entry];
		return () => {
			this.entries = this.entries.filter((e: Entry): boolean => e !== entry);
		};
	}

	dispatch(type: string, event: NeonEvent): void {
		for (const entry of this.entries) {
			if (entry.type == type) { entry.listener(event); }
		}
	}

	// dnd-kit's setPointerCapture: while held, the View claims the touch from
	// a pressable or a scroll view under it, and no other responder takes it.
	capture(): CleanupFunction {
		this.captures += 1;
		let released = false;
		return () => {
			if (released) { return; }
			released = true;
			this.captures -= 1;
		};
	}

	get captured(): boolean {
		return this.captures > 0;
	}

	// The View's rectangle in window points, the space Neon's pointer
	// coordinates are in; null before the View mounts.
	rectangle(): Rectangle | null {
		const view = this.view;
		if (view === null) { return null; }
		const r = view!.getBoundingClientRect();
		return { left: r.x, top: r.y, width: r.width, height: r.height };
	}
}

function touch(type: string, x: float64, y: float64): NeonEvent {
	const event = neonEvent(type);
	event.x = x;
	event.y = y;
	return event;
}

test "a listener hears its own type until it is removed" {
	const element = new DragElement();
	const heard: string[] = [];
	const stop = element.listen(POINTER_MOVE, (event: NeonEvent): void => {
		heard.push(event.x.toString());
	});
	element.handlers.onTouchStart(touch(POINTER_DOWN, 1, 0));
	element.handlers.onTouchMove(touch(POINTER_MOVE, 2, 0));
	stop();
	element.handlers.onTouchMove(touch(POINTER_MOVE, 3, 0));
	assert heard.join(",") == "2";
}

test "a captured element claims the touch and refuses to give it up" {
	const element = new DragElement();
	const event = touch(POINTER_MOVE, 0, 0);
	assert !element.handlers.onMoveShouldSetResponder(event);
	assert element.handlers.onResponderTerminationRequest(event);
	const release = element.capture();
	assert element.handlers.onMoveShouldSetResponder(event);
	assert !element.handlers.onResponderTerminationRequest(event);
	release();
	release();
	assert !element.captured;
}

test "a responder taking the touch away cancels it" {
	const element = new DragElement();
	let canceled = false;
	element.listen(POINTER_CANCEL, (event: NeonEvent): void => { canceled = true; });
	element.handlers.onResponderTerminate(touch("responderterminate", 0, 0));
	assert canceled;
}

test "a View's key and focus events reach the listeners a keyboard sensor adds" {
	const element = new DragElement();
	const heard: string[] = [];
	for (const type of [KEY_DOWN, FOCUS, BLUR]) {
		element.listen(type, (event: NeonEvent): void => { heard.push(type); });
	}
	element.handlers.onFocus(neonEvent(FOCUS));
	element.handlers.onKeyDown(neonEvent(KEY_DOWN));
	element.handlers.onBlur(neonEvent(BLUR));
	assert heard.join(",") == "focus,keydown,blur";
}
