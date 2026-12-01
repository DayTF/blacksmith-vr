extends Node3D
## Close-range controls on the forge wall.

signal activated(action: StringName)

const BUTTONS := [
	[&"reset", "Reset playground", Vector2(0, 0.14), Vector2(0.52, 0.09)],
	[&"cool", "-100 °C", Vector2(-0.15, -0.02), Vector2(0.22, 0.09)],
	[&"heat", "+100 °C", Vector2(0.15, -0.02), Vector2(0.22, 0.09)],
	[&"lower", "-5 cm", Vector2(-0.15, -0.18), Vector2(0.22, 0.09)],
	[&"raise", "+5 cm", Vector2(0.15, -0.18), Vector2(0.22, 0.09)],
]

var _armed := [false, false]
var _temperature := Label3D.new()
var _height := Label3D.new()


func _ready() -> void:
	_box(Vector3(0, 0, -0.025), Vector3(0.66, 0.63, 0.04), Color("18252b"))
	_label(Label3D.new(), "Playground", Vector2(0, 0.24), 42)
	_label(_temperature, "Billet temperature", Vector2(0, 0.052), 27)
	_label(_height, "Player height", Vector2(0, -0.108), 27)
	for button in BUTTONS:
		var center: Vector2 = button[2]
		var size: Vector2 = button[3]
		_box(Vector3(center.x, center.y, 0), Vector3(size.x, size.y, 0.025), Color("35636c"))
		_label(Label3D.new(), button[1], center, 30)
	_label(Label3D.new(), "Grip near a button to use it", Vector2(0, -0.26), 22)


func update_readout(temperature_c: float, height_m: float) -> void:
	_temperature.text = "Billet temperature  %.0f °C" % temperature_c
	_height.text = "Player height  %+.0f cm" % (height_m * 100.0)


func interact(hand: int, sample: Dictionary, press: float, release: float) -> bool:
	if sample.is_empty():
		_armed[hand] = false
		return false
	var pressure: float = sample.pressure
	if pressure <= release:
		_armed[hand] = true
		return false
	if pressure < press or not _armed[hand]:
		return false
	_armed[hand] = false
	var pose: Transform3D = sample.pose
	var point := to_local(pose.origin)
	if absf(point.z) > 0.11:
		return false
	for button in BUTTONS:
		var center: Vector2 = button[2]
		var size: Vector2 = button[3]
		if Rect2(center - size * 0.5, size).has_point(Vector2(point.x, point.y)):
			activated.emit(button[0])
			return true
	return false


func _label(label: Label3D, text: String, center: Vector2, font_size: int) -> void:
	label.text = text
	label.position = Vector3(center.x, center.y, 0.02)
	label.font_size = font_size
	label.pixel_size = 0.001
	add_child(label)


func _box(center: Vector3, size: Vector3, color: Color) -> void:
	var shape := BoxMesh.new()
	shape.size = size
	var finish := StandardMaterial3D.new()
	finish.albedo_color = color
	finish.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shape.material = finish
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.position = center
	add_child(part)
