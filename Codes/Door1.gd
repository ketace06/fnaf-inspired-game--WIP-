extends Spatial

signal flash_triggered(cost)

onready var doorButtonSound = get_node_or_null("DoorButton")
onready var brokenDoorButton = get_node_or_null("BrokenButton")
onready var doorSlam = get_node_or_null("DoorSlam")
onready var mesh = get_node_or_null("MeshInstance")

export(NodePath) var flash_light_path = NodePath("FlashLight")
export var light_group_name = "door_front_light"

export var is_open = true
export var light_on = false
export var closed_y = 2.0
export var open_y = 10.0
export var speed = 16.0

export var flash_duration = 1.35
export var flash_cooldown = 0.6
export var flash_peak_energy = 12.0
export var flash_min_energy = 1.5
export var flash_power_cost = 2.0
export var power_group_name = "power_manager"
export var power_drain_method = "consume_power"

var blocked = false      # vrai tant que Shadow Bonnie est là
var power_out = false    # vrai après coupure générale d'énergie

var _flash_timer = 0.0
var _cooldown_timer = 0.0
var _base_light_energy = 1.0
var _spot_light = null

func _ready():
	add_to_group("shadow_jammable")
	add_to_group("door")
	if light_group_name != "":
		add_to_group(light_group_name)
	_resolve_light()

func _resolve_light():
	_spot_light = get_node_or_null(flash_light_path)
	if _spot_light == null:
		_spot_light = get_node_or_null("FlashLight")
	if _spot_light == null and get_tree() != null:
		_spot_light = _find_node_by_name(get_tree().current_scene, "FlashLight")
	if _spot_light != null and "light_energy" in _spot_light:
		_base_light_energy = _spot_light.light_energy
		_spot_light.light_energy = 0.0

func _find_node_by_name(root, target_name):
	if root == null:
		return null
	if root.name == target_name:
		return root
	for child in root.get_children():
		var found = _find_node_by_name(child, target_name)
		if found != null:
			return found
	return null

func set_shadow_jam(value):
	blocked = value

func force_power_out():
	if power_out:
		return
	power_out = true
	blocked = false
	var was_closed = not is_open
	is_open = true
	_stop_flash()
	if was_closed and doorSlam:
		doorSlam.play()

func restore_power():
	power_out = false

func toggle_door():
	if power_out or blocked:
		if brokenDoorButton:
			brokenDoorButton.play()
		return
	is_open = !is_open
	if doorButtonSound:
		doorButtonSound.play()
	if doorSlam:
		doorSlam.play()

# Appelé par ton système de clic / raycast (sans signal sur l'Area)
func trigger_flash():
	if power_out or blocked or _cooldown_timer > 0.0:
		if brokenDoorButton:
			brokenDoorButton.play()
		return

	_flash_timer = flash_duration
	_cooldown_timer = flash_duration + flash_cooldown
	light_on = true

	if doorButtonSound:
		doorButtonSound.play()

	_apply_power_cost(flash_power_cost)
	emit_signal("flash_triggered", flash_power_cost)

func _apply_power_cost(amount):
	if amount <= 0.0 or get_tree() == null:
		return
	for node in get_tree().get_nodes_in_group(power_group_name):
		if node != null and is_instance_valid(node) and node.has_method(power_drain_method):
			node.call(power_drain_method, amount)

func _stop_flash():
	_flash_timer = 0.0
	light_on = false
	if _spot_light != null and "light_energy" in _spot_light:
		_spot_light.light_energy = 0.0

func _process(delta):
	var target_y = open_y if is_open else closed_y
	if mesh:
		mesh.translation.y = move_toward(mesh.translation.y, target_y, speed * delta)

	if _cooldown_timer > 0.0:
		_cooldown_timer = max(0.0, _cooldown_timer - delta)

	if power_out:
		_stop_flash()
		return

	if _flash_timer > 0.0:
		_flash_timer = max(0.0, _flash_timer - delta)
		var progress = 1.0 - (_flash_timer / max(flash_duration, 0.001))
		var curve = pow(1.0 - progress, 2.2)
		var energy = lerp(flash_min_energy, flash_peak_energy, curve)
		light_on = true
		if _spot_light != null and "light_energy" in _spot_light:
			_spot_light.light_energy = energy
			_spot_light.visible = true
	else:
		light_on = false
		if _spot_light != null and "light_energy" in _spot_light:
			_spot_light.light_energy = move_toward(_spot_light.light_energy, 0.0, _base_light_energy * 12.0 * delta + 40.0 * delta)
			if _spot_light.light_energy <= 0.01:
				_spot_light.visible = false
