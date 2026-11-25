extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled%s;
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
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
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
	ALBEDO = base_color * COLOR.rgb * lighting;
#ifndef OPAQUE
	ALPHA = opacity * COLOR.a;
#endif
#elif defined(RING)
	ALBEDO = ring_tint * COLOR.rgb;
#else
#ifdef SCAN
	vec4 pixel = texture(source_texture, UV - vec2(0.0, scan_phase));
	pixel *= COLOR;
#else
	vec4 pixel = texture(source_texture, UV);
#endif
	ALBEDO = pixel.rgb;
#ifndef OPAQUE
	ALPHA = opacity * pixel.a;
#endif
#endif
}
"""

var _batches: Array[MultiMesh] = []
var _scan_material: ShaderMaterial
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
		material.render_priority = prepared.size()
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
			"phase": row.get("phase", 0.0)})
	if prepared.is_empty():
		return false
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
	for batch: MultiMesh in _batches:
		batch.set_instance_transform(index, transform)
	if _scan_material != null:
		_last_phases[index] = _reference_phase

func show_instances(count: int) -> void:
	for batch: MultiMesh in _batches:
		batch.visible_instance_count = count
	if _scan_material != null and count > 0:
		_scan_material.set_shader_parameter("scan_phases", _last_phases)

func apply_scan_phases(poses: Dictionary, phases: PackedFloat32Array) -> bool:
	if _scan_material == null or phases.size() != Feed.BOARD_COLUMNS * Feed.BOARD_ROWS:
		return false
	var index := 0
	var changed := false
	for cell: int in poses:
		if is_finite(phases[cell]):
			var phase := fposmod(phases[cell], 1.0)
			if not is_equal_approx(_last_phases[index], phase):
				_last_phases[index] = phase
				changed = true
		index += 1
	if changed:
		_scan_material.set_shader_parameter("scan_phases", _last_phases)
	return changed
