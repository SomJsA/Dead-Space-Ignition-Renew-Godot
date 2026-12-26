extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const Particles = preload("res://act13_particles.gd")

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled%s;

#include "res://act13_render_space.gdshaderinc"

%s
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform float opacity;
#ifdef CARRIER
uniform vec3 base_color;
uniform vec3 ambient;
uniform vec3 directional[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
varying vec3 world_position;
varying vec3 source_normal;
#elif defined(RING)
uniform vec3 ring_tint;
#else
uniform sampler2D source_texture : repeat_enable, filter_linear_mipmap;
#ifdef RECEIVER_GLYPH
uniform float source_v_shift = 0.0;
#endif
#ifdef SCAN
#ifdef INSTANCE_SCAN
uniform float scan_phases[80];
#else
uniform float original_scan_phase;
#endif
varying float scan_phase;
#endif
#endif

void vertex() {
	vec4 world = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * world);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
#ifdef CARRIER
	world_position = world.xyz;
	source_normal = NORMAL;
#elif defined(SCAN)
#ifdef INSTANCE_SCAN
	scan_phase = scan_phases[INSTANCE_ID];
#else
	scan_phase = original_scan_phase;
#endif
#endif
}

void fragment() {
#ifdef CARRIER
	vec3 normal = normalize(source_normal);
	vec3 lighting = ambient;
	for (int i = 0; i < 3; ++i) {
		lighting += clamp(dot(normal, directional[i]) * directional_colors[i], 0.0, 1.0);
	}
	for (int i = 0; i < 2; ++i) {
		vec3 light_dir = normalize((point_positions[i] - world_position) * point_scales[i]);
		lighting += clamp(dot(normal, light_dir) * point_colors[i], 0.0, 1.0);
	}
	ALBEDO = act13_output_color(base_color * COLOR.rgb * lighting, OUTPUT_IS_SRGB);
#ifndef OPAQUE
	ALPHA = opacity * COLOR.a;
#endif
#elif defined(RING)
	ALBEDO = act13_output_color(ring_tint * COLOR.rgb, OUTPUT_IS_SRGB);
#else
#ifdef SCAN
#ifdef INSTANCE_SCAN
	if (scan_phase < 0.0) discard;
#endif
	vec4 pixel = texture(source_texture, UV - vec2(0.0, scan_phase));
	pixel *= COLOR;
#elif defined(RECEIVER_GLYPH)
	vec4 pixel = texture(source_texture, UV + vec2(0.0, source_v_shift));
#else
	vec4 pixel = texture(source_texture, UV);
#endif
	ALBEDO = act13_output_color(pixel.rgb, OUTPUT_IS_SRGB);
#ifndef OPAQUE
	ALPHA = opacity * pixel.a;
#endif
#endif
}
"""

static func attach_emitter_indicators(root: String, board: Dictionary) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("board-emitter-indicators.json")))
	var model := root.path_join("board-emitter-indicators.glb")
	if not manifest is Dictionary or manifest.get("schema") != 1 \
			or manifest.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != manifest.get("model_sha256") \
			or not manifest.get("draws") is Array or manifest.draws.size() != 4:
		return false
	var meshes := Geometry.import_meshes(model)
	var shader := Shader.new()
	shader.code = SHADER % ["", "#define RING"]
	var draws: Array[Dictionary] = []
	var seen := {}
	for row in manifest.draws:
		if not row is Dictionary or not row.has_all(["mesh", "clip", "tint"]) or seen.has(row.mesh):
			return false
		var mesh: Mesh = meshes.get(row.mesh)
		if mesh == null or mesh.get_surface_count() != 1 \
				or mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR == 0:
			return false
		if not row.clip is Array or row.clip.size() != 4 or not row.tint is Array or row.tint.size() != 3:
			return false
		var columns: Array[Vector4] = []
		for value in row.clip:
			if not value is Array or value.size() != 4:
				return false
			columns.append(Geometry.vector4(value))
		var clip := Projection(columns[0], columns[1], columns[2], columns[3])
		var tint := Geometry.vector3(row.tint)
		if not tint.is_finite() or not (clip.x.is_finite() and clip.y.is_finite() and clip.z.is_finite() and clip.w.is_finite()):
			return false
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("original_clip", clip)
		material.set_shader_parameter("ring_tint", tint)
		draws.append({"mesh": mesh, "material": material})
		seen[row.mesh] = true
	for row: Dictionary in draws:
		var instance := MeshInstance3D.new()
		instance.mesh = row.mesh
		instance.material_override = row.material
		instance.extra_cull_margin = 10000.0
		board.viewport.add_child(instance)
	board["emitter_indicators_ready"] = true
	print("HLEIG_ACT13_EMITTER_INDICATORS_READY draws=%d" % draws.size())
	return true

var _batches: Array[MultiMesh] = []
var _scan_material: ShaderMaterial
var _carrier_batch: MultiMesh
var _carrier_cells := PackedByteArray()
var _carrier_slots := PackedInt32Array()
var _carrier_slots_dirty := false
var _phase_batches: Array[MultiMesh] = []
var _instance_transforms: Array[Transform3D] = []
var _phase_slots := PackedInt32Array()
var _phase_slots_dirty := false
var _reference_phase := 0.0
var _last_phases := PackedFloat32Array()

func configure(path: String, base_hash: String, camera: Projection, viewport: SubViewport) -> bool:
	var model := path.path_join("mirror-optics.glb")
	var data = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("mirror-optics.json")))
	if (not data is Dictionary or data.get("schema") != 1 or data.get("base_model_sha256") != base_hash
			or FileAccess.get_sha256(model) != data.get("model_sha256")):
		return false
	var meshes := Geometry.import_meshes(model)
	var textures := {}
	for record: Dictionary in data.textures:
		var file: String = record.file
		if file.get_file() != file or FileAccess.get_sha256(path.path_join(file)) != record.sha256:
			return false
		var texture := Geometry.import_base_texture(path.path_join(file), int(record.mips))
		if texture == null:
			return false
		textures[file] = texture
	var shaders := {}
	var prepared: Array[Dictionary] = []
	for row: Dictionary in data.draws:
		var mesh: Mesh = meshes.get(row.mesh)
		var mode: String = row.blend
		if mesh == null or mesh.get_surface_count() != 1 or mode not in ["add", "mix", "opaque"]:
			return false
		var key := "%s/%s" % [row.role, mode]
		if not shaders.has(key):
			var shader := Shader.new()
			var flags := "#define CARRIER\n" if row.role == "carrier" else ""
			if row.role == "scan":
				flags += "#define SCAN\n#define INSTANCE_SCAN\n"
			if row.role == "ring":
				flags += "#define RING\n"
			if mode == "opaque":
				flags += "#define OPAQUE\n"
			var blending := "" if mode == "opaque" else ", depth_draw_never, blend_" + mode
			shader.code = SHADER % [blending, flags]
			shaders[key] = shader
		var material := ShaderMaterial.new()
		material.shader = shaders[key]
		material.render_priority = Particles.MIRROR_PRIORITY + prepared.size()
		material.set_shader_parameter("original_clip", camera)
		if row.role == "carrier":
			bind_carrier_material(material, row.lighting)
		elif row.role == "ring":
			material.set_shader_parameter("ring_tint", Geometry.vector3(row.tint))
		else:
			if not textures.has(row.texture):
				return false
			material.set_shader_parameter("source_texture", textures[row.texture])
			material.set_shader_parameter("opacity", row.opacity)
		prepared.append({"mesh": mesh, "material": material, "scan": row.role == "scan",
			"phase": row.get("phase", 0.0), "phase_dependent": row.role in ["scan", "atlas"],
			"carrier": row.role == "carrier"})
	if prepared.is_empty():
		return false
	_instance_transforms.resize(Feed.BOARD_COLUMNS * Feed.BOARD_ROWS)
	for part: Dictionary in prepared:
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		if part.scan:
			_scan_material = part.material
			_reference_phase = fposmod(part.phase, 1.0)
			_last_phases.resize(Feed.BOARD_COLUMNS * Feed.BOARD_ROWS)
		batch.mesh = part.mesh
		batch.instance_count = Feed.BOARD_COLUMNS * Feed.BOARD_ROWS
		batch.visible_instance_count = 0
		var node := MultiMeshInstance3D.new()
		node.multimesh = batch
		node.material_override = part.material
		node.extra_cull_margin = 10000
		viewport.add_child(node)
		_batches.append(batch)
		if part.carrier:
			_carrier_batch = batch
		if part.phase_dependent:
			_phase_batches.append(batch)
	print("HLEIG_ACT13_MIRROR_OPTICS_READY draws=%d" % _batches.size())
	return true

static func bind_carrier_material(material: ShaderMaterial, lighting: Dictionary) -> void:
	for field in ["base_color", "ambient"]:
		material.set_shader_parameter(field, Geometry.vector3(lighting[field]))
	for field in ["directional", "directional_colors", "point_positions", "point_scales", "point_colors"]:
		material.set_shader_parameter(field, Geometry.vectors3(lighting[field]))
	material.set_shader_parameter("opacity", lighting.opacity)

func place(index: int, offset: Vector3) -> void:
	var transform := Transform3D(Basis.IDENTITY, offset)
	_instance_transforms[index] = transform
	for batch: MultiMesh in _batches:
		batch.set_instance_transform(index, transform)
	if _scan_material != null:
		_last_phases[index] = _reference_phase

func show_instances(count: int) -> void:
	for batch: MultiMesh in _batches:
		batch.visible_instance_count = count
	_phase_slots_dirty = true
	_carrier_slots_dirty = true
	if _scan_material != null and count > 0:
		_scan_material.set_shader_parameter("scan_phases", _last_phases)

func apply_carrier_cells(poses: Dictionary, cells: PackedByteArray) -> bool:
	if _carrier_batch == null or (not _carrier_slots_dirty and cells == _carrier_cells):
		return false
	var authoritative := cells.size() == Feed.BOARD_COLUMNS * Feed.BOARD_ROWS / 8
	var slots := PackedInt32Array()
	var instance := 0
	for cell: int in poses:
		if not authoritative or (cells[cell >> 3] & (1 << (cell & 7))) != 0:
			slots.append(instance)
		instance += 1
	var changed := _carrier_slots_dirty or slots != _carrier_slots
	_carrier_cells = cells
	_carrier_slots_dirty = false
	if changed:
		_carrier_slots = slots
		for index in slots.size():
			_carrier_batch.set_instance_transform(index, _instance_transforms[slots[index]])
		_carrier_batch.visible_instance_count = slots.size()
	return changed

func apply_scan_phases(poses: Dictionary, phases: PackedFloat32Array, authoritative: bool) -> bool:
	var has_cell_phases := phases.size() == Feed.BOARD_COLUMNS * Feed.BOARD_ROWS
	if _scan_material == null or (not has_cell_phases and not authoritative):
		return false

	# The scan and its atlas accents are emitted for individual mirrors. Live
	# exchanges without a matching draw must not stamp reference effects onto them.
	var slots := PackedInt32Array()
	var phase_changed := false
	var instance := 0
	for cell: int in poses:
		var source := phases[cell] if has_cell_phases else INF
		if is_finite(source) or not authoritative:
			var index := slots.size()
			var phase := fposmod(source, 1.0) if is_finite(source) else _reference_phase
			slots.append(instance)
			if not is_equal_approx(_last_phases[index], phase):
				_last_phases[index] = phase
				phase_changed = true
		instance += 1

	var slots_changed := _phase_slots_dirty or slots != _phase_slots
	if slots_changed:
		_phase_slots = slots
		_phase_slots_dirty = false
		for batch in _phase_batches:
			for index in slots.size():
				batch.set_instance_transform(index, _instance_transforms[slots[index]])
			batch.visible_instance_count = slots.size()
	if (phase_changed or slots_changed) and not slots.is_empty():
		_scan_material.set_shader_parameter("scan_phases", _last_phases)
	return slots_changed or phase_changed
