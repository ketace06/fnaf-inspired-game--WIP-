extends KinematicBody

onready var head = $Head
onready var headX = $Head/HeadXRotation
onready var camera = $Head/HeadXRotation/Camera
onready var flashlight = $Head/HeadXRotation/Flashlight
onready var flashlightLight = $Head/HeadXRotation/Flashlight/Spotlight
onready var collider = $CollisionShape
onready var audioFlashlight = $Head/HeadXRotation/Flashlight/AudioStreamPlayer3D
onready var rayCastCrouch = $Head/RayCast
onready var raycast = $Head/HeadXRotation/Camera/RayCast
onready var interactLabel = $UI/Effects/labelInteract
onready var heartbeatAudio = get_node_or_null("Heartbeat")

# ---------- Intégration PowerManager / HUD ----------
export(NodePath) var power_manager_path : NodePath = NodePath("")
export(NodePath) var power_hud_path : NodePath = NodePath("UI/PowerHUD")
export(NodePath) var low_power_tint_path : NodePath = NodePath("UI/Effects/LowPowerTint")
export var low_power_threshold : float = 0.20

var _power_manager = null
var _power_hud = null
var _low_power_tint : ColorRect = null
var _power_ratio : float = 1.0
var _is_power_out : bool = false
var _low_power_blink_time : float = 0.0

export var camRotationAmount : float = 0.2

const DEFAULT_SPEED = 3.0
const RUN_SPEED = 5.0
const CROUCH_SPEED = 1.0
const GRAVITY = 5.0
const H_ACCEL = 6.0
const SENSITIVITY = 0.1

# ---------- Vue manette (stick droit) ----------
export var joy_yaw_sensitivity : float = 215.0   # gauche / droite (degrés / s)
export var joy_pitch_sensitivity : float = 95.0  # haut / bas (degrés / s)
export var joy_deadzone : float = 0.1
export var joy_invert_y : bool = false
export var joy_device_id : int = 0

# ---------- Vibration Heartbeat (synchro audio) ----------
export var heartbeat_vibration_enabled : bool = true
export var heartbeat_beat_interval : float = 0.85   # durée d'un cycle complet à pitch 1.0 (s)
export var heartbeat_dub_offset : float = 0.19      # décalage du 2e battement (s)
export var heartbeat_pulse_duration : float = 0.09  # durée de chaque impulsion (s)
export var heartbeat_lub_strong : float = 0.42
export var heartbeat_lub_weak : float = 0.18
export var heartbeat_dub_strong : float = 0.18
export var heartbeat_dub_weak : float = 0.12

var _hb_cycle_idx : int = -1
var _hb_dub_fired : bool = false
var _hb_accum : float = 0.0
var _hb_was_playing : bool = false
var _jumpscare_vib_timer : float = 0.0

# ---------- Sprint manette (toggle qui s'annule si on lâche l'avant) ----------
export var joy_sprint_toggle : bool = true
export var joy_forward_threshold : float = -0.35 # inputDir.y < 0 = vers l'avant
var _joy_sprint_toggled : bool = false

var defaultColliderHeight = 4.0
var crouchColliderHeight = 1.0
var defaultColliderPosition = Vector3(0, 1, 0)
var crouchColliderPosition = Vector3(0, 0.5, 0)

var speed = DEFAULT_SPEED
var hVelocity = Vector3.ZERO
var movement = Vector3.ZERO
var gravityVec = Vector3.ZERO

var camShaking = false
var shakeTime = 0.0
var shakeAmplitude = 0.25
var shakeSpeed = 20.0

var crouchInterp = 0.0
var isDead = false

# ---------- Zoom caméra ----------
export var zoomFov = 30.0
export var zoomSpeed = 10.0
var isZooming = false

# ---------- Immersion (réglables dans l'inspecteur) ----------
export var bobStrength = 1.0      # 0 = pas de balancement, 1.5 = plus marqué
export var tiltStrength = 1.0     # inclinaison : 0 = aucune, 1.5 = très marquée
export var stepLength = 1.6       # distance d'un pas : plus petit = pas plus rapides
export var runFovBoost = 9.0      # élargissement du champ de vision en courant
export var breathAmount = 0.015   # respiration à l'arrêt

var bobPhase = 0.0
var bobWeight = 0.0
var breathTime = 0.0
var camRoll = 0.0
var baseFov = 70.0
var baseCamPos = Vector3.ZERO
var baseFlashPos = Vector3.ZERO

func _ready():
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	baseFov = camera.fov
	baseCamPos = camera.translation
	baseFlashPos = flashlight.translation
	if interactLabel:
		interactLabel.visible = false
	_setup_power_links()

func _setup_power_links():
	_power_hud = get_node_or_null(power_hud_path)
	_low_power_tint = get_node_or_null(low_power_tint_path)
	if _low_power_tint:
		_low_power_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_low_power_tint.color = Color(0.7, 0.05, 0.05, 0.0)

	_power_manager = get_node_or_null(power_manager_path)
	if not _power_manager and get_tree().current_scene:
		_power_manager = _searchNodeByName(get_tree().current_scene, "PowerManager")

	if _power_manager:
		if not _power_manager.is_connected("power_changed", self, "_on_power_changed"):
			_power_manager.connect("power_changed", self, "_on_power_changed")
		if not _power_manager.is_connected("power_out", self, "_on_power_out"):
			_power_manager.connect("power_out", self, "_on_power_out")
		_on_power_changed(_power_manager.current_power, _power_manager.max_power)
		_is_power_out = _power_manager.is_out

	if _power_hud and _power_manager and _power_hud.has_method("bind_power_manager"):
		_power_hud.bind_power_manager(_power_manager)

func _searchNodeByName(node, target_name : String):
	if node.name == target_name:
		return node
	for child in node.get_children():
		var found = _searchNodeByName(child, target_name)
		if found:
			return found
	return null

func _on_power_changed(current_power, max_power):
	_power_ratio = clamp(current_power / max(max_power, 0.001), 0.0, 1.0)
	if current_power > 0.0:
		_is_power_out = false

func _on_power_out():
	_is_power_out = true
	_power_ratio = 0.0
	if flashlightLight:
		flashlightLight.visible = false
	if _low_power_tint:
		_low_power_tint.color = Color(0.0, 0.0, 0.0, 0.55)

func _get_joy_device():
	var connected = Input.get_connected_joypads()
	if connected.empty():
		return -1
	return joy_device_id if connected.has(joy_device_id) else connected[0]

func vibrate_controller(weak_mag : float, strong_mag : float, duration : float):
	var device = _get_joy_device()
	if device < 0:
		return
	Input.start_joy_vibration(device, clamp(weak_mag, 0.0, 1.0), clamp(strong_mag, 0.0, 1.0), duration)

func stop_controller_vibration():
	var device = _get_joy_device()
	if device >= 0:
		Input.stop_joy_vibration(device)

func _process(delta):
	_update_low_power_effects(delta)
	if _jumpscare_vib_timer > 0.0:
		_jumpscare_vib_timer = max(0.0, _jumpscare_vib_timer - delta)
		return
	_update_heartbeat_vibration(delta)

func _update_low_power_effects(delta):
	if not _low_power_tint or isDead:
		return
	if _is_power_out:
		_low_power_tint.color = Color(0.0, 0.0, 0.0, 0.55)
		return
	if _power_ratio <= low_power_threshold:
		_low_power_blink_time += delta * 5.0
		var alpha = 0.06 + 0.08 * (0.5 + 0.5 * sin(_low_power_blink_time))
		_low_power_tint.color = Color(0.85, 0.08, 0.08, alpha)
	else:
		_low_power_tint.color.a = lerp(_low_power_tint.color.a, 0.0, min(1.0, 6.0 * delta))

func _update_heartbeat_vibration(delta):
	if not heartbeat_vibration_enabled or isDead or heartbeatAudio == null:
		_hb_was_playing = false
		_hb_cycle_idx = -1
		return

	if not heartbeatAudio.playing:
		if _hb_was_playing:
			stop_controller_vibration()
		_hb_was_playing = false
		_hb_cycle_idx = -1
		_hb_dub_fired = false
		_hb_accum = 0.0
		return

	_hb_was_playing = true
	var pitch = max(heartbeatAudio.pitch_scale, 0.1)
	var period = max(heartbeat_beat_interval / pitch, 0.2)

	var pos = heartbeatAudio.get_playback_position()
	if pos > 0.001:
		_hb_accum = pos
	else:
		_hb_accum += delta * pitch

	var cycle_idx = int(floor(_hb_accum / period))
	var phase = fmod(_hb_accum, period)

	if cycle_idx != _hb_cycle_idx:
		_hb_cycle_idx = cycle_idx
		_hb_dub_fired = false
		vibrate_controller(heartbeat_lub_weak, heartbeat_lub_strong, heartbeat_pulse_duration)

	if not _hb_dub_fired and phase >= heartbeat_dub_offset / pitch:
		_hb_dub_fired = true
		vibrate_controller(heartbeat_dub_weak, heartbeat_dub_strong, heartbeat_pulse_duration * 0.85)

func _input(event):
	if isDead:
		return
	if event is InputEventMouseMotion:
		var sens = SENSITIVITY * (zoomFov / max(baseFov, 1.0) if isZooming else 1.0)
		headX.rotation_degrees.x = clamp(headX.rotation_degrees.x - sens * event.relative.y, -49, 49)
		rotation_degrees.y -= sens * event.relative.x

func _process_flashlight_input():
	if isDead:
		return
	if InputMap.has_action("flashlight") and Input.is_action_just_pressed("flashlight"):
		flashlightLight.visible = !flashlightLight.visible
		if audioFlashlight:
			audioFlashlight.play()

func _process_camera_action_input():
	if isDead:
		return
	if InputMap.has_action("action") and Input.is_action_just_pressed("action"):
		var map = _findMapNode()
		if map and map.has_method("on_camera_action_pressed"):
			map.on_camera_action_pressed()

func _process_joy_look(delta):
	var connected = Input.get_connected_joypads()
	if connected.empty():
		return
	var device = joy_device_id if connected.has(joy_device_id) else connected[0]

	var rx = Input.get_joy_axis(device, JOY_AXIS_2)
	var ry = Input.get_joy_axis(device, JOY_AXIS_3)

	if abs(rx) < joy_deadzone:
		rx = 0.0
	if abs(ry) < joy_deadzone:
		ry = 0.0
	if rx == 0.0 and ry == 0.0:
		return

	var zoom_factor = (zoomFov / max(baseFov, 1.0)) if isZooming else 1.0
	var yaw_delta = rx * joy_yaw_sensitivity * zoom_factor * delta
	var pitch_delta = ry * joy_pitch_sensitivity * zoom_factor * delta
	if joy_invert_y:
		pitch_delta = -pitch_delta

	rotation_degrees.y -= yaw_delta
	headX.rotation_degrees.x = clamp(headX.rotation_degrees.x - pitch_delta, -49, 49)

func _physics_process(delta):
	if isDead:
		isZooming = false
		_joy_sprint_toggled = false
		crouchInterp = lerp(crouchInterp, 0.0, min(1.0, 10.0 * delta))
	else:
		_process_flashlight_input()
		_process_camera_action_input()
		var action_zoom = InputMap.has_action("zoom") and Input.is_action_pressed("zoom")
		isZooming = action_zoom
		_process_joy_look(delta)
		var crouching = Input.is_action_pressed("crouch")
		var target = 1.0 if (crouching or (rayCastCrouch and rayCastCrouch.is_colliding())) else 0.0
		crouchInterp = lerp(crouchInterp, target, min(1.0, 10.0 * delta))

	var shape = collider.shape
	if shape is CapsuleShape:
		shape.height = lerp(defaultColliderHeight, crouchColliderHeight, crouchInterp)
		collider.shape = shape

	collider.translation = defaultColliderPosition.linear_interpolate(crouchColliderPosition, crouchInterp)
	head.position.y = lerp(1.0, 0.5, crouchInterp)

	var inputDir = Input.get_vector("left", "right", "forward", "backward")
	var moving_forward_joy = inputDir.y < joy_forward_threshold

	if joy_sprint_toggle and Input.is_action_just_pressed("run"):
		if moving_forward_joy:
			_joy_sprint_toggled = !_joy_sprint_toggled
		else:
			_joy_sprint_toggled = false

	if not moving_forward_joy or crouchInterp >= 0.1 or isDead:
		_joy_sprint_toggled = false

	var wants_run = Input.is_action_pressed("run") or (joy_sprint_toggle and _joy_sprint_toggled and moving_forward_joy)

	speed = lerp(DEFAULT_SPEED, CROUCH_SPEED, crouchInterp)
	if wants_run and crouchInterp < 0.1 and not isDead:
		speed = RUN_SPEED

	var direction = (transform.basis * Vector3(inputDir.x, 0, inputDir.y)).normalized()
	hVelocity = hVelocity.linear_interpolate(direction * speed, min(1.0, H_ACCEL * delta))

	movement.x = hVelocity.x
	movement.z = hVelocity.z

	if not is_on_floor():
		gravityVec += Vector3.DOWN * GRAVITY * delta
	else:
		gravityVec = -get_floor_normal() * GRAVITY

	movement.y = gravityVec.y
	var realVelocity = move_and_slide(movement, Vector3.UP)
	if not isDead:
		_updateImmersion(delta, realVelocity)

	if camShaking:
		shakeTime += delta
		var shakeX = shakeAmplitude * sin(shakeTime * shakeSpeed)
		var shakeY = shakeAmplitude * cos(shakeTime * shakeSpeed * 1.5)
		camera.rotation_degrees.x = clamp(headX.rotation_degrees.x + shakeX, -89, 89)
		camera.rotation_degrees.y = shakeY
	else:
		camera.rotation_degrees = Vector3(headX.rotation_degrees.x, 0, 0)
	camera.rotation_degrees.z = camRoll

	_processInteraction()

func _processInteraction():
	var canInteract = false
	var hit = raycast.get_collider() if (raycast and raycast.is_colliding()) else null

	if hit and not isDead:
		if hit.is_in_group("door") or hit.is_in_group("light"):
			canInteract = true

		if Input.is_action_just_pressed("interact"):
			if hit.is_in_group("door"):
				var doorRoot = hit.get_parent().get_parent()
				if doorRoot and doorRoot.has_method("toggle_door"):
					doorRoot.toggle_door()
					vibrate_controller(0.5, 0.0, 0.3)
			elif hit.is_in_group("door_front_light"):
				var lightRoot = hit.get_parent().get_parent()
				if lightRoot and lightRoot.has_method("trigger_flash"):
					lightRoot.trigger_flash()
			elif hit.is_in_group("easter_egg"):
				_triggerEasterEgg(hit)

	if interactLabel:
		interactLabel.visible = canInteract and not isDead

func _triggerEasterEgg(hit):
	var map = _findMapNode()
	if map and map.has_method("play_easter_egg_audio"):
		map.play_easter_egg_audio(hit)
		return

	var audio = hit.get_node_or_null("AudioStreamPlayer3D")
	if audio and audio.stream:
		audio.stop()
		audio.play(0.16)

func _findMapNode():
	var current = get_tree().current_scene
	if current and current.has_method("play_easter_egg_audio"):
		return current
	if current:
		var found = _searchMethodRecursive(current, "play_easter_egg_audio")
		if found:
			return found
	var node = self
	while node:
		if node.has_method("play_easter_egg_audio"):
			return node
		node = node.get_parent()
	return null

func _searchMethodRecursive(node, methodName):
	if node.has_method(methodName):
		return node
	for child in node.get_children():
		var res = _searchMethodRecursive(child, methodName)
		if res:
			return res
	return null

func _updateImmersion(delta, realVelocity):
	var flat = Vector3(realVelocity.x, 0, realVelocity.z)
	var hSpeed = flat.length()
	var moving = hSpeed > 0.2 and is_on_floor()

	bobWeight = lerp(bobWeight, 1.0 if moving else 0.0, min(1.0, 8.0 * delta))
	if moving:
		bobPhase = fmod(bobPhase + hSpeed / stepLength * PI * delta, TAU)
	breathTime += delta

	var intensity = clamp(hSpeed / RUN_SPEED, 0.0, 1.0)
	var upAmp = lerp(0.06, 0.2, intensity) * bobStrength
	var sideAmp = lerp(0.035, 0.1, intensity) * bobStrength

	var bob = Vector3.ZERO
	bob.y = (abs(sin(bobPhase)) - 0.6) * upAmp * bobWeight
	bob.x = cos(bobPhase) * sideAmp * bobWeight
	bob.y += sin(breathTime * 1.7) * breathAmount * (1.0 - bobWeight)
	camera.translation = baseCamPos + bob

	flashlight.translation = baseFlashPos + bob * 0.6

	var sideSpeed = transform.basis.xform_inv(flat).x
	var targetRoll = -sideSpeed / DEFAULT_SPEED * camRotationAmount * 25.0 * tiltStrength
	targetRoll += cos(bobPhase) * lerp(1.5, 3.5, intensity) * bobWeight * tiltStrength
	camRoll = lerp(camRoll, targetRoll, min(1.0, 8.0 * delta))

	var running = hSpeed > DEFAULT_SPEED + 0.5
	var targetFov = zoomFov if isZooming else (baseFov + (runFovBoost if running else 0.0))
	camera.fov = lerp(camera.fov, targetFov, min(1.0, zoomSpeed * delta))

	if isZooming:
		camera.translation = baseCamPos
		flashlight.translation = baseFlashPos
		camRoll = 0.0
		bobWeight = 0.0
		return

func reset_player_height():
	isDead = true
	isZooming = false
	_joy_sprint_toggled = false
	crouchInterp = 0.0
	var shape = collider.shape
	if shape is CapsuleShape:
		shape.height = defaultColliderHeight
		collider.shape = shape
	collider.translation = defaultColliderPosition
	head.position.y = 1.0
	camRoll = 0.0
	camera.translation = baseCamPos
	camera.fov = baseFov
	flashlight.translation = baseFlashPos

func _on_JumpscareArea_body_entered(body):
	if body.name == "Player":
		_jumpscare_vib_timer = 1.0
		vibrate_controller(0.9, 1.0, 1.0)
		reset_player_height()
		_physics_process(get_physics_process_delta_time())
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		camShaking = false
		if interactLabel:
			interactLabel.visible = false
		if _low_power_tint:
			_low_power_tint.color.a = 0.0
		if heartbeatAudio and heartbeatAudio.playing:
			heartbeatAudio.stop()
		flashlightLight.visible = true
		camera.rotation_degrees = Vector3.ZERO
		headX.rotation_degrees = Vector3.ZERO
		head.rotation_degrees = Vector3.ZERO
		for _i in range(5):
			camera.rotation_degrees = Vector3(rand_range(-5, 5), rand_range(-5, 5), rand_range(-5, 5))
			yield(get_tree().create_timer(0.05), "timeout")
		camera.rotation_degrees = Vector3.ZERO

func on_bonnie_raycast_entered():
	camShaking = true
	shakeTime = 0.0
	if heartbeatAudio and not heartbeatAudio.playing:
		heartbeatAudio.play()

func on_bonnie_raycast_exited():
	camShaking = false
	camera.rotation_degrees = Vector3(headX.rotation_degrees.x, 0, 0)
	if heartbeatAudio and heartbeatAudio.playing:
		heartbeatAudio.stop()
