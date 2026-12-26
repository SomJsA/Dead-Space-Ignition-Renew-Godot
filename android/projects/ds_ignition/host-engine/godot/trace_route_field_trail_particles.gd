extends Node3D

const Geometry := preload("res://act13_captured_geometry.gd")
const Trail := preload("res://trace_route_field_trail_particles.gdshader")
const RECORD_BYTES := 20
const ROTATING_RECORD_BYTES := 24
const MAX_PARTICLES := 512
const MAX_DRAWS := 16

var _atlas: Texture2D
var _quad: ArrayMesh
var _draws: Array[MultiMeshInstance3D] = []
var _shimmer := false

func configure(atlas: Texture2D, shimmer := false) -> void:
	_atlas = atlas
	_shimmer = shimmer
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(1.0, -1.0, 0.0), Vector3(1.0, 1.0, 0.0),
		Vector3(-1.0, 1.0, 0.0), Vector3(-1.0, -1.0, 0.0),
	])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	_quad = ArrayMesh.new()
	_quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

func apply_exchange(packets: Array, rect: Array) -> bool:
	var drawn := 0
	if rect.size() == 4 and float(rect[2]) > float(rect[0]) and float(rect[3]) > float(rect[1]):
		var field_rect := Geometry.vector4(rect)
		for packet: Dictionary in packets.slice(0, MAX_DRAWS):
			var per_particle_spin: bool = _shimmer or packet.get("per_particle_spin", false) == true
			var record_bytes := ROTATING_RECORD_BYTES if per_particle_spin else RECORD_BYTES
			var size_offset := 16 if per_particle_spin else 12
			var columns: Array = packet.get("columns", [])
			var uv: Array = packet.get("uv", [])
			var encoded: String = packet.get("particles", "")
			var count := int(encoded.length() / float(record_bytes * 2))
			if count < 1 or count > MAX_PARTICLES or encoded.length() != count * record_bytes * 2:
				continue
			if columns.size() != 32 or uv.size() != 4:
				continue
			var bytes := encoded.hex_decode()
			if bytes.size() != count * record_bytes:
				continue
			if drawn == _draws.size():
				_draws.append(_add_draw())
			var node := _draws[drawn]
			var material := node.material_override as ShaderMaterial
			material.set_shader_parameter("field_rect", field_rect)
			material.set_shader_parameter("source_view", Geometry.projection(columns, 0))
			material.set_shader_parameter("source_projection", Geometry.projection(columns, 16))
			material.set_shader_parameter("per_particle_spin", per_particle_spin)
			material.set_shader_parameter("source_spin", float(packet.get("spin", 0.0)))
			material.set_shader_parameter("source_uv", Geometry.vector4(uv))
			material.set_shader_parameter("source_gain", float(packet.get("gain", 1.0)))
			material.set_shader_parameter("alpha_reference", float(packet.get("alpha_reference", 0.0)))
			var target := node.multimesh
			var written := 0
			for offset in range(0, bytes.size(), record_bytes):
				var position := Vector3(bytes.decode_half(offset), bytes.decode_half(offset + 2), bytes.decode_half(offset + 4))
				var size := Vector2(bytes.decode_half(offset + size_offset), bytes.decode_half(offset + size_offset + 2)) * 0.5
				var angle := bytes.decode_float(offset + 12) if per_particle_spin else 0.0
				if not position.is_finite() or not size.is_finite() or size.x <= 0.0 or size.y <= 0.0 or not is_finite(angle):
					continue
				target.set_instance_transform(written, Transform3D(Basis.IDENTITY, position))
				target.set_instance_color(written, _tint(bytes, offset + 8) * _tint(bytes, offset + size_offset + 4))
				target.set_instance_custom_data(written, Color(size.x, size.y, angle, 0.0))
				written += 1
			target.visible_instance_count = written
			node.visible = written > 0
			drawn += 1
	for i in range(drawn, _draws.size()):
		_draws[i].hide()
	return drawn > 0

func _add_draw() -> MultiMeshInstance3D:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = _quad
	multimesh.instance_count = MAX_PARTICLES
	var material := ShaderMaterial.new()
	material.shader = Trail
	material.render_priority = 12 if _shimmer else 11
	material.set_shader_parameter("source_atlas", _atlas)
	material.set_shader_parameter("view_space_billboard", _shimmer)
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.material_override = material
	instance.custom_aabb = AABB(Vector3(-4096.0, -4096.0, -4096.0), Vector3(8192.0, 8192.0, 8192.0))
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return instance

func _tint(bytes: PackedByteArray, offset: int) -> Color:
	return Color8(bytes[offset + 1], bytes[offset + 2], bytes[offset + 3], bytes[offset])
