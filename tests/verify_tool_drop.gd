extends SceneTree

const Room := preload("res://scenes/tracked_hammer_preview.tscn")


class TrackingFixture extends XROrigin3D:
	func pickup_ray(_left: bool) -> Dictionary:
		return {}


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	var stage := Room.instantiate()
	root.add_child(stage)
	stage.set_physics_process(false)
	var tracking := TrackingFixture.new()
	stage.add_child(tracking)
	stage._tracking = tracking
	var hammer: Dictionary = stage._tools.tools[0]
	var body := hammer.body as RigidBody3D
	var start := Vector3(0.13, 0.45, 0.04)
	var initial_pose := Transform3D(Basis(Vector3.FORWARD, 0.38), start)
	var dt := 1.0 / 60.0
	var hand := {"source": "controller", "pose": initial_pose, "pressure": 0.0}
	# Pick up at the registered tool, move it to a tilted release pose, then let go.
	hand.pose = hammer.pose
	stage._update_tools(dt, hand, {})
	hand.pressure = 1.0
	stage._update_tools(dt, hand, {})
	if stage._tools.held != 0:
		_fail("Fixture could not pick up the default hammer.")
		return
	hand.pose = initial_pose
	stage._update_tools(dt, hand, {})
	stage._update_tools(dt, hand, {})
	hand.pressure = 0.0
	stage._update_tools(dt, hand, {})
	for step in 12:
		await physics_frame
	var fall := start.y - body.position.y
	if fall < 0.10 or fall > 0.25 or body.linear_velocity.y >= -1.0:
		_fail("Released tool did not accelerate under Earth gravity. Fall: %s" % fall)
		return
	var rebound := false
	var rotation := 0.0
	for step in 220:
		await physics_frame
		rebound = rebound or body.linear_velocity.y > 0.12
		rotation = maxf(rotation, body.basis.get_rotation_quaternion().angle_to(
			initial_pose.basis.get_rotation_quaternion()))
	if not rebound or rotation < 0.15 or not body.sleeping or body.position.y < -0.91:
		_fail("Expected bounce, tumble and sleep above the room floor. %s %s %s %s" %
			[rebound, rotation, body.sleeping, body.position])
		return
	print("Jolt drop verified gravity, rebound, rotation and settling.")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
