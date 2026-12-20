// dnd-kit packages/abstract/src/core/collision/utilities.ts @5fb553a.
import { Collision, CollisionType } from "./types";

export function sortCollisions(a: Collision, b: Collision): float64 {
	if (a.priority == b.priority) {
		if (a.type == b.type) { return b.value - a.value; }
		return ((b.type as int32) - (a.type as int32)) as float64;
	}
	return (b.priority - a.priority) as float64;
}

test "collisions sort by priority, then type, then value, greatest first" {
	const list: Collision[] = [
		{ id: "low", priority: 1, type: CollisionType.PointerIntersection, value: 9 },
		{ id: "shape", priority: 2, type: CollisionType.ShapeIntersection, value: 9 },
		{ id: "near", priority: 2, type: CollisionType.PointerIntersection, value: 2 },
		{ id: "far", priority: 2, type: CollisionType.PointerIntersection, value: 1 },
	];
	list.sort(sortCollisions);
	assert list.map((c: Collision): string => c.id).join(",") == "near,far,shape,low";
}
