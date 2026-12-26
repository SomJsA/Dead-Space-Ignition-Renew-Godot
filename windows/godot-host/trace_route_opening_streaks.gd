extends Node3D

const ColoredMesh := preload("res://trace_route_opening_colored_mesh.gd")
const Additive := preload("res://trace_route_opening_streak.gdshader")
const MAX_DRAWS := 4

var _emission := false
var _priority := 0
var _mesh: ArrayMesh
var _vertices := ""
var _indices := ""
var _instances: Array[ColoredMesh] = []

func configure(emission: bool, priority: int) -> void:
	_emission = emission
	_priority = priority

func apply_exchange(source: Dictionary, rect: Array = []) -> bool:
	for instance in _instances:
		instance.hide()
	if source.is_empty():
		return false

	var vertices := String(source.get("vertices", ""))
	var indices := String(source.get("indices", ""))
	if vertices != _vertices or indices != _indices:
		_mesh = ColoredMesh.decode_source_mesh(vertices, indices)
		_vertices = vertices
		_indices = indices
		for instance in _instances:
			instance.mesh = _mesh
	if _mesh == null:
		return false

	var draws: Array = source.get("emission" if _emission else "base", [])
	var visible_draw := false
	var instance_index := 0
	for draw in draws.slice(0, MAX_DRAWS):
		if draw is not Dictionary:
			continue
		if instance_index == _instances.size():
			var instance := ColoredMesh.new()
			instance.configure(_mesh, _emission, _priority + instance_index, null if _emission else Additive)
			add_child(instance)
			_instances.append(instance)
		visible_draw = _instances[instance_index].apply_exchange(draw, rect) or visible_draw
		instance_index += 1
	return visible_draw
