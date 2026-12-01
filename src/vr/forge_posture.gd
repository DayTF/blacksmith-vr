extends RefCounted

const Teleport = preload("res://src/vr/forge_teleport.gd")

enum Stance { STANDING, CROUCHING, LYING }

var stance := Stance.STANDING
var _armed := false


func update(stick: Vector2) -> void:
	if not stick.is_finite():
		_armed = false
	elif stick.length() <= Teleport.STICK_RELEASE:
		_armed = true
	elif _armed and absf(stick.y) >= Teleport.STICK_PRESS and absf(stick.y) > absf(stick.x):
		_armed = false
		stance = clampi(stance - int(signf(stick.y)), Stance.STANDING, Stance.LYING)
