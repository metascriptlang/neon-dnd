// dnd-kit packages/dom/src/core/plugins/stylesheet/StyleInjector.ts @5fb553a. dnd-kit injects CSS
// rules into the documents a drag touches; a Neon library has no stylesheet over every node, so the
// rules are Styles merged into `style`, which the app's root View takes.
import { Style, layerStyles } from "../../../neon/src/render/style";
import { Draggable } from "../entities/draggable";
import { DragDropManager } from "../manager/manager";
import { CorePlugin, Plugin, descriptor } from "./plugin";
import { CleanupFunction, Reactive, untracked } from "../state/reactive";

class Rule {
	readonly style: Style;
	readonly retain: boolean;

	constructor(style: Style, retain: boolean) {
		this.style = style;
		this.retain = retain;
	}
}

export class StyleInjector extends CorePlugin {
	private rules: Reactive<Rule[]> = new Reactive<Rule[]>([]);
	private engaged: Reactive<boolean> = new Reactive<boolean>(false);

	constructor(manager: DragDropManager, options: unknown) {
		super(manager, options);
		this.registerEffect((): CleanupFunction | null => {
			const status = manager.dragOperation.status;
			if (status.initializing || status.initialized) { this.engaged.value = true; }
			return null;
		});
	}

	// A retained rule stays applied between drags once a drag has used it, as dnd-kit keeps it
	// injected in a root that took part in a drag.
	register(style: Style, retain: boolean = false): CleanupFunction {
		const rule = new Rule(style, retain);
		untracked<boolean>((): boolean => {
			this.rules.value = [...this.rules.value, rule];
			return true;
		});
		return () => {
			untracked<boolean>((): boolean => {
				this.rules.value = this.rules.value.filter((r: Rule): boolean => r !== rule);
				return true;
			});
		};
	}

	get style(): Style {
		const status = this.manager.dragOperation.status;
		const active = status.initializing || status.initialized;
		const engaged = this.engaged.value;
		const layers: Style[] = [{}];
		for (const rule of this.rules.value) {
			if (active || (rule.retain && engaged)) { layers.push(rule.style); }
		}
		return layerStyles(layers);
	}

	destroy(): void {
		this.rules.value = [];
		this.engaged.value = false;
		super.destroy();
	}
}

export function styleInjector(manager: DragDropManager, options: unknown): Plugin {
	return new StyleInjector(manager, options);
}

// dnd-kit's DOM manager always carries a StyleInjector; here a plugin that injects styles adds it.
export function styleInjectorOf(manager: DragDropManager): StyleInjector {
	return manager.registry.plugins.register(styleInjector) as StyleInjector;
}

async function settle(): Promise<void> {
	for (let i: int32 = 0; i < 40; i += 1) { await Promise.resolve(0); }
}

test "a rule applies while a drag runs, and a retained one stays after it" {
	const manager = new DragDropManager({ plugins: [descriptor<Plugin>(styleInjector)] });
	const injector = styleInjectorOf(manager);
	new Draggable({ id: "a", register: false }, manager).register();
	injector.register({ cursor: "grabbing" });
	const unregister = injector.register({ zIndex: 3 }, true);
	assert injector.style.cursor === null && injector.style.zIndex === null;
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert injector.style.cursor == "grabbing" && injector.style.zIndex == 3;
	manager.actions.stop({});
	await settle();
	assert manager.dragOperation.status.idle;
	assert injector.style.cursor === null && injector.style.zIndex == 3;
	unregister();
	assert injector.style.zIndex === null;
	manager.destroy();
}

test "a later rule wins over an earlier one" {
	const manager = new DragDropManager();
	const injector = styleInjectorOf(manager);
	assert manager.registry.plugins.get(styleInjector) !== null;
	new Draggable({ id: "a", register: false }, manager).register();
	injector.register({ cursor: "grab" });
	injector.register({ cursor: "grabbing" });
	manager.actions.start({ source: "a", coordinates: { x: 0, y: 0 } });
	await settle();
	assert injector.style.cursor == "grabbing";
	manager.destroy();
}
