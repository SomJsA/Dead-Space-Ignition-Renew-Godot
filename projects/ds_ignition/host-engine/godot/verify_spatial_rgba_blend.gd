extends SceneTree

const FEATURE := "spatial_blend_mix_rgba"
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, %s;
uniform vec4 rgba;
void vertex() { POSITION = vec4(VERTEX.xy, 0.8, 1.0); }
void fragment() { ALBEDO = rgba.rgb; ALPHA = rgba.a; }
"""

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var available := OS.has_feature(FEATURE)
	if "--require-rgba" in OS.get_cmdline_user_args() and not available:
		printerr("This rendering backend does not advertise ", FEATURE)
		quit(1)
		return

	var method := RenderingServer.get_current_rendering_method()
	var mobile := method == "mobile"
	var linear := method != "gl_compatibility"
	var cases := [
		[[Color(0.5, 0.25, 0.0, 0.5), false]],
		[[Color(0.5, 0.25, 0.0, 0.6), false]],
		[
			[Color(0.5, 0.25, 0.0, 0.5), false],
			[Color(0.0, 0.25, 0.6, 0.25), false],
			[Color(0.6, 0.2, 0.5, 0.4), true],
			[Color(0.2, 0.0, 0.1, 0.3), false],
		],
		[
			[Color(0.1, 0.2, 0.3, 0.9), true],
			[Color(0.4, 0.8, 0.1, 0.0), false],
			[Color(0.7, 0.3, 0.25, 0.6), false],
			[Color(0.2, 0.1, 0.6, 0.5), true],
		],
	]
	var modes := ["blend_mix", "blend_mix_rgba"] if available else ["blend_mix"]
	var samples := []
	for msaa: int in [Viewport.MSAA_DISABLED, Viewport.MSAA_2X]:
		for layers: Array in cases:
			for mode: String in modes:
				samples.append([create_view(layers, mode, msaa), layers, mode, msaa])

	await RenderingServer.frame_post_draw
	var success := true
	var stock := Vector4i.ZERO
	for sample: Array in samples:
		var view: SubViewport = sample[0]
		var mode: String = sample[2]
		var actual := pixels(view.get_texture().get_image().get_pixel(16, 16))
		var layers: Array = sample[1]
		var expected := reference(layers, mode == "blend_mix_rgba", linear)
		if not mobile:
			for i in range(4):
				success = success and absi(actual[i] - expected[i]) <= 2
		elif layers.size() == 1 and is_equal_approx(layers[0][0].a, 0.6):
			# Forward Mobile stores scene alpha in a two-bit attachment.
			var quantized_alpha := 85 * roundi(expected.w * 3.0 / 255.0)
			success = success and actual.w == quantized_alpha
		if mode == "blend_mix":
			stock = actual
		else:
			success = success and Vector3i(actual.x, actual.y, actual.z) == Vector3i(stock.x, stock.y, stock.z)
		print("%s msaa=%d layers=%d rgba=%s reference=%s" %
			[mode, sample[3], layers.size(), actual, expected])
	quit(0 if success else 2)

func create_view(layers: Array, mix_mode: String, msaa: int) -> SubViewport:
	var view := SubViewport.new()
	view.size = Vector2i(32, 32)
	view.own_world_3d = true
	view.transparent_bg = true
	view.msaa_3d = msaa
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	view.add_child(Camera3D.new())
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	for i in range(layers.size()):
		var layer: Array = layers[i]
		var shader := Shader.new()
		shader.code = SHADER % ("blend_add" if layer[1] else mix_mode)
		var material := ShaderMaterial.new()
		material.shader = shader
		material.render_priority = i
		var source: Color = layer[0]
		material.set_shader_parameter("rgba", Vector4(source.r, source.g, source.b, source.a))
		var node := MeshInstance3D.new()
		node.mesh = quad
		node.material_override = material
		node.extra_cull_margin = 1000.0
		view.add_child(node)
	root.add_child(view)
	return view

static func pixels(color: Color) -> Vector4i:
	return Vector4i(roundi(color.r * 255.0), roundi(color.g * 255.0),
		roundi(color.b * 255.0), roundi(color.a * 255.0))

static func reference(layers: Array, rgba_mix: bool, linear: bool) -> Vector4i:
	var output := Color(0, 0, 0, 0)
	for layer: Array in layers:
		var source: Color = layer[0]
		var add: bool = layer[1]
		var dst := 1.0 if add else 1.0 - source.a
		for i in range(4):
			var src := 1.0 if i == 3 and not add and not rgba_mix else source.a
			output[i] = source[i] * src + output[i] * dst
			if not linear:
				output[i] = clampi(roundi(output[i] * 255.0), 0, 255) / 255.0
	if linear:
		output = output.linear_to_srgb()
	return pixels(output.clamp())
