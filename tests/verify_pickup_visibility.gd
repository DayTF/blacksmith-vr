extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var fixture := load("res://scenes/tracked_hammer_preview.tscn").instantiate() as Node3D
	root.add_child(fixture)
	var stock_index := -1
	for index in fixture._tools.tools.size():
		if fixture._tools.tools[index].kind == "hot_stock":
			stock_index = index
			break
	if stock_index < 0:
		_fail("The room did not register hearth stock.")
		return
	var stock: Dictionary = fixture._tools.tools[stock_index]
	var target: Vector3 = stock.pose.origin
	var far := target + Vector3.BACK
	for left in [false, true]:
		var grip: RefCounted = fixture._left_tools if left else fixture._tools
		_update(fixture, left, far, 0.0, stock_index)
		_update(fixture, left, far, 1.0, stock_index)
		if grip.held >= 0:
			_fail("A distant input acquired hearth stock.")
			return
		_update(fixture, left, target, 0.0, stock_index)
		_update(fixture, left, target, 1.0, stock_index)
		if grip.held != stock_index:
			_fail("Near grip could not acquire hearth stock.")
			return
		_update(fixture, left, target, 0.0, stock_index)
		if grip.held >= 0:
			_fail("Hearth stock did not release.")
			return
	print("Both hands can grip nearby hearth stock. Distance pickup is disabled.")
	quit()


func _update(fixture: Node3D, left: bool, point: Vector3, pressure: float, stock_index: int) -> void:
	var sample := {"pose": Transform3D(Basis.IDENTITY, point), "source": "controller",
		"pressure": pressure, "trigger": pressure, "remote_target": stock_index}
	fixture._update_tools(0.01, {} if left else sample, sample if left else {})


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
