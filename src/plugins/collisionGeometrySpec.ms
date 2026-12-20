// dnd-kit dom/tests/collision-geometry.test.ts @5fb553a. The droppables are ViewDroppables on a host
// that measures where a test puts them; the reference's committed layout is `commit`, which moves
// their Views, and its `refreshShape` spy is the Recorded override. dnd-kit's DOM manager always carries
// CollisionGeometry; here it is listed.
import { CollisionGeometry, collisionGeometry } from "./collisionGeometry";
import { Plugin, descriptor } from "./plugin";
import { ViewDroppable } from "../view/droppable";
import { DragElement } from "../view/element";
import { MeasuredHost } from "../view/measuredHost";
import { pointerIntersection } from "../collision/detectors";
import { Collision, CollisionInput } from "../collision/types";
import { Draggable } from "../entities/draggable";
import { Point } from "../geometry/point";
import { Rectangle } from "../geometry/rectangle";
import { DragDropManager } from "../manager/manager";
import { CollisionEvent, DragEndEvent, DragMoveEvent, DragOverEvent } from "../manager/events";
import { Renderer } from "../manager/renderer";

async function flush(): Promise<void> {
	for (let i: int32 = 0; i < 60; i += 1) { await Promise.resolve(0); }
}

class Deferred {
	readonly promise: Promise<void>;
	resolve: () => void = () => {};
	reject: (error: Error) => void = (error: Error) => {};

	constructor() {
		let resolve: () => void = () => {};
		let reject: (error: Error) => void = (error: Error) => {};
		this.promise = new Promise<void>((done, fail) => {
			resolve = () => { done(); };
			reject = (error: Error) => { fail(error); };
		});
		this.resolve = resolve;
		this.reject = reject;
	}
}

class Recorded extends ViewDroppable {
	readonly log: string[];
	failing: boolean = false;

	constructor(id: string, manager: DragDropManager, element: DragElement, log: string[], layouts: () => void) {
		super(
			{
				id,
				register: false,
				collisionDetector: (input: CollisionInput): Collision | null => {
					layouts();
					return pointerIntersection(input);
				},
			},
			manager,
			element,
		);
		this.log = log;
	}

	refreshShape(): Rectangle | null {
		this.log.push(this.id);
		if (this.failing) { throw new Error("Measurement failed"); }
		return super.refreshShape();
	}
}

class Placement {
	readonly rendering: Deferred;
	readonly action: Promise<void>;

	constructor(rendering: Deferred, action: Promise<void>) {
		this.rendering = rendering;
		this.action = action;
	}
}

class Setup {
	readonly measured: MeasuredHost = new MeasuredHost();
	readonly manager: DragDropManager;
	readonly plugin: CollisionGeometry;
	readonly renderer: Renderer;
	readonly source: Draggable;
	readonly elements: DragElement[] = [];
	readonly targets: Recorded[] = [];
	readonly measurements: string[] = [];
	readonly detectedLayouts: string[] = [];
	readonly collisions: string[] = [];
	readonly ends: string[] = [];

	constructor() {
		this.manager = new DragDropManager({ plugins: [descriptor<Plugin>(collisionGeometry)] });
		this.plugin = this.manager.registry.plugins.get(collisionGeometry)! as CollisionGeometry;
		this.renderer = this.manager.renderer;
		this.source = new Draggable({ id: "source", register: false }, this.manager);
		this.source.register();
		const ids = ["A", "B", "C"];
		for (let index: int32 = 0; index < ids.length; index += 1) {
			const element = this.measured.element((index * 200) as float64, 0, 100, 100);
			this.elements.push(element);
			const target = new Recorded(ids[index], this.manager, element, this.measurements, (): void => {
				this.detectedLayouts.push(this.lefts());
			});
			target.register();
			this.targets.push(target);
		}
		this.manager.monitor.onCollision((event: CollisionEvent, m: DragDropManager): void => {
			this.collisions.push(event.collisions.map((c: Collision): string => c.id).join(","));
		});
		this.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => {
			const target = event.operation.target;
			this.ends.push(`${target === null ? "null" : target!.id}:${event.canceled}`);
		});
	}

	lefts(): string {
		return this.targets.map((target: Recorded): string => {
			const shape = target.shape;
			return shape === null ? "null" : shape!.left.toString();
		}).join(",");
	}

	async start(): Promise<void> {
		this.manager.actions.start({ source: this.source, coordinates: { x: 50, y: 50 } });
		await flush();
		const shape: Rectangle = { left: 45, top: 45, width: 10, height: 10 };
		this.manager.dragOperation.shape = shape;
		await flush();
		if (!this.manager.dragOperation.status.dragging) { throw new Error("the drag did not start"); }
	}

	async ready(): Promise<void> {
		await this.start();
		const target = this.manager.dragOperation.targetIdentifier;
		if (target != "A") { throw new Error(`the drag starts over ${target ?? "null"}, not A`); }
		this.measurements.length = 0;
		this.detectedLayouts.length = 0;
		this.collisions.length = 0;
	}

	commit(lefts: float64[]): void {
		for (let index: int32 = 0; index < lefts.length; index += 1) {
			this.measured.move(this.elements[index], lefts[index], 0);
		}
	}

	async place(id: string): Promise<Placement> {
		const rendering = new Deferred();
		this.manager.renderer = (): Promise<void> => rendering.promise;
		const action = this.manager.actions.setDropTarget(id).then(
			(prevented: boolean): void => {},
			(error: Error): void => {},
		);
		await flush();
		return new Placement(rendering, action);
	}

	measuredSet(): string {
		const seen: string[] = [];
		for (const id of this.measurements) {
			if (!seen.includes(id)) { seen.push(id); }
		}
		seen.sort();
		return seen.join(",");
	}

	async done(): Promise<void> {
		this.plugin.destroy();
		this.manager.renderer = this.renderer;
		this.manager.actions.stop({ canceled: true });
		await flush();
		this.manager.destroy();
		await flush();
	}
}

function everyLayout(layouts: string[], expected: string): boolean {
	return layouts.length > 0 && layouts.every((layout: string): boolean => layout == expected);
}

test "keeps the renderer as a field the app can replace" {
	const renderer: Renderer = (): Promise<void> => Promise.resolve(0).then((n: int32): void => {});
	const manager = new DragDropManager({ renderer });
	try {
		assert manager.renderer === renderer;
		const replacement: Renderer = (): Promise<void> => Promise.resolve(0).then((n: int32): void => {});
		manager.renderer = replacement;
		assert manager.renderer === replacement;
	} finally {
		manager.destroy();
	}
}

test "retains required measurements when application plugins are replaced" {
	const test = new Setup();
	await test.ready();
	test.manager.plugins = [];
	const placement = await test.place("B");
	test.commit([200, 0, 400]);
	placement.rendering.resolve();
	await flush();
	assert test.measuredSet() == "A,B,C", test.measuredSet();
	assert test.manager.dragOperation.targetIdentifier == "B";
	await test.done();
}

test "remeasures a newer placement after the old pending commit and publishes only coherent final geometry" {
	const test = new Setup();
	await test.ready();
	const first = await test.place("B");
	const second = await test.place("C");
	test.manager.actions.stop({});
	await flush();
	assert test.measurements.length == 0, test.measurements.join(",");
	assert test.ends.length == 0, test.ends.join(" ");

	test.commit([200, 0, 400]);
	first.rendering.resolve();
	await flush();
	assert test.measuredSet() == "A,B,C", test.measuredSet();
	assert everyLayout(test.detectedLayouts, "200,0,400"), test.detectedLayouts.join(" ");
	assert test.collisions.length == 0, test.collisions.join(" ");
	assert test.ends.length == 0, test.ends.join(" ");

	test.detectedLayouts.length = 0;
	test.commit([200, 400, 0]);
	second.rendering.resolve();
	await flush();
	assert test.measuredSet() == "A,B,C", test.measuredSet();
	assert everyLayout(test.detectedLayouts, "200,400,0"), test.detectedLayouts.join(" ");
	assert test.collisions.join(" ") == "C", test.collisions.join(" ");
	assert test.ends.join(" ") == "C:false", test.ends.join(" ");
	assert test.manager.dragOperation.status.idle;
	await test.done();
}

test "withholds intermediate collisions when a synchronous placement render is replaced" {
	const test = new Setup();
	await test.ready();
	const first = new Deferred();
	const replacement = new Deferred();
	let rendering = first.promise;
	test.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		const target = event.operation.target;
		if (target !== null && target!.id == "B") {
			test.manager.renderer = (): Promise<void> => rendering;
		}
		return null;
	});
	const action = test.manager.actions.setDropTarget("B");
	test.manager.actions.stop({});
	test.commit([200, 0, 400]);
	rendering = replacement.promise;
	first.resolve();
	await flush();
	assert test.collisions.length == 0, test.collisions.join(" ");
	assert test.ends.length == 0, test.ends.join(" ");

	test.commit([200, 400, 0]);
	replacement.resolve();
	await action;
	await flush();
	assert test.collisions.join(" ") == "C", test.collisions.join(" ");
	assert test.ends.join(" ") == "C:false", test.ends.join(" ");
	await test.done();
}

test "waits for plain async placement handlers before measuring their final layout" {
	const test = new Setup();
	await test.ready();
	const placement = new Deferred();
	test.manager.monitor.onDragOver((event: DragOverEvent, m: DragDropManager): Promise<void> | null => {
		const target = event.operation.target;
		if (target === null || target!.id != "B") { return null; }
		// A custom plugin or the app can move siblings and ancestors without
		// knowing about collision measurement.
		return placement.promise.then((value: void): void => { test.commit([200, 0, 600]); });
	});
	let complete = false;
	let completedLefts = "";
	const action = test.manager.actions.setDropTarget("B").then((prevented: boolean): void => {
		complete = true;
		completedLefts = test.lefts();
	});
	await flush();
	assert !complete;
	test.manager.actions.stop({});
	assert test.ends.length == 0;
	placement.resolve();
	await action;
	await flush();
	assert completedLefts == "200,0,600", completedLefts;
	assert test.ends.join(" ") == "B:false", test.ends.join(" ");
	await test.done();
}

test "measures layout written by a plain async move handler before delivering drop" {
	const test = new Setup();
	await test.ready();
	const movement = new Deferred();
	test.manager.monitor.onDragMove((event: DragMoveEvent, m: DragDropManager): Promise<void> | null => {
		event.preventDefault();
		return movement.promise.then((value: void): void => {
			test.commit([200, 0, 600]);
			const moved: Point = { x: 60, y: 50 };
			test.manager.dragOperation.position.current = moved;
		});
	});
	let endLefts = "";
	test.manager.monitor.onDragEnd((event: DragEndEvent, m: DragDropManager): void => { endLefts = test.lefts(); });
	test.manager.actions.move({ by: { x: 10, y: 0 } });
	test.manager.actions.stop({});
	await flush();
	assert test.ends.length == 0, test.ends.join(" ");
	movement.resolve();
	await flush();
	assert endLefts == "200,0,600", endLefts;
	assert test.ends.join(" ") == "B:false", test.ends.join(" ");
	await test.done();
}

test "coalesces simultaneous render reads but remeasures after later layout writes" {
	const test = new Setup();
	await test.ready();
	await Promise.all([test.plugin.rendering(), test.plugin.rendering(), test.plugin.rendering()]);
	assert test.measurements.join(",") == "A,B,C", test.measurements.join(",");
	test.commit([0, 300, 600]);
	await test.plugin.rendering();
	assert test.measurements.join(",") == "A,B,C,A,B,C", test.measurements.join(",");
	assert test.lefts() == "0,300,600", test.lefts();
	await test.done();
}

test "restores a renderer without stacking measurement or losing its pending render" {
	const test = new Setup();
	await test.ready();
	const rendering = new Deferred();
	test.manager.renderer = (): Promise<void> => rendering.promise;
	const saved = test.manager.renderer;
	test.manager.renderer = test.renderer;
	test.manager.renderer = saved;
	test.manager.renderer = test.manager.renderer;
	let complete = false;
	const work = test.plugin.rendering().then((value: void): void => { complete = true; });
	await flush();
	assert !complete;
	assert test.measurements.length == 0, test.measurements.join(",");
	rendering.resolve();
	await work;
	assert test.measurements.join(",") == "A,B,C", test.measurements.join(",");
	await test.done();
}

test "a failed measurement rejects its render and does not poison the next read" {
	const test = new Setup();
	await test.ready();
	test.targets[1].failing = true;
	let failure = "";
	await test.plugin.rendering().then(
		(value: void): void => { failure = "resolved"; },
		(error: Error): void => { failure = error.message; },
	);
	assert failure == "Measurement failed", failure;
	test.targets[1].failing = false;
	test.commit([0, 300, 600]);
	await test.plugin.rendering();
	assert test.lefts() == "0,300,600", test.lefts();
	await test.done();
}

test "cancellation ends a drop waiting for geometry and makes the late commit inert" {
	const test = new Setup();
	await test.ready();
	const placement = await test.place("B");
	test.manager.actions.stop({});
	await flush();
	assert test.ends.length == 0, test.ends.join(" ");

	test.manager.renderer = test.renderer;
	test.manager.actions.stop({ canceled: true });
	await flush();
	assert test.ends.join(" ") == "B:true", test.ends.join(" ");
	assert test.manager.dragOperation.status.idle;

	await test.start();
	assert test.manager.dragOperation.targetIdentifier == "A";
	const before = test.measurements.join(",");
	placement.rendering.resolve();
	await flush();
	assert test.measurements.join(",") == before, test.measurements.join(",");
	assert test.manager.dragOperation.status.dragging;
	assert test.manager.dragOperation.targetIdentifier == "A";
	assert test.ends.length == 1;
	await test.done();
}

test "destroy skips measurement while retaining the underlying renderer completion" {
	const test = new Setup();
	await test.ready();
	const placement = await test.place("B");
	test.manager.actions.move({ to: { x: 250, y: 50 } });
	test.manager.actions.stop({});
	await flush();
	assert test.ends.length == 0, test.ends.join(" ");

	test.manager.renderer = test.renderer;
	test.plugin.destroy();
	await flush();
	assert test.ends.length == 0, test.ends.join(" ");
	placement.rendering.resolve();
	await placement.action;
	await flush();
	assert test.ends.join(" ") == "B:false", test.ends.join(" ");
	assert test.manager.dragOperation.status.idle;
	assert test.measurements.length == 0, test.measurements.join(",");

	placement.rendering.resolve();
	await flush();
	assert test.measurements.length == 0;
	assert test.ends.length == 1;
	await test.done();
}

test "a rejected geometry renderer releases drop delivery and allows the next drag to measure" {
	const test = new Setup();
	await test.ready();
	const placement = await test.place("B");
	test.manager.actions.move({ to: { x: 250, y: 50 } });
	test.manager.actions.stop({});
	await flush();
	assert test.ends.length == 0, test.ends.join(" ");

	test.manager.renderer = test.renderer;
	placement.rendering.reject(new Error("Controlled commit failed"));
	await flush();
	assert test.ends.join(" ") == "B:false", test.ends.join(" ");
	assert test.manager.dragOperation.status.idle;
	assert test.measuredSet() == "A,B,C", test.measuredSet();

	await test.start();
	assert test.measuredSet() == "A,B,C", test.measuredSet();
	assert test.manager.dragOperation.targetIdentifier == "A";
	assert test.manager.dragOperation.status.dragging;
	await test.done();
}
