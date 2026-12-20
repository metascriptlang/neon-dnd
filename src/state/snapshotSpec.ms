import { DragDropManager } from "../manager/manager";
import { DragOperationSnapshot } from "../manager/operation";
import { Point } from "../geometry/point";
import { CleanupFunction, effect } from "./reactive";

class Runs {
	count: int32 = 0;
	last: DragOperationSnapshot | null = null;
}

test "a snapshot taken in an effect captures reactive values without subscribing to them" {
	const manager = new DragDropManager();
	const operation = manager.dragOperation;
	const runs = new Runs();
	const dispose = effect((): CleanupFunction | null => {
		runs.count += 1;
		runs.last = operation.snapshot();
		return null;
	});
	assert runs.last!.position.current.equals({ x: 0, y: 0 });
	const moved: Point = { x: 2, y: 0 };
	operation.position.current = moved;
	assert runs.count == 1, `${runs.count}`;
	assert runs.last!.position.current.equals({ x: 0, y: 0 });
	assert operation.snapshot().position.current.equals(moved);
	dispose();
	manager.destroy();
}
