extends Area

export(NodePath) var player_path = NodePath("../Player")

var player_in_office = false

onready var _player = get_node_or_null(player_path)

func _ready():
	connect("body_entered", self, "_on_body_entered")
	connect("body_exited", self, "_on_body_exited")
	call_deferred("_sync_initial_state")

func _sync_initial_state():
	if _player == null:
		_player = _find_player(get_tree().current_scene)
	if _player != null:
		player_in_office = overlaps_body(_player)
		_notify_animatronics()

func _on_body_entered(body):
	if _is_player(body):
		player_in_office = true
		_notify_animatronics()

func _on_body_exited(body):
	if _is_player(body):
		player_in_office = false
		_notify_animatronics()

func _is_player(node):
	if node == null:
		return false
	if node is KinematicBody:
		if _player != null and (node == _player or _player.is_a_parent_of(node)):
			return true
		return node.name == "Player"
	return false

func _find_player(root):
	if root == null:
		return null
	if root is KinematicBody and root.name == "Player":
		return root
	for child in root.get_children():
		var found = _find_player(child)
		if found != null:
			return found
	return null

func _notify_animatronics():
	get_tree().call_group("office_aware", "set_player_in_office", player_in_office)
