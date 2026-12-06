extends RefCounted
## Reconstruct the nodal dual volumes of a fractured regular grid. Boundary
## nodes own half widths on the exterior axes, just as in grid mass allocation.

const FACES := [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4],
	[2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
const AXES := [Vector3i.RIGHT, Vector3i.UP, Vector3i.BACK]

var vertices: Array[Dictionary] = []
var cells: Array[Dictionary] = []
var boundary: Array = []
var _samples: Array[Dictionary] = []
var _billet_id := 0
var _cuts := PackedInt32Array()
var _cell_count := 0


func update(billet: RefCounted) -> bool:
	var links: Array[Dictionary] = billet.connections
	var has_break := false
	for link in links:
		if link.broken:
			has_break = true
			break
	if not has_break:
		return false
	var source: Array[Dictionary] = billet.cells
	var severed_edges := {}
	for cell in source:
		for edge: int in cell.edges:
			if links[edge].broken:
				severed_edges[edge] = true
	if severed_edges.is_empty():
		return false
	var cuts := PackedInt32Array(severed_edges.keys())
	if billet.get_instance_id() != _billet_id or cuts != _cuts or source.size() != _cell_count:
		_build(billet.nodes.size(), source, links)
		_billet_id = billet.get_instance_id()
		_cuts = cuts
		_cell_count = source.size()
	var nodes: Array[Dictionary] = billet.nodes
	for i in _samples.size():
		var sample := _samples[i]
		var offset := Vector3.ZERO
		for axis in 3:
			var edge: int = sample.length_edges[axis]
			if edge >= 0:
				offset[axis] = sample.offset[axis] * links[edge].rest_length
		var point := Vector3.ZERO
		for id: int in sample.members:
			point += Vector3(nodes[id].position)
			if offset != Vector3.ZERO:
				point += nodes[id].orientation * (nodes[id].reference_orientation.inverse() * offset)
		vertices[i].position = point / sample.members.size()
	return not cells.is_empty()


func _build(node_count: int, source: Array[Dictionary], links: Array[Dictionary]) -> void:
	vertices.clear()
	cells.clear()
	_samples.clear()
	var neighbors: Array[Dictionary] = []
	for i in node_count:
		neighbors.append({})
	# Establish local integer offsets from cell corner order. This works after
	# arbitrary motion and for multiple independently stacked grid blocks.
	for cell in source:
		var ids: PackedInt32Array = cell.nodes
		for i in 8:
			for j in 8:
				neighbors[ids[i]][_corner(j) - _corner(i)] = ids[j]
	var edges := {}
	for i in links.size():
		edges[_pair(links[i].a, links[i].b)] = i
	var sample_ids := {}
	var exterior := {}
	for owner in node_count:
		if neighbors[owner].is_empty():
			continue
		var corners := PackedInt32Array()
		for i in 8:
			var octant := _corner(i) * 2 - Vector3i.ONE
			var stencil := {}
			for j in 8:
				var offset := _corner(j) * octant
				if neighbors[owner].has(offset):
					stencil[offset] = neighbors[owner][offset]
			corners.append(_vertex(stencil, edges, links, sample_ids))
		cells.append({"nodes": corners, "matter_node": owner})
		for face: Array in FACES:
			var ids := [corners[face[0]], corners[face[1]], corners[face[2]], corners[face[3]]]
			var key := ids.duplicate()
			key.sort()
			if exterior.has(key):
				exterior.erase(key)
			else:
				exterior[key] = {"nodes": ids, "owner": owner}
	boundary = exterior.values()


func _vertex(stencil: Dictionary, edges: Dictionary, links: Array[Dictionary], sample_ids: Dictionary) -> int:
	# Nodes share this vertex only through intact axial bonds within its
	# incident edge, face or cell. A remote path around a crack cannot bridge it.
	var pending: Array[Vector3i] = [Vector3i.ZERO]
	var visited := {Vector3i.ZERO: true}
	var members := []
	var member_center := Vector3.ZERO
	while not pending.is_empty():
		var p := pending.pop_back() as Vector3i
		members.append(stencil[p])
		member_center += Vector3(p)
		for axis: Vector3i in AXES:
			for sign_i: int in [-1, 1]:
				var q := p + axis * sign_i
				if not stencil.has(q) or visited.has(q):
					continue
				if not links[edges[_pair(stencil[p], stencil[q])]].broken:
					visited[q] = true
					pending.append(q)
	members.sort()
	var all_nodes := stencil.values()
	all_nodes.sort()
	var key := [all_nodes, members]
	if sample_ids.has(key):
		return sample_ids[key]
	var center := Vector3.ZERO
	var lengths := Vector3i(-1, -1, -1)
	for p: Vector3i in stencil:
		center += Vector3(p)
		for axis in 3:
			var q: Vector3i = p + AXES[axis]
			if stencil.has(q):
				var edge: int = edges[_pair(stencil[p], stencil[q])]
				if lengths[axis] < 0 or edge < lengths[axis]:
					lengths[axis] = edge
	# Complete the missing half width on the material's own side of the
	# crack, using plastic rest lengths and the transported local frame.
	var offset := center / stencil.size() - member_center / members.size()
	var id := vertices.size()
	sample_ids[key] = id
	_samples.append({"members": members, "offset": offset, "length_edges": lengths})
	vertices.append({"position": Vector3.ZERO})
	return id


static func _corner(index: int) -> Vector3i:
	return Vector3i(index & 1, (index >> 1) & 1, (index >> 2) & 1)


static func _pair(a: int, b: int) -> Vector2i:
	return Vector2i(mini(a, b), maxi(a, b))
