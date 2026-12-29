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

export var camRotationAmount : float = 0.2

const DEFAULT_SPEED = 3.0
const RUN_SPEED = 5.0
const CROUCH_SPEED = 1.0
const GRAVITY = 5.0
const H_ACCEL = 6.0
const SENSITIVITY = 0.1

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

func _input(event):
	if isDead:
		return
	if event is InputEventMouseMotion:
		var sens = SENSITIVITY * (zoomFov / max(baseFov, 1.0) if isZooming else 1.0)
		headX.rotation_degrees.x = clamp(headX.rotation_degrees.x - sens * event.relative.y, -49, 49)
		rotation_degrees.y -= sens * event.relative.x
	elif event is InputEventKey and event.scancode == KEY_F and event.pressed:
		flashlightLight.visible = !flashlightLight.visible
		if audioFlashlight:
			audioFlashlight.play()

func _physics_process(delta):
	if isDead:
		isZooming = false
		crouchInterp = lerp(crouchInterp, 0.0, min(1.0, 10.0 * delta))
	else:
		isZooming = InputMap.has_action("zoom") and Input.is_action_pressed("zoom")
		var crouching = Input.is_action_pressed("crouch")
		var target = 1.0 if (crouching or (rayCastCrouch and rayCastCrouch.is_colliding())) else 0.0
		crouchInterp = lerp(crouchInterp, target, min(1.0, 10.0 * delta))

	var shape = collider.shape
	if shape is CapsuleShape:
		shape.height = lerp(defaultColliderHeight, crouchColliderHeight, crouchInterp)
		collider.shape = shape

	collider.translation = defaultColliderPosition.linear_interpolate(crouchColliderPosition, crouchInterp)
	head.position.y = lerp(1.0, 0.5, crouchInterp)

	speed = lerp(DEFAULT_SPEED, CROUCH_SPEED, crouchInterp)
	if Input.is_action_pressed("run") and crouchInterp < 0.1 and not isDead:
		speed = RUN_SPEED

	var inputDir = Input.get_vector("left", "right", "forward", "backward")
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
			elif hit.is_in_group("light"):
				var lightRoot = hit.get_parent().get_parent()
				if lightRoot and lightRoot.has_method("toggle_light"):
					lightRoot.toggle_light()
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
	
	if Input.is_mouse_button_pressed(BUTTON_RIGHT):
		camera.translation = baseCamPos
		flashlight.translation = baseFlashPos
		camRoll = 0.0
		bobWeight = 0.0
		return

func reset_player_height():
	isDead = true
	isZooming = false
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
		reset_player_height()
		_physics_process(get_physics_process_delta_time())
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		camShaking = false
		if interactLabel:
			interactLabel.visible = false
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
