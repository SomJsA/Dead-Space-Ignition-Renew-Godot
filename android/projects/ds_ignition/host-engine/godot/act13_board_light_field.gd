extends MultiMeshInstance3D

const Rays = preload("res://act13_world_rays.gd")
const Particles = preload("res://act13_particles.gd")
const LightShader = preload("res://act13_board_light.gdshader")
const LIGHT_RADIUS := 6.0
const RECEIVER_RADIUS := 8.0
const BEAM_COLORS := [Color8(0, 97, 0), Color8(255, 0, 0)]
# Source optics draw constants for the Act 13 board.
const RAIL_LIGHT_START := Vector3(-29.045286, 16.871548, 8.212830)
const RAIL_LIGHT_END := Vector3(-29.045286, -15.883572, 8.212830)
const RAIL_LIGHT_COLOR := Color8(64, 255, 255)
const RECEIVER_COLORS := [Color8(0, 255, 0), Color8(255, 0, 0)]
const RECEIVER_POINTS := [Vector3(-2.00281, -2.57146, 2.42818), Vector3(-13.00437, -24.86807, 2.42818)]
const RECEIVER_SPAN := Vector3(0.0, 0.01, 0.0)
const SOURCE_EYE := Vector3(-0.49334, -36.70682, 115.02906)

var _material: ShaderMaterial
var _world: Array = []
var _camera := Projection.IDENTITY
var _active_receivers := 0
var _act13_fixtures := true
var _has_rail := true
var _beam_colors: Array[Color]

func configure(shaft_radius: float, pcb_surface: Dictionary = {}, beam_colors: Array[Color] = [],
		beam_capacity := 0, campaign_rail := false) -> void:
	_act13_fixtures = beam_colors.is_empty() and beam_capacity == 0
	_has_rail = _act13_fixtures or campaign_rail
	_beam_colors.assign(BEAM_COLORS if _act13_fixtures else beam_colors)
	_material = ShaderMaterial.new()
	_material.shader = LightShader
	# The original board light pass follows the eight mirror optics draws.
	_material.render_priority = Particles.MIRROR_PRIORITY + 8
	_material.set_shader_parameter("eye", SOURCE_EYE)
	_material.set_shader_parameter("shaft_radius", shaft_radius)
	if not pcb_surface.is_empty():
		_material.set_shader_parameter("has_light_pcb", true)
		for key: String in ["bounds", "height", "uv_scale", "uv_origin", "normal_basis", "normal_map"]:
			_material.set_shader_parameter("pcb_" + key, pcb_surface[key])
	material_override = _material
	custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = BoxMesh.new()
	var rail_count := 1 if _has_rail else 0
	if _act13_fixtures:
		multimesh.instance_count = rail_count + _beam_colors.size() * Rays.MAX_LEGS + RECEIVER_POINTS.size()
	else:
		multimesh.instance_count = rail_count + beam_capacity
	if _has_rail:
		_set_span(0, RAIL_LIGHT_START, RAIL_LIGHT_END, LIGHT_RADIUS, RAIL_LIGHT_COLOR)
		multimesh.set_instance_custom_data(0, Color(1.0, 0.0, 0.0, 0.0))
	multimesh.visible_instance_count = 0

func set_receiver_normals(normals: Texture2D, region: Vector4) -> void:
	_material.set_shader_parameter("receiver_normals", normals)
	_material.set_shader_parameter("receiver_normal_region", region)

func set_rail_normals(normals: Texture2D, region: Vector4) -> void:
	_material.set_shader_parameter("rail_normals", normals)
	_material.set_shader_parameter("rail_normal_region", region)

func _update_camera(camera: Projection) -> bool:
	var camera_changed := camera != _camera
	if camera_changed:
		_camera = camera
		_material.set_shader_parameter("board_camera", camera)
		_material.set_shader_parameter("inverse_board_camera", camera.inverse())
	return camera_changed

func update(world: Array, camera: Projection, active_receivers: int) -> bool:
	var camera_changed := _update_camera(camera)
	if world == _world and active_receivers == _active_receivers and multimesh.visible_instance_count > 0:
		return camera_changed
	_world = world
	_active_receivers = active_receivers
	var slot := 1 if _has_rail else 0
	for color in mini(world.size(), _beam_colors.size()):
		for leg: Array in world[color]:
			var a := Vector3(leg[0], leg[1], leg[2])
			var b := Vector3(leg[3], leg[4], leg[5])
			if not a.is_equal_approx(b):
				_set_span(slot, a, b, LIGHT_RADIUS, _beam_colors[color])
				slot += 1
	for receiver in (RECEIVER_POINTS.size() if _act13_fixtures else 0):
		if active_receivers & (1 << receiver):
			var start: Vector3 = RECEIVER_POINTS[receiver]
			_set_span(slot, start, start + RECEIVER_SPAN, RECEIVER_RADIUS, RECEIVER_COLORS[receiver])
			slot += 1
	multimesh.visible_instance_count = slot
	return true

func update_room_paths(paths: Array, camera: Projection) -> void:
	_update_camera(camera)
	if _world == paths:
		return
	_world = paths
	var slot := 0
	for path: Dictionary in paths:
		var leg: Array = path.world
		var start := Vector3(leg[0], leg[1], leg[2])
		var end := Vector3(leg[3], leg[4], leg[5])
		if start.is_equal_approx(end):
			continue
		var rgb: Array = path.rgb
		_set_span(slot, start, end, LIGHT_RADIUS, Color8(int(rgb[0]), int(rgb[1]), int(rgb[2])))
		slot += 1
	multimesh.visible_instance_count = slot

func _set_span(slot: int, a: Vector3, b: Vector3, radius: float, tint: Color) -> void:
	var axis := a.direction_to(b)
	var reference := Vector3.BACK if absf(axis.z) < 0.99 else Vector3.RIGHT
	var across := axis.cross(reference).normalized()
	var lift := across.cross(axis)
	var basis := Basis(across * (2.0 * radius), axis * (a.distance_to(b) + 2.0 * radius),
		lift * (2.0 * radius))
	multimesh.set_instance_transform(slot, Transform3D(basis, a.lerp(b, 0.5)))
	multimesh.set_instance_color(slot, tint)
