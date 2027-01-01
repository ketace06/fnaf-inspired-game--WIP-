extends Spatial

onready var animationEnnard = $AnimationPlayer

export(String) var idle_anim_name = "SK_Ennardao|AS_SL_O_Ennard_Crawl_Idle"

export(NodePath) var left_vent_point_path = NodePath("../Navigation/EnnardTP/VentLeftPoint")
export(NodePath) var right_vent_point_path = NodePath("../Navigation/EnnardTP/VentRightPoint")
export(NodePath) var player_path = NodePath("../Player")

export(NodePath) var left_door_path = NodePath("../Doors/Door3")
export(NodePath) var right_door_path = NodePath("../Doors/Door2")

export(NodePath) var vent_left_audio_path = NodePath("../VentLeft")
export(NodePath) var vent_right_audio_path = NodePath("../VentRight")
export(NodePath) var vent_audio_path = NodePath("")

export var min_spawn_delay = 15.0
export var max_spawn_delay = 30.0
export var min_kill_time = 15.0
export var max_kill_time = 25.0
export var block_hold_time = 10.0
export var defense_decay_per_sec = 0.35
export var attack_decay_when_closed = 0.0

export var require_player_in_office = true
export var pause_vent_audio_outside = true
export var vent_check_radius = 2.0
export var reentry_grace_time = 0.45

export var debug_hotkeys_enabled = true
export var debug_test_kill_time = 6.0

enum State { HIDDEN, IN_LEFT_VENT, IN_RIGHT_VENT }
var state = State.HIDDEN

var _spawn_timer = 0.0
var _attack_timer = 0.0
var _attack_duration = 18.0
var _defense_timer = 0.0
var _player_in_office = false
var _reentry_grace_timer = 0.0

onready var _left_point = get_node_or_null(left_vent_point_path)
onready var _right_point = get_node_or_null(right_vent_point_path)
onready var _player = get_node_or_null(player_path)
onready var _left_door = get_node_or_null(left_door_path)
onready var _right_door = get_node_or_null(right_door_path)
onready var _vent_left_audio = get_node_or_null(vent_left_audio_path)
onready var _vent_right_audio = get_node_or_null(vent_right_audio_path)
onready var _vent_fallback_audio = get_node_or_null(vent_audio_path)

func _ready():
	randomize()
	add_to_group("office_aware")
	_resolve_references()
	_hide_ennard()
	_reset_spawn_timer()

func set_player_in_office(in_office):
	var was_in_office = _player_in_office
	_player_in_office = bool(in_office)
	if not require_player_in_office:
		return

	if not _player_in_office and was_in_office:
		if pause_vent_audio_outside:
			_stop_all_vent_audios()
		if animationEnnard:
			animationEnnard.playback_speed = 0.0
	elif _player_in_office and not was_in_office:
		if state != State.HIDDEN:
			_reentry_grace_timer = max(_reentry_grace_timer, reentry_grace_time)
			if animationEnnard:
				animationEnnard.playback_speed = 0.6
			if pause_vent_audio_outside:
				var audio = _get_active_vent_audio()
				if audio and not audio.playing:
					audio.play()

func _play_idle_from_start():
	if not animationEnnard or not animationEnnard.has_animation(idle_anim_name):
		return
	animationEnnard.stop(true)
	animationEnnard.play(idle_anim_name)
	animationEnnard.playback_speed = 0.6
	animationEnnard.seek(0.0, true)

func _resolve_references():
	var scene_root = get_tree().current_scene if get_tree() else null
	if not scene_root:
		return

	if not _player:
		_player = _find_node_by_name(scene_root, "Player")

	if not _left_point:
		_left_point = _find_node_by_name(scene_root, "VentLeftPoint")
	if not _right_point:
		_right_point = _find_node_by_name(scene_root, "VentRightPoint")

	if not _left_door:
		_left_door = _find_node_by_name(scene_root, "Door3")
	if not _right_door:
		_right_door = _find_node_by_name(scene_root, "Door2")

	if not _vent_left_audio:
		_vent_left_audio = _find_node_by_name(scene_root, "VentLeft")
	if not _vent_right_audio:
		_vent_right_audio = _find_node_by_name(scene_root, "VentRight")

func _find_node_by_name(root, target_name):
	if not root:
		return null
	if root.name == target_name:
		return root
	for child in root.get_children():
		var found = _find_node_by_name(child, target_name)
		if found:
			return found
	return null

func _unhandled_input(event):
	if not debug_hotkeys_enabled or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if event.scancode == KEY_1 or event.scancode == KEY_KP_1:
		debug_spawn_vent(State.IN_LEFT_VENT, debug_test_kill_time)
	elif event.scancode == KEY_2 or event.scancode == KEY_KP_2:
		debug_spawn_vent(State.IN_RIGHT_VENT, debug_test_kill_time)
	elif event.scancode == KEY_3 or event.scancode == KEY_KP_3:
		debug_hide()

func _process(delta):
	if require_player_in_office and not _player_in_office:
		return

	if _reentry_grace_timer > 0.0:
		_reentry_grace_timer = max(0.0, _reentry_grace_timer - delta)

	if state == State.HIDDEN:
		_spawn_timer -= delta
		if _spawn_timer <= 0.0:
			_spawn_in_random_vent()
		return

	var active_door = _left_door if state == State.IN_LEFT_VENT else _right_door
	var door_closed = (active_door != null and "is_open" in active_door and not active_door.is_open)

	if door_closed:
		_defense_timer += delta
		if attack_decay_when_closed > 0.0:
			_attack_timer = max(0.0, _attack_timer - attack_decay_when_closed * delta)
		if _defense_timer >= block_hold_time:
			_hide_ennard()
			_reset_spawn_timer()
	else:
		_defense_timer = max(0.0, _defense_timer - defense_decay_per_sec * delta)
		if _reentry_grace_timer <= 0.0:
			_attack_timer += delta
			if _attack_timer >= _attack_duration:
				_trigger_kill()

func _is_player_near(point):
	if not _player or not is_instance_valid(_player) or not point or not is_instance_valid(point):
		return false
	var p_pos = _player.global_transform.origin
	var v_pos = point.global_transform.origin
	return Vector2(p_pos.x - v_pos.x, p_pos.z - v_pos.z).length() <= vent_check_radius

func _get_active_vent_audio():
	if state == State.IN_LEFT_VENT:
		return _vent_left_audio if _vent_left_audio else _vent_fallback_audio
	if state == State.IN_RIGHT_VENT:
		return _vent_right_audio if _vent_right_audio else _vent_fallback_audio
	return null

func _stop_all_vent_audios():
	for audio in [_vent_left_audio, _vent_right_audio, _vent_fallback_audio]:
		if audio and is_instance_valid(audio) and audio.playing:
			audio.stop()

func _spawn_in_random_vent():
	_resolve_references()
	var left_blocked = _is_player_near(_left_point)
	var right_blocked = _is_player_near(_right_point)

	if left_blocked and right_blocked:
		_reset_spawn_timer()
		return

	var candidates = []
	if _left_point and not left_blocked:
		candidates.append(State.IN_LEFT_VENT)
	if _right_point and not right_blocked:
		candidates.append(State.IN_RIGHT_VENT)

	if candidates.empty():
		_reset_spawn_timer()
		return

	var chosen_state = candidates[randi() % candidates.size()]
	var point = _left_point if chosen_state == State.IN_LEFT_VENT else _right_point
	state = chosen_state
	global_transform = point.global_transform
	_activate_vent_state(rand_range(min_kill_time, max_kill_time))

func debug_spawn_vent(vent_state, custom_kill_time = -1.0):
	_resolve_references()
	var point = _left_point if vent_state == State.IN_LEFT_VENT else _right_point
	if not point:
		return
	state = vent_state
	global_transform = point.global_transform
	var duration = rand_range(min_kill_time, max_kill_time) if custom_kill_time < 0.0 else custom_kill_time
	_activate_vent_state(duration)

func _activate_vent_state(duration):
	visible = true
	_attack_timer = 0.0
	_attack_duration = max(duration, 0.1)
	_defense_timer = 0.0
	_reentry_grace_timer = 0.0
	_play_idle_from_start()

	_stop_all_vent_audios()
	var audio = _get_active_vent_audio()
	if audio and not audio.playing:
		audio.play()

func debug_hide():
	_hide_ennard()
	_reset_spawn_timer()

func _hide_ennard():
	state = State.HIDDEN
	visible = false
	_attack_timer = 0.0
	_defense_timer = 0.0
	_reentry_grace_timer = 0.0
	if animationEnnard:
		animationEnnard.stop(true)
	_stop_all_vent_audios()

func _reset_spawn_timer():
	_spawn_timer = rand_range(min_spawn_delay, max_spawn_delay)

func _trigger_kill():
	_hide_ennard()
	get_tree().reload_current_scene()
