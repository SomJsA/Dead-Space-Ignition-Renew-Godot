extends Node2D

const PICKUP_FRAMES := 22

var _halo: Texture2D
var _flash: Texture2D
var _center := Vector2.ZERO
var _strength := 0.0
var _has_live_halo := false
var _previous_items := -1
var _generation := -1
var _previous_step := -1
var _pickup_step := -PICKUP_FRAMES

func set_player_materials(halo: Texture2D, flash: Texture2D) -> void:
	_halo = halo
	_flash = flash
	_set_additive()

func _set_additive() -> void:
	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = additive
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

func update_player(center: Vector2, strength: float, has_live_halo: bool) -> void:
	if center != _center or strength != _strength or has_live_halo != _has_live_halo:
		_center = center
		_strength = strength
		_has_live_halo = has_live_halo
		queue_redraw()

func observe_inventory(event: Dictionary) -> void:
	var actors: Array = event.get("actors", [])
	if actors.is_empty():
		_previous_step = -1
		_pickup_step = -PICKUP_FRAMES
		return
	var actor: Dictionary = actors[0]
	var step := int(event.step)
	var generation := int(event.generation)
	var items := int(actor.get("tool_b_count", -1))
	if generation != _generation or step < _previous_step:
		_previous_step = -1
		_pickup_step = -PICKUP_FRAMES
	if _previous_step >= 0 and step > _previous_step and step - _previous_step <= 24 and _previous_items >= 0 and items > _previous_items:
		_pickup_step = step
	_generation = generation
	_previous_step = step
	_previous_items = items

func pickup_strength() -> float:
	return clampf(1.0 - float(_previous_step - _pickup_step) / PICKUP_FRAMES, 0.0, 1.0) if _previous_step >= 0 else 0.0

func _draw() -> void:
	if _halo != null:
		if not _has_live_halo:
			var size := Vector2(33.0, 33.0)
			draw_texture_rect(_halo, Rect2(_center - size * 0.5, size), false, Color(1.0, 1.0, 1.0, 0.82))
		if _strength > 0.0:
			var spread := Vector2.ONE * lerpf(50.0, 25.0, _strength)
			draw_texture_rect(_flash, Rect2(_center - spread * 0.5, spread), false,
				Color(0.38, 0.91, 1.0, _strength * 0.78))
