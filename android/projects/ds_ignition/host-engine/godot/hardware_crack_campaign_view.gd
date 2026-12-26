extends Node

const Backing = preload("res://act13_board_backing.gd")
const Components = preload("res://hardware_crack_components.gd")
const Geometry = preload("res://act13_captured_geometry.gd")
const HudTools = preload("res://act13_hud_tools.gd")
const Cabinet = preload("res://act13_cabinet_calibration.gd")
const Particles = preload("res://act13_particles.gd")
const OrderedEffects = preload("res://hardware_crack_ordered_effects.gd")
const Rays = preload("res://act13_world_rays.gd")
const Bloom = preload("res://act13_live_bloom.gd")
const Shafts = preload("res://act13_board_shafts.gd")
const LightField = preload("res://act13_board_light_field.gd")
const Flares = preload("res://act13_beam_flares.gd")
const IntroComposition = preload("res://act13_intro_composition.gd")
const Fixtures = preload("res://hardware_crack_fixture_layer.gd")
const Mirrors = preload("res://act13_mirrors.gd")
const CampaignState = preload("res://hardware_crack_scene_state.gd")
const StateFeed = preload("res://act13_state_feed.gd")
const Cursor = preload("res://hardware_crack_cursor.gd")
const CampaignRoom = preload("res://system_override_room_layers.gd")
const ComponentCamera = preload("res://hardware_crack_component_camera.gd")
const ASSET_ROOT := "res://hardware_crack_campaign"
const INDEX := ASSET_ROOT + "/boards.json"
const MAX_SILENCE := 0.25
const MAX_COMPLETION_HOLD := 20.0

signal frame_presented(state: Dictionary, viewport: SubViewport, component_count: int)

var _boards := {}
var _component_assets: String
var _samples: Viewport.MSAA
var _latest := {}
var _identity: Array = []
var _grid := Vector2i.ZERO
var _reference: Projection
var _reference_inverse: Projection
var _surface: SubViewport
var _preview: TextureRect
var _hud: HudTools
var _cursor: Cursor
var _room_feed: RefCounted
var _room: RefCounted
var _room_swap := 0
var _static_backdrop: Texture2D
var _cabinet: Cabinet
var _hud_preview: TextureRect
var _components: Components
var _rays: Rays
var _bloom: Bloom
var _shafts: Shafts
var _light_field: LightField
var _flares: Flares
var _fixtures: Fixtures
var _mirrors: Mirrors
var _particles: Particles
var _ordered_effects: OrderedEffects
var _revision := 0
var _component_camera_revision := 0
var _using_component_camera := false
var _input_silence := 0.0
var _draw_silence := 0.0
var _presented_epoch := 0
var _pending_state := {}
var _pending_count := 0
var _retain_completed_board := false
var _use_campaign_cabinet := false
var _presentation_enabled := true
var _completion_pending := false
var _completion_epoch := 0
var _completion_elapsed := 0.0
var _intro: IntroComposition
var _intro_board := {}
var _intro_owner := []
var _intro_revision := 0
var _intro_component_revision := 0
var _hud_has_appeared := false

func configure(component_assets: String, samples: Viewport.MSAA, retain_completed_board := false,
		use_campaign_cabinet := false) -> bool:
	var index = JSON.parse_string(FileAccess.get_file_as_string(INDEX))
	if not index is Dictionary or index.get("schema", 0) != 1 or not index.get("boards") is Array:
		return false
	for path: Variant in index.boards:
		if not path is String or path != "HardwareCrack/" + path.get_file() or path.get_extension() != "crack":
			return false
		_boards[path] = ASSET_ROOT.path_join(path.get_file().get_basename())
	_component_assets = component_assets
	_samples = samples
	_retain_completed_board = retain_completed_board
	_use_campaign_cabinet = use_campaign_cabinet
	if use_campaign_cabinet and ClassDB.class_exists("HleigSystemOverrideDrawFeed"):
		_room_feed = ClassDB.instantiate("HleigSystemOverrideDrawFeed")
	return not _boards.is_empty()

func update(feed: StateFeed, event: Dictionary, delta: float) -> bool:
	if not event.is_empty():
		_latest = event
		_input_silence = 0.0
	else:
		_input_silence += delta
	var path: String = _latest.get("path", "")
	if not _boards.has(path):
		if not _identity.is_empty():
			reset()
		return false
	var phase: int = _latest.phase
	var identity := [_latest.session, _latest.generation, path]
	if _completion_pending and identity != _identity:
		_release_board()
	if (_retain_completed_board and identity == _identity and _presented_epoch > 0
			and _latest.reason == StateFeed.COMPLETION_REASON):
		_completion_pending = true
		if phase == StateFeed.FRAME:
			_completion_epoch = _latest.epoch
	if _completion_pending:
		_completion_elapsed += delta
		if _completion_elapsed >= MAX_COMPLETION_HOLD:
			release_completed_board()
			return false
		if phase == StateFeed.HIDDEN:
			_hide_board()
		else:
			if _completion_epoch > _presented_epoch:
				_consume_draw(feed, _completion_epoch)
			_preview.show()
		return true
	if phase == StateFeed.RETIRED or phase == StateFeed.CLOSED:
		_release_board()
		return true
	if phase == StateFeed.WAITING:
		return true
	if phase != StateFeed.FRAME or (not _use_campaign_cabinet and _input_silence > MAX_SILENCE):
		_hide_board()
		return true
	if identity != _identity:
		_release_board()
		_identity = identity
		if not _load_board(_boards[path], _latest):
			printerr("HLEIG_HWCR_CAMPAIGN_ASSET_INVALID path=", path)
	if _surface == null:
		return true
	_draw_silence += delta
	_update_room()
	_consume_draw(feed)
	if not _use_campaign_cabinet and _draw_silence > MAX_SILENCE:
		_hide_board()
	return true

func _consume_draw(feed: StateFeed, required_epoch := 0) -> void:
	var packet := feed.particle_draws(_revision)
	var selected := {}
	if packet.size() >= 16:
		_revision = packet.decode_u64(8)
		selected = Particles.match_hardware_crack_exchange(feed, packet)
	if selected.is_empty():
		var board_packet := feed.board_component_camera(_component_camera_revision)
		selected = ComponentCamera.match_board(feed, board_packet)
		if not selected.is_empty():
			_component_camera_revision = selected.revision
			if _ordered_effects != null:
				selected["ordered_effects"] = feed.board_ordered_effects(selected.revision)
	if not selected.is_empty() and (required_epoch == 0 or selected.state.epoch == required_epoch):
		if not _intro_board.is_empty():
			var fallback := not selected.has("particles")
			var revision: int = selected.revision if fallback else _revision
			selected["cover"] = feed.board_cover_at(revision, selected.state.draw_swap.component_revision,
				selected.state, fallback)
		var previous := _presented_epoch
		_present(selected)
		if _presented_epoch != previous:
			_report_camera_source(selected)


func reset() -> void:
	_release_board()
	_latest = {}
	_input_silence = 0.0

func displayed_epoch() -> int:
	return _presented_epoch if _preview != null and _preview.visible else 0

func has_composed_frame() -> bool:
	return intro_active() or (_preview != null and _presented_epoch > 0
		and (not _use_campaign_cabinet or (_hud != null and _hud.counts.size() == 3
			and (_room == null or _room_swap > 0))))

func _update_room(draw_tint := true) -> void:
	if _room == null:
		return
	var data: PackedByteArray = _room_feed.read_campaign_room(_room_swap)
	if data.size() < 24:
		return
	var swap := data.decode_u64(16)
	if _room.submit(data, swap, 0, 0, draw_tint):
		if _room_swap == 0:
			print("HLEIG_HWCR_CAMPAIGN_ROOM path=%s swap=%d" % [_latest.path, swap])
		_room_swap = swap

func set_presentation_enabled(enabled: bool) -> void:
	_presentation_enabled = enabled
	if _preview != null:
		_preview.visible = enabled and (_presented_epoch > 0 or intro_active())

func intro_active() -> bool:
	return _intro != null and _intro.active

func present_intro(feed: StateFeed, event: Dictionary) -> bool:
	if not _use_campaign_cabinet or event.get("phase") != StateFeed.WAITING or not _boards.has(event.path):
		return false
	var identity := [event.session, event.generation, event.path]
	var snapshot := feed.board_cover_graphics_after(_intro_revision)
	if identity != _intro_owner:
		if _identity != identity:
			_release_board()
		_intro_owner = identity
		if not snapshot.is_empty():
			_intro_revision = snapshot.revision
		return false
	if snapshot.is_empty():
		return intro_active()
	_intro_revision = snapshot.revision
	if not snapshot.present:
		return intro_active()
	if snapshot.backdrop_shade.is_empty() or snapshot.component_revision <= 0:
		return intro_active()
	if identity != _identity:
		_release_board()
		var directory: String = _boards[event.path]
		var proof = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("board-export-proof.json")))
		if not proof is Dictionary or not proof.get("grid") is Array or proof.grid.size() != 2:
			return false
		var preparing := event.duplicate()
		preparing["grid"] = Vector2i(int(proof.grid[0]), int(proof.grid[1]))
		_identity = identity
		if not _load_board(directory, preparing):
			return false
	if _intro_board.is_empty() or _bloom == null:
		return false
	var packet := feed.board_intro_draws_at(snapshot.revision)
	if _intro == null:
		var intro := IntroComposition.new()
		if not intro.configure(self, _preview, _bloom, _component_assets.path_join("intro-atlas")):
			_intro_board = {}
			return false
		_intro = intro
	var draws := _intro.validate(packet, snapshot.revision)
	if draws.is_empty():
		return intro_active()
	if snapshot.component_revision != _intro_component_revision:
		if not _components.apply_live(feed.component_draws_at(snapshot.component_revision), _reference):
			return intro_active()
		_intro_component_revision = snapshot.component_revision
	var camera: Projection = snapshot.camera
	RenderingServer.global_shader_parameter_set("act13_camera_delta", camera * _reference_inverse)
	Backing.update_cover(_intro_board, snapshot.pose, _reference)
	Backing.update_cover_eye(_intro_board, camera)
	_intro_board.cover_pose.node.show()
	if not _intro.active:
		print("HLEIG_HWCR_CAMPAIGN_INTRO path=", event.path, " revision=", snapshot.revision)
	# The same shade is submitted separately by the intro compositor.
	_update_room(false)
	var room_texture: Texture2D = _room.plate_texture() if _room_swap > 0 else _static_backdrop
	_intro.apply(packet, draws, snapshot.backdrop_shade, room_texture, _static_backdrop != null)
	_surface.render_target_update_mode = SubViewport.UPDATE_ONCE
	var paths: Array[PackedVector2Array] = []
	_bloom.update(paths, true)
	return true

func _finish_intro() -> void:
	if _intro != null:
		_intro.dispose()
		_intro = null
	if _intro_board.has("cover_pose"):
		_intro_board.cover_pose.node.hide()
	_intro_component_revision = 0

func completion_pending() -> bool:
	return _completion_pending

func release_completed_board() -> void:
	if _completion_pending:
		reset()

func _load_board(directory: String, event: Dictionary) -> bool:
	var proof = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("board-export-proof.json")))
	if not proof is Dictionary or proof.get("path") != event.path:
		return false
	var grid = proof.get("grid")
	if not grid is Array or grid.size() != 2 or Vector2i(int(grid[0]), int(grid[1])) != event.grid:
		return false
	var camera: PackedByteArray = String(proof.get("camera", "")).hex_decode()
	if camera.size() != 128:
		return false
	var reference := StateFeed.camera_clip(camera)
	var determinant := reference.determinant()
	if not is_finite(determinant) or determinant == 0.0:
		return false
	var reflection = JSON.parse_string(FileAccess.get_file_as_string(
		_component_assets.path_join("component-reflection.json")))
	if not reflection is Dictionary or not reflection.get("reflection_fetch") is Array:
		return false
	var cube := Geometry.load_reflection(_component_assets, "component-reflection",
		reflection.get("board_capture_sha256", ""), reflection.reflection_fetch)
	var surface := SubViewport.new()
	surface.size = Geometry.SIZE
	surface.own_world_3d = true
	surface.transparent_bg = true
	surface.msaa_3d = _samples
	surface.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera_node := Camera3D.new()
	surface.add_child(camera_node)
	camera_node.current = true
	var components := Components.new()
	var backing := {"viewport": surface, "capture_sha256": proof.get("capture_sha256", "")}
	if (not Backing.attach(directory, backing)
			or not components.configure(_component_assets.path_join("components"), surface,
				cube, reflection.reflection_fetch)):
		surface.free()
		return false
	_surface = surface
	_components = components
	_grid = event.grid
	_reference = reference
	_reference_inverse = reference.inverse()
	if (event.phase == StateFeed.WAITING or _use_campaign_cabinet or OS.has_feature("windows")) and Backing.attach_campaign_cover(_component_assets, backing,
			cube, reflection, _grid.x == 12):
		_intro_board = backing
		_intro_board.cover_pose.node.hide()
	var fixtures_root := directory.path_join("fixtures")
	if FileAccess.file_exists(fixtures_root.path_join("fixtures.json")):
		var fixtures := Fixtures.new()
		if fixtures.configure(fixtures_root, event.path, _grid, _reference, surface, _component_assets):
			_fixtures = fixtures
			print("HLEIG_HWCR_CAMPAIGN_FIXTURES path=%s count=%d" % [event.path, fixtures._fixtures.size()])
		else:
			push_warning("Ignored invalid hardware fixture binding for " + event.path)
	_rays = Rays.new()
	_rays.viewport_pixels = Vector2(surface.size)
	surface.add_child(_rays)
	if _use_campaign_cabinet:
		_cursor = Cursor.new()
		_cursor.load_atlas(_component_assets.path_join("board-focus.dds"))
		surface.add_child(_cursor)
		var mirror_path := _component_assets.path_join("mirror")
		if FileAccess.file_exists(mirror_path.path_join("mirror-manifest.json")):
			var mirrors := Mirrors.new()
			var origin := Cursor.DENSE_ORIGIN if _grid.x == 12 else Cursor.STANDARD_ORIGIN
			var pitch := Cursor.DENSE_PITCH if _grid.x == 12 else Cursor.STANDARD_PITCH
			# Mirror pivots are on the board surface, beneath the cursor overlay.
			origin.z -= 0.03
			if mirrors.configure(mirror_path, surface, null, {}, {
					"origin": origin, "pitch": pitch, "grid": _grid, "camera": _reference}):
				_mirrors = mirrors
	var has_static_backdrop := FileAccess.file_exists(directory.path_join("backdrop-manifest.json"))
	var use_live_room := _room_feed != null and not has_static_backdrop
	if not _configure_beam_layers(surface, backing, use_live_room):
		add_child(surface)
	if OrderedEffects.supported():
		var bundle := directory.path_join("mixed-particles")
		var hash_file := bundle.path_join("pack.sha256")
		if FileAccess.file_exists(hash_file):
			var pack_hash := FileAccess.get_file_as_string(hash_file).strip_edges()
			var effects := OrderedEffects.new()
			if pack_hash.length() == 64 and effects.configure(bundle, surface, pack_hash):
				_ordered_effects = effects
				_ordered_effects.warm()
	_preview = TextureRect.new()
	_preview.texture = (_bloom.output if _bloom != null else surface).get_texture()
	var board_premultiplied: bool = backing.get("premultiplied", false)
	if board_premultiplied or _bloom != null:
		# The board viewport already multiplied the PCB by its coverage. Beam glow adds RGB only.
		var preview_material := CanvasItemMaterial.new()
		preview_material.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
		_preview.material = preview_material
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.hide()
	var backdrop_texture: Texture2D
	var cabinet_root := directory
	if not FileAccess.file_exists(cabinet_root.path_join("hud/hud-tools.json")) and _use_campaign_cabinet:
		# Rule-specific tools are driven by live stock counts in the shared cabinet.
		cabinet_root = ASSET_ROOT.path_join("Hack_1_5")
	if use_live_room:
		_room = CampaignRoom.create_campaign_plate(_bloom.output if _bloom != null else _preview)
		if _room != null:
			backdrop_texture = _room.plate_texture()
			if _bloom != null:
				_bloom.set_campaign_backdrop(backdrop_texture)
			else:
				var backdrop_node := TextureRect.new()
				backdrop_node.texture = backdrop_texture
				backdrop_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
				backdrop_node.show_behind_parent = true
				_preview.add_child(backdrop_node)
	elif has_static_backdrop:
		var backdrop := Geometry.load_backdrop(directory, event.path)
		if not backdrop.is_empty():
			var backdrop_node: TextureRect = backdrop.node
			backdrop_texture = backdrop_node.texture
			_static_backdrop = backdrop_texture
			backdrop_node.show_behind_parent = true
			_preview.add_child(backdrop_node)
		else:
			push_warning("Ignored invalid campaign backdrop for " + event.path)
	add_child(_preview)
	var hud_path := cabinet_root.path_join("hud")
	if backdrop_texture != null and FileAccess.file_exists(hud_path.path_join("hud-tools.json")):
		var cabinet_proof = JSON.parse_string(FileAccess.get_file_as_string(
			cabinet_root.path_join("board-export-proof.json")))
		var capture_hash: String = cabinet_proof.get("capture_sha256", "") if cabinet_proof is Dictionary else ""
		var cabinet_path := cabinet_root.path_join("cabinet")
		var has_cabinet := FileAccess.file_exists(cabinet_path.path_join("cabinet.json"))
		var hud := HudTools.new()
		if hud.configure(hud_path, capture_hash, backdrop_texture, surface.get_texture(),
				Rect2i(), 6 if has_cabinet else 0, board_premultiplied):
			_hud = hud
			if _room != null and _bloom != null:
				_bloom.attach_hud(hud.viewport, hud.region, surface)
			else:
				_preview.add_child(hud.viewport)
				_hud_preview = TextureRect.new()
				_hud_preview.position = Vector2(hud.region.position)
				_hud_preview.texture = hud.viewport.get_texture()
				_hud_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
				_hud_preview.hide()
				_preview.add_child(_hud_preview)
			if has_cabinet:
				var cabinet := Cabinet.new()
				if cabinet.attach(cabinet_path, hud.viewport, hud.region, capture_hash):
					_cabinet = cabinet
				else:
					push_warning("Ignored invalid campaign cabinet for " + event.path)
		else:
			push_warning("Ignored invalid campaign HUD for " + event.path)
	return true

func _configure_beam_layers(surface: SubViewport, backing: Dictionary, use_live_room: bool) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(_component_assets.path_join("bloom-manifest.json")))
	if not manifest is Dictionary or not manifest.get("beams") is Array or manifest.beams.size() != 2:
		return false
	# The guest's yellow projector adds its own emission channel to the two standard beams.
	manifest.beams.append({"rgb": [153, 153, 0], "width": manifest.beams[1].width})
	var bloom := Bloom.new()
	if not bloom.configure(manifest, surface, null, backing.get("premultiplied", false)):
		return false
	if use_live_room and manifest.has("present_gamma_sha256"):
		if not bloom.load_present_gamma(_component_assets.path_join("present-gamma.bin"), manifest.present_gamma_sha256):
			push_warning("Invalid campaign hardware presentation gamma table")
	_bloom = bloom
	add_child(bloom.output)
	_rays.hide()
	_rays.core_radius = bloom.core_radius
	var shaft_tints: Array[Color] = []
	shaft_tints.assign(Shafts.BOARD_TINTS)
	shaft_tints.append(Rays.RAY_COLORS[2])
	_shafts = Shafts.new()
	var beam_capacity := CampaignState.MAX_EMITTERS * CampaignState.MAX_LEGS
	_shafts.configure(bloom.core_radius, shaft_tints, beam_capacity)
	surface.add_child(_shafts)
	var mobile_multisampled_pcb: bool = OS.has_feature("android") and backing.get("premultiplied", false) \
		and surface.msaa_3d != Viewport.MSAA_DISABLED
	if not mobile_multisampled_pcb:
		var light_tints: Array[Color] = []
		light_tints.assign(LightField.BEAM_COLORS)
		light_tints.append(Color8(192, 192, 0))
		_light_field = LightField.new()
		_light_field.configure(bloom.core_radius, backing.get("light_pcb", {}), light_tints, beam_capacity, _use_campaign_cabinet)
		surface.add_child(_light_field)
	var sources = JSON.parse_string(FileAccess.get_file_as_string(_component_assets.path_join("beam-flares.json")))
	var flares := Flares.new()
	if sources is Dictionary and flares.configure(_component_assets, sources.get("board_capture_sha256", ""), _reference, surface):
		_flares = flares
	var pack_root := _component_assets.path_join("particles")
	var particles_manifest = JSON.parse_string(FileAccess.get_file_as_string(pack_root.path_join("particle-textures.json")))
	var particles := Particles.new()
	if particles_manifest is Dictionary and particles.configure(pack_root, surface, particles_manifest.get("pack_sha256", "")):
		_particles = particles
	return true

func _present(selected: Dictionary) -> void:
	var state: Dictionary = selected.state
	if (state.session != _latest.session or state.generation != _latest.generation
			or state.path != _latest.path or state.grid != _grid or state.epoch <= _presented_epoch):
		return
	var camera: Projection = selected.composite_camera if selected.has("composite_camera") else StateFeed.camera_clip(state.camera)
	if not _components.apply_live(selected.components, _reference):
		return
	if not _rays.apply_campaign_update(state, camera):
		return
	if _intro != null:
		_finish_intro()
	var lid_pose: PackedByteArray = selected.get("cover", PackedByteArray())
	var cabinet_phases: Vector2 = state.draw_swap.get("cabinet", Vector2.INF)
	_hud_has_appeared = _hud_has_appeared or cabinet_phases.is_finite()
	var show_tools := lid_pose.is_empty() or _cabinet == null or _hud_has_appeared
	if _cursor != null:
		if show_tools:
			_cursor.present(state.cursor, state.grid, camera, Vector2(_surface.size),
				state.draw_swap.get("board_focus", Vector2i.ZERO))
		_cursor.visible = show_tools and state.cursor.x >= 0
	if _fixtures != null:
		_fixtures.present(state)
	if _mirrors != null:
		_mirrors.update(state)
		var phases: PackedFloat32Array = state.draw_swap.get("mirrors", PackedFloat32Array())
		_mirrors.update_scan_phases(phases, true)
		var carriers: PackedByteArray = state.draw_swap.get("mirror_carriers", PackedByteArray())
		if carriers.is_empty():
			# The generic campaign draws the mirror body separately. A missing carrier
			# witness must not overlay the reference carrier on each placed mirror.
			carriers.resize(10)
		_mirrors.update_carrier_cells(carriers)
	if _flares != null:
		_flares.update(state.draw_swap.get("flares", PackedFloat32Array()))
	if _particles != null:
		var particle_draws: PackedByteArray = selected.get("particles", PackedByteArray())
		if particle_draws.is_empty() or not _particles.present(particle_draws, true):
			_particles.clear()
	if _ordered_effects != null:
		var effects: PackedByteArray = selected.get("ordered_effects", PackedByteArray())
		if effects.is_empty():
			_ordered_effects.clear()
		else:
			_ordered_effects.present(effects, true)
	RenderingServer.global_shader_parameter_set("act13_camera_delta", camera * _reference_inverse)
	if not _intro_board.is_empty():
		_intro_board.cover_pose.node.visible = not lid_pose.is_empty()
		if not lid_pose.is_empty():
			Backing.update_cover(_intro_board, lid_pose, _reference)
			Backing.update_cover_eye(_intro_board, camera)
	_surface.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _bloom != null:
		_shafts.update(_rays.core_world(), camera)
		if _light_field != null:
			_light_field.update(_rays.core_world(), camera, 0)
		_bloom.update(_rays.projected, true, Vector2.ZERO, _rays.core_polygons)
	if _hud != null:
		_hud.update(state)
		if _cabinet != null:
			_cabinet.set_scan_phases(cabinet_phases)
		var hud_visible := show_tools and _hud.counts.size() == 3
		if _hud_preview != null:
			_hud_preview.visible = hud_visible
		elif _bloom != null:
			_bloom.show_hud(hud_visible)
		if hud_visible:
			_hud.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _presented_epoch == 0:
		print("HLEIG_HWCR_CAMPAIGN_FRAME path=%s generation=%d update=%d" %
			[state.path, state.generation, state.epoch])
	_presented_epoch = state.epoch
	_draw_silence = 0.0
	_preview.visible = _presentation_enabled
	if frame_presented.has_connections():
		_pending_state = state
		_pending_count = selected.components.decode_u32(4)
		if not RenderingServer.frame_post_draw.is_connected(_notify_draw):
			RenderingServer.frame_post_draw.connect(_notify_draw, CONNECT_ONE_SHOT)

func _report_camera_source(selected: Dictionary) -> void:
	var using_component := selected.has("composite_camera")
	if using_component == _using_component_camera:
		return
	_using_component_camera = using_component
	if using_component:
		print("HLEIG_HWCR_COMPONENT_CAMERA_BOARD update=%d revision=%d particle_status=%d" %
			[_presented_epoch, selected.revision, selected.particle_status])
	else:
		print("HLEIG_HWCR_PARTICLE_CAMERA_RESUMED update=", _presented_epoch)

func _notify_draw() -> void:
	if _preview != null and _preview.is_visible_in_tree():
		frame_presented.emit(_pending_state, _surface, _pending_count)
	_pending_state = {}

func _hide_board() -> void:
	if _preview != null and _preview.visible:
		_preview.hide()
		RenderingServer.global_shader_parameter_set("act13_camera_delta", Projection.IDENTITY)

func _release_board() -> void:
	_hide_board()
	_finish_intro()
	_intro_board = {}
	if _surface != null:
		_preview.free()
		if _bloom == null:
			_surface.free()
		else:
			_bloom.output.free()
		_preview = null
		_hud = null
		_cabinet = null
		_hud_preview = null
		_surface = null
		_components = null
		_rays = null
	_bloom = null
	_room = null
	_room_swap = 0
	_static_backdrop = null
	_shafts = null
	_light_field = null
	_flares = null
	_fixtures = null
	_mirrors = null
	_particles = null
	_ordered_effects = null
	_identity.clear()
	_pending_state = {}
	_presented_epoch = 0
	_using_component_camera = false
	_draw_silence = 0.0
	_completion_pending = false
	_completion_epoch = 0
	_completion_elapsed = 0.0
	_hud_has_appeared = false
