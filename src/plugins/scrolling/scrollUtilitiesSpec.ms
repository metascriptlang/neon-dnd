// dnd-kit dom/tests/scroll-utilities.test.ts @5fb553a. dnd-kit's helpers take an element and measure
// it; here a ScrollElement measures once into a ScrollPosition the helpers take, so the reference's
// `element.scrollTop = n` is a scroll event and its getBoundingClientRect count is the host's.
import {
	ScrollDirection, ScrollElement, ScrollIntentResult, ScrollPosition, canScroll, detectScrollIntent,
} from "./scrollElement";
import { ScrollViewHandle } from "../../../../neon/src/components/primitives";
import { mockHost } from "../../../../neon/src/render/host";
import { neonEvent } from "../../../../neon/src/render/event";
import { HostNode, MeasureError, MeasureRect } from "../../../../neon/src/render/hostTypes";

class Scrollable {
	readonly element: ScrollElement = new ScrollElement();
	measured: int32 = 0;

	constructor() {
		const host = mockHost();
		host.measureInWindow = (node: HostNode): Result<MeasureRect, MeasureError> => {
			this.measured += 1;
			return Result.ok({ x: 0, y: 0, width: 100, height: 100 });
		};
		this.element.handlers.ref(new ScrollViewHandle(host, host.createElement("scrollview"), (): boolean => true));
		this.scrollTo(100, 100);
	}

	scrollTo(left: float64, top: float64): void {
		const event = neonEvent("scroll");
		event.x = left;
		event.y = top;
		event.width = 100;
		event.height = 100;
		event.contentWidth = 500;
		event.contentHeight = 500;
		this.element.handlers.onScroll(event);
	}

	position(): ScrollPosition {
		return this.element.position()!;
	}
}

function same(result: ScrollIntentResult, x: ScrollDirection, y: ScrollDirection, speedX: float64, speedY: float64): boolean {
	return result.direction.x == x && result.direction.y == y && result.speed.x == speedX && result.speed.y == speedY;
}

test "keeps the displacement as the second canScroll argument" {
	const s = new Scrollable();
	s.scrollTo(100, 390);
	const position = s.position();
	assert canScroll(position, { x: 0, y: 5 }).bottom;
	assert !canScroll(position, { x: 0, y: 20 }).bottom;
	assert !canScroll(position, { x: 0, y: -400 }).top;
}

test "computes the scroll position when optional arguments are omitted" {
	const s = new Scrollable();
	const position = s.position();
	const able = canScroll(position);
	assert able.x && able.y;
	const result = detectScrollIntent(position, { x: 50, y: 95 });
	assert same(result, ScrollDirection.Idle, ScrollDirection.Forward, 0, 18.75), `${result.speed.y}`;
}

test "keeps directional intent as the third detectScrollIntent argument" {
	const s = new Scrollable();
	const result = detectScrollIntent(
		s.position(),
		{ x: 50, y: 95 },
		{ x: ScrollDirection.Idle, y: ScrollDirection.Reverse },
	);
	assert same(result, ScrollDirection.Idle, ScrollDirection.Idle, 0, 0);
}

test "preserves acceleration, threshold, and tolerance argument positions" {
	const s = new Scrollable();
	const position = s.position();
	const result = detectScrollIntent(position, { x: 101, y: 95 }, null, 40, { x: 0.1, y: 0.1 }, { x: 2, y: 3 });
	assert result.direction.y == ScrollDirection.Forward;
	assert result.speed.y == 20, `${result.speed.y}`;
	const outside = detectScrollIntent(position, { x: 103, y: 95 }, null, 40, { x: 0.1, y: 0.1 }, { x: 2, y: 3 });
	assert outside.speed.y == 0;
}

test "shares one measurement between the helpers when a position is supplied" {
	const s = new Scrollable();
	const position = s.position();
	assert canScroll(position, { x: 0, y: 5 }).bottom;
	const result = detectScrollIntent(position, { x: 50, y: 95 });
	assert same(result, ScrollDirection.Idle, ScrollDirection.Forward, 0, 18.75);
	assert s.measured == 1, `${s.measured}`;
}

test "uses the physical scroll edges for LTR blocks" {
	const s = new Scrollable();
	s.scrollTo(0, 100);
	let position = s.position();
	assert position.min.x == 0 && position.max.x == 400;
	assert position.isLeft && !position.isRight;
	let able = canScroll(position);
	assert !able.left && able.right;
	assert detectScrollIntent(position, { x: 5, y: 50 }).direction.x == ScrollDirection.Idle;
	assert detectScrollIntent(position, { x: 95, y: 50 }).direction.x == ScrollDirection.Forward;

	s.scrollTo(200, 100);
	position = s.position();
	able = canScroll(position);
	assert able.left && able.right;
	assert !canScroll(position, { x: -201, y: 0 }).left;
	assert !canScroll(position, { x: 201, y: 0 }).right;

	s.scrollTo(400, 100);
	position = s.position();
	assert !position.isLeft && position.isRight;
	able = canScroll(position);
	assert able.left && !able.right;
	assert detectScrollIntent(position, { x: 5, y: 50 }).direction.x == ScrollDirection.Reverse;
	assert detectScrollIntent(position, { x: 95, y: 50 }).direction.x == ScrollDirection.Idle;
}
