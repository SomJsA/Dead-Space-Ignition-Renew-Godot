extends Node3D

const ColoredDraw := preload("res://trace_route_opening_colored_mesh.gd")

var _sources: Array[Mesh]
var _draws: Array[ColoredDraw] = []
var _emission := false

func configure(sources: Array[Mesh], emission := false) -> void:
	_sources = sources
	_emission = emission

func apply_exchange(report: Array, rect: Array = []) -> bool:
	var count := 0
	for data in report.slice(0, 16):
		if data is not Dictionary:
			continue
		var mesh_index := int(data.get("mesh", 0))
		if mesh_index < 0 or mesh_index >= _sources.size():
			continue
		if count == _draws.size():
			var draw := ColoredDraw.new()
			draw.configure(_sources[mesh_index], _emission, 8)
			_draws.append(draw)
			add_child(draw)
		_draws[count].mesh = _sources[mesh_index]
		if _draws[count].apply_exchange(data, rect):
			count += 1
	for index in range(count, _draws.size()):
		_draws[index].hide()
	return count > 0
