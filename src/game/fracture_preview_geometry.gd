extends RefCounted
## Emit only the exterior quads of the reconstructed material volumes.


static func append(mesh: SurfaceTool, volume: RefCounted, colors: PackedColorArray,
		emissions: PackedFloat32Array) -> void:
	for face: Dictionary in volume.boundary:
		var ids: Array = face.nodes
		for triangle: Array in [[0, 1, 2], [0, 2, 3]]:
			var a: Vector3 = volume.vertices[ids[triangle[0]]].position
			var b: Vector3 = volume.vertices[ids[triangle[1]]].position
			var c: Vector3 = volume.vertices[ids[triangle[2]]].position
			var normal := (b - a).cross(c - a).normalized()
			for position: Vector3 in [a, c, b]:
				mesh.set_normal(normal)
				mesh.set_color(colors[face.owner])
				mesh.set_uv2(Vector2(emissions[face.owner], 0))
				mesh.add_vertex(position)
