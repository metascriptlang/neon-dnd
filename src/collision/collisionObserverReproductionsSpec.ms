// dnd-kit packages/collision/tests/collision-observer-reproductions.test.ts @5fb553a.
// Collision delivery, eligibility and target ownership over real rectangles and the
// package detectors; a source acknowledgment is the public action optimistic sorting
// uses. Target lists read as ids joined by commas, "null" for no target.
import { defaultCollisionDetection, pointerIntersection } from "./detectors";
import { Collision, CollisionDetector, CollisionInput } from "./types";
import { Draggable } from "../entities/draggable";
import { Droppable, acceptTypes } from "../entities/droppable";
import { Rectangle } from "../geometry/rectangle";
import { CollisionEvent, DragEndEvent, DragOverEvent, DragStartEvent } from "../manager/events";
import { DragDropManager } from "../manager/manager";
import { Renderer } from "../manager/renderer";
import { Reactive, batch } from "../state/reactive";

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 20; i += 1) { await Promise.resolve(0); }
}

function rectangle(left: float64, top: float64, width: float64, height: float64): Rectangle {
	return { left, top, width, height };
}

function idsOf(collisions: Collision[]): string {
	return collisions.map((c: Collision): string => c.id).join(",");
}

struct Entry {
	id: string;
	shape: Rectangle;
}

function entry(id: string, left: float64, width: float64): Entry {
	return { id, shape: rectangle(left, 0, width, 100) };
}

const TWO: Entry[] = [entry("A", 0, 100), entry("B", 200, 100)];

class Gate {
	private setup: Setup;
	private previous: Renderer;
	readonly rendering: Promise<void>;
	private done: () => void = () => {};

	constructor(setup: Setup) {
		this.setup = setup;
		this.previous = setup.manager.renderer;
		let done: () => void = () => {};
		this.rendering = new Promise<void>((resolve, reject) => { done = () => { resolve(); }; });
		this.done = done;
		const rendering = this.rendering;
		setup.manager.renderer = (): Promise<void> => rendering;
		setup.gate = this;
	}

	restore(): void {
		if (this.setup.gate === this) {
			this.setup.manager.renderer = this.previous;
			this.setup.gate = null;
		}
	}

	async release(): Promise<void> {
		this.done();
		await this.rendering;
		await settle();
	}

	open(): void {
		this.done();
	}
}

class Setup {
	readonly manager: DragDropManager;
	readonly source: Draggable;
	readonly droppables: Map<string, Droppable> = new Map<string, Droppable>();
	readonly renderer: Renderer;
	detector: CollisionDetector;
	gate: Gate | null = null;
	gates: Gate[] = [];
	history: string[] = [];
	detectorCalls: int32 = 0;
	collisionEvents: int32 = 0;

	constructor(entries: Entry[] = TWO, detector: CollisionDetector = defaultCollisionDetection) {
		const manager = new DragDropManager();
		this.manager = manager;
		this.renderer = manager.renderer;
		this.detector = detector;
		manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
			const target = event.operation.target;
			this.history.push(target === null ? "null" : target!.id);
			return null;
		});
		manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
			this.collisionEvents += 1;
		});
		this.source = new Draggable({ id: "source", type: "card", register: false }, manager);
		this.source.register();
		for (const item of entries) { this.addTarget(item.id, item.shape); }
	}

	addTarget(id: string, shape: Rectangle): Droppable {
		const droppable = new Droppable(
			{
				id,
				register: false,
				collisionDetector: (input: CollisionInput): Collision | null => {
					this.detectorCalls += 1;
					return this.detector(input);
				},
			},
			this.manager,
		);
		droppable.shape = shape;
		droppable.register();
		this.droppables.set(id, droppable);
		return droppable;
	}

	droppable(id: string): Droppable {
		return this.droppables.get(id)!;
	}

	hold(): Gate {
		const gate = new Gate(this);
		this.gates.push(gate);
		return gate;
	}

	target(): string {
		const target = this.manager.dragOperation.target;
		return target === null ? "null" : target!.id;
	}

	// The target getter alone hides a stale identifier after the target is unregistered.
	targets(id: string): boolean {
		const identifier = this.manager.dragOperation.targetIdentifier;
		return this.target() == id && (identifier ?? "null") == id;
	}

	published(): string {
		return idsOf(this.manager.collisionObserver.collisions);
	}

	computed(): string {
		return idsOf(this.manager.collisionObserver.computeCollisions());
	}

	targetHistory(): string {
		return this.history.join(",");
	}

	async start(): Promise<AbortController> {
		const manager = this.manager;
		manager.actions.start({ source: this.source, coordinates: { x: 50, y: 50 } });
		await manager.renderer();
		await settle();
		manager.dragOperation.shape = rectangle(45, 45, 10, 10);
		await settle();
		if (!manager.dragOperation.status.dragging || manager.collisionObserver.isDisabled()) {
			throw new Error("the drag did not start with collision observation enabled");
		}
		return manager.dragOperation.controller!;
	}

	// A constant-size drag shape follows the pointer, as visual feedback would.
	async moveTo(x: float64, y: float64, updateShape: boolean = true): Promise<void> {
		this.manager.actions.move({ to: { x, y } });
		await settle();
		if (updateShape) { this.manager.dragOperation.shape = rectangle(x - 5, y - 5, 10, 10); }
		await settle();
	}

	async forceUpdate(): Promise<void> {
		this.manager.collisionObserver.forceUpdate();
		await settle();
	}

	async finish(): Promise<void> {
		for (const gate of this.gates) {
			gate.restore();
			gate.open();
		}
		this.manager.renderer = this.renderer;
		this.manager.actions.stop({ canceled: true });
		await settle();
		this.source.destroy();
		for (const droppable of this.droppables.values()) { droppable.destroy(); }
		this.manager.destroy();
		await settle();
	}
}

function overlapping(): Setup {
	return new Setup([entry("A", 0, 100), entry("B", 0, 200)], pointerIntersection);
}

function threeTargets(): Setup {
	return new Setup([entry("A", 0, 100), entry("B", 200, 100), entry("C", 400, 100)]);
}

function place(setup: Setup, id: string, left: float64): void {
	setup.droppable(id).shape = rectangle(left, 0, 100, 100);
}

// "Collision observer/notifier desired regressions"

test "the geometry a target action produces is consumed without replaying that layout" {
	const setup = threeTargets();
	let placements: int32 = 0;
	setup.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		const target = event.operation.target;
		const id = target === null ? "null" : target!.id;
		if (id != "A" && id != "B") { return null; }
		placements += 1;
		// Each placement moves the contact boundary so the other target wins.
		batch(() => {
			place(setup, "A", id == "A" ? 200 : 0);
			place(setup, "B", id == "A" ? 0 : 200);
		});
		return null;
	});
	await setup.start();
	await settle();
	assert placements == 1;
	assert setup.targets("A");
	assert setup.computed() == "B";
	await setup.forceUpdate();
	assert placements == 1;

	await setup.moveTo(49, 50, false);
	assert placements == 2;
	assert setup.targets("B");
	assert setup.computed() == "A";

	batch(() => {
		place(setup, "A", 400);
		place(setup, "C", 0);
	});
	await settle();
	assert setup.targets("C"), setup.target();
	await setup.finish();
}

test "moving both the pointer and the drag shape publishes and targets B" {
	const setup = new Setup();
	await setup.start();
	assert setup.targets("A");
	await setup.moveTo(250, 50);
	assert setup.published() == "B";
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B", setup.targetHistory();
	await setup.finish();
}

test "position-only movement invalidates pointerIntersection and the default detector without a shape write" {
	const detectors: CollisionDetector[] = [pointerIntersection, defaultCollisionDetection];
	for (const detector of detectors) {
		const setup = new Setup(TWO, detector);
		await setup.start();
		assert setup.targets("A");
		const calls = setup.detectorCalls;
		const events = setup.collisionEvents;
		const shape = setup.manager.dragOperation.shape!.current;
		await setup.moveTo(250, 50, false);
		const operation = setup.manager.dragOperation;
		assert operation.position.current.x == 250 && operation.position.current.y == 50;
		assert operation.shape!.current.sameAs(shape);
		assert setup.detectorCalls > calls;
		assert setup.collisionEvents > events;
		assert setup.published().startsWith("B");
		assert setup.targets("B");
		assert setup.targetHistory() == "A,B", setup.targetHistory();
		await setup.finish();
	}
}

test "a stationary layout change publishes and applies the coherent new geometry" {
	const setup = new Setup();
	await setup.start();
	assert setup.targets("A");
	const calls = setup.detectorCalls;
	const published: string[] = [];
	setup.manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		published.push(`[${idsOf(event.collisions)}]`);
	});
	batch(() => {
		place(setup, "A", 200);
		place(setup, "B", 0);
	});
	await settle();
	assert setup.detectorCalls > calls;
	assert published.join("") == "[B]", published.join("");
	assert setup.published() == "B";
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await setup.finish();
}

test "disabling the incumbent clears it while a candidate that does not intersect remains" {
	const setup = new Setup();
	await setup.start();
	setup.droppable("A").disabled = true;
	await settle();
	assert setup.published() == "";
	assert setup.targets("null");
	assert setup.targetHistory() == "A,null";
	await setup.finish();
}

test "disabling every candidate clears the target without movement" {
	const setup = new Setup();
	await setup.start();
	batch(() => {
		for (const droppable of setup.droppables.values()) { droppable.disabled = true; }
	});
	await settle();
	assert setup.published() == "";
	assert setup.targets("null");
	assert setup.targetHistory() == "A,null";
	await setup.finish();
}

test "a public enable applies the latest result skipped while disabled without another input" {
	const setup = new Setup();
	await setup.start();
	setup.manager.collisionObserver.disable();
	const events = setup.collisionEvents;
	await setup.moveTo(250, 50);
	assert setup.published() == "B";
	assert setup.targets("A");
	assert setup.collisionEvents == events;
	setup.manager.collisionObserver.enable();
	await settle();
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await setup.finish();
}

test "settling a target render delivers the newer collision received during it" {
	const setup = threeTargets();
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50);
	assert setup.targets("B");
	// An internal render transaction does not claim the public disable flag.
	assert !setup.manager.collisionObserver.isDisabled();
	await setup.moveTo(450, 50);
	assert setup.published() == "C";
	assert setup.targets("B");
	await gate.release();
	assert setup.published() == "C";
	assert setup.targets("C");
	assert setup.targetHistory() == "A,B,C", setup.targetHistory();
	await setup.finish();
}

// dnd-kit mutates the rectangles' fields in place, a measurement made outside signals;
// a Rectangle here is a value, so the detector reads that measurement from a plain field.
test "forceUpdate(false) schedules a fresh pass without another reactive write" {
	let swapped = false;
	const measured = (input: CollisionInput): Collision | null => {
		let shape = input.droppableShape;
		if (swapped && input.droppableId == "A") { shape = rectangle(200, 0, 100, 100); }
		if (swapped && input.droppableId == "B") { shape = rectangle(0, 0, 100, 100); }
		return defaultCollisionDetection({ ...input, droppableShape: shape });
	};
	const setup = new Setup(TWO, measured);
	await setup.start();
	swapped = true;
	await settle();
	assert setup.computed() == "B";
	assert setup.published() == "A";
	assert setup.targets("A");
	const calls = setup.detectorCalls;
	const events = setup.collisionEvents;
	setup.manager.collisionObserver.forceUpdate(false);
	assert setup.detectorCalls == calls && setup.collisionEvents == events;
	await settle();
	assert setup.detectorCalls > calls;
	assert setup.published() == "B";
	assert setup.targets("B");
	await setup.finish();
}

test "a source acknowledgment survives same-input measurement and forced publication" {
	const setup = new Setup([entry("A", 0, 100), entry("source", 200, 100)]);
	await setup.start();
	await setup.manager.actions.setDropTarget("source");
	await settle();
	place(setup, "A", -1);
	await settle();
	await setup.forceUpdate();
	assert setup.published() == "A";
	assert setup.targets("source");
	assert setup.targetHistory() == "A,source";
	await setup.finish();
}

test "a new 1px reversal consumes an unchanged winner list after a source acknowledgment" {
	for (const updateShape of [false, true]) {
		const setup = new Setup([entry("source", 0, 100), entry("A", 200, 100)]);
		await setup.start();
		await setup.moveTo(250, 50, updateShape);
		assert setup.targets("A");
		await setup.manager.actions.setDropTarget("source");
		await settle();
		await setup.forceUpdate();
		assert setup.targets("source");
		assert setup.published() == "A";
		await setup.moveTo(249, 50, updateShape);
		assert setup.published() == "A";
		assert setup.targets("A"), `${updateShape}`;
		assert setup.targetHistory() == "source,A,source,A", setup.targetHistory();
		await setup.finish();
	}
}

test "an acknowledgment after same-winner input already processed survives publication" {
	const setup = new Setup([entry("source", 0, 100), entry("A", 200, 100)]);
	await setup.start();
	await setup.moveTo(250, 50, false);
	const events = setup.collisionEvents;
	await setup.moveTo(251, 50, false);
	assert setup.collisionEvents > events;
	assert setup.published() == "A";
	assert setup.targets("A");
	await setup.manager.actions.setDropTarget("source");
	await settle();
	assert setup.targets("source");
	await setup.forceUpdate();
	assert setup.published() == "A";
	assert setup.targets("source");
	assert setup.targetHistory() == "source,A,source", setup.targetHistory();
	await setup.finish();
}

test "measuring the acknowledged self-target for a moment keeps the original placement receipt" {
	const setup = new Setup([entry("source", 0, 100), entry("A", 200, 100)]);
	await setup.start();
	await setup.moveTo(250, 50, false);
	await setup.manager.actions.setDropTarget("source");
	await settle();
	batch(() => {
		place(setup, "source", 200);
		place(setup, "A", 400);
	});
	await settle();
	assert setup.published() == "source";
	assert setup.targets("source");
	batch(() => {
		place(setup, "source", 0);
		place(setup, "A", 200);
	});
	await settle();
	assert setup.published() == "A";
	assert setup.targets("source");
	assert setup.targetHistory() == "source,A,source", setup.targetHistory();
	await setup.finish();
}

test "[a, bc] and [ab, c] are told apart without forceUpdate" {
	const setup = new Setup(
		[entry("a", 0, 100), entry("bc", 0, 200), entry("ab", 300, 100), entry("c", 300, 200)],
		pointerIntersection,
	);
	await setup.start();
	assert setup.published() == "a,bc";
	await setup.moveTo(350, 40);
	assert setup.published() == "ab,c";
	assert setup.targets("ab");
	assert setup.targetHistory() == "a,ab";
	await setup.finish();
}

// "Registry and eligibility invalidation": no new pointer input and no forceUpdate.

test "removing the selected target chooses the remaining collision, then clears when none remain" {
	const setup = overlapping();
	await setup.start();
	setup.droppable("A").unregister();
	await settle();
	assert setup.published() == "B";
	assert setup.targets("B");
	setup.droppable("B").unregister();
	await settle();
	assert setup.published() == "";
	assert setup.targets("null");
	assert setup.targetHistory() == "A,B,null", setup.targetHistory();
	await setup.finish();
}

test "registering a closer collision changes the stationary target" {
	const setup = new Setup([entry("A", 0, 200)], pointerIntersection);
	await setup.start();
	setup.addTarget("B", rectangle(0, 0, 100, 100));
	await settle();
	assert setup.published() == "B,A";
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await setup.finish();
}

test "priority changes reorder existing collisions at once in both directions" {
	const setup = overlapping();
	await setup.start();
	const target = setup.droppable("B");
	target.collisionPriority = 100;
	await settle();
	assert setup.published() == "B,A";
	assert setup.targets("B");
	target.collisionPriority = null;
	await settle();
	assert setup.published() == "A,B";
	assert setup.targets("A");
	assert setup.targetHistory() == "A,B,A";
	await setup.finish();
}

test "replacing a detector can remove and restore a stationary collision" {
	const setup = overlapping();
	await setup.start();
	const target = setup.droppable("A");
	target.collisionDetector = (input: CollisionInput): Collision | null => null;
	await settle();
	assert setup.published() == "B";
	assert setup.targets("B");
	target.collisionDetector = pointerIntersection;
	await settle();
	assert setup.published() == "A,B";
	assert setup.targets("A");
	assert setup.targetHistory() == "A,B,A";
	await setup.finish();
}

test "replacing an accept rule removes and restores the incumbent" {
	const setup = overlapping();
	await setup.start();
	const target = setup.droppable("A");
	target.accept = (draggable: Draggable): boolean => false;
	await settle();
	assert setup.published() == "B";
	assert setup.targets("B");
	target.accept = acceptTypes(["card"]);
	await settle();
	assert setup.published() == "A,B";
	assert setup.targets("A");
	await setup.finish();
}

test "a source type change invalidates type-based accept rules" {
	const setup = overlapping();
	setup.droppable("A").accept = acceptTypes(["card"]);
	await setup.start();
	setup.source.type = "container";
	await settle();
	assert setup.targets("B");
	assert setup.published() == "B";
	setup.source.type = "card";
	await settle();
	assert setup.targets("A");
	assert setup.published() == "A,B";
	await setup.finish();
}

class ConditionalDroppable extends Droppable {
	private eligible: Reactive<boolean>;

	constructor(id: string, eligible: Reactive<boolean>, manager: DragDropManager) {
		super({ id, register: false, collisionDetector: pointerIntersection }, manager);
		this.eligible = eligible;
	}

	accepts(draggable: Draggable): boolean {
		return super.accepts(draggable) && this.eligible.value;
	}
}

test "the reactive reads of an overridden accepts method are tracked" {
	const setup = new Setup([entry("B", 0, 200)], pointerIntersection);
	const eligible = new Reactive<boolean>(true);
	const target = new ConditionalDroppable("A", eligible, setup.manager);
	target.shape = rectangle(0, 0, 100, 100);
	target.register();
	setup.droppables.set("A", target);
	await setup.start();
	assert setup.targets("A");
	eligible.value = false;
	await settle();
	assert setup.targets("B");
	assert setup.published() == "B";
	eligible.value = true;
	await settle();
	assert setup.targets("A");
	assert setup.published() == "A,B";
	await setup.finish();
}

test "an acknowledged self-target cannot stay selected after it is disabled, rejects or is removed" {
	for (const change of ["disable", "reject", "remove"]) {
		const setup = new Setup([entry("A", 0, 100), entry("source", 200, 100)]);
		await setup.start();
		await setup.manager.actions.setDropTarget("source");
		await settle();
		const self = setup.droppable("source");
		if (change == "disable") {
			self.disabled = true;
		} else if (change == "reject") {
			self.accept = (draggable: Draggable): boolean => false;
		} else {
			self.unregister();
		}
		await settle();
		assert setup.published() == "A", change;
		assert setup.targets("A"), change;
		assert setup.targetHistory() == "A,source,A", `${change}: ${setup.targetHistory()}`;
		await setup.finish();
	}
}

// "Reentrant collision listeners"

test "a disable inside a listener suspends the decision and a later enable replays it" {
	const setup = new Setup();
	await setup.start();
	const manager = setup.manager;
	let unsubscribe: () => void = () => {};
	unsubscribe = manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		if (idsOf(event.collisions).split(",")[0] != "B") { return; }
		unsubscribe();
		manager.collisionObserver.disable();
	});
	await setup.moveTo(250, 50, false);
	assert manager.collisionObserver.isDisabled();
	assert setup.published() == "B";
	assert setup.targets("A");
	assert setup.targetHistory() == "A";
	manager.collisionObserver.enable();
	await settle();
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await setup.finish();
}

test "a stop inside a listener prevents a stale target after dragend" {
	const setup = new Setup();
	await setup.start();
	const manager = setup.manager;
	const ends: string[] = [];
	manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
		const target = event.operation.target;
		ends.push(target === null ? "null" : target!.id);
	});
	manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
		if (idsOf(event.collisions).split(",")[0] == "B") { manager.actions.stop({ canceled: true }); }
	});
	await setup.moveTo(250, 50, false);
	assert ends.join(",") == "A";
	assert manager.dragOperation.status.idle;
	assert setup.published() == "";
	assert setup.targets("null");
	assert setup.targetHistory() == "A";
	await setup.finish();
}

test "retargeting inside a listener owns that pass, and a new input can select B" {
	for (const retarget of ["C", "source"]) {
		const setup = threeTargets();
		if (retarget == "source") { setup.addTarget("source", rectangle(600, 0, 100, 100)); }
		await setup.start();
		let unsubscribe: () => void = () => {};
		unsubscribe = setup.manager.monitor.onCollision(
			(event: CollisionEvent, m: DragDropManager): void => {
				if (idsOf(event.collisions).split(",")[0] != "B") { return; }
				unsubscribe();
				setup.manager.actions.setDropTarget(retarget);
			},
		);
		await setup.moveTo(250, 50, false);
		assert setup.published() == "B";
		assert setup.targets(retarget), retarget;
		assert setup.targetHistory() == `A,${retarget}`, setup.targetHistory();
		await setup.moveTo(249, 50, false);
		assert setup.targets("B"), retarget;
		assert setup.targetHistory() == `A,${retarget},B`, setup.targetHistory();
		await setup.finish();
	}
}

test "invalidating the winner inside a listener recomputes before a target is applied" {
	const setup = new Setup();
	setup.addTarget("C", rectangle(200, 0, 200, 100));
	await setup.start();
	let unsubscribe: () => void = () => {};
	unsubscribe = setup.manager.monitor.onCollision(
		(event: CollisionEvent, m: DragDropManager): void => {
			if (idsOf(event.collisions).split(",")[0] != "B") { return; }
			unsubscribe();
			setup.droppable("B").disabled = true;
		},
	);
	await setup.moveTo(250, 50, false);
	assert setup.published() == "C";
	assert setup.targets("C");
	assert setup.targetHistory() == "A,C", setup.targetHistory();
	await setup.finish();
}

test "a prevented collision event suppresses its default target but not later input" {
	const setup = new Setup();
	await setup.start();
	let unsubscribe: () => void = () => {};
	unsubscribe = setup.manager.monitor.onCollision(
		(event: CollisionEvent, m: DragDropManager): void => {
			if (idsOf(event.collisions).split(",")[0] != "B") { return; }
			unsubscribe();
			event.preventDefault();
		},
	);
	await setup.moveTo(250, 50, false);
	assert setup.targets("A");
	assert setup.targetHistory() == "A";
	await setup.moveTo(249, 50, false);
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await setup.finish();
}

// "Pending rendering and drag generations"

test "a source acknowledgment during a pending render cannot consume newer same-winner input" {
	const setup = new Setup([entry("source", 0, 100), entry("A", 200, 100)]);
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50, false);
	assert setup.targets("A");
	const events = setup.collisionEvents;
	await setup.moveTo(249, 50, false);
	assert setup.published() == "A";
	assert setup.collisionEvents == events;
	const acknowledged = setup.manager.actions.setDropTarget("source");
	await settle();
	assert setup.targets("source");
	assert setup.targetHistory() == "source,A,source", setup.targetHistory();
	await gate.release();
	await acknowledged;
	assert setup.published() == "A";
	assert setup.targets("A");
	assert setup.targetHistory() == "source,A,source,A", setup.targetHistory();
	await setup.finish();
}

test "an independent public disable survives a target render and only an explicit enable resumes" {
	const setup = threeTargets();
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50);
	setup.manager.collisionObserver.disable();
	await setup.moveTo(450, 50);
	assert setup.published() == "C";
	await gate.release();
	assert setup.manager.collisionObserver.isDisabled();
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	setup.manager.collisionObserver.enable();
	await settle();
	assert setup.targets("C");
	assert setup.targetHistory() == "A,B,C";
	await setup.finish();
}

test "a pending render consumes only the latest input, applying no superseded target" {
	const setup = threeTargets();
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50, false);
	await setup.moveTo(450, 50, false);
	await setup.moveTo(50, 50, false);
	assert setup.published() == "A";
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await gate.release();
	assert setup.targets("A");
	assert setup.targetHistory() == "A,B,A", setup.targetHistory();
	await setup.finish();
}

test "enabling public observation cannot release an unresolved target render" {
	const setup = threeTargets();
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50, false);
	setup.manager.collisionObserver.disable();
	await setup.moveTo(450, 50, false);
	setup.manager.collisionObserver.enable();
	await settle();
	assert setup.targets("B");
	assert setup.targetHistory() == "A,B";
	await gate.release();
	assert setup.targets("C");
	assert setup.targetHistory() == "A,B,C";
	await setup.finish();
}

test "overlapping target writes wait for every outstanding render before reconciling" {
	const setup = threeTargets();
	await setup.start();
	const first = setup.hold();
	const firstWrite = setup.manager.actions.setDropTarget("B");
	const second = setup.hold();
	const secondWrite = setup.manager.actions.setDropTarget("C");
	await setup.moveTo(49, 50, false);
	assert setup.published() == "A";
	await second.release();
	await secondWrite;
	assert setup.targets("C");
	assert setup.targetHistory() == "A,B,C", setup.targetHistory();
	await first.release();
	await firstWrite;
	assert setup.targets("A");
	assert setup.targetHistory() == "A,B,C,A", setup.targetHistory();
	await setup.finish();
}

test "a canceled drag ignores the later completion of its pending target render" {
	const setup = threeTargets();
	await setup.start();
	const gate = setup.hold();
	await setup.moveTo(250, 50, false);
	await setup.moveTo(450, 50, false);
	gate.restore();
	setup.manager.actions.stop({ canceled: true });
	await settle();
	assert setup.manager.dragOperation.status.idle;
	const events = setup.collisionEvents;
	await gate.release();
	assert setup.manager.dragOperation.status.idle;
	assert setup.published() == "";
	assert setup.targets("null");
	assert setup.targetHistory() == "A,B";
	assert setup.collisionEvents == events;
	await setup.finish();
}

test "a previous drag's render cannot release the pending target render of a new drag" {
	const setup = threeTargets();
	const oldController = await setup.start();
	const oldGate = setup.hold();
	await setup.moveTo(250, 50, false);
	oldGate.restore();
	setup.manager.actions.stop({ canceled: true });
	await settle();
	assert oldController.signal.aborted;
	assert setup.manager.dragOperation.status.idle;

	const currentController = await setup.start();
	const currentGate = setup.hold();
	await setup.moveTo(250, 50, false);
	await setup.moveTo(450, 50, false);
	assert setup.published() == "C";
	assert setup.targets("B");
	const before = setup.targetHistory();
	await oldGate.release();
	assert setup.manager.dragOperation.controller === currentController;
	assert !currentController.signal.aborted;
	assert setup.manager.dragOperation.status.dragging;
	assert setup.targets("B");
	assert setup.targetHistory() == before;
	await currentGate.release();
	assert setup.targets("C");
	assert setup.targetHistory() == `${before},C`, setup.targetHistory();
	await setup.finish();
}

test "a canceled start render cannot start a newer drag that is still initializing" {
	const setup = new Setup();
	const manager = setup.manager;
	const starts: string[] = [];
	manager.monitor.onDragStart((event: DragStartEvent, m: DragDropManager): void => {
		starts.push(event.operation.source!.id);
	});
	const oldGate = setup.hold();
	const oldController = manager.actions.start({ source: setup.source, coordinates: { x: 50, y: 50 } });
	oldGate.restore();
	manager.actions.stop({ canceled: true });
	await settle();
	assert oldController.signal.aborted;
	assert manager.dragOperation.status.idle;

	const currentGate = setup.hold();
	const currentController = manager.actions.start({
		source: setup.source,
		coordinates: { x: 250, y: 50 },
	});
	manager.dragOperation.shape = rectangle(245, 45, 10, 10);
	await settle();
	await oldGate.release();
	assert manager.dragOperation.controller === currentController;
	assert manager.dragOperation.status.initializing;
	assert starts.length == 0;
	assert setup.targetHistory() == "";
	await currentGate.release();
	assert manager.dragOperation.status.dragging;
	assert starts.join(",") == "source";
	assert setup.targets("B");
	assert setup.targetHistory() == "B", setup.targetHistory();
	await setup.finish();
}
