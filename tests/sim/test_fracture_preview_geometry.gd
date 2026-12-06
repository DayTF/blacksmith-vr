extends RefCounted

const Volume = preload("res://src/sim/fractured_billet_volume.gd")
const FractureMesh = preload("res://src/game/fracture_preview_geometry.gd")
const Contacts = preload("res://src/game/forge_thermal_contacts.gd")
const Session = preload("res://src/game/preview_session.gd")
const Native = preload("res://src/sim/native_granular_billet.gd")

const SPACING := 0.01
const TRAVEL := 0.05


func run() -> PackedStringArray:
	var failures := PackedStringArray()
	for native in [false, true]:
		for corner in [false, true]:
			_check_split(native, corner, failures)
	return failures


func _check_split(native: bool, corner: bool, failures: PackedStringArray) -> void:
	var session := Session.new()
	if not session.initialize():
		failures.append_array(session.errors)
		return
	if native:
		session.billet_backend = Native
	session.config.dimensions = [3, 3, 3]
	session.config.origin_m = [0, 0, 0]
	session.config.spacing_m = SPACING
	if not session.reset(800.0):
		failures.append_array(session.errors)
		return
	var billet: RefCounted = session.billet
	var nodes: Array[Dictionary] = billet.nodes
	var moved := PackedByteArray()
	for i in nodes.size():
		moved.append(int(i == 26 if corner else i % 3 == 2))
	for link: Dictionary in billet.connections:
		link.broken = moved[link.a] != moved[link.b]
	var mass: float = billet.total_mass()
	var contacts := Contacts.new(JSON.parse_string(FileAccess.get_file_as_string("res://data/sim/surface.json")))
	var original_area := 24.0 * SPACING * SPACING
	# All patches sit in water. Opposed faces that still touch must stay buried.
	var submerged := Transform3D(Basis.IDENTITY, Vector3(1.3, 0.75, -1.4))
	var together := contacts.areas_by_station(billet, submerged)
	if together.is_empty() or not is_equal_approx(_sum(together.bath), original_area):
		failures.append("Closed crack exchanges heat through buried faces.")
	for i in nodes.size():
		if moved[i]:
			nodes[i].position.x += TRAVEL
	var volume := Volume.new()
	if not volume.update(billet):
		failures.append("Fractured grid has no occupied volume.")
		return
	var colors := PackedColorArray()
	colors.resize(nodes.size())
	var emissions := PackedFloat32Array()
	emissions.resize(nodes.size())
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	FractureMesh.append(mesh, volume, colors, emissions)
	var points: PackedVector3Array = mesh.commit_to_arrays()[Mesh.ARRAY_VERTEX]
	var edges := {}
	var volumes := [0.0, 0.0]
	for k in range(0, points.size(), 3):
		var side := int(points[k].x > TRAVEL)
		for j in 3:
			var a := points[k + j]
			var b := points[k + (j + 1) % 3]
			if int(b.x > TRAVEL) != side:
				failures.append("Triangle crosses the gap between fragments.")
				return
			var edge := [a, b] if a < b else [b, a]
			edges[edge] = edges.get(edge, 0) + 1
		volumes[side] -= points[k].dot(points[k + 1].cross(points[k + 2])) / 6.0
	for count: int in edges.values():
		if count != 2:
			failures.append("Fracture left an open or non-manifold mesh edge.")
			break
	var total_volume := pow(2 * SPACING, 3)
	var detached_volume := pow(SPACING / 2, 3) if corner else total_volume / 4.0
	if absf(volumes[1] - detached_volume) > 1e-10 or absf(volumes[0] + volumes[1] - total_volume) > 1e-10:
		failures.append("Closed geometry failed to preserve the two represented volumes.")
	var open := contacts.areas_by_station(billet, submerged)
	var cut_area := 3 * pow(SPACING / 2, 2) if corner else pow(2 * SPACING, 2)
	if open.is_empty() or not is_equal_approx(_sum(open.bath), original_area + 2 * cut_area):
		failures.append("Immersed fracture must cool through both newly exposed faces.")
	if not corner and (open.is_empty() or open.bath[13] <= 0):
		failures.append("Newly exposed center node received no water contact.")
	if billet.total_mass() != mass:
		failures.append("Surface reconstruction changed billet mass.")


func _sum(values: PackedFloat64Array) -> float:
	var total := 0.0
	for value in values:
		total += value
	return total
