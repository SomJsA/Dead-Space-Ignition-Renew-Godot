extends RefCounted

const SHADER = preload("res://act13_shaft_coverage.gdshader")
const MAX_EDGES := 16
const QUAD_PADDING := Vector2(2.0, 2.0)
const SOFTENING_START := 0.096
const SOFTENING_FULL := 0.174

var edge_texture: ImageTexture
var _quads: Array[PackedVector2Array] = []
var _color_indices := PackedInt32Array()

func update(groups: Array[Array]) -> void:
	_quads.clear()
	_color_indices.clear()
	var planes := PackedFloat32Array()
	for beam in range(groups.size()):
		for polygon: PackedVector2Array in groups[beam]:
			_append_polygon(polygon, planes)
			_color_indices.append(beam)
	if _quads.is_empty():
		return
	var image := Image.create_from_data(MAX_EDGES, _quads.size(), false,
		Image.FORMAT_RGBAF, planes.to_byte_array())
	if edge_texture == null:
		edge_texture = ImageTexture.create_from_image(image)
	elif edge_texture.get_height() != _quads.size():
		edge_texture.set_image(image)
	else:
		edge_texture.update(image)

func draw(source: Node2D, colors: Array[Color]) -> void:
	for index in range(_quads.size()):
		var row := Vector2(index + 0.5, 0.5)
		source.draw_polygon(_quads[index], PackedColorArray([colors[_color_indices[index]]]),
			PackedVector2Array([row, row, row, row]))

func _append_polygon(polygon: PackedVector2Array, planes: PackedFloat32Array) -> void:
	var longest_edge := Vector2.ZERO
	var center := Vector2.ZERO
	for index in range(polygon.size()):
		var edge := polygon[(index + 1) % polygon.size()] - polygon[index]
		if edge.length_squared() > longest_edge.length_squared():
			longest_edge = edge
		center += polygon[index]
	center /= polygon.size()
	var along := longest_edge.normalized()
	var across := along.orthogonal()
	var lower := Vector2.INF
	var upper := -Vector2.INF
	var first_plane := planes.size()
	planes.resize(first_plane + MAX_EDGES * 4)
	planes[first_plane + 3] = polygon.size()
	# Keep the native thin core on spans close to a screen axis. Fade in
	# coverage smoothly as a reflecting mirror takes the span diagonally.
	var diagonal := minf(absf(along.x), absf(along.y))
	planes[first_plane + 7] = smoothstep(SOFTENING_START, SOFTENING_FULL, diagonal)
	for index in range(polygon.size()):
		var point := polygon[index]
		var local := Vector2(point.dot(along), point.dot(across))
		lower = lower.min(local)
		upper = upper.max(local)
		var normal := (polygon[(index + 1) % polygon.size()] - point).orthogonal().normalized()
		if normal.dot(center - point) < 0.0:
			normal = -normal
		var plane := first_plane + index * 4
		planes[plane] = normal.x
		planes[plane + 1] = normal.y
		planes[plane + 2] = -normal.dot(point) * 0.5
	lower -= QUAD_PADDING
	upper += QUAD_PADDING
	_quads.append(PackedVector2Array([along * lower.x + across * lower.y,
		along * upper.x + across * lower.y, along * upper.x + across * upper.y,
		along * lower.x + across * upper.y]))
