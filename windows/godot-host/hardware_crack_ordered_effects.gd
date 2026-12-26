extends "res://act13_particles.gd"

static func supported() -> bool:
	return OS.has_feature("spatial_blend_mix_rgba") and OS.has_feature("spatial_blend_replace_rgba")

func configure(bundle: String, target: SubViewport, original_pack_sha256: String) -> bool:
	if not supported() or not super.configure(bundle, target, original_pack_sha256):
		return false
	var replace := Shader.new()
	replace.code = SHADER_SOURCE.replace("depth_draw_never, BLEND_MODE",
		"depth_draw_always, blend_replace_rgba")
	_shaders.append(replace)
	return true

func warm() -> void:
	var target := SubViewport.new()
	target.size = Vector2i(16, 16)
	target.own_world_3d = true
	target.transparent_bg = _viewport.transparent_bg
	target.msaa_3d = _viewport.msaa_3d
	var camera := Camera3D.new()
	target.add_child(camera)
	camera.current = true
	var quad := MultiMesh.new()
	quad.transform_format = MultiMesh.TRANSFORM_3D
	quad.use_colors = true
	quad.use_custom_data = true
	quad.mesh = _quad
	quad.instance_count = 1
	quad.set_instance_transform(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.5)))
	quad.set_instance_color(0, Color.WHITE)
	quad.set_instance_custom_data(0, Color(0.25, 0.25, 0.0, 1.0))
	var texture: Texture2D = _textures.values().front()
	for shader in _shaders:
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = quad
		instance.custom_aabb = AABB(Vector3(-1.0, -1.0, -2.0), Vector3(2.0, 2.0, 3.0))
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("source_texture", texture)
		material.set_shader_parameter("guest_view", Projection.IDENTITY)
		material.set_shader_parameter("guest_projection", Projection.IDENTITY)
		material.set_shader_parameter("uv_offset", Vector2.ZERO)
		instance.material_override = material
		target.add_child(instance)
	_viewport.add_child(target)
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(func() -> void:
		if is_instance_valid(target):
			target.queue_free()
	, CONNECT_ONE_SHOT)
