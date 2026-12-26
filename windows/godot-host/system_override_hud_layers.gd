extends RefCounted

const Layers := preload("res://system_override_draw_layers.gd")
const GLASS_SHADER := preload("res://system_override_display_glass.gdshader")
const SHELL_SHADER := preload("res://system_override_display_shell.gdshader")
const OPAQUE_SHADER := preload("res://system_override_display_opaque.gdshader")
const ORIGINAL_HUD_RIM := 0x36F0
const ORIGINAL_HUD_ALPHA_REFERENCE := 10.0 / 255.0
const Footer := preload("res://system_override_footer_layers.gd")
const HEADER_SIZE := 40
const DRAW_SIZE_V1 := 112
const DRAW_SIZE_V2 := 224
const MAX_LAYERS := 40
const STATE_VARIANT_SLOTS := [0x3330, 0x3390, 0x3DF0, 0x3EB0, 0x3F10, 0x3FD0]
const LIGHT_FIELDS := ["original_ambient", "original_direction_a", "original_direction_b",
	"original_direction_c", "original_light_a", "original_light_b", "original_light_c"]

var binding_count := 0
var opaque_binding_count := 0
var has_opaque_layers := false
var _footer: RefCounted
var _parts := []
var _assets := {}
var _layers := {}

static func create(folder: String, layout: Dictionary) -> RefCounted:
	var file := folder.path_join("hud-layers.json")
	if not FileAccess.file_exists(file):
		return null
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not manifest is Dictionary or int(manifest.get("version", 0)) not in [1,2] or not manifest.get("layout") is Dictionary:
		return null
	for key in ["path", "rows", "even_width", "tile_count"]:
		if manifest.layout.get(key) != layout.get(key):
			return null
	if not manifest.get("parts") is Array or manifest.parts.is_empty() or manifest.parts.size() > MAX_LAYERS:
		return null
	if not manifest.get("textures") is Dictionary or manifest.textures.size() > MAX_LAYERS:
		return null
	var assets := {}
	for name: String in manifest.textures:
		if name.get_file() != name or not name.begins_with("hud-") or not name.ends_with(".dds"):
			return null
		var path := folder.path_join(name)
		if FileAccess.get_sha256(path) != manifest.textures[name]:
			return null
		var image := Layers.read_dds(path)
		if image == null:
			return null
		assets[name] = ImageTexture.create_from_image(image)
	var configured := {}
	var has_opaque := false
	for part: Variant in manifest.parts:
		if not part is Dictionary or part.get("kind") not in ["light", "rail", "tint", "icon", "rim", "shell", "opaque", "reflective"]:
			return null
		if part.kind in ["opaque", "reflective"]:
			if not part.get("normals") is Array or part.normals.size() != part.get("xyz", []).size():
				return null
			has_opaque = true
		if part.kind != "shell" and not assets.has(part.get("texture")):
			return null
		var slot := int(part.get("binding", 0))
		if slot <= 0 or configured.has(slot):
			return null
		configured[slot] = true
	var binder := new()
	binder._assets = assets
	binder._parts = manifest.parts
	binder.has_opaque_layers = has_opaque
	binder._footer = Footer.create(folder, layout)
	return binder

func draw_order() -> Array[int]:
	var steps: Array[int] = []
	for part: Dictionary in _parts:
		steps.append(int(part.draws[0]))
	if _footer != null:
		steps.append(Footer.PROOF_DRAW)
	return steps

func attach(viewport: SubViewport, order: Array[int], pixel_center: Vector2) -> void:
	var compatibility_curve: ImageTexture
	if RenderingServer.get_current_rendering_method() == "gl_compatibility" and \
			String(Engine.get_version_info().hash).begins_with("ed1daf0bf"):
		compatibility_curve = create_compatibility_curve()
	if _footer != null:
		_footer.attach(viewport, order.find(Footer.PROOF_DRAW), pixel_center)
	for index in _parts.size():
		var part: Dictionary = _parts[index]
		var mesh := MeshInstance3D.new()
		mesh.custom_aabb = AABB(Vector3(-128, -128, -128), Vector3(256, 256, 256))
		var geometry: ArrayMesh = Layers.mesh(part)
		if part.kind == "shell":
			var arrays := geometry.surface_get_arrays(0)
			var vertex_colors := PackedColorArray()
			for tint: Array in part.colors:
				vertex_colors.append(Layers.color(tint))
			arrays[Mesh.ARRAY_COLOR] = vertex_colors
			geometry = ArrayMesh.new()
			geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.mesh = geometry
		var shader := SHELL_SHADER if part.kind == "shell" else GLASS_SHADER
		if part.kind == "rail":
			shader = Layers.SHADER
		elif part.kind == "light":
			shader = Layers.CABINET_SHADER
		elif part.kind in ["opaque", "reflective"]:
			shader = OPAQUE_SHADER
		var material := Layers.material(shader, Projection(), _assets.get(part.get("texture")), 1.0, pixel_center)
		if shader == GLASS_SHADER:
			material.set_shader_parameter("native_lighting", part.kind in ["icon", "rim"])
			if part.binding == ORIGINAL_HUD_RIM:
				material.set_shader_parameter("alpha_test_reference", ORIGINAL_HUD_ALPHA_REFERENCE)
				if compatibility_curve != null:
					material.set_shader_parameter("compatibility_curve", compatibility_curve)
					material.set_shader_parameter("use_compatibility_curve", true)
		elif shader not in [SHELL_SHADER, OPAQUE_SHADER]:
			material.set_shader_parameter("use_native_uv", true)
		if part.kind == "reflective":
			material.set_shader_parameter("transform_normal", true)
		material.render_priority = order.find(int(part.draws[0]))
		mesh.material_override = material
		mesh.hide()
		viewport.add_child(mesh)
		_layers[int(part.binding)] = {"mesh":mesh, "material":material, "kind":part.kind}

func submit(data: PackedByteArray, swap: int, session: int, revision: int, room_composited: bool, camera: Projection) -> void:
	binding_count = 0
	opaque_binding_count = 0
	if _footer != null:
		_footer.hide()
	for layer: Dictionary in _layers.values():
		layer.mesh.hide()
	if data.size() < HEADER_SIZE or data.decode_u32(4) != data.size():
		return
	var magic := data.decode_u32(0)
	if magic not in [0x31484F53,0x32484F53]:
		return
	var draw_size := DRAW_SIZE_V2 if magic == 0x32484F53 else DRAW_SIZE_V1
	var count := data.decode_u32(8)
	if count < 1 or count > MAX_LAYERS or data.decode_u32(12) != 3 or data.size() != HEADER_SIZE + count * draw_size:
		return
	if data.decode_u64(16) != swap or data.decode_u64(24) != session or data.decode_u64(32) != revision:
		return
	var used := {}
	for index in count:
		var at := HEADER_SIZE + index * draw_size
		var slot := data.decode_u32(at)
		if (slot != Footer.RECORD_SLOT and not _layers.has(slot) and slot not in STATE_VARIANT_SLOTS) or used.has(slot):
			return
		for offset in range(at + 4, at + draw_size, 4):
			if not is_finite(data.decode_float(offset)):
				return
		used[slot] = at
	for slot: int in used:
		var at: int = used[slot]
		if slot == Footer.RECORD_SLOT:
			if _footer != null and room_composited and draw_size == DRAW_SIZE_V2:
				var code_blend := RenderingServer.get_current_rendering_method() != "gl_compatibility"
				_footer.submit(data, at, camera, code_blend)
			continue
		if not _layers.has(slot):
			continue
		var layer: Dictionary = _layers[slot]
		if not room_composited and layer.kind in ["rim", "shell", "opaque", "reflective"]:
			continue
		var material: ShaderMaterial = layer.material
		var clip := Projection(_vector(data, at + 4), _vector(data, at + 20), _vector(data, at + 36), _vector(data, at + 52))
		material.set_shader_parameter("original_camera_clip", clip)
		if layer.kind in ["rim", "icon", "shell", "opaque", "reflective"]:
			if draw_size != DRAW_SIZE_V2:
				continue
			for parameter in LIGHT_FIELDS.size():
				material.set_shader_parameter(LIGHT_FIELDS[parameter], _vector(data, at + 112 + parameter * 16))
		if layer.kind in ["opaque", "reflective"]:
			if layer.kind == "reflective":
				var normal_matrix := Basis(
					Vector3(data.decode_float(at + 68), data.decode_float(at + 72), data.decode_float(at + 76)),
					Vector3(data.decode_float(at + 80), data.decode_float(at + 84), data.decode_float(at + 88)),
					Vector3(data.decode_float(at + 92), data.decode_float(at + 96), data.decode_float(at + 100)))
				material.set_shader_parameter("original_normal_matrix", normal_matrix)
			layer.mesh.show()
			opaque_binding_count += 1
			continue
		var flip_v := data.decode_float(at + 108)
		var u := Vector4(1, 0, 0, 0)
		var v := Vector4(0, -1, flip_v, 0)
		if layer.kind == "rail":
			u = _vector(data, at + 68)
			v = -_vector(data, at + 84)
			v.z += flip_v
		elif layer.kind != "shell":
			material.set_shader_parameter("original_opacity", data.decode_float(at + 104))
		if layer.kind == "shell":
			material.set_shader_parameter("original_shell_color", _vector(data, at + 68))
		else:
			material.set_shader_parameter("native_uv_u", u)
			material.set_shader_parameter("native_uv_v", v)
			material.set_shader_parameter("fragment_gain", data.decode_float(at + 100))
		layer.mesh.show()
		binding_count += 1

func _vector(data: PackedByteArray, at: int) -> Vector4:
	return Vector4(data.decode_float(at), data.decode_float(at + 4),
		data.decode_float(at + 8), data.decode_float(at + 12))

func set_code_blending(enabled: bool) -> void:
	for layer: Dictionary in _layers.values():
		layer.material.set_shader_parameter("original_code_blend", enabled)

func visible_footer_segments() -> int:
	return _footer.visible_segments if _footer != null else 0

func visible_footer_trim_draws() -> int:
	return _footer.visible_trim_draws if _footer != null else 0

static func create_compatibility_curve() -> ImageTexture:
	# Compatibility converts spatial material input with a cubic approximation
	# and encodes it through a different curve before blending. Invert that pair
	# once to keep the original HUD color codes, including the low codes.
	var bytes := PackedByteArray()
	for code in range(256):
		var linear_target := pow((float(code) / 255.0 + 0.055) / 1.055, 2.4)
		var lo := 0.0
		var hi := 1.0
		for _iteration in range(18):
			var mid := (lo + hi) * 0.5
			var value := mid * (mid * (mid * 0.305306011 + 0.682171111) + 0.012522878)
			if value < linear_target:
				lo = mid
			else:
				hi = mid
		var packed := roundi((lo + hi) * 0.5 * 65535.0)
		bytes.append(packed >> 8)
		bytes.append(packed & 255)
		bytes.append(0)
		bytes.append(255)
	return ImageTexture.create_from_image(Image.create_from_data(256, 1, false, Image.FORMAT_RGBA8, bytes))

func warm_up(active: bool, clip: Projection, code_blend: bool) -> void:
	for layer: Dictionary in _layers.values():
		layer.material.set_shader_parameter("original_camera_clip", clip)
		layer.material.set_shader_parameter("original_code_blend", code_blend)
		layer.mesh.visible = active
	if _footer != null:
		_footer.warm_up(active, clip, code_blend)
