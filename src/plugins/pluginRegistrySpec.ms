import { DragDropManager } from "../manager/manager";
import { Plugin, PluginFactory, configure, descriptor } from "./plugin";

class TestOptions {
	value: string | null;
	constructor(value: string | null) { this.value = value; }
}

class PluginA extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}
}

class PluginB extends Plugin {
	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
	}
}

const pluginA: PluginFactory<Plugin> = (manager: DragDropManager, options: unknown): Plugin =>
	new PluginA(manager, options);

const pluginB: PluginFactory<Plugin> = (manager: DragDropManager, options: unknown): Plugin =>
	new PluginB(manager, options);

function indexOf(manager: DragDropManager, plugin: PluginFactory<Plugin>): int32 {
	const instance = manager.registry.plugins.get(plugin);
	if (instance === null) { return -1; }
	return manager.registry.plugins.values.indexOf(instance!) as int32;
}

function valueOf(options: unknown): string {
	if (options === null) { return "none"; }
	const value = (options as TestOptions).value;
	return value === null ? "empty" : value!;
}

class Count {
	n: int32 = 0;
}

function counted(count: Count): PluginFactory<Plugin> {
	return (manager: DragDropManager, options: unknown): Plugin => {
		count.n += 1;
		return new Plugin(manager, options);
	};
}

test "a plugin listed twice keeps its first occurrence" {
	const manager = new DragDropManager({
		plugins: [descriptor<Plugin>(pluginA), descriptor<Plugin>(pluginB), descriptor<Plugin>(pluginA)],
	});
	assert manager.registry.plugins.get(pluginA) instanceof PluginA;
	assert manager.registry.plugins.get(pluginB) instanceof PluginB;
	assert indexOf(manager, pluginA) < indexOf(manager, pluginB);
	manager.destroy();
}

test "a plugin listed twice takes the last occurrence's options at the first position" {
	const manager = new DragDropManager({
		plugins: [
			descriptor<Plugin>(pluginA),
			descriptor<Plugin>(pluginB),
			configure<Plugin>(pluginA, new TestOptions("custom")),
		],
	});
	const instance = manager.registry.plugins.get(pluginA);
	assert instance !== null;
	assert valueOf(instance!.options) == "custom";
	assert indexOf(manager, pluginA) < indexOf(manager, pluginB);
	manager.destroy();
}

class Resolved {
	dependency: Plugin | null = null;
}

test "registration keeps the list's order, so an earlier plugin is there for a later one" {
	const resolved = new Resolved();
	const dependency: PluginFactory<Plugin> = (manager: DragDropManager, options: unknown): Plugin =>
		new PluginA(manager, options);
	const consumer: PluginFactory<Plugin> = (manager: DragDropManager, options: unknown): Plugin => {
		const plugin = new PluginB(manager, options);
		resolved.dependency = manager.registry.plugins.get(dependency);
		return plugin;
	};
	const manager = new DragDropManager({
		plugins: [
			descriptor<Plugin>(dependency),
			descriptor<Plugin>(consumer),
			configure<Plugin>(dependency, new TestOptions("x")),
		],
	});
	assert resolved.dependency instanceof PluginA;
	manager.destroy();
}

test "configure with empty options gives the plugin those options" {
	const empty = new TestOptions(null);
	const manager = new DragDropManager({
		plugins: [
			descriptor<Plugin>(pluginA),
			descriptor<Plugin>(pluginB),
			configure<Plugin>(pluginA, empty),
		],
	});
	const instance = manager.registry.plugins.get(pluginA);
	assert instance !== null;
	assert instance!.options === empty;
	assert valueOf(instance!.options) == "empty";
	assert indexOf(manager, pluginA) < indexOf(manager, pluginB);
	manager.destroy();
}

test "a plugin listed twice is created once" {
	const count = new Count();
	const tracked = counted(count);
	const manager = new DragDropManager({
		plugins: [
			descriptor<Plugin>(tracked),
			descriptor<Plugin>(pluginB),
			configure<Plugin>(tracked, new TestOptions("x")),
		],
	});
	assert count.n == 1, `${count.n}`;
	manager.destroy();
}

test "a plugin listed more than twice takes the rightmost options" {
	const manager = new DragDropManager({
		plugins: [
			configure<Plugin>(pluginA, new TestOptions("first")),
			descriptor<Plugin>(pluginB),
			configure<Plugin>(pluginA, new TestOptions("second")),
			configure<Plugin>(pluginA, new TestOptions("third")),
		],
	});
	assert valueOf(manager.registry.plugins.get(pluginA)!.options) == "third";
	assert indexOf(manager, pluginA) < indexOf(manager, pluginB);
	manager.destroy();
}
