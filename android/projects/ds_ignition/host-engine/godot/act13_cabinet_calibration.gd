extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const DESIGN := Vector2(1280.0, 720.0)
const BASE := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"

uniform sampler2D backdrop : repeat_disable, filter_nearest;
uniform vec4 region;
void vertex() {
	POSITION = vec4(VERTEX.xy, act13_backdrop_z(CLIP_SPACE_FAR), 1.0);
}
void fragment() {
	vec2 image_uv = vec2(UV.x, 1.0 - UV.y);
	ALBEDO = act13_output_color(texture(backdrop, region.xy + image_uv * region.zw).rgb, OUTPUT_IS_SRGB);
}
"""
const DRAW := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, %s, shadows_disabled, blend_%s;

#include "res://act13_render_space.gdshaderinc"

#define CABINET_%s
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 crop;
uniform vec2 strip_y;
uniform vec4 tint;
uniform float brightness = 1.0;
#ifdef CABINET_scan
uniform sampler2D cabinet_mask : repeat_enable, filter_linear_mipmap;
uniform sampler2D cabinet_stripes : repeat_enable, filter_linear_mipmap;
uniform vec4 mask_x;
uniform vec4 mask_y;
uniform vec4 stripes_x;
uniform vec4 stripes_y;
uniform float stripe_gain;
uniform float mask_gain;
uniform float opacity;
varying vec4 cabinet_uv;
#endif
varying vec4 projected_clip;
varying vec4 original_color;
void vertex() {
	vec4 reference_clip = original_clip * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * reference_clip;
	vec2 size = vec2(1280.0, 720.0);
	vec2 xy = (clip.xy * vec2(1.0, -1.0) * size +
		clip.ww * (size - 2.0 * crop.xy - crop.zw)) / crop.zw;
	POSITION = vec4(xy, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	projected_clip = reference_clip;
	original_color = COLOR;
#ifdef CABINET_scan
	cabinet_uv = vec4(dot(UV, mask_x.xy) + mask_x.z,
		1.0 - dot(UV, mask_y.xy) - mask_y.z,
		dot(UV2, stripes_x.xy) + stripes_x.z,
		1.0 - dot(UV2, stripes_y.xy) - stripes_y.z);
#endif
}
void fragment() {
	float y = (0.5 - 0.5 * projected_clip.y / projected_clip.w) * 720.0;
	if (y < strip_y.x || y >= strip_y.y) discard;
#ifdef CABINET_scan
	vec3 mask = texture(cabinet_mask, cabinet_uv.xy).rgb;
	vec3 stripes = texture(cabinet_stripes, cabinet_uv.zw).rgb;
	vec3 color = stripes * stripe_gain * mix(vec3(1.0), mask, mask_gain) * original_color.rgb * brightness;
	ALBEDO = act13_output_color(color, OUTPUT_IS_SRGB);
	ALPHA = original_color.a * opacity;
#endif
#ifdef CABINET_rail
	ALBEDO = act13_output_color(original_color.rgb * tint.rgb * brightness, OUTPUT_IS_SRGB);
#endif
#ifdef CABINET_shade
	ALBEDO = act13_output_color(tint.rgb, OUTPUT_IS_SRGB);
	ALPHA = original_color.a * tint.a;
#endif
}
"""

var viewport: SubViewport
var _rail_target: SubViewport
var _board_rails: Array[MeshInstance3D] = []
var _layers: Array[Dictionary] = []
var _clip_conversions: Array[Projection] = []
var _scan_phases := Vector2.INF

func configure(path: String, backdrop: Texture2D, region: Rect2i) -> bool:
	if backdrop == null or not region.has_area():
		return false
	var target := SubViewport.new()
	target.size = region.size
	target.own_world_3d = true
	var camera := Camera3D.new()
	target.add_child(camera)
	camera.current = true
	viewport = target
	_add_backdrop(backdrop, region)
	if not attach(path, target, region):
		target.free()
		viewport = null
		return false
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func attach(path: String, target: SubViewport, region: Rect2i, expected_capture := "",
		rail_target: SubViewport = null) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("cabinet.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 \
			or not manifest.get("layers") is Array or manifest.layers.size() != 6 \
			or not manifest.get("textures") is Dictionary:
		return false
	if not expected_capture.is_empty() and manifest.get("board_capture_sha256", "") != expected_capture:
		return false
	var textures := {}
	for name in ["cabinet-mask.dds", "cabinet-stripes.dds"]:
		var file := path.path_join(name)
		var descriptor: Dictionary = manifest.textures[name]
		if FileAccess.get_sha256(file) != descriptor.sha256:
			return false
		var texture := Geometry.import_base_texture(file, int(descriptor.mips))
		if texture == null:
			return false
		textures[name] = texture

	var records: Array[Dictionary] = []
	var shaders := {}
	for row: Dictionary in manifest.layers:
		var layer: String = row.layer
		var band := int(row.band)
		if band not in [0, 1] or layer not in ["rail", "shade", "scan"]:
			return false
		if not shaders.has(layer):
			var shader := Shader.new()
			var depth := "depth_draw_opaque" if layer == "rail" else "depth_draw_never"
			shader.code = DRAW % [depth, "add" if layer == "scan" else "mix", layer]
			shaders[layer] = shader
		var material := ShaderMaterial.new()
		material.shader = shaders[layer]
		material.render_priority = records.size()
		var clip := _projection(row.clip)
		var draws_on_board := layer == "rail" and rail_target != null
		material.set_shader_parameter("original_clip", clip)
		var crop := Rect2i(Vector2i.ZERO, Vector2i(DESIGN)) if draws_on_board else region
		material.set_shader_parameter("crop", Vector4(crop.position.x, crop.position.y, crop.size.x, crop.size.y))
		var strip: Rect2i = Geometry.STRIP_SCISSORS[band]
		material.set_shader_parameter("strip_y", Vector2(strip.position.y, strip.end.y))
		if layer == "scan":
			material.set_shader_parameter("cabinet_mask", textures["cabinet-mask.dds"])
			material.set_shader_parameter("cabinet_stripes", textures["cabinet-stripes.dds"])
			material.set_shader_parameter("stripe_gain", row.stripe_gain)
			material.set_shader_parameter("mask_gain", row.mask_gain)
			material.set_shader_parameter("opacity", row.opacity)
			material.set_shader_parameter("brightness", row.brightness)
			_set_uv(material, row.uv_transform)
			_clip_conversions.append(clip * _projection(row.raw_clip).inverse())
		else:
			material.set_shader_parameter("tint", Geometry.vector4(row.tint))
			if layer == "rail":
				material.set_shader_parameter("brightness", row.brightness)
		records.append({"band": band, "scan": layer == "scan", "world": _projection(row.source_world),
			"material": material, "mesh": _mesh(row), "uv_transform": row.get("uv_transform", []),
			"target": rail_target if draws_on_board else target})
	viewport = target
	_rail_target = rail_target
	_layers = records
	for record: Dictionary in _layers:
		var instance := _add_mesh(record.target, record.mesh, record.material)
		if record.target == _rail_target:
			instance.hide()
			_board_rails.append(instance)
	return true

# MP1 uses the existing opaque cabinet wire on its board without the campaign HUD layers.
static func attach_mp1_board_rail(path: String, target: SubViewport, reference: Projection) -> Array[MeshInstance3D]:
	var nodes: Array[MeshInstance3D] = []
	var manifest_path := path.path_join("cabinet.json")
	if FileAccess.get_sha256(manifest_path) != "fd293660eccf327eea06ec74aa33af80d7e6496a23a25897b81f2a275482addb":
		return nodes
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	var shader := Shader.new()
	shader.code = DRAW % ["depth_draw_opaque", "mix", "rail"]
	var rail_mesh := _mesh(manifest.layers[0])
	for index in [0, 3]:
		var rail: Dictionary = manifest.layers[index]
		var band := int(rail.band)
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("original_clip", reference * _projection(rail.source_world))
		material.set_shader_parameter("crop", Vector4(0.0, 0.0, DESIGN.x, DESIGN.y))
		var strip: Rect2i = Geometry.STRIP_SCISSORS[band]
		material.set_shader_parameter("strip_y", Vector2(strip.position.y, strip.end.y))
		material.set_shader_parameter("tint", Geometry.vector4(rail.tint))
		material.set_shader_parameter("brightness", rail.brightness)
		var instance := _add_mesh(target, rail_mesh, material)
		instance.name = "MP1CabinetRail%d" % band
		instance.hide()
		nodes.append(instance)
	return nodes


func set_board_rail_visible(visible: bool) -> bool:
	if _board_rails.is_empty() or _board_rails[0].visible == visible:
		return false
	for rail: MeshInstance3D in _board_rails:
		rail.visible = visible
	return true

func set_scan_phases(phases: Vector2) -> bool:
	if phases == _scan_phases or not phases.is_finite():
		return false
	for layer: Dictionary in _layers:
		if layer.scan:
			var mask := Geometry.vector4(layer.uv_transform[0])
			var stripes := Geometry.vector4(layer.uv_transform[3])
			mask.z = phases.x
			stripes.z = phases.y
			layer.material.set_shader_parameter("mask_x", mask)
			layer.material.set_shader_parameter("stripes_y", stripes)
	_scan_phases = phases
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func set_original_registers(registers: Array) -> bool:
	if registers.size() != 12 or _clip_conversions.size() != 2:
		return false
	for row: Variant in registers:
		if not row is Array or row.size() != 4 or not Geometry.vector4(row).is_finite():
			return false
	var source_clip := _projection(registers.slice(0, 4))
	var source_world := _projection(registers.slice(4, 8))
	if absf(source_clip.determinant()) < 0.001 or absf(source_world.determinant()) < 0.001:
		return false
	var source_camera := source_clip * source_world.inverse()
	for layer: Dictionary in _layers:
		var material: ShaderMaterial = layer.material
		material.set_shader_parameter("original_clip", _clip_conversions[layer.band] * source_camera * layer.world)
		if layer.scan:
			_set_uv(material, registers.slice(8))
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _rail_target != null:
		_rail_target.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func _add_backdrop(backdrop: Texture2D, region: Rect2i) -> void:
	var shader := Shader.new()
	shader.code = BASE
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("backdrop", backdrop)
	var origin := Vector2(region.position) / DESIGN
	var size := Vector2(region.size) / DESIGN
	material.set_shader_parameter("region", Vector4(origin.x, origin.y, size.x, size.y))
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	_add_mesh(viewport, quad, material)

static func _add_mesh(target: SubViewport, mesh: Mesh, material: ShaderMaterial) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.extra_cull_margin = 10000.0
	target.add_child(node)
	return node

static func _mesh(row: Dictionary) -> ArrayMesh:
	var positions := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	for values: Array in row.positions:
		positions.append(Vector3(values[0], values[1], values[2]))
	for values: Array in row.colors:
		colors.append(Color8(values[1], values[2], values[3], values[0]))
	for coords: Array in row.get("uv", []):
		uv.append(Vector2(coords[0], coords[1]))
		uv2.append(Vector2(coords[2], coords[3]))
	var streams := []
	streams.resize(Mesh.ARRAY_MAX)
	streams[Mesh.ARRAY_VERTEX] = positions
	streams[Mesh.ARRAY_COLOR] = colors
	streams[Mesh.ARRAY_INDEX] = PackedInt32Array(row.indices)
	if not uv.is_empty():
		streams[Mesh.ARRAY_TEX_UV] = uv
		streams[Mesh.ARRAY_TEX_UV2] = uv2
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, streams)
	return mesh

static func _set_uv(material: ShaderMaterial, rows: Array) -> void:
	var parameters := ["mask_x", "mask_y", "stripes_x", "stripes_y"]
	for index in parameters.size():
		material.set_shader_parameter(parameters[index], Geometry.vector4(rows[index]))

static func _projection(rows: Array) -> Projection:
	return Projection(Geometry.vector4(rows[0]), Geometry.vector4(rows[1]),
		Geometry.vector4(rows[2]), Geometry.vector4(rows[3]))
