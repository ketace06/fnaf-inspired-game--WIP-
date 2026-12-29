extends Spatial

onready var doorButtonSound = $DoorButton

export var is_open = true
export var light_on = false
export var closed_y = 2
export var open_y = 10
export var speed = 10

func toggle_door():
	is_open = !is_open
	doorButtonSound.play()

func toggle_light():
	light_on = !light_on

func _process(delta):
	var target_y = open_y if is_open else closed_y
	$MeshInstance.translation.y = move_toward($MeshInstance.translation.y, target_y, speed * delta)
	# Si tu as une lampe dans Door1, décommente :
	# $SpotLight.visible = light_on
