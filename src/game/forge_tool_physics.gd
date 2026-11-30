extends RefCounted
## Jolt owns released tool motion. The tracked grip owns held motion.

const ForgeMotion := preload("res://src/game/forge_solid_motion.gd")
const FIXTURE_PREFIXES := [
	"Anvil", "Tank floor", "Tank long wall", "Tank end wall", "Tank bronze top rail",
	"Quench tank stand", "Left stock workbench", "Stock bench leg", "Tool rack backboard",
	"Wall peg", "Side wall", "Back wall", "Front wall",
]


static func build_room(stage: Node3D, room: Node3D, floor_height: float) -> void:
	var fixed := StaticBody3D.new()
	fixed.name = "Tool collision fixtures"
	stage.add_child(fixed)
	_add_box(fixed, AABB(Vector3(-2.1, floor_height - 0.10, -3.1), Vector3(4.2, 0.10, 6.4)))
	for bounds: AABB in ForgeMotion.SOLIDS:
		_add_box(fixed, room.transform * bounds)
	var stage_from_world := stage.global_transform.affine_inverse()
	for mesh: MeshInstance3D in room.get_node("Room").find_children("*", "MeshInstance3D", true, false):
		for prefix: String in FIXTURE_PREFIXES:
			if String(mesh.name).begins_with(prefix):
				_add_box(fixed, (stage_from_world * mesh.global_transform) * mesh.get_aabb())
				break


static func register_tool(stage: Node3D, tool: Dictionary, mass: float,
		friction: float, bounce: float) -> void:
	var body := RigidBody3D.new()
	body.name = "%s physics" % tool.name
	body.freeze = true
	body.mass = mass
	body.continuous_cd = true
	var contact := PhysicsMaterial.new()
	contact.friction = friction
	contact.bounce = bounce
	body.physics_material_override = contact
	stage.add_child(body, true)
	body.transform = tool.pose
	var model: Node3D = tool.mesh
	var shape_offset := Transform3D(Basis.IDENTITY, tool.offset)
	if model is MeshInstance3D:
		_add_box(body, shape_offset * model.get_aabb())
	for part in model.get_children():
		if part is MeshInstance3D:
			_add_box(body, (shape_offset * part.transform) * part.get_aabb())
	tool.body = body
	tool.was_held = false
	tool.release_linear = Vector3.ZERO
	tool.release_angular = Vector3.ZERO


static func read_pose(tool: Dictionary) -> void:
	if not tool.was_held:
		tool.pose = tool.body.transform


static func update(tool: Dictionary, previous: Transform3D, held: bool, delta: float) -> void:
	var body: RigidBody3D = tool.body
	if held:
		var desired: Transform3D = tool.pose
		if tool.was_held and delta > 0.0:
			tool.release_linear = (desired.origin - previous.origin) / delta
			var rotation := (desired.basis * previous.basis.transposed()).get_rotation_quaternion()
			if rotation.w < 0.0:
				rotation = -rotation
			var angle := rotation.get_angle()
			tool.release_angular = rotation.get_axis() * (angle / delta) if angle > 0.0001 else Vector3.ZERO
		else:
			body.freeze = true
			body.collision_layer = 0
			body.collision_mask = 0
			tool.release_linear = Vector3.ZERO
			tool.release_angular = Vector3.ZERO
		body.transform = desired
	elif tool.was_held:
		body.collision_layer = 1
		body.collision_mask = 1
		body.freeze = false
		body.sleeping = false
		body.linear_velocity = tool.release_linear
		body.angular_velocity = tool.release_angular
	tool.was_held = held


static func _add_box(body: CollisionObject3D, bounds: AABB) -> void:
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0 or bounds.size.z <= 0.0:
		return
	var shape := BoxShape3D.new()
	shape.size = bounds.size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position = bounds.get_center()
	body.add_child(collider)
