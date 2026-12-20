// dnd-kit packages/dom/src/utilities/scheduling/scheduler.ts @5fb553a. The shared scheduler runs on
// Neon's frame clock (requestFrame) where dnd-kit uses requestAnimationFrame.
import { requestFrame } from "../../../neon/src/animation/frame";

export type Task = () => void;

export class Scheduler {
	private frame: (flush: () => void) => void;
	private tasks: Task[] = [];
	private resolvers: (() => void)[] = [];

	constructor(frame: (flush: () => void) => void) {
		this.frame = frame;
	}

	schedule(task: Task): Promise<void> {
		if (!this.tasks.includes(task)) { this.tasks.push(task); }
		// The frame function can flush before schedule() returns.
		const completion = new Promise<void>((resolve, reject) => {
			this.resolvers.push(() => { resolve(); });
		});
		if (this.resolvers.length == 1) { this.frame(() => { this.flush(); }); }
		return completion;
	}

	// Managers share a frame: every task runs before the first error surfaces.
	flush(): void {
		const tasks = this.tasks;
		const resolvers = this.resolvers;
		this.tasks = [];
		this.resolvers = [];
		let failure: Error | null = null;
		for (const task of tasks) {
			try {
				task();
			} catch (error) {
				if (failure === null) { failure = error; }
			}
		}
		for (const resolve of resolvers) { resolve(); }
		if (failure !== null) { throw failure!; }
	}
}

export const scheduler = new Scheduler((flush: () => void): void => {
	requestFrame((time: number): void => { flush(); });
});

test "resolves when the frame function runs the task synchronously" {
	const s = new Scheduler((flush: () => void): void => { flush(); });
	const calls: string[] = [];
	const completion = s.schedule(() => { calls.push("task"); });
	assert calls.join(",") == "task";
	completion.then((value: void): void => { calls.push("resolved"); });
	await Promise.resolve(0);
	assert calls.join(",") == "task,resolved";
}

test "settles the whole frame when a different task throws" {
	const frames: (() => void)[] = [];
	const s = new Scheduler((flush: () => void): void => { frames.push(flush); });
	const calls: string[] = [];
	const move = (): void => {
		calls.push("move");
		s.schedule(() => { calls.push("next"); });
		throw new Error("pointer move");
	};
	const scroll = (): void => { calls.push("scroll"); };
	const completions = [move, move, scroll, scroll].map(
		(task: Task): Promise<void> => s.schedule(task),
	);
	let thrown = false;
	try {
		frames.shift()!();
	} catch (error) {
		thrown = error.message == "pointer move";
	}
	assert thrown;
	assert calls.join(",") == "move,scroll";
	await Promise.all(completions);
	assert frames.length == 1;
	frames.shift()!();
	assert calls.join(",") == "move,scroll,next";
}

test "deduplicates tasks and keeps reentrant work in the next batch" {
	const frames: (() => void)[] = [];
	const s = new Scheduler((flush: () => void): void => { frames.push(flush); });
	const calls: string[] = [];
	const task = (): void => {
		calls.push("task");
		s.schedule(() => { calls.push("next"); }).then(
			(value: void): void => { calls.push("next resolved"); },
		);
	};
	const first = s.schedule(task);
	const duplicate = s.schedule(task);
	assert frames.length == 1;
	frames.shift()!();
	await Promise.all([first, duplicate]);
	assert calls.join(",") == "task";
	frames.shift()!();
	await Promise.resolve(0);
	assert calls.join(",") == "task,next,next resolved";
}
