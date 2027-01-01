extends Spatial

export(NodePath) var endo_tp_path = NodePath("../Navigation/EndoTP")
export(NodePath) var front_door_path = NodePath("../Doors/DoorFront")
export(NodePath) var player_path = NodePath("../Player")

export var min_spawn_delay = 15.0
export var max_spawn_delay = 30.0
export var step_delay_min = 5.0
export var step_delay_max = 8.0

export var repel_spot_index = 3       # 0=1, 1=2, 2=3, 3=4 (zone flashlight porte), 4=5
export var repel_hold_time = 1.2
export var final_spot_kill_delay = 20.0
export var light_prop_name = "light_on"

export var require_player_in_office = true
export var hide_when_leaving_office = false

export var body_height = 1.8
export var body_radius = 0.4
export var view_margin = 0.05
export var check_wall_occlusion = true
export var keep_height = false
export var face_player = true

export var debug_hotkeys = true

var _spots = []
var _active = false
var _spot_index = -1
var _spawn_timer = 0.0
var _step_timer = 0.0
var _repel_timer = 0.0
var _final_kill_timer = 0.0
var _player_in_office = false
var _base_basis = Basis()
var _base_y = 0.0

onready var _endo_tp = get_node_or_null(endo_tp_path)
onready var _front_door = get_node_or_null(front_door_path)
onready var _player = get_node_or_null(player_path)

func _ready():
	randomize()
	add_to_group("office_aware")
	_base_basis = global_transform.basis
	_base_y = global_transform.origin.y
	_resolve_references()
	_collect_spots()
	_hide_endo()
	_reset_spawn_timer()

func set_player_in_office(in_office):
	_player_in_office = bool(in_office)
	var on_final_spot = _active and _spots.size() > 0 and _spot_index >= _spots.size() - 1
	if not on_final_spot and require_player_in_office and not _player_in_office and hide_when_leaving_office:
		_hide_endo()
		_reset_spawn_timer()

func _resolve_references():
	var root = get_tree().current_scene if get_tree() else null
	if root == null:
		return
	if _endo_tp == null:
		_endo_tp = _find_node_by_name(root, "EndoTP")
	if _player == null:
		_player = _find_node_by_name(root, "Player")
	if _front_door == null:
		for name in ["DoorFront", "FrontDoor", "Door1"]:
			_front_door = _find_node_by_name(root, name)
			if _front_door != null:
				break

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

func _collect_spots():
	_spots.clear()
	if _endo_tp == null:
		return
	for child in _endo_tp.get_children():
		if child is Spatial:
			_spots.append(child)

func _unhandled_input(event):
	if not debug_hotkeys or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if event.scancode == KEY_4 or event.scancode == KEY_KP_4:
		_spawn_at_index(0)
	elif event.scancode == KEY_5 or event.scancode == KEY_KP_5:
		_spawn_at_index(min(repel_spot_index, max(0, _spots.size() - 1)))
	elif event.scancode == KEY_6 or event.scancode == KEY_KP_6:
		_hide_endo()
		_reset_spawn_timer()

func _process(delta):
	if _spots.empty():
		_collect_spots()
		if _spots.empty():
			return

	# Position 5 atteinte : pas de freeze meme si le joueur sort de l'Office
	if _active and _spot_index >= _spots.size() - 1:
		_final_kill_timer -= delta
		if _final_kill_timer <= 0.0:
			_trigger_kill()
		return

	if require_player_in_office and not _player_in_office:
		return

	if not _active:
		_spawn_timer -= delta
		if _spawn_timer <= 0.0:
			_spawn_at_index(0)
		return

	if _spot_index == repel_spot_index and _is_front_light_on():
		_repel_timer += delta
		if _repel_timer >= repel_hold_time:
			_hide_endo()
			_reset_spawn_timer()
			return
	else:
		_repel_timer = max(0.0, _repel_timer - delta * 0.5)

	if _is_seen(global_transform.origin):
		return

	_step_timer -= delta
	if _step_timer <= 0.0:
		_spawn_at_index(_spot_index + 1)

func _spawn_at_index(index):
	if _spots.empty():
		return
	_spot_index = clamp(index, 0, _spots.size() - 1)
	var spot = _spots[_spot_index]
	var pos = spot.global_transform.origin
	if keep_height:
		pos.y = _base_y

	var yaw = spot.global_transform.basis.get_euler().y
	if face_player and _player != null:
		var to_player = _player.global_transform.origin - pos
		if Vector2(to_player.x, to_player.z).length() > 0.01:
			yaw = atan2(to_player.x, to_player.z)

	var basis = Basis(Vector3.UP, yaw) * _base_basis
	global_transform = Transform(basis, pos)
	visible = true
	_active = true
	_repel_timer = 0.0
	_step_timer = rand_range(step_delay_min, step_delay_max)
	if _spot_index >= _spots.size() - 1:
		_final_kill_timer = final_spot_kill_delay

func _hide_endo():
	_active = false
	_spot_index = -1
	_repel_timer = 0.0
	_final_kill_timer = 0.0
	visible = false

func _reset_spawn_timer():
	_spawn_timer = rand_range(min_spawn_delay, max_spawn_delay)

func _trigger_kill():
	_hide_endo()
	get_tree().reload_current_scene()

func _is_front_light_on():
	if _front_door == null or not is_instance_valid(_front_door):
		return false
	var val = _front_door.get(light_prop_name)
	return bool(val)

func _is_seen(pos):
	var cam = get_viewport().get_camera()
	if cam == null:
		return false
	var rect = get_viewport().get_visible_rect().grow(get_viewport().get_visible_rect().size.x * view_margin)
	var side = cam.global_transform.basis.x.normalized() * body_radius
	var space = get_world().direct_space_state if check_wall_occlusion else null
	var exclude = [_player] if _player is CollisionObject else []

	for h in [0.1, body_height * 0.5, body_height]:
		for offset in [-side, Vector3.ZERO, side]:
			var point = pos + Vector3.UP * h + offset
			if cam.is_position_behind(point):
				continue
			if not rect.has_point(cam.unproject_position(point)):
				continue
			if not check_wall_occlusion or space == null:
				return true
			var hit = space.intersect_ray(cam.global_transform.origin, point, exclude)
			if hit.empty() or hit.collider == self or is_a_parent_of(hit.collider):
				return true
	return false
