// dnd-kit dom/tests/keyboard-sensor.test.ts @5fb553a, "KeyboardSensor cleanup". The key-matching cases
// are in src/view/keys.ms. Neon events carry no preventDefault, so the reference's check that a later
// Tab is not prevented is that it reaches no drag.
import { keyboardSensor } from "./keyboardSensor";
import { ViewDraggable } from "./draggable";
import { FOCUS, KEY_DOWN } from "./keys";
import { MeasuredHost } from "./measuredHost";
import { neonEvent, NeonEvent } from "../../../neon/src/render/event";
import { autoScroller } from "../plugins/scrolling/autoScroller";
import { scrollerOf } from "../plugins/scrolling/scroller";
import { DragDropManager } from "../manager/manager";
import { DragEndEvent, DragMoveEvent } from "../manager/events";
import { Plugin, descriptor } from "../plugins/plugin";
import { Sensor } from "../sensors/sensor";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

function key(name: string): NeonEvent {
	const event = neonEvent(KEY_DOWN);
	event.key = name;
	return event;
}

test "cleans up after manager.actions.stop(), with the AutoScroller enabled or disabled, and after Escape" {
	const cases = [["stop", "false"], ["stop", "true"], ["Escape", "false"]];
	for (const entry of cases) {
		const end = entry[0];
		const wasDisabled = entry[1] == "true";
		const label = `${end} (AutoScroller initially disabled: ${wasDisabled})`;
		const manager = new DragDropManager({
			plugins: [descriptor<Plugin>(autoScroller)],
			sensors: [descriptor<Sensor>(keyboardSensor)],
		});
		try {
			scrollerOf(manager).disable();
			const plugin = manager.registry.plugins.get(autoScroller)!;
			if (wasDisabled) { plugin.disable(); }
			const element = new MeasuredHost().element(0, 0, 10, 10);
			const source = new ViewDraggable({ id: "draggable", register: false }, manager, element);
			source.register();
			const moves: int32[] = [0];
			const ends: int32[] = [0];
			manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
				moves[0] += 1;
				return null;
			});
			manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { ends[0] += 1; });
			element.dispatch(FOCUS, neonEvent(FOCUS));
			element.dispatch(KEY_DOWN, key("Enter"));
			await settle();
			assert manager.dragOperation.status.dragging, label;
			assert plugin.disabled, label;
			if (end == "Escape") {
				element.dispatch(KEY_DOWN, key("Escape"));
			} else {
				manager.actions.stop({});
			}
			const scrollerDisabled = plugin.disabled;
			await settle();
			const settledDisabled = plugin.disabled;
			element.dispatch(KEY_DOWN, key("Tab"));
			element.dispatch(KEY_DOWN, key("ArrowDown"));
			await settle();
			assert ends[0] == 1 && moves[0] == 0, `${label}: ends ${ends[0]} moves ${moves[0]}`;
			assert settledDisabled == wasDisabled, `${label}: settled ${settledDisabled}`;
			assert scrollerDisabled == wasDisabled, `${label}: right after the end ${scrollerDisabled}`;
		} finally {
			manager.destroy();
		}
	}
}
