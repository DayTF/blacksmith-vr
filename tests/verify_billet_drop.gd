extends SceneTree

const Preview = preload("res://scenes/tracked_hammer_preview.tscn")


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	for native in [false, true]:
		ProjectSettings.set_setting("blacksmith_preview/native_solver", native)
		for angle in [0.0, 0.45]:
			var preview := Preview.instantiate()
			root.add_child(preview)
			var billet: RefCounted = preview.session.billet
			var initial_mass: float = billet.total_mass()
			var anchor := Transform3D(Basis.IDENTITY, billet.nodes[0].position)
			var grip := Transform3D(Basis(Vector3.RIGHT, angle), anchor.origin + Vector3.UP * 0.35)
			if not preview._grab.acquire(billet, anchor, 0.05, preview._support_height) \
					or not preview._grab.move(grip, preview._support_height):
				_fail("Could not lift the billet above the anvil.")
				return
			var start: float = billet.nodes[0].position.y
			preview._release_billet()
			var frame_rate := 30 if is_zero_approx(angle) else 120
			for frame in frame_rate / 10:
				if not preview._step_released_billet(1.0 / frame_rate):
					_fail("Billet mechanics failed during free fall.")
					return
			var distance: float = start - billet.nodes[0].position.y
			var expected: float = -0.5 * billet.tuning.gravity_m_s2[1] * 0.1 * 0.1
			if absf(distance - expected) > 0.0001:
				_fail("Billet fall speed changed with render frame rate.")
				return
			for step in 55:
				if not preview._step_released_billet(preview.session.config.step_s):
					_fail("Billet mechanics failed after release: " + str(billet.errors))
					return
			var lowest := INF
			for point: Dictionary in billet.nodes:
				lowest = minf(lowest, point.position.y)
			if absf(lowest - preview._support_height(anchor.origin)) > 0.001:
				_fail("Released billet failed to reach the anvil.")
				return
			for link: Dictionary in billet.connections:
				if link.broken:
					_fail("Ordinary anvil placement severed a billet connection.")
					return
			if not is_equal_approx(initial_mass, billet.total_mass()):
				_fail("Anvil placement changed billet mass.")
				return
			preview.free()
	print("Flat and tilted anvil placements passed on both backends.")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
