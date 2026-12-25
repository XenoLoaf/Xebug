extends Node

signal changed


func _ready() -> void:
	changed.connect(_on_changed)


func _on_changed() -> void:
	pass
