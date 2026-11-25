extends RefCounted

const COMPOSITION = preload("res://act13_composition.gdshader")
const BLOOM_PASS = preload("res://act13_bloom_pass.gdshader")
const EMISSION_PASS = preload("res://act13_bloom_emission.gdshader")
const SIZE := Vector2i(1280, 720)
const LEVEL_SIZES := [Vector2i(640, 360), Vector2i(320, 180), Vector2i(160, 90)]
# Five updates bring the 8-bit feedback buffer within one level of its steady state.
const SETTLE_PASSES := 5

class BeamEmission extends Node2D:
	var paths: Array[PackedVector2Array] = []
	var colors: Array[Color] = []
	var widths: Array[float] = []

	func _draw() -> void:
		for index in range(paths.size()):
			if not paths[index].is_empty():
				draw_multiline(paths[index], colors[index], widths[index])

class BloomChain:
	var levels: Array[SubViewport] = []
	var emitter: BeamEmission
	var history_material: ShaderMaterial

var output: SubViewport
var _chains: Array[BloomChain] = []
var _paths: Array[PackedVector2Array] = []
var _emission_offset := Vector2.ZERO
var _active := -1
var _passes_remaining := 0
var _compositor: ShaderMaterial

func configure(calibration: Dictionary, board: SubViewport, backdrop: Texture2D,
		board_premultiplied := false) -> bool:
	var beam = calibration.get("beams")
	var schema = calibration.get("schema")
	if (schema != 1 and schema != 2) or not beam is Array or beam.size() != 2 \
			or backdrop == null or board.size != SIZE:
		return false
	var colors: Array[Color] = []
	var widths: Array[float] = []
	for palette: Variant in beam:
		if not palette is Dictionary or not palette.get("rgb") is Array or palette.rgb.size() != 3 \
				or not palette.get("width") is float or palette.width <= 0.0 or palette.width > 8.0:
			return false
		var color := Color8(int(palette.rgb[0]), int(palette.rgb[1]), int(palette.rgb[2]))
		if color == Color.BLACK:
			return false
		colors.append(color)
		widths.append(palette.width)

	output = _new_viewport(SIZE)
	_chains.append(_new_chain(colors, widths, schema == 2))
	if schema == 2:
		# Keep the last coarse texture readable while the other viewports render.
		_chains.append(_new_chain(colors, widths, true))
	output.add_child(board)

	var compositor := ShaderMaterial.new()
	_compositor = compositor
	compositor.shader = COMPOSITION
	compositor.set_shader_parameter("board", board.get_texture())
	compositor.set_shader_parameter("original_backdrop", backdrop)
	compositor.set_shader_parameter("layer_board_over_backdrop", true)
	compositor.set_shader_parameter("board_premultiplied", board_premultiplied)
	compositor.set_shader_parameter("flat_composition", true)
	_bind_levels(_chains[0].levels)
	_add_quad(output, compositor)
	return true

func attach_hud(viewport: SubViewport, region: Rect2i, board: SubViewport = null) -> void:
	output.add_child(viewport)
	if board != null:
		# The HUD blends over the board from this render pass.
		board.reparent(viewport)
	var origin := Vector2(region.position) / Vector2(SIZE)
	var dimensions := Vector2(region.size) / Vector2(SIZE)
	_compositor.set_shader_parameter("hud_tools", viewport.get_texture())
	_compositor.set_shader_parameter("hud_region", Vector4(origin.x, origin.y, dimensions.x, dimensions.y))

func show_hud(visible: bool) -> void:
	_compositor.set_shader_parameter("hud_tools_active", visible)

func update(paths: Array[PackedVector2Array], board_changed: bool,
		emission_offset := Vector2.ZERO) -> bool:
	var changed := _active < 0 or _paths != paths or _emission_offset != emission_offset
	if changed:
		_paths = paths
		_emission_offset = emission_offset
		_passes_remaining = SETTLE_PASSES if _chains.size() == 2 else 1
	var refresh := _passes_remaining > 0
	if refresh:
		_update_levels()
	if refresh or board_changed:
		output.render_target_update_mode = SubViewport.UPDATE_ONCE
	return refresh

func invalidate() -> void:
	_active = -1
	_passes_remaining = 0

func _update_levels() -> void:
	var history: Texture2D
	var target := 0
	if _active >= 0 and _chains.size() == 2:
		history = _chains[_active].levels[2].get_texture()
		target = 1 - _active
	var chain := _chains[target]
	chain.emitter.position = _emission_offset * chain.emitter.scale
	if chain.history_material != null:
		chain.history_material.set_shader_parameter("prior_coarse_glow", history)
		chain.history_material.set_shader_parameter("has_history", history != null)
		var emitter_material := chain.emitter.material as ShaderMaterial
		emitter_material.set_shader_parameter("prior_coarse_glow", history)
		emitter_material.set_shader_parameter("has_history", history != null)
	if chain.emitter.paths != _paths:
		chain.emitter.paths = _paths
		chain.emitter.queue_redraw()
	for level: SubViewport in chain.levels:
		level.render_target_update_mode = SubViewport.UPDATE_ONCE
	_bind_levels(chain.levels)
	_active = target
	_passes_remaining -= 1

func _bind_levels(levels: Array[SubViewport]) -> void:
	for index in range(levels.size()):
		_compositor.set_shader_parameter("glow%d" % index, levels[index].get_texture())

func _new_chain(colors: Array[Color], widths: Array[float], feedback: bool) -> BloomChain:
	var chain := BloomChain.new()
	for dimensions: Vector2i in LEVEL_SIZES:
		chain.levels.append(_new_viewport(dimensions))
	output.add_child(chain.levels[2])
	chain.levels[2].add_child(chain.levels[1])
	chain.levels[1].add_child(chain.levels[0])
	if feedback:
		chain.history_material = ShaderMaterial.new()
		chain.history_material.shader = EMISSION_PASS
		_add_quad(chain.levels[0], chain.history_material)
	chain.emitter = BeamEmission.new()
	chain.emitter.colors = colors
	chain.emitter.widths = widths
	chain.emitter.scale = Vector2(0.5, 0.5)
	if feedback:
		var emitter_material := ShaderMaterial.new()
		emitter_material.shader = EMISSION_PASS
		emitter_material.set_shader_parameter("write_core", true)
		chain.emitter.material = emitter_material
	chain.levels[0].add_child(chain.emitter)
	for index in range(1, chain.levels.size()):
		var filter := ShaderMaterial.new()
		filter.shader = BLOOM_PASS
		filter.set_shader_parameter("previous_level", chain.levels[index - 1].get_texture())
		_add_quad(chain.levels[index], filter)
	return chain

static func _new_viewport(dimensions: Vector2i) -> SubViewport:
	var target := SubViewport.new()
	target.size = dimensions
	target.transparent_bg = true
	target.disable_3d = true
	target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return target

static func _add_quad(target: SubViewport, layout: ShaderMaterial) -> void:
	var quad := ColorRect.new()
	quad.size = target.size
	quad.material = layout
	target.add_child(quad)
