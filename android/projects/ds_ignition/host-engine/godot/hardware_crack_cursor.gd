extends Node2D

const INSET := 0.43
const CORNER_LENGTH := 0.32
const TINT := Color("#ffc548")
const HALO := Color(1.0, 0.4, 0.04, 0.25)
const FOCUS_HALF_SIZE := 2.310785
const ATLAS_OPACITY := Color(1.0, 1.0, 1.0, 0.75)

# Cell centers come from the installed 10×8 and 12×10 board meshes.
const STANDARD_ORIGIN := Vector3(-18.651901, 13.964558, 0.03)
const STANDARD_PITCH := Vector2(5.545886, -5.545884)
const DENSE_ORIGIN := Vector3(-19.114055, 15.204557, 0.03)
const DENSE_PITCH := Vector2(4.621571, -4.621571)

var _outline := PackedVector2Array()
var _inner := PackedVector2Array()
var _atlas: Texture2D
var _room_atlases: Dictionary[int, Texture2D] = {}
var _mode := 0

func load_atlas(path: String, room_seat := 0) -> void:
	if not FileAccess.file_exists(path):
		return
	var image := Image.new()
	if image.load_dds_from_buffer(FileAccess.get_file_as_bytes(path)) != OK \
			or (image.is_compressed() and image.decompress() != OK) or image.get_size() != Vector2i(512, 128):
		return
	image.generate_mipmaps()
	var atlas := ImageTexture.create_from_image(image)
	if room_seat == 0:
		_atlas = atlas
	else:
		_room_atlases[room_seat] = atlas
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func present(cell: Vector2i, grid: Vector2i, camera: Projection, pixels: Vector2,
		focus := Vector2i.ZERO) -> void:
	var outline := PackedVector2Array()
	var inner := PackedVector2Array()
	var mode := 0
	if Rect2i(Vector2i.ZERO, grid).has_point(cell):
		var origin := DENSE_ORIGIN if grid.x == 12 else STANDARD_ORIGIN
		var pitch := DENSE_PITCH if grid.x == 12 else STANDARD_PITCH
		var center := origin + Vector3(cell.x * pitch.x, cell.y * pitch.y, 0.0)
		if focus.x in [1, 2] and (_atlas != null or _room_atlases.has(focus.x)):
			mode = focus.x
			center.z = 0.028769 if grid.x == 12 else -0.002571
			inner = _project(center, Vector2.ONE * FOCUS_HALF_SIZE, camera, pixels)
			outline = _project(center, Vector2.ONE * FOCUS_HALF_SIZE * (1.0 + 0.002 * focus.y), camera, pixels)
		else:
			outline = _project(center, pitch.abs() * INSET, camera, pixels)
	if outline != _outline or inner != _inner or mode != _mode:
		_outline = outline
		_inner = inner
		_mode = mode
		queue_redraw()

static func _project(center: Vector3, half_size: Vector2, camera: Projection, pixels: Vector2) -> PackedVector2Array:
	var projected := PackedVector2Array()
	for corner: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		var offset := corner * half_size
		var clip := camera * Vector4(center.x + offset.x, center.y + offset.y, center.z, 1.0)
		if not clip.is_finite() or clip.w <= 0.001:
			return PackedVector2Array()
		projected.append((Vector2.ONE + Vector2(clip.x, -clip.y) / clip.w) * pixels * 0.5)
	return projected

func _draw() -> void:
	if _mode != 0 and _outline.size() == 4 and _inner.size() == 4:
		var room_atlas: Texture2D = _room_atlases.get(_mode)
		if room_atlas != null:
			# Stock MP1 uses the first quarter and a transparent inner tile at rest.
			_draw_atlas(_outline, 0.0, room_atlas)
			return
		var atlas_x := 0.25 if _mode == 2 else 0.0
		_draw_atlas(_outline, atlas_x, _atlas)
		_draw_atlas(_inner, atlas_x + 0.5, _atlas)
		return
	for index in _outline.size():
		var corner := _outline[index]
		var incoming := corner.lerp(_outline[(index + 3) % 4], CORNER_LENGTH)
		var outgoing := corner.lerp(_outline[(index + 1) % 4], CORNER_LENGTH)
		var edge := PackedVector2Array([incoming, corner, outgoing])
		draw_polyline(edge, HALO, 6.0, true)
		draw_polyline(edge, TINT, 2.0, true)

func _draw_atlas(points: PackedVector2Array, atlas_x: float, atlas: Texture2D) -> void:
	var uv := PackedVector2Array([Vector2(atlas_x, 0.0), Vector2(atlas_x + 0.25, 0.0),
		Vector2(atlas_x + 0.25, 1.0), Vector2(atlas_x, 1.0)])
	draw_polygon(points, PackedColorArray([ATLAS_OPACITY]), uv, atlas)
