extends RefCounted

const Layers := preload("res://system_override_draw_layers.gd")
const SIZE := Vector2i(1280, 720)
const ROOM_SHADER := preload("res://system_override_display_room.gdshader")
const COVERAGE_SHADER := preload("res://system_override_display_room_coverage.gdshader")
const TRANSFER_SHADER := preload("res://system_override_display_transfer.gdshader")
const HEADER_SIZE := 40
const CATALOG_HEADER_SIZE := 72
const CATALOG_ROOT := "res://system-override-display/rooms"
const DRAW_SIZE := 180
const QUAD_ORDER := [0, 1, 2, 3]

var presentation: SubViewport
var _plate: SubViewport
var _background: MeshInstance3D
var _textures: Array[Texture2D] = []
var _catalog := {}
var _texture_identity := PackedByteArray()
var _texture_filter := CanvasItem.TEXTURE_FILTER_LINEAR
var _room_msaa := Viewport.MSAA_DISABLED
var _analytic_coverage := false
var _coverage: MeshInstance2D
var _room_payload := PackedByteArray()
var _present_gamma: ImageTexture
var _layers: Array[Polygon2D] = []
var _tint: Polygon2D

static func create(folder: String, layout: Dictionary, gamma: Variant = null) -> RefCounted:
	var file := folder.path_join("room-layers.json")
	if not FileAccess.file_exists(file):
		return null
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not manifest is Dictionary or manifest.get("version") != 1 or not manifest.get("layout") is Dictionary:
		return null
	for key in ["path", "rows", "even_width", "tile_count"]:
		if manifest.layout.get(key) != layout.get(key):
			return null
	if not manifest.get("layers") is Array or manifest.layers.size() != 2:
		return null
	var assets: Array[Texture2D] = []
	for slot in 2:
		var role := "room" if slot == 0 else "shade"
		var name := "system-override-%s.dds" % role
		var record: Variant = manifest.layers[slot]
		if not record is Dictionary or record.get("role") != role or record.get("file") != name:
			return null
		var path := folder.path_join(name)
		if FileAccess.get_sha256(path) != record.get("sha256"):
			return null
		var image := Layers.read_dds(path)
		if image == null:
			return null
		assets.append(ImageTexture.create_from_image(image))
	var view := new()
	view._textures = assets
	view._load_catalog()
	if manifest.get("sampler") == "point":
		view._texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if manifest.get("msaa_2d") == 2 and OS.has_feature("windows"):
		var compatibility := RenderingServer.get_current_rendering_method() == "gl_compatibility"
		view._analytic_coverage = compatibility and view._texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST
		if not compatibility:
			view._room_msaa = Viewport.MSAA_2X
	if gamma is Dictionary and gamma.get("format") == "rgb10":
		var path := folder.path_join("present-gamma.lut")
		if FileAccess.get_sha256(path) == gamma.get("sha256"):
			var raw := FileAccess.get_file_as_bytes(path)
			if raw.size() == 256 * 4:
				var image := Image.create_empty(256, 1, false, Image.FORMAT_RGBAF)
				for index in 256:
					var rgb := raw.decode_u32(index * 4)
					image.set_pixel(index, 0, Color(float((rgb >> 20) & 1023) / 1023.0,
						float((rgb >> 10) & 1023) / 1023.0, float(rgb & 1023) / 1023.0, 1.0))
				view._present_gamma = ImageTexture.create_from_image(image)
	return view

static func create_campaign_plate(parent: Node) -> RefCounted:
	var view := new()
	view._load_catalog()
	if view._catalog.is_empty():
		return null
	view._texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	view._room_msaa = Viewport.MSAA_2X
	# These 2D room colors are already in the campaign canvas color space.
	view.attach_plate(parent, Vector2(0.5, 0.5))
	return view

func _load_catalog() -> void:
	var path := CATALOG_ROOT.path_join("index.json")
	if FileAccess.file_exists(path):
		var catalog = JSON.parse_string(FileAccess.get_file_as_string(path))
		if catalog is Dictionary:
			_catalog = catalog

func plate_texture() -> Texture2D:
	return _plate.get_texture()

func attach_plate(parent: Node, pixel_center: Vector2) -> void:
	# Keep the room target under its consumer so original-swap data is drawn first.
	_plate = Layers.display_viewport(parent, SIZE)
	_plate.disable_3d = true
	_plate.msaa_2d = _room_msaa
	_plate.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for slot in 2:
		var layer := Polygon2D.new()
		layer.position = pixel_center
		var material := ShaderMaterial.new()
		material.shader = Layers.GRID_SHADER
		layer.texture = _textures[slot] if slot < _textures.size() else null
		layer.texture_filter = _texture_filter
		layer.material = material
		_plate.add_child(layer)
		_layers.append(layer)
	_tint = Polygon2D.new()
	_tint.position = pixel_center
	_tint.hide()
	_plate.add_child(_tint)
	if _analytic_coverage:
		_coverage = MeshInstance2D.new()
		var coverage_material := ShaderMaterial.new()
		coverage_material.shader = COVERAGE_SHADER
		coverage_material.set_shader_parameter("room_texture", _textures[0])
		coverage_material.set_shader_parameter("shade_texture", _textures[1])
		_coverage.material = coverage_material
		_plate.add_child(_coverage)

func attach(parent: Node, board: SubViewport, pixel_center: Vector2) -> void:
	attach_plate(board, pixel_center)
	_background = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	_background.mesh = quad
	_background.custom_aabb = AABB(Vector3(-8, -8, -8), Vector3(16, 16, 16))
	var room_material := ShaderMaterial.new()
	room_material.shader = ROOM_SHADER
	room_material.set_shader_parameter("original_room", _plate.get_texture())
	_background.material_override = room_material
	_background.hide()
	board.add_child(_background)
	var decode_rendering_device := RenderingServer.get_current_rendering_method() != "gl_compatibility"
	if not decode_rendering_device and _present_gamma == null:
		presentation = board
		return
	presentation = Layers.display_viewport(parent, SIZE)
	presentation.disable_3d = true
	presentation.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rgb_blit := TextureRect.new()
	rgb_blit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rgb_blit.size = Vector2(SIZE)
	rgb_blit.texture = board.get_texture()
	var transfer_material := ShaderMaterial.new()
	transfer_material.shader = TRANSFER_SHADER
	transfer_material.set_shader_parameter("decode_rendering_device", decode_rendering_device)
	if _present_gamma != null:
		transfer_material.set_shader_parameter("use_present_gamma", true)
		transfer_material.set_shader_parameter("present_gamma", _present_gamma)
	rgb_blit.material = transfer_material
	presentation.add_child(rgb_blit)

func enable_composition(enabled: bool) -> void:
	_background.visible = enabled

func warm_up(active: bool) -> void:
	_background.visible = active
	_room_payload.clear()
	if _coverage != null:
		_coverage.mesh = null
	_tint.hide()
	var sample := PackedVector2Array([Vector2.ZERO, Vector2(16, 0), Vector2(16, 16), Vector2(0, 16)])
	for layer in _layers:
		layer.polygon = sample if active else PackedVector2Array()
		layer.uv = layer.polygon
		if active:
			layer.material.set_shader_parameter("atlas_bounds", Vector4(0, 1, 0, 1))
	if active:
		_plate.render_target_update_mode = SubViewport.UPDATE_ONCE
		presentation.render_target_update_mode = SubViewport.UPDATE_ONCE

func _select_textures(identity: PackedByteArray) -> bool:
	if identity == _texture_identity:
		return true
	var assets: Array[Texture2D] = []
	for slot in 2:
		var key := identity.slice(slot * 16, (slot + 1) * 16).hex_encode()
		var entry: Dictionary = _catalog.get(key, {})
		if entry.is_empty() or int(entry.slot) != slot:
			return false
		var path := CATALOG_ROOT.path_join(entry.file)
		if FileAccess.get_sha256(path) != entry.sha256:
			return false
		var image := Layers.read_dds(path)
		if image == null:
			return false
		assets.append(ImageTexture.create_from_image(image))
	_textures = assets
	_texture_identity = identity
	_room_payload.clear()
	for slot in 2:
		_layers[slot].texture = _textures[slot]
	if _coverage != null:
		_coverage.material.set_shader_parameter("room_texture", _textures[0])
		_coverage.material.set_shader_parameter("shade_texture", _textures[1])
	print("HLEIG_CAMPAIGN_ROOM_COMPOSED room=", _catalog[identity.slice(0, 16).hex_encode()].file)
	return true

func submit(data: PackedByteArray, swap: int, session: int, revision: int, draw_tint := true) -> bool:
	var header := CATALOG_HEADER_SIZE if data.size() >= CATALOG_HEADER_SIZE and data.decode_u32(0) == 0x32524F53 else HEADER_SIZE
	var magic := 0x32524F53 if header == CATALOG_HEADER_SIZE else 0x31524F53
	var count := data.decode_u32(8)
	if (count not in [2, 3] or data.size() != header + count * DRAW_SIZE or data.decode_u32(0) != magic
			or data.decode_u32(4) != data.size() or data.decode_u32(12) != 3):
		return false
	if data.decode_u64(16) != swap or data.decode_u64(24) != session or data.decode_u64(32) != revision:
		return false
	if header == CATALOG_HEADER_SIZE and not _select_textures(data.slice(HEADER_SIZE, header)):
		return false
	if not draw_tint:
		count = 2
	var payload := data.slice(header, header + count * DRAW_SIZE)
	if payload == _room_payload:
		if presentation != null:
			presentation.render_target_update_mode = SubViewport.UPDATE_ONCE
		return true
	var faces := []
	for slot in count:
		var at := header + slot * DRAW_SIZE
		if data.decode_u32(at) != slot:
			return false
		var bounds := _vector(data, at + 148)
		var clip := Projection(_vector(data,at+84),_vector(data,at+100),_vector(data,at+116),_vector(data,at+132))
		var points := PackedVector2Array()
		var uv := PackedVector2Array()
		var rgba := PackedColorArray()
		var atlas_size := _textures[slot].get_size() if slot < 2 else Vector2.ZERO
		for vertex: int in QUAD_ORDER:
			var start := at + 4 + vertex * 20
			var point := clip * Vector4(data.decode_float(start),data.decode_float(start+4),
				data.decode_float(start+8),1)
			if not point.is_finite() or absf(point.w) < 0.00001:
				return false
			var normalized := Vector2(point.x, point.y) / point.w
			points.append((normalized * Vector2(1,-1) + Vector2.ONE) * (Vector2(SIZE) * 0.5))
			uv.append(Vector2(data.decode_float(start+12), data.decode_float(start+16)) * atlas_size)
			var value := data.decode_u32(at + 164 + vertex*4)
			rgba.append(Color8((value >> 16)&255,(value >> 8)&255,value&255,value >> 24))
		faces.append({"points":points,"uv":uv,"color":rgba,
			"clamp":Vector4(bounds.x,bounds.z,bounds.y,bounds.w)})
	for slot in 2:
		var child := _layers[slot]
		var face: Dictionary = faces[slot]
		child.polygon = face.points
		child.uv = face.uv
		child.vertex_colors = face.color
		child.material.set_shader_parameter("atlas_bounds", face.clamp)
	_tint.visible = count == 3
	if count == 3:
		_tint.polygon = faces[2].points
		_tint.vertex_colors = faces[2].color
		_tint.polygons = [PackedInt32Array([0, 1, 3]), PackedInt32Array([1, 2, 3])]
	if _coverage != null:
		_update_coverage(faces)
	_room_payload = payload
	_plate.render_target_update_mode = SubViewport.UPDATE_ONCE
	if presentation != null:
		presentation.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func _update_coverage(faces: Array) -> void:
	_coverage.mesh = null
	var material: ShaderMaterial = _coverage.material
	var columns := PackedInt32Array()
	var rows := PackedInt32Array()
	for slot in 2:
		var face: Dictionary = faces[slot]
		var points: PackedVector2Array = face.points
		var uv: PackedVector2Array = face.uv
		var colors: PackedColorArray = face.color
		if not _is_rectangle(points) or not _is_rectangle(uv) or colors.count(colors[0]) != 4:
			return
		var origin := points[0] + _layers[slot].position
		var far := points[2] + _layers[slot].position
		for edge in [origin, far]:
			var column := floori(edge.x)
			var row := floori(edge.y)
			if column >= 0 and column < SIZE.x and not columns.has(column):
				columns.append(column)
			if row >= 0 and row < SIZE.y and not rows.has(row):
				rows.append(row)
		var tex_size := _textures[slot].get_size()
		var first_uv := uv[0] / tex_size
		var last_uv := uv[2] / tex_size
		var tint := colors[0]
		var prefix := "room_" if slot == 0 else "shade_"
		material.set_shader_parameter(prefix + "screen", Vector4(origin.x, origin.y, far.x, far.y))
		material.set_shader_parameter(prefix + "uv", Vector4(first_uv.x, first_uv.y, last_uv.x, last_uv.y))
		material.set_shader_parameter(prefix + "bounds", face.clamp)
		material.set_shader_parameter(prefix + "tint", Vector4(tint.r, tint.g, tint.b, tint.a))
	var vertices := PackedVector2Array()
	for column in columns:
		_append_strip(vertices, Rect2(column, 0, 1, SIZE.y))
	for row in rows:
		_append_strip(vertices, Rect2(0, row, SIZE.x, 1))
	if vertices.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var strips := ArrayMesh.new()
	strips.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_coverage.mesh = strips

func _is_rectangle(points: PackedVector2Array) -> bool:
	return points[0].x < points[2].x and points[0].y < points[2].y and \
			points[1].is_equal_approx(Vector2(points[2].x, points[0].y)) and \
			points[3].is_equal_approx(Vector2(points[0].x, points[2].y))

func _append_strip(vertices: PackedVector2Array, rect: Rect2) -> void:
	var a := rect.position
	var b := Vector2(rect.end.x, rect.position.y)
	var c := rect.end
	var d := Vector2(rect.position.x, rect.end.y)
	vertices.append_array(PackedVector2Array([a, b, c, a, c, d]))

func _vector(data: PackedByteArray, at: int) -> Vector4:
	return Vector4(data.decode_float(at),data.decode_float(at+4),data.decode_float(at+8),data.decode_float(at+12))
