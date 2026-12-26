extends Node3D
## Temporary draws for the hidden viewport. The live scene owns all game state.

func add_hidden_draws(target: SubViewport) -> void:
	for child: Node in target.get_children():
		if child is MeshInstance3D and not child.visible and child.mesh != null \
				and child.material_override is ShaderMaterial:
			add_mesh(child.mesh, child.material_override)
		elif child is MultiMeshInstance3D and child.multimesh != null \
				and child.multimesh.mesh != null and child.material_override is ShaderMaterial \
				and (not child.visible or child.multimesh.visible_instance_count == 0):
			var mesh: MultiMesh = child.multimesh
			add_instance(mesh.mesh, child.material_override, Transform3D.IDENTITY, mesh.use_colors, mesh.use_custom_data)

func add_mesh(mesh: Mesh, material: ShaderMaterial, fit_clip := false) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 10000.0
	if fit_clip:
		# Issue a small in-bounds draw regardless of the asset's model coordinates.
		var bounds := mesh.get_aabb()
		var scale := 0.035 / maxf(bounds.size.length(), 0.001)
		var index := get_child_count()
		var center := Vector3(-0.85 + (index % 20) * 0.085,
			-0.85 + floorf(index / 20.0) * 0.085, 0.5)
		var origin := center - bounds.get_center() * scale
		material.set_shader_parameter("original_clip", Projection(
			Vector4(scale, 0, 0, 0), Vector4(0, scale, 0, 0),
			Vector4(0, 0, scale, 0), Vector4(origin.x, origin.y, origin.z, 1)))
	add_child(node)

func add_instance(mesh: Mesh, material: ShaderMaterial, pose: Transform3D,
		use_colors: bool, use_custom_data: bool, custom_data := Color.WHITE) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = use_colors
	batch.use_custom_data = use_custom_data
	batch.mesh = mesh
	batch.instance_count = 1
	batch.set_instance_transform(0, pose)
	if use_colors:
		batch.set_instance_color(0, Color.WHITE)
	if use_custom_data:
		batch.set_instance_custom_data(0, custom_data)
	var node := MultiMeshInstance3D.new()
	node.multimesh = batch
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 10000.0
	add_child(node)
