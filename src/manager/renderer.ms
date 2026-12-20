// dnd-kit packages/abstract/src/core/manager/renderer.ts @5fb553a. dnd-kit's renderer is an object
// whose `rendering` getter returns the promise; here the renderer is that getter.
export type Renderer = () => Promise<void>;

export function resolved(): Promise<void> {
	return new Promise<void>((resolve, reject) => { resolve(); });
}

export const defaultRenderer: Renderer = (): Promise<void> => resolved();
