extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const WORLD_SIZE := 16
const COLORS := ["red", "green"]

const SOURCE := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, depth_draw_never, blend_add;
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform sampler2D source_texture : repeat_enable, filter_linear_mipmap;
void vertex() {
	vec4 clip = act13_camera_delta * original_clip * MODEL_MATRIX * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
}
void fragment() {
	vec4 pixel = texture(source_texture, UV);
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a;
}
"""

var _nodes: Array[MeshInstance3D] = []
var _last := PackedFloat32Array()

func configure(root: String, source_hash: String, camera: Projection, viewport: SubViewport) -> bool:
	var model := root.path_join("beam-flares.glb")
	var data = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("beam-flares.json")))
	if (not data is Dictionary or data.get("schema") != 1 or data.get("board_capture_sha256") != source_hash
			or FileAccess.get_sha256(model) != data.get("model_sha256") or not data.get("textures") is Array):
		return false
	var textures := {}
	for row: Dictionary in data.textures:
		var file: String = row.file
		if row.color not in COLORS or file.get_file() != file or FileAccess.get_sha256(root.path_join(file)) != row.sha256:
			return false
		var image := Geometry.import_base_texture(root.path_join(file), row.mips)
		if image == null:
			return false
		textures[row.color] = image
	var meshes := Geometry.import_meshes(model)
	for color: String in COLORS:
		if not meshes.has(color) or not textures.has(color):
			return false
	var shader := Shader.new()
	shader.code = SOURCE
	for color: String in COLORS:
		var material := ShaderMaterial.new()
		material.shader = shader
		material.render_priority = -1
		material.set_shader_parameter("original_clip", camera)
		material.set_shader_parameter("source_texture", textures[color])
		var node := MeshInstance3D.new()
		node.mesh = meshes[color]
		node.material_override = material
		node.extra_cull_margin = 10000.0
		node.hide()
		viewport.add_child(node)
		_nodes.append(node)
	print("HLEIG_ACT13_BEAM_FLARES_READY count=%d" % _nodes.size())
	return true

func update(snapshot: PackedFloat32Array) -> bool:
	if snapshot == _last:
		return false
	_last = snapshot
	var valid := snapshot.size() == WORLD_SIZE * _nodes.size()
	for index in range(_nodes.size()):
		var node := _nodes[index]
		if valid:
			var base := index * WORLD_SIZE
			var transform := Transform3D(Basis(_column(snapshot, base), _column(snapshot, base + 4),
				_column(snapshot, base + 8)), _column(snapshot, base + 12))
			node.visible = transform.is_finite()
			if node.visible:
				node.transform = transform
		else:
			node.hide()
	return true

static func _column(values: PackedFloat32Array, start: int) -> Vector3:
	return Vector3(values[start], values[start + 1], values[start + 2])
