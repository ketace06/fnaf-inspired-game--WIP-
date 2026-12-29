extends CanvasLayer

onready var effects = $UI
onready var main_scene = get_tree().current_scene
onready var player = $"../Player"
onready var effects_node = $"../Player/UI/Effects/BackBufferCopy/LensDistortion"


func _ready():
	effects.visible = false
	effects_node.visible = true

func _unhandled_input(event):
	if event.is_action_pressed("pause"):
		get_tree().paused = !get_tree().paused
	
		if get_tree().paused:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			effects.visible = true
			effects_node.visible = false
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
			effects.visible = false
			effects_node.visible = true

func _on_ExitButton_pressed():    
	get_tree().quit()
