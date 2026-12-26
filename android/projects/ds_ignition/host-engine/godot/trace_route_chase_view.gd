extends Node3D
## Live projection for checking the chase actors against the original runtime.

const TraceState := preload("res://trace_route_scene_state.gd")
const FloorShader := preload("res://trace_route_chase_floor.gdshader")
const FIRST_SEAT := Color("70e6f6")
const SECOND_SEAT := Color("fb9861")
const OPPONENT := Color("a7b6d4")

@export_range(1, 2) var local_seat := 1

var _state := TraceState.new()
var _feed: Object
var _instances: Dictionary[int, MeshInstance3D] = {}
var _marker := SphereMesh.new()
var _floor_material := ShaderMaterial.new()
var _seat_material: Array[StandardMaterial3D] = []

@onready var _actors: Node3D = $Actors
@onready var _status: Label = $Readout/Status

func _ready() -> void:
	$Camera3D.look_at(Vector3(0, 0, -3))
	_marker.radius = 0.44
	_marker.height = 0.88
	_marker.radial_segments = 16
	_marker.rings = 8
	for color in [OPPONENT, FIRST_SEAT, SECOND_SEAT]:
		_seat_material.append(_material(color))
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(17, 56)
	var floor_view := MeshInstance3D.new()
	floor_view.mesh = floor_mesh
	_floor_material.shader = FloorShader
	floor_view.material_override = _floor_material
	floor_view.position = Vector3(0, -0.46, -10)
	add_child(floor_view)
	set_process(_feed != null)

func set_feed(feed: Object) -> void:
	if _feed == feed:
		return
	_feed = feed
	_state = TraceState.new()
	if is_node_ready():
		_update_view()
	set_process(_feed != null)

func _process(_delta: float) -> void:
	apply_event(_feed.poll())

func apply_event(event: Dictionary) -> bool:
	if not _state.apply(event):
		return false
	_update_view()
	return true

func display_position(slot: int) -> Vector3:
	return _instances[slot].position

func display_has_actor(slot: int) -> bool:
	return _instances.has(slot)

func _update_view() -> void:
	for slot: int in _instances.keys():
		if not _state.actors_by_slot.has(slot):
			_instances[slot].hide()
			_instances[slot].queue_free()
			_instances.erase(slot)
	if _state.actors_by_slot.is_empty():
		_status.text = "Waiting for Trace Route"
		return

	var focus_slot := 0 if _state.mode == "campaign" else clampi(local_seat, 1, 2) - 1
	var focus: Vector3 = _state.actors_by_slot[focus_slot].position
	_floor_material.set_shader_parameter("track_origin", focus.x)
	for slot: int in _state.actors_by_slot:
		var actor: Dictionary = _state.actors_by_slot[slot]
		var position: Vector3 = actor.position
		var node: MeshInstance3D = _instances.get(slot)
		if node == null:
			node = MeshInstance3D.new()
			node.mesh = _marker
			_actors.add_child(node)
			_instances[slot] = node
		node.material_override = _seat_material[int(actor.seat)]
		node.position = Vector3(position.y, position.z - focus.z, focus.x - position.x)
	var route := _state.course if _state.mode == "campaign" else "Room level %d" % _state.level
	_status.text = "%s  ·  Step %d" % [route, _state.step]
	if _state.phase == TraceState.FINISHED:
		if _state.mode == "campaign":
			_status.text += "  ·  Completed" if _state.campaign_result == 1 else "  ·  Failed"
		else:
			_status.text += "  ·  Seat %d wins" % _state.winning_seat

func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material
