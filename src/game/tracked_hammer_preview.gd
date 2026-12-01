extends "res://src/game/billet_preview.gd"

const IndexRay := preload("res://src/vr/index_pickup_ray.gd")
const PlaygroundMenu := preload("res://src/game/forge_playground_menu.gd")
const ToolPhysics := preload("res://src/game/forge_tool_physics.gd")
const ForgeMotion := preload("res://src/game/forge_solid_motion.gd")
const PropInventory := preload("res://src/game/forge_prop_inventory.gd")
const WorldTools = preload("res://src/vr/world_tool_grip.gd")
const Posture = preload("res://src/vr/forge_posture.gd")
const Teleport = preload("res://src/vr/forge_teleport.gd")
const ThermalContacts := preload("res://src/game/forge_thermal_contacts.gd")
const Room = preload("res://scenes/forge_room_study.tscn")
const NativeBillet = preload("res://src/sim/native_granular_billet.gd")
const BilletGrab = preload("res://src/sim/billet_grab.gd")
const TrackedHammer = preload("res://src/sim/tracked_hammer.gd")
const HammerMesh := preload("res://src/game/forging_hammer_mesh.gd")
const HammerTracking = preload("res://src/vr/hammer_tracking.gd")

var _room: Node3D
var _playground_menu := PlaygroundMenu.new()
var _height_adjustment_m := 0.0
var _thermal_contacts: RefCounted
var _boundaries := {}
var _tracking: XROrigin3D
var _sweep := TrackedHammer.new()
var _grab := BilletGrab.new()
var _billet_tool := -1
var _placing_billet := false
var _xr: XRInterface
var _settings: Dictionary
var _face_offset: Vector3
var _tools := WorldTools.new()
var _left_tools := WorldTools.new()
var _pickup_beams: Array[MeshInstance3D] = []
var _pickup_blockers: Array[Dictionary] = []
var _point_rays: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]
var _point_targets := PackedInt32Array([-1, -1])
var _point_age := PackedFloat64Array([INF, INF])
var _teleport := Teleport.new()
var _posture := Posture.new()
var _posture_offset := 0.0
var _landing := MeshInstance3D.new()
var _teleport_beam: MeshInstance3D
var _frame_report := 0.0
var _locomotion_changed_pose := false


func _ready() -> void:
	_settings = JSON.parse_string(FileAccess.get_file_as_string("res://data/preview/tracked_hammer.json"))
	var offset: Array = _settings.grip_to_face_m
	_face_offset = Vector3(offset[0], offset[1], offset[2])
	var native: bool = ProjectSettings.get_setting("blacksmith_preview/native_solver", false)
	if native and not ClassDB.class_exists("BlacksmithNativeCore"):
		_setup_failed("The native mechanics library is unavailable in this staged preview.")
		return
	if not session.initialize(_requested_material()):
		_fail()
		set_process(false)
		return
	session.config.dimensions = _settings.dimensions
	if native:
		session.billet_backend = NativeBillet
		session.config.dimensions = _settings.native_dimensions
		session.config.spacing_m = _settings.native_spacing_m
		var d: Array = session.config.dimensions
		var spacing: float = session.config.spacing_m
		session.config.origin_m = [-0.5 * (d[0] - 1) * spacing, 0.0, -0.03 - 0.5 * (d[2] - 1) * spacing]
	if not session.reset(session.temperature):
		_fail()
		set_process(false)
		return
	session.billet.tuning.hammer_impulse_transfer = _settings.hammer_impulse_transfer
	session.billet.tuning.anvil_friction_coefficient = _settings.anvil_friction_coefficient
	session.billet.tuning.maximum_density_multiplier = _settings.maximum_density_multiplier
	_rounding_radius = _settings.render_corner_radius_m
	session.config.emission_scale = _settings.render_emission_scale
	_show_wire = "--show-billet-lattice" in OS.get_cmdline_user_args()
	_build_room()
	_playground_menu.position = Vector3(1.90, 1.34, 1.94)
	_playground_menu.rotation.y = -PI * 0.5
	_room.add_child(_playground_menu)
	_playground_menu.activated.connect(_apply_playground_action)
	_thermal_contacts = ThermalContacts.new(JSON.parse_string(FileAccess.get_file_as_string("res://data/sim/surface.json")))
	for boundary: Dictionary in session.environments.environments:
		_boundaries[boundary.id] = boundary
	_boundaries["anvil"] = session.environments.anvil_contact
	_build_strike_audio()
	HammerMesh.build(_hammer, session.config.hammer_radius_m,
		-_face_offset - Vector3.UP * HammerMesh.FACE_DROP_M)
	_build_tools()
	_build_landing_marker()
	_cache_faces()
	var canvas := CanvasLayer.new()
	add_child(canvas)
	_status.position = Vector2(28, 24)
	canvas.add_child(_status)
	_refresh(false)
	_update_tools(0.0, {}, {})
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--tracked-bath-capture="):
			_run_bath_smoke(argument.trim_prefix("--tracked-bath-capture="))
			return
	if DisplayServer.get_name() == "headless":
		if "--tracked-bath-smoke" in OS.get_cmdline_user_args():
			_run_bath_smoke()
		elif "--tracked-preview-smoke" in OS.get_cmdline_user_args():
			if session.strikes != 0 or _tools.held >= 0 or not _prop_inventory_ready() or not session.billet.step(session.config.step_s):
				_setup_failed("Tracked fixture failed its initial mechanics step.")
				return
			print("Tracked preview ready: ", session.billet.nodes.size(), " points, ",
				"native" if native else "reference")
			print("Tracked material: ", session.billet.nodes[0].material_id)
			get_tree().quit()
		else:
			set_process(false)
		return
	_xr = XRServer.find_interface("OpenXR")
	if _xr == null or (not _xr.is_initialized() and not _xr.initialize()):
		_status.text = "OpenXR unavailable\nConnect the headset and start SteamVR, then relaunch."
		set_process(false)
		return
	_tracking = HammerTracking.new()
	_tracking.position = Vector3(0.0, Teleport.FLOOR, 2.5)
	add_child(_tracking)
	get_viewport().use_xr = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


func _build_room() -> void:
	_room = Room.instantiate()
	_room.position = Vector3(0.0, Teleport.FLOOR, 0.18)
	var study_camera := _room.get_node("FrontView")
	_room.remove_child(study_camera)
	study_camera.free()
	add_child(_room)
	_build_visuals()


func _build_tools() -> void:
	var tongs := Node3D.new()
	add_child(tongs)
	var finish := StandardMaterial3D.new()
	finish.albedo_color = Color("354651")
	finish.metallic = 0.8
	for side in [-1.0, 1.0]:
		var arm := MeshInstance3D.new()
		var bar := BoxMesh.new()
		bar.size = Vector3(0.008, 0.012, 0.23)
		bar.material = finish
		arm.mesh = bar
		arm.position = Vector3(side * 0.018, 0, -0.045)
		arm.rotation.y = side * 0.08
		tongs.add_child(arm)
	var hammer_offset := _face_offset + Vector3.UP * HammerMesh.FACE_DROP_M
	var hammer_bounds := _hammer.get_aabb()
	for part in _hammer.get_children():
		if part is MeshInstance3D:
			hammer_bounds = hammer_bounds.merge(part.transform * part.get_aabb())
	hammer_bounds.position += hammer_offset
	var tong_bounds: AABB = tongs.get_child(0).transform * tongs.get_child(0).get_aabb()
	for part in tongs.get_children():
		tong_bounds = tong_bounds.merge(part.transform * part.get_aabb())
	_tools.tools = [
		{"name": "Hammer", "kind": "hammer", "pose": Transform3D(Basis.IDENTITY, Vector3(0.14, 0.045, 0.11)), "mesh": _hammer,
			"offset": hammer_offset, "aim_offset": _face_offset, "impact_offset": _face_offset,
			"collision_bounds": hammer_bounds},
		{"name": "Tongs", "kind": "tongs", "pose": Transform3D(Basis.IDENTITY, Vector3(-0.15, 0.014, 0.11)), "mesh": tongs,
			"offset": Vector3.ZERO, "aim_offset": Vector3.FORWARD * 0.045,
			"aim_radius": 0.115, "collision_bounds": tong_bounds},
	]

	_tools.tools.append_array(PropInventory.register(_room, self))
	# Prop registration reparents the loose meshes, leaving only the fixed
	# fixtures in the imported room. The tank surface is liquid, not a barrier.
	var stage_from_world := global_transform.affine_inverse()
	for mesh in _room.get_node("Room").find_children("*", "MeshInstance3D", true, false):
		if mesh.name != &"Tank liquid surface":
			_pickup_blockers.append({"pose": stage_from_world * mesh.global_transform,
				"aim_bounds": mesh.get_aabb()})
	ToolPhysics.build_room(self, _room, Teleport.FLOOR)
	for tool: Dictionary in _tools.tools:
		var mass: float = session.config.hammer_mass_kg if tool.kind == "hammer" else _settings.release_prop_mass_kg
		ToolPhysics.register_tool(self, tool, mass,
			_settings.release_friction, _settings.release_bounce)
	_billet_tool = _tools.tools.size()
	_tools.tools.append({"name": "Working billet", "kind": "billet", "pose": Transform3D.IDENTITY,
		"aim_bounds": AABB(), "reach_m": _settings.billet_grab_reach_m})
	_left_tools.tools = _tools.tools
	_tools.pose_filter = _constrain_tool
	_left_tools.pose_filter = _constrain_tool
	for hand in 2:
		_pickup_beams.append(_create_beam(Color(1.0, 0.22, 0.12)))
	_teleport_beam = _create_beam(Color(0.28, 0.92, 0.74))


func _create_beam(color: Color) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.height = 1.0
	shape.top_radius = 0.002
	shape.bottom_radius = 0.002
	var finish := StandardMaterial3D.new()
	finish.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	finish.albedo_color = color
	shape.material = finish
	var beam := MeshInstance3D.new()
	beam.mesh = shape
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.hide()
	add_child(beam)
	return beam


func _draw_beam(beam: MeshInstance3D, origin: Vector3, direction: Vector3, distance: float) -> void:
	var length := maxf(0.002, distance)
	beam.transform = Transform3D(Basis(Quaternion(Vector3.UP, direction)).scaled_local(
		Vector3(1.0, length, 1.0)), origin + direction * length * 0.5)
	beam.show()


func _prop_inventory_ready() -> bool:
	var counts := {}
	for tool in _tools.tools:
		counts[tool.kind] = int(counts.get(tool.kind, 0)) + 1
	return counts.get("hammer") == 5 and counts.get("tongs") == 1 \
		and counts.get("stock") == 5 and counts.get("hot_stock") == 2 and counts.get("fuel") == 12


func _build_landing_marker() -> void:
	var disk := CylinderMesh.new()
	disk.top_radius = 0.12
	disk.bottom_radius = 0.12
	disk.height = 0.006
	var finish := StandardMaterial3D.new()
	finish.albedo_color = Color("7ee9dc")
	finish.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disk.material = finish
	_landing.mesh = disk
	_landing.hide()
	add_child(_landing)


func _update_tools(delta: float, right: Dictionary, left: Dictionary) -> void:
	var previous_poses: Array[Transform3D] = []
	for index in _billet_tool:
		var tool := _tools.tools[index]
		ToolPhysics.read_pose(tool)
		previous_poses.append(tool.pose)
	_update_billet_pickup_bounds()
	_update_tool_hand(0, _tools, _left_tools.held, right, delta)
	_update_tool_hand(1, _left_tools, _tools.held, left, delta)
	if _grab.held and _tools.held != _billet_tool and _left_tools.held != _billet_tool:
		_release_billet()
	for index in _billet_tool:
		var tool := _tools.tools[index]
		var held := index == _tools.held or index == _left_tools.held
		ToolPhysics.update(tool, previous_poses[index], held, 0.0 if _locomotion_changed_pose else delta)
		var pose: Transform3D = tool.pose
		tool.mesh.transform = pose.translated_local(tool.offset)


func _update_billet_pickup_bounds() -> void:
	var bounds := AABB(session.billet.nodes[0].position, Vector3.ZERO)
	for node: Dictionary in session.billet.nodes:
		bounds = bounds.expand(node.position)
	var proxy: Dictionary = _tools.tools[_billet_tool]
	proxy.pose = Transform3D(Basis.IDENTITY, bounds.get_center())
	proxy.aim_bounds = AABB(-bounds.size * 0.5, bounds.size).grow(0.012)


func _constrain_tool(tool: Dictionary, desired: Transform3D, remote := false,
		acquiring := false) -> Variant:
	if tool.kind == "billet":
		var grip := desired
		if remote or tool.get("remote_grip", false):
			grip.origin -= grip.basis.z * _settings.remote_billet_offset_m
		if acquiring:
			if remote and not ForgeMotion.fits(tool.aim_bounds,
					_room.transform.affine_inverse() * grip):
				return null
			_grab.release()
			tool.remote_grip = remote
			var anchor := grip
			if remote:
				anchor.origin = tool.pose.origin
			var reach: float = tool.aim_bounds.size.length() if remote else _settings.billet_grab_reach_m + 0.024
			if not _grab.acquire(session.billet, anchor, reach, _support_height):
				return null
		if not _grab.move(grip, _support_height):
			_grab.release()
			return null
		return desired
	var bounds := _tool_bounds(tool)
	var room_from_stage := _room.transform.affine_inverse()
	if remote:
		return desired if ForgeMotion.fits(bounds, room_from_stage * desired) else null
	return _room.transform * ForgeMotion.constrain(bounds, room_from_stage * tool.pose,
		room_from_stage * desired)


func _tool_bounds(tool: Dictionary) -> AABB:
	return tool.get("collision_bounds", tool.get("aim_bounds"))


func _update_tool_hand(hand: int, grip: RefCounted, unavailable: int, sample: Dictionary, delta: float) -> void:
	var beam := _pickup_beams[hand]
	beam.hide()
	_point_age[hand] += delta
	if _teleport.active_hand == hand:
		_point_targets[hand] = -1
	if sample.is_empty():
		_point_targets[hand] = -1
	else:
		var stage_from_world := global_transform.affine_inverse()
		sample.pose = stage_from_world * sample.pose
		var aim: Dictionary = _tracking.pickup_ray(hand == 1)
		sample.trigger = aim.get("trigger", sample.pressure if sample.source == "hand" else 0.0)
		if grip.held < 0 and _teleport.active_hand != hand:
			if aim.has("ray"):
				var ray: Transform3D = stage_from_world * aim.ray
				var hit := IndexRay.nearest(ray, _tools.tools, 5.0, unavailable, _pickup_blockers)
				_point_rays[hand] = ray
				_point_targets[hand] = hit.target
				_point_age[hand] = 0.0
				_draw_beam(beam, ray.origin, -ray.basis.z.normalized(), hit.distance)
				sample.remote_target = hit.target
			elif sample.trigger >= _settings.grab_press 					and _point_age[hand] <= 0.12 and _point_targets[hand] >= 0:
				# Pressing a trigger or pinching can curl the index finger. Recheck the last ray
				# against the current objects without switching the aimed target.
				var hit := IndexRay.nearest(_point_rays[hand], _tools.tools, 5.0,
					unavailable, _pickup_blockers)
				if hit.target == _point_targets[hand]:
					sample.remote_target = hit.target
	if grip.update(sample, _settings.grab_reach_m, _settings.grab_press, _settings.grab_release, unavailable):
		_sweep.reset_tracking()
		_point_targets[hand] = -1
		if grip.held >= 0:
			beam.hide()


func _held_hammer() -> int:
	for index in [_tools.held, _left_tools.held]:
		if index >= 0 and _tools.tools[index].kind == "hammer":
			return index
	return -1

func _update_teleport() -> void:
	_locomotion_changed_pose = false
	var stage_from_world := global_transform.affine_inverse()
	var right: Dictionary = _tracking.teleport_input(false)
	var turn := _teleport.snap_angle(right.get("stick", Vector2.INF))
	if not is_zero_approx(turn) and _teleport.active_hand < 0:
		_tracking.global_transform = Teleport.turn_about_head(
			_tracking.global_transform, _tracking.head_position(), turn)
		_sweep.reset_tracking()
		_locomotion_changed_pose = true
	var inputs: Array[Dictionary] = [{}, _tracking.teleport_input(true)]
	for sample in inputs:
		if not sample.is_empty():
			sample.pose = stage_from_world * sample.pose
	var destination: Variant = _teleport.update(inputs)
	if destination is Vector3:
		_tracking.position += Teleport.room_shift(destination, to_local(_tracking.head_position()))
		_sweep.reset_tracking()
		_locomotion_changed_pose = true
	_landing.visible = _teleport.landing is Vector3
	_teleport_beam.hide()
	if _landing.visible:
		_landing.position = _teleport.landing + Vector3.UP * 0.007
		var ray: Transform3D = inputs[_teleport.active_hand].pose
		var travel := _landing.position - ray.origin
		_draw_beam(_teleport_beam, ray.origin, travel.normalized(), travel.length())


func _update_posture() -> void:
	var right: Dictionary = _tracking.teleport_input(false)
	_posture.update(right.get("stick", Vector2.INF))
	var offset: float = _settings.posture_offsets_m[_posture.stance]
	var neutral_head_height := to_local(_tracking.head_position()).y - _posture_offset - Teleport.FLOOR
	offset = maxf(offset, minf(0.0, _settings.minimum_posture_head_height_m - neutral_head_height))
	if not is_equal_approx(offset, _posture_offset):
		_tracking.position.y += offset - _posture_offset
		_posture_offset = offset
		_sweep.reset_tracking()
		_locomotion_changed_pose = true


func _setup_failed(message: String) -> void:
	push_error(message)
	if DisplayServer.get_name() == "headless":
		get_tree().quit(1)
	set_process(false)


func _process(delta: float) -> void:
	if _tracking == null:
		return
	_tracking.update_hands()
	_update_teleport()
	_update_posture()
	var tool_hand: Dictionary = _tracking.tool_hand(_settings.pinch_closed_m, _settings.pinch_open_m)
	var left: Dictionary = _tracking.off_hand(_settings.pinch_closed_m, _settings.pinch_open_m)
	if _tools.held < 0 and _playground_menu.interact(0, tool_hand, _settings.grab_press, _settings.grab_release):
		tool_hand = {}
	if _left_tools.held < 0 and _playground_menu.interact(1, left, _settings.grab_press, _settings.grab_release):
		left = {}
	_update_tools(delta, tool_hand, left)
	var strike_landed := false
	var hammer := _held_hammer()
	if hammer >= 0 and not _grab.held:
		var pose: Transform3D = _tools.tools[hammer].pose
		var tip := pose * Vector3(_tools.tools[hammer].impact_offset)
		if _sweep.apply(session.billet, tip, delta, session.config.hammer_radius_m,
				session.config.hammer_mass_kg, _settings.maximum_sample_gap_s, _settings.maximum_sample_travel_m):
			_placing_billet = false
			session.strikes += 1
			strike_landed = true
	else:
		_sweep.reset_tracking()
	var started := Time.get_ticks_usec()
	if not _grab.held:
		var placing := _placing_billet
		if not _step_released_billet(delta) or (not placing and not session.purification.apply(session.billet)):
			session.errors.append_array(session.billet.errors)
			session.errors.append_array(session.purification.errors)
			_fail()
			set_process(false)
			return
		if not placing:
			for event: Dictionary in session.purification.events:
				session.purified_nodes[event.node] = 1
	session.step_ms = float(Time.get_ticks_usec() - started) / 1000.0
	if strike_landed:
		_strike_audio.play_strike(session.billet, _sweep.last_contact)
	_playground_menu.update_readout(_billet_mean_temperature(), _height_adjustment_m)
	var severed := _refresh(false)
	_status.text = "%s\n%d hits · %d severed links · %.2f ms sim · %d host FPS\n%s\nPush the left stick forward, aim at the floor and release to teleport\nRight stick up/down changes posture" % [
		"Point and trigger, or grip a nearby tool" if _tools.held < 0 and _left_tools.held < 0 else "Tool held",
		session.strikes, severed, session.step_ms, Engine.get_frames_per_second(),
		"Billet held · bring it into the fire to heat" if _grab.held else "Grip the billet or point and trigger to pick it up"]
	_frame_report += delta
	if _frame_report >= 5.0:
		_frame_report = 0.0
		print("Tracked preview: ", _status.text.replace("\n", "  "))


func _billet_mean_temperature() -> float:
	var sum := 0.0
	for point: Dictionary in session.billet.nodes:
		sum += point.temperature
	return sum / session.billet.nodes.size()


func _apply_playground_action(action: StringName) -> void:
	match action:
		&"reset":
			get_tree().reload_current_scene.call_deferred()
		&"cool", &"heat":
			var change := 100.0 if action == &"heat" else -100.0
			var target := clampf(_billet_mean_temperature() + change, session.config.temperature_presets_c[1],
				_boundaries.forge.maximum_temperature_c)
			for point: Dictionary in session.billet.nodes:
				point.temperature = target
		&"lower", &"raise":
			if _tracking == null:
				return
			var change := 0.05 if action == &"raise" else -0.05
			var next := clampf(_height_adjustment_m + change, -0.35, 0.35)
			_tracking.position.y += next - _height_adjustment_m
			_height_adjustment_m = next
			_sweep.reset_tracking()
			_locomotion_changed_pose = true


func _support_height(point: Vector3) -> float:
	return _room.position.y + ThermalContacts.support_height(point - _room.position)


func _release_billet() -> void:
	_grab.release()
	_placing_billet = true


func _step_released_billet(elapsed: float) -> bool:
	# The preview kernel has one flat support plane. Use the highest support
	# under the billet's footprint so a piece spanning an edge stays supported.
	var support: float = Teleport.FLOOR
	var lowest := INF
	var nodes: Array[Dictionary] = session.billet.nodes
	for point: Dictionary in nodes:
		support = maxf(support, _support_height(point.position))
		lowest = minf(lowest, point.position.y)
	session.billet.tuning.anvil_height_m = support
	if _placing_billet:
		# A grip is a rigid placement. Stop its common falling motion at
		# touchdown before the planar clamp can turn that motion into strain.
		var gravity: float = session.billet.tuning.gravity_m_s2[1]
		var speed: float = nodes[0].velocity.y
		var travel := speed * elapsed + 0.5 * gravity * elapsed * elapsed
		var touchdown := lowest + travel <= support
		if touchdown:
			travel = support - lowest
		for point: Dictionary in nodes:
			point.position.y += travel
			point.velocity.y = 0.0 if touchdown else speed + gravity * elapsed
		_placing_billet = not touchdown
		return true
	return session.billet.step(session.config.step_s)


func _physics_process(delta: float) -> void:
	if _tracking == null:
		return
	if not _step_thermal(delta):
		_fail()
		set_process(false)
		set_physics_process(false)


func _step_thermal(delta: float) -> bool:
	var areas: Dictionary = _thermal_contacts.areas_by_station(session.billet, _room.transform.affine_inverse())
	if areas.is_empty():
		session.errors.append_array(_thermal_contacts.errors)
		return false
	var contacts: Array[Dictionary] = []
	for station: String in areas:
		var boundary: String = _room.quench_medium() if station == "bath" else station
		contacts.append({"areas": areas[station], "boundary": _boundaries[boundary]})
	if not session.step_thermal(contacts, delta):
		return false
	var wet_area := 0.0
	var cooling := 0.0
	for index in session.peak_cooling_rate_c_s.size():
		var area: float = areas.bath[index]
		wet_area += area
		cooling += area * maxf(0.0, -session.thermal.mean_temperature_rate_c_s[index])
	_room.set_quench_intensity(clampf(cooling / (wet_area * 340.0), 0.0, 1.0) if wet_area > 0.0 else 0.0)
	return true


func _run_bath_smoke(capture_path := "") -> void:
	var nodes: Array[Dictionary] = session.billet.nodes
	var grip := Transform3D(Basis.IDENTITY, nodes[0].position)
	var bath := ThermalContacts.BATH
	var submerged := bath.get_center()
	submerged.y = bath.end.y - 0.05
	grip.origin = _room.position + submerged
	var initial := Transform3D(Basis.IDENTITY, nodes[0].position)
	if not _grab.acquire(session.billet, initial, _settings.grab_reach_m, _support_height) \
			or not _grab.move(grip, _support_height) or not _step_thermal(session.config.step_s):
		_setup_failed("Tracked bath fixture could not cool a held billet.")
		return
	var held_temperature: float = session.summary().temperature_mean
	var held_height: float = nodes[0].position.y
	_release_billet()
	if not _step_released_billet(session.config.step_s) or session.billet.nodes[0].position.y >= held_height:
		_setup_failed("Released billet did not begin falling under gravity.")
		return
	for frame in 35:
		if not _step_released_billet(session.config.step_s) or not _step_thermal(session.config.step_s):
			_setup_failed("Tracked bath fixture could not settle: " + str(session.billet.errors) + str(session.errors))
			return
	var floor := _room.position.y + bath.position.y
	var lowest := INF
	for point: Dictionary in session.billet.nodes:
		lowest = minf(lowest, point.position.y)
	if absf(lowest - floor) > 0.001 or not held_temperature < session.temperature \
			or not session.summary().temperature_mean < held_temperature or session.peak_cooling_rate_c_s[0] <= 0.0:
		_setup_failed("Released billet failed to settle and cool at the bath floor.")
		return
	print("Tracked bath ready: ", _room.quench_medium(), " · ", lowest, " m")
	if not capture_path.is_empty():
		var camera := Camera3D.new()
		camera.position = _room.position + Vector3(0.60, 1.49, -0.51)
		add_child(camera)
		camera.look_at(_room.position + bath.get_center())
		camera.fov = 40.0
		camera.make_current()
		_status.hide()
		_refresh(false)
		for frame in 18:
			await RenderingServer.frame_post_draw
		var result := get_viewport().get_texture().get_image().save_png(capture_path)
		_room.queue_free()
		for frame in 4:
			await get_tree().process_frame
		get_tree().quit(result)
		return
	get_tree().quit()


func _unhandled_input(_event: InputEvent) -> void:
	pass
