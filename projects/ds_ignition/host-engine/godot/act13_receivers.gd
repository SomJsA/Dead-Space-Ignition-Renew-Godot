extends RefCounted

const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const StateFeed = preload("res://act13_state_feed.gd")
const OpticalMaterial = preload("res://act13_mirror_optics.gd")
const RECEIVER_TILES := [Vector2i(33, 4), Vector2i(71, 5)]
const OPTIC_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 original_scissor;
uniform sampler2D original_base : repeat_enable, filter_linear_mipmap;
uniform float original_v_shift = 0.0;
varying vec4 projected_clip;

void vertex() {
	vec4 original_position = original_clip * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * original_position;
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
	projected_clip = original_position;
}

void fragment() {
	vec2 pixel = (projected_clip.xy / projected_clip.w * vec2(0.5, -0.5) + 0.5) * vec2(1280.0, 720.0);
	if (any(lessThan(pixel, original_scissor.xy)) || any(greaterThanEqual(pixel, original_scissor.zw))) {
		discard;
	}
	ALBEDO = texture(original_base, UV + vec2(0.0, original_v_shift)).rgb;
}
"""

var _optics: Array[Dictionary] = []
var _projectors: Array[Dictionary] = []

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
	if FileAccess.file_exists(path.path_join("receiver-projectors.json")) and not _attach_projectors(path, board):
		printerr("Invalid Act 13 receiver projector calibration")
	return true

func _attach_projectors(path: String, board: Dictionary) -> bool:
	var source = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("receiver-projectors.json")))
	var model := path.path_join("receiver-projectors.glb")
	if not source is Dictionary or source.get("schema") != 2 \
			or source.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != source.get("model_sha256") \
			or not source.get("draws") is Array or source.draws.size() != 8 \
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
	for role: String in ["carrier", "scan", "glyph"]:
		var shader := Shader.new()
		var blend := "add" if role == "scan" else "mix"
		var flags: String = {"carrier": "#define CARRIER", "scan": "#define SCAN", "glyph": ""}[role]
		shader.code = OpticalMaterial.SHADER % [", depth_draw_never, blend_" + blend, flags]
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
		if role == "carrier":
			material.render_priority = -4
			OpticalMaterial.bind_carrier_material(material, row.lighting)
		else:
			if not textures.has(row.get("texture")) or not is_finite(float(row.get("opacity", NAN))):
				return false
			material.render_priority = -3 if role == "scan" else -2
			material.set_shader_parameter("source_texture", textures[row.texture])
			material.set_shader_parameter("opacity", row.opacity)
			if role == "scan":
				if not is_finite(float(row.get("phase", NAN))):
					return false
				phase = fposmod(row.phase, 1.0)
				material.set_shader_parameter("original_scan_phase", phase)
		prepared.append({"target": index, "mesh": mesh, "material": material,
			"scan": role == "scan", "phase": phase})
	for roles: Dictionary in count_by_role:
		if roles != {"carrier": 1, "scan": 1, "glyph": 2}:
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
	for optic in _optics:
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
			optic.material.set_shader_parameter("original_v_shift", optic.record.active_v_shift if active else 0.0)
			changed = true
	for row in _projectors:
		var visible: bool = _optics[row.target].instance.visible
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

func visible_states() -> Array:
	var states := []
	for optic in _optics:
		if optic.instance.visible:
			states.append({"cell": int(optic.record.cell), "active": bool(optic.active)})
	return states
