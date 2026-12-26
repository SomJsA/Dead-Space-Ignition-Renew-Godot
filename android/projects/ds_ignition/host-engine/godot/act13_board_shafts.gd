extends MultiMeshInstance3D

const RayLayer = preload("res://act13_world_rays.gd")
const BOARD_TINTS := [Color8(38, 255, 11), Color8(255, 11, 22)]
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"

uniform mat4 shaft_camera;
varying vec3 shaft_color;

void vertex() {
	vec4 clip = shaft_camera * MODEL_MATRIX * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	shaft_color = COLOR.rgb;
}

void fragment() {
	ALBEDO = act13_output_color(shaft_color, OUTPUT_IS_SRGB);
}
"""

var _layout: ShaderMaterial
var _world: Array = []
var _camera: Projection
var _tints: Array[Color]

func configure(radius: float, tints: Array[Color] = [], capacity := 0) -> void:
	_tints.assign(BOARD_TINTS if tints.is_empty() else tints)
	var shader := Shader.new()
	shader.code = SHADER
	_layout = ShaderMaterial.new()
	_layout.shader = shader
	material_override = _layout
	custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _shaft_mesh(radius)
	multimesh.instance_count = capacity if capacity > 0 else _tints.size() * RayLayer.MAX_LEGS
	multimesh.visible_instance_count = 0

func update(world: Array, camera: Projection) -> bool:
	var changed := _camera != camera
	if changed:
		_camera = camera
		_layout.set_shader_parameter("shaft_camera", camera)
	if _world == world:
		return changed and multimesh.visible_instance_count > 0
	_world = world
	var slot := 0
	for color in mini(world.size(), _tints.size()):
		for leg: Array in world[color]:
			var start := Vector3(leg[0], leg[1], leg[2])
			var end := Vector3(leg[3], leg[4], leg[5])
			var extent := end - start
			if extent.is_zero_approx():
				continue
			var axis := extent.normalized()
			var reference := Vector3.BACK if absf(axis.z) < 0.99 else Vector3.RIGHT
			var across := axis.cross(reference).normalized()
			var lift := across.cross(axis)
			multimesh.set_instance_transform(slot, Transform3D(Basis(across, extent, lift), start))
			multimesh.set_instance_color(slot, _tints[color])
			slot += 1
	multimesh.visible_instance_count = slot
	return true

static func _shaft_mesh(radius: float) -> ArrayMesh:
	var points := PackedVector3Array()
	var triangles := PackedInt32Array()
	var sides := RayLayer.CORE_SIDES
	for side in range(sides):
		var angle := side * TAU / sides
		var rim := Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		points.append(rim)
		points.append(rim + Vector3.UP)
		var a := side * 2
		var b := ((side + 1) % sides) * 2
		triangles.append_array(PackedInt32Array([a, b, a + 1, a + 1, b, b + 1]))
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_INDEX] = triangles
	var geometry := ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return geometry
