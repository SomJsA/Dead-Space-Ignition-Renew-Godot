extends RefCounted
## Presents a local material witness only on the exact original draw exchange it describes.

const Raster := preload("res://trace_route_captured_surface.gdshader")
const OUTPUT_SIZE := Vector2i(1280, 720)
const XENOS_RAIL_TEXTURE_SIZE := Vector2i(128, 64)
enum Channel { BASE_TEXTURE, MIXED_COLOR, SCAN_ALPHA, ADDITIVE_RGB }

var _viewport: SubViewport
var _draw: MeshInstance3D
var _source: Dictionary
var _basis: Projection
var _has_mix := false
var _has_color_mipmaps := false

func configure(parent: Node, folder: String) -> bool:
	var receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("rail-witness.json")))
	return configure_receipt(parent, folder, receipt)

func configure_receipt(parent: Node, folder: String, receipt: Variant) -> bool:
	if _viewport != null:
		return false
	if not receipt is Dictionary or receipt.get("version") != 1:
		return false
	if not receipt.has_all(["step", "generation", "revision", "swap", "draw", "texture_sha256", "positions", "uv", "indices", "scissor", "columns"]):
		return false
	if (not receipt.texture_sha256 is String or receipt.texture_sha256.length() != 64
			or not receipt.columns is Array or not _is_clip(receipt.columns) or not receipt.scissor is Array):
		return false
	var bounds: Array = receipt.scissor
	if bounds.size() != 4:
		return false
	for coordinate in bounds:
		if not _is_integer(coordinate):
			return false
	var area := Rect2i(bounds[0], bounds[1], bounds[2] - bounds[0], bounds[3] - bounds[1])
	if not area.has_area() or not Rect2i(Vector2i.ZERO, OUTPUT_SIZE).encloses(area):
		return false

	var texture_path := folder.path_join("track-reference.dds")
	if FileAccess.get_sha256(texture_path) != receipt.texture_sha256:
		return false
	var image := Image.new()
	if image.load_dds_from_buffer(FileAccess.get_file_as_bytes(texture_path)) != OK \
			or image.get_size() != XENOS_RAIL_TEXTURE_SIZE or image.get_format() != Image.FORMAT_DXT5:
		return false
	if OS.has_feature("mobile") and image.decompress() != OK:
		return false
	var mesh := _mesh(receipt)
	if mesh == null:
		return false

	var material := ShaderMaterial.new()
	material.shader = Raster
	var base := ImageTexture.create_from_image(image)
	_has_color_mipmaps = image.has_mipmaps()
	material.set_shader_parameter("base_layer", base)
	if receipt.has("mix"):
		if not _bind_mix(material, receipt.mix, folder, base, _has_color_mipmaps):
			return false
		_has_mix = true
	material.set_shader_parameter("source_scissor", Vector4(bounds[0], bounds[1], bounds[2], bounds[3]))
	_basis = _projection(receipt.columns)
	material.set_shader_parameter("source_clip", _basis)
	var viewport := SubViewport.new()
	viewport.size = OUTPUT_SIZE
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.use_hdr_2d = _has_mix
	if receipt.has("render_target"):
		if not _bind_render_target(viewport, material, area, receipt.render_target):
			viewport.free()
			return false
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.extra_cull_margin = 10000.0
	instance.hide()
	viewport.add_child(instance)
	parent.add_child(viewport)
	_viewport = viewport
	_draw = instance
	_source = receipt
	return true

func select(witness: Dictionary) -> bool:
	if _viewport == null:
		return false
	var track: Dictionary = witness.track
	var matches: bool = witness.step == _source.step and witness.generation == _source.generation \
			and witness.revision == _source.revision and witness.swap == _source.swap \
			and track.ordinal == _source.draw and _is_clip(track.columns.slice(0, 16)) \
			and _projection(track.columns) == _basis
	_draw.visible = matches
	if matches:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return matches

func texture() -> Texture2D:
	return _viewport.get_texture()

func release() -> void:
	if _viewport != null:
		_viewport.queue_free()
		_viewport = null

func fits_playfield() -> bool:
	return not _source.has("render_target")

func refresh_playfield(receipt: Dictionary, replace_geometry: bool, replace_mix: bool) -> bool:
	if _draw == null or not _has_mix or not fits_playfield():
		return false
	var mesh: ArrayMesh
	if replace_geometry:
		mesh = _mesh(receipt)
		if mesh == null:
			return false
	if replace_mix and not _apply_mix(_draw.material_override as ShaderMaterial, receipt.mix, _has_color_mipmaps):
		return false
	if mesh != null:
		_draw.mesh = mesh
	return true

func update_playfield_projection(columns: Array, bounds: Rect2i) -> bool:
	if _viewport == null or not _has_mix or not _is_clip(columns) or not bounds.has_area() \
			or not Rect2i(Vector2i.ZERO, OUTPUT_SIZE).encloses(bounds):
		return false
	var material := _draw.material_override as ShaderMaterial
	material.set_shader_parameter("source_clip", _projection(columns))
	material.set_shader_parameter("source_scissor", Vector4(bounds.position.x, bounds.position.y, bounds.end.x, bounds.end.y))
	material.set_shader_parameter("target_clip_transform", Vector4(1.0, 1.0, 1.0 / OUTPUT_SIZE.x, 1.0 / OUTPUT_SIZE.y))
	_draw.show()
	return select_channel(Channel.ADDITIVE_RGB)

func select_channel(channel: int) -> bool:
	if _draw == null or not _draw.visible or channel < Channel.BASE_TEXTURE or channel > Channel.ADDITIVE_RGB:
		return false
	if channel != Channel.BASE_TEXTURE and not _has_mix:
		return false
	_draw.material_override.set_shader_parameter("channel", channel)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

static func _bind_render_target(viewport: SubViewport, material: ShaderMaterial, scissor: Rect2i, target: Variant) -> bool:
	if not target is Dictionary or not target.has_all(["size", "offset", "scissor_offset", "samples"]):
		return false
	for key in ["size", "offset", "scissor_offset"]:
		if not target[key] is Array or target[key].size() != 2:
			return false
		if not _is_number(target[key][0]) or not _is_number(target[key][1]):
			return false
	if not _is_integer(target.size[0]) or not _is_integer(target.size[1]) or target.samples != 2:
		return false
	var size := Vector2i(target.size[0], target.size[1])
	if size.x <= 0 or size.y <= 0 or size.x > 4096 or size.y > 4096:
		return false
	var offset := Vector2(target.offset[0], target.offset[1])
	var scissor_origin := Vector2i(target.scissor_offset[0], target.scissor_offset[1])
	var bounds := Rect2i(scissor.position + scissor_origin, scissor.size).intersection(Rect2i(Vector2i.ZERO, size))
	if not bounds.has_area():
		return false
	var scale := Vector2(OUTPUT_SIZE) / Vector2(size)
	var shift := scale + 2.0 * offset / Vector2(size) - Vector2.ONE
	material.set_shader_parameter("target_clip_transform", Vector4(scale.x, scale.y, shift.x, shift.y))
	material.set_shader_parameter("source_scissor", Vector4(bounds.position.x, bounds.position.y, bounds.end.x, bounds.end.y))
	viewport.size = size
	viewport.msaa_3d = Viewport.MSAA_2X
	return true

static func _bind_mix(material: ShaderMaterial, mix: Variant, folder: String, base: Texture2D, has_mipmaps: bool) -> bool:
	if not mix is Dictionary or not mix.get("scan_sha256") is String:
		return false
	var mask_path := folder.path_join("scan-mask.png")
	if not mix.scan_sha256 is String or FileAccess.get_sha256(mask_path) != mix.scan_sha256:
		return false
	var mask := Image.new()
	if mask.load_png_from_buffer(FileAccess.get_file_as_bytes(mask_path)) != OK or mask.get_size() != Vector2i(64, 64):
		return false
	if not _apply_mix(material, mix, has_mipmaps):
		return false
	material.set_shader_parameter("unorm_color", base)
	material.set_shader_parameter("scan_mask", ImageTexture.create_from_image(mask))
	return true

static func _apply_mix(material: ShaderMaterial, mix: Variant, has_mipmaps: bool) -> bool:
	if not mix is Dictionary or not mix.has_all(["backing_color", "tint_color", "tint_amount", "intensity", "scan_amount"]):
		return false
	for name in ["backing_color", "tint_color"]:
		var value: Variant = mix[name]
		if not value is Array or value.size() != 3:
			return false
		if not _is_number(value[0]) or not _is_number(value[1]) or not _is_number(value[2]):
			return false
	for name in ["tint_amount", "intensity", "scan_amount"]:
		if not _is_number(mix[name]):
			return false
	var use_mipmaps: Variant = mix.get("use_color_mipmaps", false)
	if not use_mipmaps is bool or (use_mipmaps and not has_mipmaps):
		return false
	var reference: Variant = 0.0
	if mix.has("alpha_test"):
		var alpha_test: Variant = mix.alpha_test
		if not alpha_test is Dictionary or alpha_test.get("compare") != "greater_equal":
			return false
		reference = alpha_test.get("reference")
		if not _is_number(reference) or reference < 0.0 or reference > 1.0:
			return false
	for name in ["backing_color", "tint_color"]:
		var value: Array = mix[name]
		material.set_shader_parameter(name, Vector3(value[0], value[1], value[2]))
	for name in ["tint_amount", "intensity", "scan_amount"]:
		material.set_shader_parameter(name, float(mix[name]))
	material.set_shader_parameter("use_color_mipmaps", use_mipmaps)
	material.set_shader_parameter("alpha_test_enabled", mix.has("alpha_test"))
	material.set_shader_parameter("alpha_test_reference", float(reference))
	return true

static func _mesh(receipt: Dictionary) -> ArrayMesh:
	if not receipt.positions is Array or receipt.positions.size() != 4 \
			or not receipt.uv is Array or receipt.uv.size() != 4 \
			or not receipt.indices is Array or receipt.indices.size() != 6:
		return null
	var vertices := PackedVector3Array()
	var coordinates := PackedVector2Array()
	var indices := PackedInt32Array()
	for i in range(4):
		if not receipt.positions[i] is Array or not receipt.uv[i] is Array:
			return null
		var position: Array = receipt.positions[i]
		var uv: Array = receipt.uv[i]
		if position.size() != 3 or uv.size() != 2:
			return null
		for component in position + uv:
			if not _is_number(component):
				return null
		var point := Vector3(position[0], position[1], position[2])
		var texel := Vector2(uv[0], uv[1])
		if not point.is_finite() or not texel.is_finite():
			return null
		vertices.append(point)
		coordinates.append(texel)
	for index in receipt.indices:
		if not _is_integer(index) or index < 0 or index >= 4:
			return null
		indices.append(int(index))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_INDEX] = indices
	var format_flags := 0
	if receipt.has("mix"):
		if not _bind_mesh_channels(arrays, receipt.mix):
			return null
		format_flags = Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format_flags)
	return mesh

static func _bind_mesh_channels(arrays: Array, mix: Variant) -> bool:
	if not mix is Dictionary or not mix.has_all(["detail_uv", "scan_uv", "vertex_color"]):
		return false
	var detail := PackedVector2Array()
	var scan := PackedFloat32Array()
	var colors := PackedColorArray()
	for name in ["detail_uv", "scan_uv", "vertex_color"]:
		var channel: Variant = mix[name]
		var count := 4 if name == "vertex_color" else 2
		if not channel is Array or channel.size() != 4:
			return false
		for value in channel:
			if not value is Array or value.size() != count:
				return false
			for component in value:
				if not _is_number(component):
					return false
			match name:
				"detail_uv":
					detail.append(Vector2(value[0], value[1]))
				"scan_uv":
					scan.append_array(PackedFloat32Array(value))
				"vertex_color":
					colors.append(Color(value[0], value[1], value[2], value[3]))
	arrays[Mesh.ARRAY_TEX_UV2] = detail
	arrays[Mesh.ARRAY_CUSTOM0] = scan
	arrays[Mesh.ARRAY_COLOR] = colors
	return true

static func _is_clip(columns: Array) -> bool:
	if columns.size() != 16:
		return false
	for value in columns:
		if not _is_number(value):
			return false
	return true

static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

static func _is_integer(value: Variant) -> bool:
	return _is_number(value) and int(value) == value

static func _projection(words: Array) -> Projection:
	return Projection(
		Vector4(words[0], words[1], words[2], words[3]),
		Vector4(words[4], words[5], words[6], words[7]),
		Vector4(words[8], words[9], words[10], words[11]),
		Vector4(words[12], words[13], words[14], words[15]))
