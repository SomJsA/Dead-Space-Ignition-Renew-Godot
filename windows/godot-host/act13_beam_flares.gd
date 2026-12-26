extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const WORLD_SIZE := 16
const DEFAULT_PRIORITY := -1
const COLORS := ["red", "green"]

const SOURCE := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, depth_draw_never, blend_add;

#include "res://act13_render_space.gdshaderinc"

global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform sampler2D source_texture : repeat_enable, filter_linear_mipmap;
void vertex() {
	vec4 clip = act13_camera_delta * original_clip * MODEL_MATRIX * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
}
void fragment() {
	vec4 pixel = texture(source_texture, UV);
	ALBEDO = act13_output_color(pixel.rgb, OUTPUT_IS_SRGB);
	ALPHA = pixel.a;
}
"""

var _nodes: Array[MeshInstance3D] = []
var _last := PackedFloat32Array()
var _terminal_origins := PackedVector3Array([Vector3.INF, Vector3.INF])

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
		material.render_priority = DEFAULT_PRIORITY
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
			# The producer sends a zero matrix for a color that did not draw in this exchange.
			node.visible = snapshot[base + WORLD_SIZE - 1] == 1.0 and transform.is_finite()
			if node.visible:
				node.transform = transform
		else:
			node.hide()
		_terminal_origins[_nodes.size() - 1 - index] = node.position if node.visible else Vector3.INF
	return true

func set_priority(index: int, priority: int) -> void:
	_nodes[index].material_override.render_priority = priority

func terminal_origins() -> PackedVector3Array:
	return _terminal_origins

static func _column(values: PackedFloat32Array, start: int) -> Vector3:
	return Vector3(values[start], values[start + 1], values[start + 2])
