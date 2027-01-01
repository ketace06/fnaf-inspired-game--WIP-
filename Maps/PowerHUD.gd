extends Control

export(NodePath) var power_manager_path = NodePath("")
export(NodePath) var percent_label_path = NodePath("PowerPercent")
export(NodePath) var usage_container_path = NodePath("UsageBars")
export(NodePath) var detail_label_path = NodePath("DetailLabel")

onready var _pct_label : Label = get_node_or_null(percent_label_path)
onready var _usage_box : HBoxContainer = get_node_or_null(usage_container_path)
onready var _detail_label : Label = get_node_or_null(detail_label_path)

var _pm = null
var _bars := []

func _ready():
	if _usage_box:
		for child in _usage_box.get_children():
			if child is ColorRect:
				_bars.append(child)

	var initial_pm = get_node_or_null(power_manager_path)
	if initial_pm:
		bind_power_manager(initial_pm)

func bind_power_manager(pm):
	if pm == null or not is_instance_valid(pm):
		return
	if _pm and is_instance_valid(_pm):
		if _pm.is_connected("power_changed", self, "_on_power_changed"):
			_pm.disconnect("power_changed", self, "_on_power_changed")
		if _pm.is_connected("usage_changed", self, "_on_usage_changed"):
			_pm.disconnect("usage_changed", self, "_on_usage_changed")
		if _pm.is_connected("power_out", self, "_on_power_out"):
			_pm.disconnect("power_out", self, "_on_power_out")

	_pm = pm
	_pm.connect("power_changed", self, "_on_power_changed")
	_pm.connect("usage_changed", self, "_on_usage_changed")
	_pm.connect("power_out", self, "_on_power_out")

	_on_power_changed(_pm.current_power, _pm.max_power)
	if _pm.is_out:
		_on_power_out()
	else:
		_on_usage_changed(_pm.get_usage_bars(), _pm.base_drain_per_sec, 0, 0, false, false)

func _on_power_changed(current_power, max_power):
	var ratio = clamp(current_power / max(max_power, 0.001), 0.0, 1.0)
	var pct = int(ceil(ratio * 100.0)) if current_power > 0.0 else 0
	if _pct_label:
		_pct_label.text = "Power left: %d%%" % pct
		_pct_label.modulate = _color_for_ratio(ratio)

func _on_usage_changed(bars, usage_per_sec, closed_doors, lights_on, terminal_active, jammed):
	for i in range(_bars.size()):
		var rect : ColorRect = _bars[i]
		var active = i < bars
		rect.visible = true
		if not active:
			rect.color = Color(0.2, 0.2, 0.2, 0.35)
		elif bars <= 2:
			rect.color = Color(0.25, 0.9, 0.45, 1.0) # Vert
		elif bars == 3:
			rect.color = Color(0.95, 0.72, 0.15, 1.0) # Ambre
		else:
			rect.color = Color(0.95, 0.22, 0.22, 1.0) # Rouge

	if _detail_label:
		var flags = []
		if closed_doors > 0:
			flags.append("P:%d" % closed_doors)
		if lights_on > 0:
			flags.append("L:%d" % lights_on)
		if terminal_active:
			flags.append("CAM")
		if jammed:
			flags.append("JAM")
		_detail_label.text = "Usage: " + (" + ".join(flags) if flags.size() > 0 else "BASE")

func _on_power_out():
	for i in range(_bars.size()):
		_bars[i].color = Color(0.2, 0.2, 0.2, 0.35)
	if _pct_label:
		_pct_label.text = "Power left: 0%"
		_pct_label.modulate = Color(0.95, 0.15, 0.15, 1.0)
	if _detail_label:
		_detail_label.text = "NO POWER"

func _color_for_ratio(ratio : float) -> Color:
	if ratio > 0.5:
		return Color(0.85, 0.98, 0.88, 1.0)
	if ratio > 0.2:
		return Color(1.0, 0.75, 0.2, 1.0)
	return Color(1.0, 0.22, 0.22, 1.0)
