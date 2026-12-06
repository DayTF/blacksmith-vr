extends RigidBody3D
## Carry a whole connected billet through the room without imposing plastic strain.

var _offsets := PackedVector3Array()
var _orientations: Array[Basis] = []
var _directions := PackedVector3Array()


func configure(billet: RefCounted) -> void:
	var nodes: Array[Dictionary] = billet.nodes
	var center := Vector3.ZERO
	var remaining_mass := 0.0
	for point in nodes:
		remaining_mass += point.mass
		center += point.position * point.mass
	center /= remaining_mass
	position = center
	mass = remaining_mass
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	continuous_cd = true
	for point in nodes:
		_offsets.append(point.position - center)
		_orientations.append(point.orientation)
	for link: Dictionary in billet.connections:
		_directions.append(link.reference_direction)
	var hull := ConvexPolygonShape3D.new()
	hull.points = _offsets
	var collider := CollisionShape3D.new()
	collider.shape = hull
	add_child(collider)


func write_pose(billet: RefCounted) -> void:
	var nodes: Array[Dictionary] = billet.nodes
	for index in nodes.size():
		var radial := basis * _offsets[index]
		nodes[index].position = position + radial
		nodes[index].orientation = basis * _orientations[index]
		nodes[index].velocity = linear_velocity + angular_velocity.cross(radial)
	var links: Array[Dictionary] = billet.connections
	for index in links.size():
		links[index].reference_direction = basis * _directions[index]
