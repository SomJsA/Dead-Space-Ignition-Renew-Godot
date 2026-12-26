extends TextureRect

const Backdrop := preload("res://trace_route_background.gdshader")
const Geometry := preload("res://act13_captured_geometry.gd")
const BASE_SIZE := Vector2i(1280, 720)

var _folder: String
var _atlases: Dictionary
var _cached: Dictionary[String, Texture2D] = {}
var _shader: ShaderMaterial
var _surface: SubViewport
var _drawn_layers: Array = []

func bind_assets(folder: String) -> bool:
	_folder = folder.path_join("background")
	var path := _folder.path_join("atlases.json")
	if not FileAccess.file_exists(path):
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("schema") != 1 or not data.get("atlases") is Dictionary:
		return false
	_atlases = data.atlases
	_shader = ShaderMaterial.new()
	_shader.shader = Backdrop
	_surface = SubViewport.new()
	_surface.size = BASE_SIZE
	_surface.disable_3d = true
	_surface.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var layers := ColorRect.new()
	layers.size = BASE_SIZE
	layers.material = _shader
	_surface.add_child(layers)
	add_child(_surface)
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture = _surface.get_texture()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	return true

func _ready() -> void:
	get_viewport().size_changed.connect(_resize)
	_resize()

func _resize() -> void:
	size = get_viewport_rect().size

func apply_exchange(draws: Array) -> void:
	if draws.size() != 3:
		hide()
		return
	if draws == _drawn_layers:
		show()
		return
	var rects := PackedVector4Array()
	var coordinates := PackedVector4Array()
	var clamps := PackedVector4Array()
	var tints := PackedVector4Array()
	var shade := PackedVector4Array()
	for index in range(3):
		var row: Dictionary = draws[index]
		if not row.get("position", []) is Array or row.position.size() != 4 or not row.get("color", []) is Array or row.color.size() != 4:
			hide()
			return
		var position := Geometry.vector4(row.position)
		var tint := Geometry.vector4(row.color)
		if not position.is_finite() or not tint.is_finite() or position.z <= position.x or position.w <= position.y:
			hide()
			return
		rects.append(position)
		tints.append(tint)
		if index == 2:
			var corners: Array = row.get("corner_colors", [row.color, row.color, row.color, row.color])
			if corners.size() != 4:
				hide()
				return
			for corner: Variant in corners:
				if not corner is Array or corner.size() != 4 or not Geometry.vector4(corner).is_finite():
					hide()
					return
				shade.append(Geometry.vector4(corner))
		else:
			var texture := _texture(String(row.get("texture", "")))
			if texture == null or not row.get("uv", []) is Array or row.uv.size() != 4 \
					or not row.get("uv_clamp", []) is Array or row.uv_clamp.size() != 4:
				hide()
				return
			coordinates.append(Geometry.vector4(row.uv))
			clamps.append(Geometry.vector4(row.uv_clamp))
			_shader.set_shader_parameter("base_atlas" if index == 0 else "overlay_atlas", texture)
	_shader.set_shader_parameter("layer_rects", rects)
	_shader.set_shader_parameter("layer_uvs", coordinates)
	_shader.set_shader_parameter("atlas_bounds", clamps)
	_shader.set_shader_parameter("tints", tints)
	_shader.set_shader_parameter("shade", shade)
	_drawn_layers = draws
	_surface.render_target_update_mode = SubViewport.UPDATE_ONCE
	show()

func _texture(key: String) -> Texture2D:
	if key.length() != 16 or not _atlases.has(key):
		return null
	if _cached.has(key):
		return _cached[key]
	var entry: Dictionary = _atlases[key]
	var file := _folder.path_join(key + ".dds")
	if FileAccess.get_sha256(file) != entry.get("sha256"):
		return null
	var image := Geometry.read_dds_image(file, 0)
	if image == null or image.get_size() != Vector2i(2048, 2048):
		return null
	var texture := ImageTexture.create_from_image(image)
	if _cached.size() >= 4:
		_cached.erase(_cached.keys()[0])
	_cached[key] = texture
	return texture
