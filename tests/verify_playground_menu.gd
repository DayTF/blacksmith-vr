extends SceneTree

const Preview = preload("res://scenes/tracked_hammer_preview.tscn")


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	change_scene_to_packed(Preview)
	await scene_changed
	var stage := current_scene
	var menu: Node3D = stage._playground_menu
	var starting_temperature: float = stage._billet_mean_temperature()
	var tracking := XROrigin3D.new()
	stage.add_child(tracking)
	stage._tracking = tracking
	stage.set_physics_process(false)
	var cool := menu.to_global(Vector3(-0.15, -0.02, 0.045))
	_press(menu, 0, cool)
	if not is_equal_approx(stage._billet_mean_temperature(), starting_temperature - 100.0):
		_fail("The wall menu did not cool the billet.")
		return
	if menu.interact(0, _sample(cool, 1.0), 0.6, 0.4):
		_fail("A held grip repeated a wall action.")
		return
	var raise := menu.to_global(Vector3(0.15, -0.18, 0.045))
	_press(menu, 1, raise)
	if not is_equal_approx(tracking.position.y, 0.05):
		_fail("The wall menu did not raise the tracked origin.")
		return
	_press(menu, 0, menu.to_global(Vector3(0.0, 0.14, 0.045)))
	await scene_changed
	if not is_equal_approx(current_scene._billet_mean_temperature(), starting_temperature) \
			or not is_zero_approx(current_scene._height_adjustment_m):
		_fail("Reset did not restore the starting billet and height.")
		return
	print("Wall menu verified temperature, height adjustment, and scene reset.")
	quit()


func _press(menu: Node3D, hand: int, point: Vector3) -> void:
	menu.interact(hand, _sample(point, 0.0), 0.6, 0.4)
	menu.interact(hand, _sample(point, 1.0), 0.6, 0.4)


func _sample(point: Vector3, pressure: float) -> Dictionary:
	return {"pose": Transform3D(Basis.IDENTITY, point), "pressure": pressure}


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
