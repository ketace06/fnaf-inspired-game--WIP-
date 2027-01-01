extends Spatial

onready var animPlayer = $Fan/AnimationPlayer
onready var shadowBonnie = $Enemies/Shadow
onready var audioShadowBonnie = $Enemies/Shadow/Hum

onready var cam1Animation = $Cameras/Camera1/AnimationPlayer
onready var cam2Animation = $Cameras/Camera2/AnimationPlayer
onready var cam3Animation = $Cameras/Camera3/AnimationPlayer
onready var cam4Animation = $Cameras/Camera4/AnimationPlayer
onready var cam5Animation = $Cameras/Camera5/AnimationPlayer
onready var cam6Animation = $Cameras/Camera6/AnimationPlayer
onready var cam7Animation = $Cameras/Camera7/AnimationPlayer
onready var cam8Animation = $Cameras/Camera8/AnimationPlayer

export(NodePath) var clock_path := NodePath("Desk/Clock")
export(NodePath) var power_manager_path := NodePath("PowerManager")
export(String, FILE, "*.tscn") var win_scene_path := "res://Maps/win_scene_path.tscn"

onready var clock = get_node_or_null(clock_path)
onready var powerManager = get_node_or_null(power_manager_path)

var _night_ended := false
var _sweeping_cam_anims := []

func _ready():
	_sweeping_cam_anims = [cam1Animation, cam3Animation, cam5Animation, cam8Animation]
	call_deferred("_start_animations")
	call_deferred("_connect_clock")
	call_deferred("_connect_power_manager")

func _connect_clock():
	if not clock:
		clock = find_node("Clock", true, false)
	if clock and clock.has_signal("night_finished"):
		if not clock.is_connected("night_finished", self, "_on_night_finished"):
			clock.connect("night_finished", self, "_on_night_finished")

func _connect_power_manager():
	if not powerManager:
		powerManager = find_node("PowerManager", true, false)
	if powerManager and powerManager.has_signal("power_out"):
		if not powerManager.is_connected("power_out", self, "_on_power_out"):
			powerManager.connect("power_out", self, "_on_power_out")

func _start_animations():
	_play_loop(cam1Animation, "Sweep_180_Degrees")
	_play_loop(cam3Animation, "Sweep_90_Right")
	_play_loop(cam5Animation, "Sweep_90_Right")
	_play_loop(cam8Animation, "Sweep_90_Left")

	_play_loop(animPlayer, "Fan|Fan_Spin")
	cam2Animation.play("Sweep_90_Left")
	cam2Animation.stop()
	cam4Animation.play("Sweep_90_Left")
	cam4Animation.stop()
	cam6Animation.play("Sweep_90_Left")
	cam6Animation.stop()
	cam7Animation.play("Sweep_90_Left")
	cam7Animation.stop()

func _play_loop(player, anim_name):
	if not player or not player.has_animation(anim_name):
		push_warning("Animation introuvable : " + anim_name)
		return
	player.get_animation(anim_name).loop = true
	player.play(anim_name)

func _set_sweeping_cameras_paused(paused : bool):
	# Cam 2, 4, 6 et 7 sont volontairement exclues
	var speed = 0.0 if paused else 1.0
	for anim in _sweeping_cam_anims:
		if anim and is_instance_valid(anim):
			anim.playback_speed = speed

func _on_power_out():
	_set_sweeping_cameras_paused(true)
	if animPlayer and is_instance_valid(animPlayer):
		animPlayer.playback_speed = 0.0

func restore_power_effects():
	_set_sweeping_cameras_paused(false)
	if animPlayer and is_instance_valid(animPlayer):
		animPlayer.playback_speed = 1.0

func _process(_delta):
	if not shadowBonnie.visible and audioShadowBonnie.playing:
		audioShadowBonnie.stop()

func _on_night_finished():
	if _night_ended:
		return
	_night_ended = true

	if clock:
		clock.paused = true

	set_process(false)
	if audioShadowBonnie and audioShadowBonnie.playing:
		audioShadowBonnie.stop()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	if win_scene_path != "":
		var err := get_tree().change_scene(win_scene_path)
		if err != OK:
			push_error("Impossible de charger la scène de fin : " + win_scene_path)
	else:
		print("6 AM - Fin de nuit (assigne win_scene_path dans l'Inspecteur)")
