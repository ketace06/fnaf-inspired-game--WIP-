extends Spatial

export(NodePath) var hour_hand_path := NodePath("Sketchfab_model/01214282ddd943/RootNode/02_2/le_2")
export(NodePath) var minute_hand_path := NodePath("Sketchfab_model/01214282ddd943/RootNode/02_2/la_2")
export(NodePath) var hour_label_path := NodePath("")

export var hour_duration := 50.0      # 50s x 6 = 5 min pile
export var start_hour := 0.0          # 0.0 = 12 AM / 00:00 (ou 1.0 pour 1 AM)
export var end_hour := 6.0            # 6.0 = 6 AM
export var clock_axis := Vector3(0, 0, -1) # Axe normal du cadran (à ajuster selon le mesh)
export var clockwise := true
export var paused := false

onready var _hour_hand : Spatial = get_node_or_null(hour_hand_path)
onready var _minute_hand : Spatial = get_node_or_null(minute_hand_path)
onready var _label : Label = get_node_or_null(hour_label_path)

var game_hour := 0.0
var _base_hour_basis : Basis
var _base_minute_basis : Basis

signal hour_changed(new_hour)
signal night_finished()

func _ready():
	if not _hour_hand:
		_hour_hand = find_node("le_2", true, false) as Spatial
	if not _minute_hand:
		_minute_hand = find_node("la_2", true, false) as Spatial

	if _hour_hand:
		_base_hour_basis = _hour_hand.transform.basis.orthonormalized()
	else:
		push_warning("Clock : aiguille heures (le_2) introuvable")

	if _minute_hand:
		_base_minute_basis = _minute_hand.transform.basis.orthonormalized()
	else:
		push_warning("Clock : aiguille minutes (la_2) introuvable")

	set_time(start_hour)

func _process(delta):
	if paused:
		return
	var prev_int := int(floor(game_hour))
	game_hour += delta / max(hour_duration, 0.001)
	_apply_hands()
	_update_ui()

	var curr_int := int(floor(game_hour))
	if curr_int != prev_int:
		emit_signal("hour_changed", curr_int)

	if game_hour >= end_hour:
		game_hour = end_hour
		paused = true
		_apply_hands()
		_update_ui()
		emit_signal("night_finished")

# --- Interaction directe avec l'heure ---
func set_time(hour_value : float):
	game_hour = hour_value
	_apply_hands()
	_update_ui()

func add_minutes(minutes : float):
	set_time(game_hour + minutes / 60.0)

func skip_to_hour(target_hour : int):
	set_time(float(target_hour))
	emit_signal("hour_changed", target_hour)

func _apply_hands():
	var dir := -1.0 if clockwise else 1.0
	var hour_deg := fmod(game_hour, 12.0) * 30.0 * dir
	var minute_deg := fmod(game_hour, 1.0) * 360.0 * dir

	if _hour_hand:
		var b := _base_hour_basis.rotated(clock_axis.normalized(), deg2rad(hour_deg))
		_hour_hand.transform.basis = b.orthonormalized()

	if _minute_hand:
		var b := _base_minute_basis.rotated(clock_axis.normalized(), deg2rad(minute_deg))
		_minute_hand.transform.basis = b.orthonormalized()

func _update_ui():
	if not _label:
		return
	var h_int := int(floor(game_hour)) % 12
	var display_h := 12 if h_int == 0 else h_int
	var m_int := int(floor(fmod(game_hour, 1.0) * 60.0)) % 60
	_label.text = "%02d:%02d" % [display_h, m_int]
