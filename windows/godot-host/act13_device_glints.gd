extends MultiMeshInstance3D

const Rays = preload("res://act13_world_rays.gd")
const Feed = preload("res://act13_state_feed.gd")
const Particles = preload("res://act13_particles.gd")
const Receivers = preload("res://act13_receivers.gd")
const BoardLight = preload("res://act13_board_light_field.gd")
const GlintShader = preload("res://act13_device_glints.gdshader")

const CHANNELS := [Color(0.13, 1.0, 0.25), Color(1.0, 0.15, 0.13)]
const ENDPOINT_EPSILON := 0.075
const RECEIVER_CAPTURE_RADIUS := 2.0
const DETAIL_LIFT := Vector3(0.0, 0.0, 0.22)
const OVERLAPPING_TERMINAL_ATTENUATION := 0.5

enum { SOURCE, CONTACT, RECEIVER_IDLE, RECEIVER_LIT }
const PROPERTIES := [Vector2(2.1, 0.0), Vector2(1.65, 0.25),
	Vector2(1.8, 0.50), Vector2(2.55, 0.75)]

var _material: ShaderMaterial
var _camera := Projection.IDENTITY
var _world: Array = []
var _terminal_origins := PackedVector3Array()
var _receiver_mask := 0
var _active_mask := 0
var _source_glints := true
var _receiver_glints := true

func configure(source_glints := true, receiver_glints := true) -> void:
	_source_glints = source_glints
	_receiver_glints = receiver_glints
	_material = ShaderMaterial.new()
	_material.shader = GlintShader
	_material.render_priority = Particles.MIRROR_PRIORITY + 12
	material_override = _material
	custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	multimesh.mesh = quad
	multimesh.instance_count = CHANNELS.size() * (Rays.MAX_LEGS + 1) + Receivers.RECEIVER_TILES.size()
	multimesh.visible_instance_count = 0

func update(world: Array, camera: Projection, cells: PackedByteArray,
		terminal_origins := PackedVector3Array()) -> bool:
	var camera_changed := camera != _camera
	if camera_changed:
		_camera = camera
		_material.set_shader_parameter("board_camera", camera)
	var receiver_mask := 0
	var active_mask := 0
	if cells.size() == Feed.BOARD_COLUMNS * Feed.BOARD_ROWS * Feed.CELL_SIZE:
		for index in Receivers.RECEIVER_TILES.size():
			var tile: Vector2i = Receivers.RECEIVER_TILES[index]
			var offset := tile.x * Feed.CELL_SIZE
			if cells[offset] == tile.y:
				receiver_mask |= 1 << index
				if cells[offset + 2] != 0:
					active_mask |= 1 << index
	if world == _world and terminal_origins == _terminal_origins \
			and receiver_mask == _receiver_mask and active_mask == _active_mask:
		return camera_changed and multimesh.visible_instance_count > 0
	_world = world
	# The flare renderer updates its cached positions in place.
	_terminal_origins = terminal_origins.duplicate()
	_receiver_mask = receiver_mask
	_active_mask = active_mask

	var slot := 0
	for color in world.size():
		var path: Array = world[color]
		if path.is_empty():
			continue
		if _source_glints:
			var direction := _point(path[0], 0).direction_to(_point(path[0], 3))
			_set_glint(slot, _point(path[0], 0), direction, color, SOURCE)
			slot += 1
		for index in path.size():
			var end := _point(path[index], 3)
			var incoming := _point(path[index], 0).direction_to(end)
			if index == path.size() - 1:
				var received := (_active_mask & (1 << color)) != 0
				if not received or end.distance_to(BoardLight.RECEIVER_POINTS[color]) > RECEIVER_CAPTURE_RADIUS:
					var overlaps := color < terminal_origins.size() \
						and end.distance_to(terminal_origins[color]) <= ENDPOINT_EPSILON
					var attenuation := OVERLAPPING_TERMINAL_ATTENUATION if overlaps else 0.0
					_set_glint(slot, end, incoming, color, CONTACT, attenuation)
					slot += 1
			else:
				var next_start := _point(path[index + 1], 0)
				var outgoing := next_start.direction_to(_point(path[index + 1], 3))
				if end.distance_to(next_start) <= ENDPOINT_EPSILON and incoming.dot(outgoing) < 0.97:
					_set_glint(slot, end, outgoing - incoming, color, CONTACT)
					slot += 1
	if _receiver_glints:
		for index in Receivers.RECEIVER_TILES.size():
			if _receiver_mask & (1 << index):
				var role := RECEIVER_LIT if _active_mask & (1 << index) else RECEIVER_IDLE
				_set_glint(slot, BoardLight.RECEIVER_POINTS[index], Vector3.RIGHT, index, role)
				slot += 1
	multimesh.visible_instance_count = slot
	return true

func _set_glint(slot: int, point: Vector3, direction: Vector3, channel: int, role: int,
		attenuation := 0.0) -> void:
	var across := Vector3(direction.x, direction.y, 0.0).normalized()
	if across.is_zero_approx():
		across = Vector3.RIGHT
	var profile: Vector2 = PROPERTIES[role]
	var side := Vector3(-across.y, across.x, 0.0)
	var diameter := profile.x * 2.0
	multimesh.set_instance_transform(slot,
		Transform3D(Basis(across * diameter, side * diameter, Vector3.BACK), point + DETAIL_LIFT))
	multimesh.set_instance_color(slot, CHANNELS[channel])
	multimesh.set_instance_custom_data(slot, Color(profile.y, attenuation, 0.0, 0.0))

static func _point(leg: Array, offset: int) -> Vector3:
	return Vector3(leg[offset], leg[offset + 1], leg[offset + 2])
