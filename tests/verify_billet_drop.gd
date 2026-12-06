extends SceneTree

const Preview = preload("res://scenes/tracked_hammer_preview.tscn")


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	for native in [false, true]:
		ProjectSettings.set_setting("blacksmith_preview/native_solver", native)
		for angle in [0.0, 0.45, 1.26]:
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
			for tick in 8:
				await physics_frame
			preview._sync_placement()
			var distance: float = start - billet.nodes[0].position.y
			if distance < 0.04 or distance > 0.12:
				_fail("Unexpected free fall distance: %s" % distance)
				return
			for tick in 120:
				await physics_frame
			preview._sync_placement()
			var lowest := INF
			for point: Dictionary in billet.nodes:
				lowest = minf(lowest, point.position.y)
			if absf(lowest - preview._support_height(anchor.origin)) > 0.001:
				_fail("Released billet failed to reach the anvil: %s." % lowest)
				return
			if angle > 0.0 and preview._placement.basis.get_rotation_quaternion().get_angle() < 0.15:
				_fail("Tilted billet did not rotate on landing.")
				return
			for link: Dictionary in billet.connections:
				if link.broken:
					_fail("Ordinary anvil placement severed a billet connection.")
					return
			if not is_equal_approx(initial_mass, billet.total_mass()):
				_fail("Anvil placement changed billet mass.")
				return
			var top: Vector3 = billet.nodes[0].position
			for point: Dictionary in billet.nodes:
				if point.position.y > top.y:
					top = point.position
			preview._strike_billet(top + Vector3.UP * 0.01, 1.0 / 90.0)
			if not preview._strike_billet(top - Vector3.UP * 0.001, 1.0 / 90.0) \
					or preview._placement != null or not preview._step_released_billet():
				_fail("Settled billet failed to return to granular hammer mechanics.")
				return
			preview.free()
	print("Flat, tilted and steep Jolt billet placements passed on both backends.")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
