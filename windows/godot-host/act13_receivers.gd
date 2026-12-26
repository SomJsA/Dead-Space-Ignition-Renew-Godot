extends RefCounted

const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const StateFeed = preload("res://act13_state_feed.gd")
const OpticalMaterial = preload("res://act13_mirror_optics.gd")
const RECEIVER_TILES := [Vector2i(33, 4), Vector2i(71, 5)]
const GLYPH_BITS := {"receiver_glyph_00098c90": 1, "receiver_glyph_00098de0": 2,
	"receiver_glyph_0008b5a0": 1, "receiver_glyph_0008b360": 2,
	"receiver_glyph_00098490": 4, "receiver_glyph_00097de0": 8,
	"receiver_glyph_0008ab00": 4, "receiver_glyph_0008a450": 8}

const OPTIC_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://act13_render_space.gdshaderinc"

global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 original_scissor;
uniform sampler2D original_base : repeat_enable, filter_linear_mipmap;
uniform float original_v_shift = 0.0;
varying vec4 projected_clip;

void vertex() {
	vec4 original_position = original_clip * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * original_position;
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	projected_clip = original_position;
}

void fragment() {
	vec2 pixel = (projected_clip.xy / projected_clip.w * vec2(0.5, -0.5) + 0.5) * vec2(1280.0, 720.0);
	if (any(lessThan(pixel, original_scissor.xy)) || any(greaterThanEqual(pixel, original_scissor.zw))) {
		discard;
	}
	ALBEDO = act13_output_color(texture(original_base, UV + vec2(0.0, original_v_shift)).rgb, OUTPUT_IS_SRGB);
}
"""

var _optics: Array[Dictionary] = []
var _projectors: Array[Dictionary] = []
var _extended_projectors := false

func configure(path: String, board: Dictionary) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("receiver-optics.json")))
	var model_path := path.path_join("receiver-optics.glb")
	if not manifest is Dictionary or not manifest.has_all(["frame", "capture_sha256", "receivers", "model_sha256"]) \
			or int(manifest.frame) != board.source_frame or manifest.capture_sha256 != board.capture_sha256 \
			or not manifest.receivers is Array or manifest.receivers.size() != 2 \
			or FileAccess.get_sha256(model_path) != manifest.model_sha256:
		return false
	var meshes := CapturedGeometry.import_meshes(model_path)
	var shader := Shader.new()
	shader.code = OPTIC_SHADER
	for band in RECEIVER_TILES.size():
		var record = manifest.receivers[band]
		if not record is Dictionary or not record.has_all(["mesh", "texture", "texture_sha256",
			"clip_columns", "active_v_shift", "band", "cell", "type"]) \
				or not record.texture is String or record.texture.get_file() != record.texture \
				or int(record.band) != band or Vector2i(int(record.cell), int(record.type)) != RECEIVER_TILES[band]:
			return false
		if not record.clip_columns is Array or record.clip_columns.size() != 4:
			return false
		for column in record.clip_columns:
			if not column is Array or column.size() != 4:
				return false
		var mesh: Mesh = meshes.get(record.mesh)
		var image_path := path.path_join(record.texture)
		if mesh == null or not (mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TEX_UV) \
				or FileAccess.get_sha256(image_path) != record.texture_sha256:
			return false
		var texture := CapturedGeometry.import_base_texture(image_path, 8)
		if texture == null:
			return false
		var clip: Rect2i = CapturedGeometry.STRIP_SCISSORS[band]
		var columns: Array = record.clip_columns
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("original_clip", Projection(
			CapturedGeometry.vector4(columns[0]), CapturedGeometry.vector4(columns[1]),
			CapturedGeometry.vector4(columns[2]), CapturedGeometry.vector4(columns[3])))
		material.set_shader_parameter("original_scissor", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
		material.set_shader_parameter("original_base", texture)
		_optics.append({"record": record, "mesh": mesh, "material": material})
	for optic in _optics:
		var instance := MeshInstance3D.new()
		instance.mesh = optic.mesh
		instance.material_override = optic.material
		instance.extra_cull_margin = 10000.0
		instance.hide()
		board.viewport.add_child(instance)
		optic["instance"] = instance
		optic["active"] = false
		optic["v_shift"] = 0.0
	if FileAccess.file_exists(path.path_join("receiver-projectors.json")) and not _attach_projectors(path, board):
		printerr("Invalid Act 13 receiver projector calibration")
	return true

func _attach_projectors(path: String, board: Dictionary) -> bool:
	var source = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("receiver-projectors.json")))
	var model := path.path_join("receiver-projectors.glb")
	if not source is Dictionary:
		return false
	var schema = source.get("schema")
	if (schema != 2 and schema != 3 and schema != 4) or source.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != source.get("model_sha256") \
			or not source.get("draws") is Array or source.draws.size() != (18 if schema == 4 else (14 if schema == 3 else 8)) \
			or not source.get("textures") is Array or source.textures.size() != 4:
		return false
	var meshes := CapturedGeometry.import_meshes(model)
	var textures := {}
	for row: Dictionary in source.textures:
		var file: String = row.file
		var dds := path.path_join(file)
		if file.get_file() != file or FileAccess.get_sha256(dds) != row.sha256:
			return false
		var texture := CapturedGeometry.import_base_texture(dds, int(row.mips))
		if texture == null:
			return false
		textures[file] = texture
	var shaders := {}
	for role: String in ["carrier", "scan", "glyph", "ring"]:
		var shader := Shader.new()
		var blend := "add" if role == "scan" else "mix"
		var flags: String = {"carrier": "#define CARRIER", "scan": "#define SCAN",
			"glyph": "#define RECEIVER_GLYPH", "ring": "#define RING"}[role]
		var mode := "" if role == "ring" else ", depth_draw_never, blend_" + blend
		shader.code = OpticalMaterial.SHADER % [mode, flags]
		shaders[role] = shader
	var prepared: Array[Dictionary] = []
	var selected_meshes := {}
	var count_by_role := [{}, {}]
	for row: Dictionary in source.draws:
		if not row.has_all(["cell", "mesh", "role", "clip"]):
			return false
		var index := 0 if int(row.cell) == RECEIVER_TILES[0].x else 1
		var role: String = row.role
		var mesh: Mesh = meshes.get(row.mesh)
		if int(row.cell) != RECEIVER_TILES[index].x or not shaders.has(role) \
				or mesh == null or selected_meshes.has(row.mesh) or not _valid_clip(row.clip):
			return false
		selected_meshes[row.mesh] = true
		count_by_role[index][role] = count_by_role[index].get(role, 0) + 1
		var material := ShaderMaterial.new()
		material.shader = shaders[role]
		var clip: Array = row.clip
		material.set_shader_parameter("original_clip", Projection(CapturedGeometry.vector4(clip[0]),
			CapturedGeometry.vector4(clip[1]), CapturedGeometry.vector4(clip[2]), CapturedGeometry.vector4(clip[3])))
		var phase := 0.0
		var glyph_bit: int = GLYPH_BITS.get(row.mesh, 0) if role == "glyph" else 0
		if role == "glyph" and (glyph_bit == 0 or (schema == 2 and glyph_bit > 2)):
			return false
		if role == "carrier":
			material.render_priority = -4
			OpticalMaterial.bind_carrier_material(material, row.lighting)
		elif role == "ring":
			var tint = row.get("tint")
			if not tint is Array or tint.size() != 3:
				return false
			var color := CapturedGeometry.vector3(tint)
			if not color.is_finite():
				return false
			material.set_shader_parameter("ring_tint", color)
		else:
			if not textures.has(row.get("texture")) or not is_finite(float(row.get("opacity", NAN))):
				return false
			material.render_priority = -3 if role == "scan" else -2
			if glyph_bit == 8:
				material.render_priority = -1
			material.set_shader_parameter("source_texture", textures[row.texture])
			material.set_shader_parameter("opacity", row.opacity)
			if role == "scan":
				if not is_finite(float(row.get("phase", NAN))):
					return false
				phase = fposmod(row.phase, 1.0)
				material.set_shader_parameter("original_scan_phase", phase)
		prepared.append({"target": index, "mesh": mesh, "material": material,
			"scan": role == "scan", "phase": phase, "glyph_bit": glyph_bit})
	var expected_roles := {"carrier": 1, "scan": 1, "glyph": 2}
	if schema != 2:
		expected_roles = {"carrier": 1, "scan": 1, "glyph": 4, "ring": 3 if schema == 4 else 1}
	for roles: Dictionary in count_by_role:
		if roles != expected_roles:
			return false
	for row in prepared:
		var node := MeshInstance3D.new()
		node.mesh = row.mesh
		node.material_override = row.material
		node.extra_cull_margin = 10000.0
		node.hide()
		board.viewport.add_child(node)
		row["instance"] = node
	_projectors = prepared
	_extended_projectors = schema != 2
	print("HLEIG_ACT13_RECEIVER_PROJECTORS_READY draws=%d" % prepared.size())
	return true

static func _valid_clip(value: Variant) -> bool:
	if not value is Array or value.size() != 4:
		return false
	for column in value:
		if not column is Array or column.size() != 4:
			return false
		for coord in column:
			if not (coord is int or coord is float) or not is_finite(coord):
				return false
	return true

func update(event: Dictionary) -> bool:
	var cells: PackedByteArray = event.get("board_cells", PackedByteArray())
	var visible_frame: bool = event.phase == StateFeed.FRAME and not cells.is_empty()
	var changed := false
	var source_phases: Vector2 = event.get("draw_swap", {}).get("receiver_phases", Vector2.INF)
	for index in _optics.size():
		var optic := _optics[index]
		var visible := false
		var active := false
		if visible_frame:
			var tile := StateFeed.board_cell(cells, int(optic.record.cell))
			visible = tile.type == int(optic.record.type)
			active = visible and tile.active
		if visible != optic.instance.visible:
			optic.instance.visible = visible
			changed = true
		if active != optic.active:
			optic.active = active
			changed = true
		var v_shift := float(optic.record.active_v_shift) if active else 0.0
		if visible and source_phases.is_finite():
			v_shift = 1.0 - source_phases[index]
		if not is_equal_approx(v_shift, optic.v_shift):
			optic.v_shift = v_shift
			optic.material.set_shader_parameter("original_v_shift", v_shift)
			changed = true
	var source_glyphs: Vector2i = event.get("draw_swap", {}).get("receiver_glyphs", Vector2i.ZERO)
	for row in _projectors:
		var visible: bool = _optics[row.target].instance.visible
		var source_mask := source_glyphs[int(row.target)]
		var glyph_bit: int = row.glyph_bit
		if glyph_bit != 0:
			if source_mask == 1 or source_mask == 3 or (source_mask == 12 and _extended_projectors):
				visible = visible and (source_mask & glyph_bit) != 0
			else:
				visible = visible and glyph_bit < 4
			if visible and glyph_bit > 2:
				var shift: float = _optics[row.target].v_shift
				if not is_equal_approx(shift, row.phase):
					row.phase = shift
					row.material.set_shader_parameter("source_v_shift", shift)
		if row.instance.visible != visible:
			row.instance.visible = visible
			changed = true
	return changed

func update_scan_phases(phases: PackedFloat32Array) -> bool:
	if phases.size() != StateFeed.BOARD_COLUMNS * StateFeed.BOARD_ROWS:
		return false
	var changed := false
	for row in _projectors:
		var cell: int = _optics[row.target].record.cell
		if row.scan and row.instance.visible and is_finite(phases[cell]):
			var phase := fposmod(phases[cell], 1.0)
			if not is_equal_approx(phase, row.phase):
				row.material.set_shader_parameter("original_scan_phase", phase)
				row.phase = phase
				changed = true
	return changed

func has_projectors() -> bool:
	return not _projectors.is_empty()

func active_mask() -> int:
	var mask := 0
	for index in _optics.size():
		if _optics[index].active:
			mask |= 1 << index
	return mask

func visible_states() -> Array:
	var states := []
	for optic in _optics:
		if optic.instance.visible:
			states.append({"cell": int(optic.record.cell), "active": bool(optic.active)})
	return states
