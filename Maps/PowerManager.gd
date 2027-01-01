extends Node

signal power_changed(current_power, max_power)
signal usage_changed(bars, usage_per_sec, closed_doors, lights_on, terminal_active, jammed)
signal power_out()

export var max_power = 100.0
export var starting_power = 100.0

# Consommation de base (unités par seconde)
export var base_drain_per_sec = 0.15
export var closed_door_drain = 0.25
export var light_drain = 0.08
export var terminal_active_drain = 0.05
export var shadow_jam_drain_bonus = 0.06

export(Array, NodePath) var door_paths = []
export(NodePath) var terminal_path = NodePath("../Terminal")

# Logs de debug
export var debug_logs = true
export var log_interval = 1.0

var current_power = 100.0
var is_out = false
var _doors = []
var _terminal = null
var _log_timer = 0.0
var _last_logged_percent = -1
var _last_logged_bars = -1
var _last_emitted_bars = -1

func _ready():
	current_power = clamp(starting_power, 0.0, max_power)
	_terminal = get_node_or_null(terminal_path)
	_reload_doors()
	_log("INIT power=%.1f/%.1f doors=%d terminal=%s" % [
		current_power,
		max_power,
		_doors.size(),
		_terminal.name if _terminal else "NONE"
	])
	emit_signal("power_changed", current_power, max_power)
	emit_signal("usage_changed", get_usage_bars(), base_drain_per_sec, 0, 0, false, false)

func _reload_doors():
	_doors.clear()
	for p in door_paths:
		var d = get_node_or_null(p)
		if d and not (d in _doors):
			_doors.append(d)
		elif p != NodePath(""):
			_log("WARN door_path invalide : %s" % str(p))
	if _doors.empty():
		for node in get_tree().get_nodes_in_group("door"):
			if not (node in _doors):
				_doors.append(node)

func _process(delta):
	if is_out:
		return

	var usage = base_drain_per_sec
	var closed_count = 0
	var lights_on_count = 0

	for d in _doors:
		if not is_instance_valid(d):
			continue
		if "is_open" in d and not d.is_open:
			usage += closed_door_drain
			closed_count += 1
		if "light_on" in d and d.light_on:
			usage += light_drain
			lights_on_count += 1

	var term_active = false
	var term_jammed = false
	if _terminal and is_instance_valid(_terminal):
		if "active" in _terminal and _terminal.active:
			usage += terminal_active_drain
			term_active = true
		if "_jammed" in _terminal and _terminal._jammed:
			usage += shadow_jam_drain_bonus
			term_jammed = true

	current_power = max(0.0, current_power - usage * delta)
	emit_signal("power_changed", current_power, max_power)

	var bars = get_usage_bars()
	if bars != _last_emitted_bars:
		_last_emitted_bars = bars
		emit_signal("usage_changed", bars, usage, closed_count, lights_on_count, term_active, term_jammed)

	_handle_logs(delta, usage, closed_count, lights_on_count, term_active, term_jammed)

	if current_power <= 0.0:
		_trigger_power_out()

func _handle_logs(delta, usage, closed_count, lights_on_count, term_active, term_jammed):
	if not debug_logs:
		return
	_log_timer += delta
	var pct = int(floor((current_power / max(max_power, 0.001)) * 100.0))
	var bars = get_usage_bars()
	var state_changed = (bars != _last_logged_bars) or (abs(pct - _last_logged_percent) >= 5)

	if state_changed or _log_timer >= log_interval:
		_log_timer = 0.0
		_last_logged_percent = pct
		_last_logged_bars = bars
		_log("power=%.2f (%d%%) usage=%.3f/s bars=%d | doors_closed=%d lights=%d term=%s jam=%s" % [
			current_power,
			pct,
			usage,
			bars,
			closed_count,
			lights_on_count,
			"ON" if term_active else "OFF",
			"YES" if term_jammed else "NO"
		])

func _trigger_power_out():
	is_out = true
	_log("POWER OUT! Coupure des portes et du terminal.")
	for d in _doors:
		if is_instance_valid(d) and d.has_method("force_power_out"):
			d.force_power_out()
	if _terminal and is_instance_valid(_terminal):
		if _terminal.has_method("force_power_out"):
			_terminal.force_power_out()
		elif _terminal.has_method("set_active"):
			_terminal.set_active(false)
	emit_signal("usage_changed", 0, 0.0, 0, 0, false, false)
	emit_signal("power_out")
	get_parent().get_node("PowerDownSound").play()

func restore_power(new_power = -1.0):
	is_out = false
	current_power = max_power if new_power < 0.0 else clamp(new_power, 0.0, max_power)
	_last_emitted_bars = -1
	for d in _doors:
		if is_instance_valid(d) and d.has_method("restore_power"):
			d.restore_power()
	if _terminal and is_instance_valid(_terminal) and _terminal.has_method("restore_power"):
		_terminal.restore_power()
	var map = get_parent()
	if map and map.has_method("restore_power_effects"):
		map.restore_power_effects()
	emit_signal("power_changed", current_power, max_power)
	emit_signal("usage_changed", get_usage_bars(), base_drain_per_sec, 0, 0, false, false)

func get_usage_bars() -> int:
	if is_out:
		return 0
	var bars = 1
	for d in _doors:
		if is_instance_valid(d):
			if "is_open" in d and not d.is_open:
				bars += 1
			if "light_on" in d and d.light_on:
				bars += 1
	if _terminal and is_instance_valid(_terminal) and "active" in _terminal and _terminal.active:
		bars += 1
	return int(clamp(bars, 1, 5))

func _log(msg : String):
	if debug_logs:
		print("[POWER] " + msg)
