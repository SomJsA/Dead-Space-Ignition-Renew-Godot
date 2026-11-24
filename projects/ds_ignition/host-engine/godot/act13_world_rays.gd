extends Node2D

const RAY_COLORS := [Color(0.17, 0.92, 0.32), Color(0.99, 0.26, 0.26)]
const MAX_LEGS := 24
var camera: Projection
var viewport_pixels: Vector2
var projected: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
var _pid := 0
var _generation := 0
var _retired_generation := 0
var _epoch := 0
var _owner := ""
var _scene := ""

func apply_update(frame: Dictionary, allow_sparse := false) -> bool:
	if not frame.has_all(["pid", "generation", "epoch", "owner", "world"]):
		return false
	var pid := int(frame.pid)
	var generation := int(frame.generation)
	var epoch := int(frame.epoch)
	var owner := String(frame.owner)
	var scene := String(frame.get("scene", ""))
	if (pid <= 0 or generation <= _retired_generation or generation < _generation
			or epoch <= 0 or owner.is_empty() or (not allow_sparse and scene.is_empty())
			or (_pid != 0 and _pid != pid)
			or (generation == _generation and (epoch <= _epoch or owner != _owner or scene != _scene))):
		return false
	if not frame.world is Array or frame.world.size() != RAY_COLORS.size():
		return false
	var points: Array[PackedVector2Array] = []
	for ray: Variant in frame.world:
		if not ray is Array or ray.size() > MAX_LEGS or (ray.is_empty() and not allow_sparse):
			return false
		var ray_points := PackedVector2Array()
		for leg: Variant in ray:
			if not leg is Array or leg.size() != 6:
				return false
			for index in [0, 3]:
				var world := Vector4(leg[index], leg[index + 1], leg[index + 2], 1.0)
				var clip := camera * world
				if not clip.is_finite() or clip.w < 0.01:
					return false
				var ndc := Vector2(clip.x, -clip.y) / clip.w
				ray_points.append((Vector2.ONE + ndc) * viewport_pixels * 0.5)
		points.append(ray_points)
	projected = points
	_pid = pid
	_generation = generation
	_epoch = epoch
	_owner = owner
	_scene = scene
	queue_redraw()
	return true

func retire_scene() -> void:
	_retired_generation = _generation
	projected = [PackedVector2Array(), PackedVector2Array()]
	queue_redraw()

func _draw() -> void:
	for index in range(projected.size()):
		if not projected[index].is_empty():
			draw_multiline(projected[index], RAY_COLORS[index], 2.0)
