// dnd-kit packages/dom/src/core/sensors/keyboard/KeyboardSensor.helpers.ts @5fb553a, and the key and
// focus events a DragElement carries from its View's onKeyDown, onFocus and onBlur.
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";

export const KEY_DOWN = "keydown";
export const FOCUS = "focus";
export const BLUR = "blur";

// A key event as the `unknown` an activatorEvent or nativeEvent carries, told
// apart from a PointerInput by its class.
export class KeyboardInput {
	readonly event: NeonEvent;
	constructor(event: NeonEvent) { this.event = event; }
}

const NAMED_KEYS = [
	"alt", "altgraph", "backspace", "capslock", "control", "delete", "end",
	"enter", "escape", "home", "insert", "meta", "pagedown", "pageup", "pause",
	"printscreen", "shift", "space", "tab", "arrowdown", "arrowleft",
	"arrowright", "arrowup", "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8",
	"f9", "f10", "f11", "f12",
];

function between(c: string, low: string, high: string): boolean {
	return c >= low && c <= high;
}

export function normalizeKey(key: string): string {
	if (key == " " || key == "Spacebar") { return "space"; }
	if (key.length == 4 && key.startsWith("Key") && between(key.charAt(3), "A", "Z")) {
		return key.charAt(3).toLowerCase();
	}
	if (key.length == 6 && key.startsWith("Digit") && between(key.charAt(5), "0", "9")) {
		return key.charAt(5);
	}
	if (key.length == 1) { return key.toLowerCase(); }
	const lower = key.toLowerCase();
	return NAMED_KEYS.includes(lower) ? lower : key;
}

export function isKeyboardKey(event: NeonEvent, codes: string[]): boolean {
	const key = normalizeKey(event.key);
	return codes.some((code: string): boolean => normalizeKey(code) == key);
}

function pressed(key: string, code: string = ""): NeonEvent {
	const event = neonEvent(KEY_DOWN);
	event.key = key;
	event.code = code;
	return event;
}

// dnd-kit dom/tests/keyboard-sensor.test.ts "KeyboardSensor key matching".
test "uses the logical keyboard key instead of the physical code" {
	assert isKeyboardKey(pressed("Escape", "CapsLock"), ["Escape"]);
	assert !isKeyboardKey(pressed("CapsLock", "Escape"), ["Escape"]);
}

test "keeps Space as an alias when matching the key" {
	assert isKeyboardKey(pressed(" ", "KeyA"), ["Space", "Enter"]);
	assert !isKeyboardKey(pressed("a", "Space"), ["Space", "Enter"]);
}

test "normalizes printable character keys for configured movement keys" {
	const event = pressed("W", "KeyW");
	event.shiftKey = true;
	assert isKeyboardKey(event, ["w"]);
}

test "keeps Key* and Digit* aliases for legacy code configs" {
	assert isKeyboardKey(pressed("w", "KeyW"), ["KeyW"]);
	assert isKeyboardKey(pressed("1", "Digit1"), ["Digit1"]);
	assert !isKeyboardKey(pressed("Enter", "NumpadEnter"), ["NumpadEnter"]);
}

test "matches common named keys without requiring exact casing" {
	assert isKeyboardKey(pressed("Enter"), ["enter"]);
	assert isKeyboardKey(pressed("Escape"), ["escape"]);
	assert isKeyboardKey(pressed("ArrowUp"), ["arrowup"]);
	assert isKeyboardKey(pressed("Insert"), ["insert"]);
	assert isKeyboardKey(pressed("F1"), ["f1"]);
}

test "matches the documented default bindings" {
	assert isKeyboardKey(pressed(" ", "Space"), ["Space", "Enter"]);
	assert isKeyboardKey(pressed("Enter"), ["Space", "Enter"]);
	assert isKeyboardKey(pressed("Escape"), ["Escape"]);
	assert isKeyboardKey(pressed("Tab"), ["Space", "Enter", "Tab"]);
	assert isKeyboardKey(pressed("ArrowUp"), ["ArrowUp"]);
	assert isKeyboardKey(pressed("ArrowDown"), ["ArrowDown"]);
	assert isKeyboardKey(pressed("ArrowLeft"), ["ArrowLeft"]);
	assert isKeyboardKey(pressed("ArrowRight"), ["ArrowRight"]);
}
