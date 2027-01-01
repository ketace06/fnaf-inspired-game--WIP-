extends KinematicBody

# ---------- Réglages ----------
export var walk_speed = 2.0
export var chase_speed = 4.2
export var turn_rate = 7.0            # vitesse de rotation (radians par seconde)
export var walk_yaw_offset = 0.0      # correction si l'animation de marche regarde de côté (degrés)
export var calibration_keys = true    # F9 / F10 en jeu pour trouver walk_yaw_offset

export var sight_range = 17.0
export var crouch_sight_multiplier = 0.55
export var fov_degrees = 100.0
export var eye_height = 1.05          # yeux de Bonnie, au-dessus de son origine
export var stand_aim = 0.9            # point visé sur le joueur, au-dessus de son origine
export var crouch_aim = 0.3
export var lose_sight_memory = 0.8    # secondes avant de considérer le joueur perdu
export var direct_charge_distance = 3.0

export var wall_mask = 1              # couche physique des murs ET du sol

# Audio des pas (pitch par état)
export var investigate_steps_pitch = 0.7
export var play_steps_in_wander = true

# Heartbeat (CHASE + INVESTIGATE + SEARCH)
export var investigate_heartbeat_pitch = 1.0
export var search_heartbeat_pitch = 0.85
export var chase_heartbeat_pitch = 1.15

# Vibration des pas manette (petit un poil + gros un peu plus, sous heartbeat/jumpscare)
export var step_vibration_enabled = true
export var step_vibration_distance = 11.0
export var step_vibration_interval = 0.3
export var step_vibration_duration = 0.2
export var step_vibration_max_weak = 0.2
export var step_vibration_max_strong = 0.4

# Vitesse d'animation en patrouille
export var wander_anim_speed = 0.55

# Grille de navigation
export var cell_size = 0.5
export var probe_radius = 0.35        # doit rester > cell_size / 2
export var probe_height = 0.9         # hauteur de test au-dessus du sol
export var grid_padding = 6.0

export var alert_tracking = 4.0      # alerte Shadow : secondes pendant lesquelles il suit ta position

export var dwell_min = 10.0
export var dwell_max = 40.0
export var search_time = 3.0

export var anim_idle = "Jack_O_Bonnie--Glimpse"
export var anim_walk = "Jack_O_Bonnie--Charge"
export var anim_chase = "Jack_O_Bonnie--Charge"
export var anim_search = "Jack_O_Bonnie--Glimpse"
export var anim_jumpscare = "Jack_O_Bonnie--Jumpscare"
export var transform_bn_path = NodePath("transform_bn")

onready var player = get_node_or_null("../../Player")
onready var anim = get_node_or_null("AnimationPlayer")
onready var seen_audio = get_node_or_null("Seen")
onready var steps = get_node_or_null("Steps")
onready var transform_bn = get_node_or_null(transform_bn_path)

enum State { LOADING, WANDER, DWELL, CHASE, INVESTIGATE, SEARCH, JUMPSCARED }
var state = State.LOADING

var astar = AStar.new()
var probe = SphereShape.new()
var spots = []
var spot_bag = []
var current_spot = null

var path = []
var path_index = 0
var velocity = Vector3.ZERO
var floor_y = 0.0

var timer = 0.0
var look_yaw = 0.0
var lose_timer = 0.0
var repath_timer = 0.0
var stuck_timer = 0.0
var stuck_count = 0
var stuck_pos = Vector3.ZERO
var last_seen_pos = Vector3.ZERO
var current_anim = ""
var bn_base = Transform.IDENTITY
var _raycast_seeing_player = false
var _steps_base_pitch = 1.0
var _heartbeat_from_bonnie = false
var _heartbeat_base_pitch = 1.0
var _step_vib_timer = 0.0
var _steps_was_playing = false
var glimpses = []          # toutes les animations "Glimpse" trouvées
var last_glimpse = ""
var doors = []             # colliders du groupe "door"
const SIGHT_LAYER = 1 << 19    # couche 20, réservée à la vue (ne l'utilise pas ailleurs)
var hunt_timer = 0.0
var blocked_time = 0.0
var blocked_points = []        # [position, secondes restantes]

# ---------- Démarrage ----------
func _ready():
	randomize()
	add_to_group("bonnie")
	if transform_bn:
		bn_base = transform_bn.transform
	if steps and "pitch_scale" in steps:
		_steps_base_pitch = steps.pitch_scale
	if player and player.get("heartbeatAudio") != null:
		_heartbeat_base_pitch = player.heartbeatAudio.pitch_scale
	if anim:
		for a in anim.get_animation_list():
			if "Glimpse" in a:
				glimpses.append(a)
	var old_ray = get_node_or_null("RayCast")
	if old_ray:
		old_ray.enabled = false
	# La physique de la map doit être prête avant de la scanner
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	doors = get_tree().get_nodes_in_group("door")
	_build_sight_blockers(get_tree().current_scene)
	_find_spots()
	_build_grid()
	_pick_spot()

func _find_spots():
	var holder = get_tree().get_root().find_node("WanderPointsBonnie", true, false)
	if holder:
		for child in holder.get_children():
			if child is Spatial:
				spots.append(child)
	if spots.empty():
		push_warning("Bonnie : aucun Position3D trouvé sous WanderPointsBonnie")

# ---------- Grille : on teste le VOLUME de Bonnie, pas un simple rayon ----------
func _excluded():
	var ex = [self]
	if player:
		ex.append(player)
	for d in doors:
		ex.append(d)
	return ex

func _query(pos):
	var q = PhysicsShapeQueryParameters.new()
	q.set_shape(probe)
	q.transform = Transform(Basis(), pos)
	q.collision_mask = wall_mask
	q.exclude = _excluded()
	return q

func _build_grid():
	var space = get_world().direct_space_state
	var origin = global_transform.origin
	probe.radius = probe_radius

	var ground = space.intersect_ray(origin + Vector3.UP, origin + Vector3.DOWN * 10.0, _excluded(), wall_mask)
	if ground.empty():
		push_warning("Bonnie : aucun sol détecté. La map a-t-elle des StaticBody sur la couche wall_mask ?")
		floor_y = origin.y
	else:
		floor_y = ground.position.y

	var lo = Vector2(origin.x, origin.z)
	var hi = lo
	for s in spots:
		var p = s.global_transform.origin
		lo = Vector2(min(lo.x, p.x), min(lo.y, p.z))
		hi = Vector2(max(hi.x, p.x), max(hi.y, p.z))
	lo -= Vector2(grid_padding, grid_padding)
	hi += Vector2(grid_padding, grid_padding)

	var cols = int(ceil((hi.x - lo.x) / cell_size)) + 1
	var rows = int(ceil((hi.y - lo.y) / cell_size)) + 1
	var blocked = 0
	astar.clear()

	for r in range(rows):
		for c in range(cols):
			var p = Vector3(lo.x + c * cell_size, floor_y + probe_height, lo.y + r * cell_size)
			# Pas de sol sous la case = vide
			if space.intersect_ray(p, p + Vector3.DOWN * (probe_height + 0.5), _excluded(), wall_mask).empty():
				continue
			# La sphère touche un mur = case interdite
			if not space.intersect_shape(_query(p), 1).empty():
				blocked += 1
				continue
			var id = r * cols + c
			astar.add_point(id, p)
			if c > 0 and astar.has_point(id - 1):
				astar.connect_points(id, id - 1)
			if r > 0 and astar.has_point(id - cols):
				astar.connect_points(id, id - cols)

# Chemin sur la grille, puis tendu : il va droit dès que son corps passe
func _grid_path(from, to):
	if astar.get_point_count() == 0:
		return []
	var y = floor_y + probe_height
	var a = astar.get_closest_point(Vector3(from.x, y, from.z))
	var b = astar.get_closest_point(Vector3(to.x, y, to.z))
	var raw = astar.get_point_path(a, b)
	if raw.size() == 0:
		return []
	# On part de sa position réelle : plus de petit retour en arrière
	var points = [Vector3(from.x, y, from.z)]
	for i in range(raw.size()):
		if i > 0 and i < raw.size() - 1:
			if (raw[i] - raw[i - 1]).normalized().dot((raw[i + 1] - raw[i]).normalized()) > 0.99:
				continue
		points.append(raw[i])
	var result = []
	var i = 0
	while i < points.size() - 1:
		var next = i + 1
		for j in range(points.size() - 1, i + 1, -1):
			if _leg_clear(points[i], points[j]):
				next = j
				break
		result.append(points[next])
		i = next
	return result

func _leg_clear(a, b):
	if a.distance_to(b) < 0.01:
		return true
	var space = get_world().direct_space_state
	if not space.intersect_shape(_query(b), 1).empty():
		return false
	var r = space.cast_motion(_query(a), b - a)
	return r.size() == 2 and r[0] >= 0.999

func _go_to(target):
	path = _grid_path(global_transform.origin, target)
	path_index = 0
	return not path.empty()

# Est-ce que tout le corps passe en ligne droite ?
func _body_can_go(target):
	var from = global_transform.origin
	from.y = floor_y + probe_height
	var motion = Vector3(target.x - from.x, 0.0, target.z - from.z)
	var result = get_world().direct_space_state.cast_motion(_query(from), motion)
	return result.size() == 2 and result[0] >= 0.999

# ---------- Obstacle imprévu (porte, meuble...) ----------
# S'il n'avance plus, il ne court pas sur place : pose Glimpse puis il repart
func _check_blocked(delta, before, wanted, sees):
	for i in range(blocked_points.size() - 1, -1, -1):
		blocked_points[i][1] -= delta
		if blocked_points[i][1] <= 0.0:
			blocked_points.remove(i)

	var moved = Vector2(global_transform.origin.x - before.x, global_transform.origin.z - before.z)
	var against_player = sees and global_transform.origin.distance_to(player.global_transform.origin) < 2.0
	if wanted.length() > 0.3 and not against_player and moved.dot(wanted.normalized()) < wanted.length() * delta * 0.3:
		blocked_time += delta
	else:
		blocked_time = 0.0

	if blocked_time > 0.2:
		blocked_time = 0.0
		var ahead = wanted.normalized()
		var point = global_transform.origin + Vector3(ahead.x, 0.0, ahead.y) * 0.7
		blocked_points.append([point, 20.0])
		_stop_at_door(point)

func _path_is_blocked():
	var from = Vector2(global_transform.origin.x, global_transform.origin.z)
	for i in range(path_index, path.size()):
		var to = Vector2(path[i].x, path[i].z)
		for blocked in blocked_points:
			var p = Vector2(blocked[0].x, blocked[0].z)
			if Geometry.get_closest_point_to_segment_2d(p, from, to).distance_to(p) < 0.6:
				return true
		from = to
	return false

# ---------- Portes (vérifiées en direct) ----------
func _door_is_open(collider):
	var node = collider
	for _i in range(3):
		if not node:
			break
		for prop in ["is_open", "isOpen", "opened", "open"]:
			var value = node.get(prop)
			if typeof(value) == TYPE_BOOL:
				return value
		node = node.get_parent()
	return false   # pas de variable : la position du collider décide

# Une porte fermée coupe-t-elle le segment ?
func _door_between(from, to):
	if doors.empty():
		return false
	var space = get_world().direct_space_state
	var ignore = [self, player]
	for _i in range(8):
		var hit = space.intersect_ray(from, to, ignore, 0x7FFFFFFF, true, true)
		if hit.empty():
			return false
		if hit.collider.is_in_group("door") and not _door_is_open(hit.collider):
			return true
		ignore.append(hit.collider)
	return false

func _door_on_way(from, to):
	for h in [0.4, probe_height]:
		var y = floor_y + h
		if _door_between(Vector3(from.x, y, from.z), Vector3(to.x, y, to.z)):
			return true
	return false

func _path_has_closed_door():
	var from = global_transform.origin
	for i in range(path_index, path.size()):
		if _door_on_way(from, path[i]):
			return true
		from = path[i]
	return false

# Porte fermée devant lui : il s'arrête, la fixe, puis repart
func _stop_at_door(target):
	var dir = target - global_transform.origin
	_start_search(_yaw_to(dir))

# Il regarde UNE direction, sans tourner sur lui-même
func _start_search(yaw):
	state = State.SEARCH
	path.clear()
	velocity.x = 0.0
	velocity.z = 0.0
	timer = search_time
	look_yaw = yaw
	lose_timer = 0.0
	_update_steps_audio()
	_play(_random_glimpse(anim_search))

# ---------- Vision ----------
# Tout ce qui est VISIBLE dans la map cache la vue, même sans collision.
# Ces corps sont sur une couche à part : ils ne gênent ni le joueur ni Bonnie.
func _build_sight_blockers(node):
	if node == null or node == self or node == player:
		return
	if node is Viewport or node is Skeleton:
		return
	if node is MeshInstance and node.mesh and node.is_visible_in_tree():
		var shape = node.mesh.create_trimesh_shape()
		if shape:
			var body = StaticBody.new()
			body.collision_layer = SIGHT_LAYER
			body.collision_mask = 0
			var col = CollisionShape.new()
			col.shape = shape
			body.add_child(col)
			node.add_child(body)
	for child in node.get_children():
		_build_sight_blockers(child)

func _view_is_clear(from, to):
	var space = get_world().direct_space_state
	if not space.intersect_ray(from, to, _excluded(), wall_mask | SIGHT_LAYER).empty():
		return false
	return not _door_between(from, to)

func _is_crouching():
	if "is_crouching" in player:
		return player.is_crouching
	if "crouching" in player:
		return player.crouching
	var col = player.get_node_or_null("CollisionShape")
	return col != null and col.shape is CapsuleShape and col.shape.height < 1.2

func _can_see_player():
	var crouched = _is_crouching()
	var eye = global_transform.origin + Vector3.UP * eye_height
	var target = player.global_transform.origin + Vector3.UP * (crouch_aim if crouched else stand_aim)
	var to = target - eye
	if to.length() > sight_range * (crouch_sight_multiplier if crouched else 1.0):
		return false
	# Champ de vision (ignoré quand il chasse déjà ou quand tu le colles)
	if state != State.CHASE and to.length() > 1.5:
		var forward = _forward()
		var flat = Vector2(to.x, to.z).normalized()
		if Vector2(forward.x, forward.z).normalized().dot(flat) < cos(deg2rad(fov_degrees * 0.5)):
			return false
	return _view_is_clear(eye, target)

# ---------- Audio des pas & vibration ----------
func _set_steps_pitch(target_pitch):
	if not steps or not ("pitch_scale" in steps):
		return
	var desired = _steps_base_pitch * target_pitch
	if abs(steps.pitch_scale - desired) > 0.01:
		steps.pitch_scale = desired

func _update_steps_audio():
	if not steps:
		return
	if state == State.CHASE:
		_set_steps_pitch(1.0)
		if not steps.playing:
			steps.play()
	elif state == State.INVESTIGATE:
		_set_steps_pitch(investigate_steps_pitch)
		if not steps.playing:
			steps.play()
	elif state == State.WANDER and play_steps_in_wander:
		_set_steps_pitch(investigate_steps_pitch)
		if not steps.playing:
			steps.play()
	else:
		if steps.playing:
			steps.stop()
		_set_steps_pitch(1.0)

func _update_step_vibration(delta):
	if not step_vibration_enabled or not is_instance_valid(player) or player.get("isDead"):
		_step_vib_timer = 0.0
		_steps_was_playing = false
		return
	if not player.has_method("vibrate_controller"):
		return

	var has_steps_stream = (steps != null and steps.get("stream") != null)
	var steps_playing = (steps != null and steps.playing)
	var moving_state = (state == State.WANDER or state == State.INVESTIGATE or state == State.CHASE)
	var active_walk = steps_playing if has_steps_stream else moving_state

	if not active_walk:
		_step_vib_timer = 0.0
		_steps_was_playing = false
		return

	var dist = global_transform.origin.distance_to(player.global_transform.origin)
	if dist > step_vibration_distance:
		_step_vib_timer = 0.0
		_steps_was_playing = steps_playing
		return

	var pitch = steps.pitch_scale if (steps and "pitch_scale" in steps) else 1.0
	var interval = max(step_vibration_interval / max(pitch, 0.2), 0.16)

	if steps_playing and not _steps_was_playing:
		_step_vib_timer = 0.0
	_steps_was_playing = steps_playing

	_step_vib_timer -= delta
	if _step_vib_timer <= 0.0:
		_step_vib_timer = interval
		var falloff = 1.0 - clamp(dist / max(step_vibration_distance, 0.1), 0.0, 1.0)
		var state_mult = 1.15 if state == State.CHASE else (1.0 if state == State.INVESTIGATE else 0.75)
		var weak = step_vibration_max_weak * falloff * state_mult
		var strong = step_vibration_max_strong * falloff * state_mult
		if weak > 0.02 or strong > 0.04:
			player.vibrate_controller(weak, strong, step_vibration_duration)

func _update_heartbeat_audio():
	if not is_instance_valid(player):
		return
	var hb = player.get("heartbeatAudio")
	if hb == null:
		return

	var want_hb = (state == State.CHASE or state == State.INVESTIGATE or state == State.SEARCH)
	if want_hb:
		if not hb.playing:
			hb.play()
			_heartbeat_from_bonnie = true
		var target_mult = chase_heartbeat_pitch
		if state == State.INVESTIGATE:
			target_mult = investigate_heartbeat_pitch
		elif state == State.SEARCH:
			target_mult = search_heartbeat_pitch
		hb.pitch_scale = _heartbeat_base_pitch * target_mult
	elif _heartbeat_from_bonnie:
		hb.pitch_scale = _heartbeat_base_pitch
		if hb.playing:
			hb.stop()
		_heartbeat_from_bonnie = false

# ---------- Alerte de Shadow Bonnie : il sait ou tu es ----------
func alert_player():
	if state == State.LOADING or state == State.JUMPSCARED or not is_instance_valid(player):
		return
	if state == State.CHASE:
		return
	blocked_points.clear()
	hunt_timer = alert_tracking
	repath_timer = 0.5
	last_seen_pos = player.global_transform.origin
	state = State.INVESTIGATE
	_go_to(last_seen_pos)
	if seen_audio and not seen_audio.playing:
		seen_audio.play()
	_update_steps_audio()

# Pendant l'alerte il met la cible a jour, sauf s'il a ete arrete (porte...)
func _process_hunt(delta):
	if hunt_timer <= 0.0:
		return
	if state != State.INVESTIGATE:
		hunt_timer = 0.0
		return
	hunt_timer -= delta
	repath_timer -= delta
	if repath_timer <= 0.0:
		repath_timer = 0.5
		last_seen_pos = player.global_transform.origin
		_go_to(last_seen_pos)

# ---------- Boucle ----------
func _physics_process(delta):
	if state == State.LOADING or state == State.JUMPSCARED or not is_instance_valid(player):
		return

	velocity.x = 0.0
	velocity.z = 0.0
	velocity.y = -0.1 if is_on_floor() else velocity.y - 22.0 * delta

	var sees = _can_see_player()
	_update_player_raycast_immersion(sees)
	if sees:
		last_seen_pos = player.global_transform.origin
		lose_timer = lose_sight_memory
		if state != State.CHASE:
			_start_chase()

	_process_hunt(delta)

	match state:
		State.CHASE:
			_process_chase(delta, sees)
		State.WANDER:
			if _follow_path(delta, walk_speed, anim_walk):
				_enter_dwell()
		State.INVESTIGATE:
			if _follow_path(delta, chase_speed * 0.8, anim_chase):
				_start_search(rotation.y - _anim_offset())
		State.SEARCH, State.DWELL:
			_process_wait(delta)

	_update_steps_audio()
	_update_heartbeat_audio()
	var before = global_transform.origin
	var wanted = Vector2(velocity.x, velocity.z)
	velocity = move_and_slide(velocity, Vector3.UP)
	_check_blocked(delta, before, wanted, sees)
	_check_stuck(delta)
	_update_step_vibration(delta)

func _start_chase():
	state = State.CHASE
	repath_timer = 0.0
	if seen_audio and not seen_audio.playing:
		seen_audio.play()
	_update_steps_audio()

func _process_chase(delta, sees):
	if sees:
		var p = player.global_transform.origin
		var flat = Vector2(p.x - global_transform.origin.x, p.z - global_transform.origin.z)
		if flat.length() <= direct_charge_distance and _body_can_go(p) and not _door_on_way(global_transform.origin, p):
			path.clear()
			_move_towards(p, chase_speed, delta)
			_play(anim_chase)
			return
	else:
		lose_timer -= delta
		if lose_timer <= 0.0:
			# Il va à l'endroit où il t'a vu en dernier, par les couloirs
			state = State.INVESTIGATE
			_go_to(last_seen_pos)
			_update_steps_audio()
			return

	repath_timer -= delta
	if repath_timer <= 0.0 or path_index >= path.size():
		repath_timer = 0.35
		_go_to(last_seen_pos)
	if _follow_path(delta, chase_speed, anim_chase) and not sees:
		_start_search(rotation.y - _anim_offset())

# Renvoie true quand le chemin est terminé
func _follow_path(delta, speed, anim_name):
	while path_index < path.size():
		var p = path[path_index]
		var to_corner = Vector3(p.x - global_transform.origin.x, 0.0, p.z - global_transform.origin.z)
		if to_corner.length() > 0.12:
			# Regarde juste devant lui avant d'avancer
			var ahead = global_transform.origin + to_corner.normalized() * min(to_corner.length(), probe_radius + 0.6)
			if _door_on_way(global_transform.origin, ahead):
				_stop_at_door(ahead)
				return false
			_move_towards(p, speed, delta)
			_play(anim_name)
			return false
		path_index += 1
	return true

func _move_towards(target, speed, delta):
	var dir = Vector3(target.x - global_transform.origin.x, 0.0, target.z - global_transform.origin.z)
	var dist = dir.length()
	if dist < 0.01:
		return
	dir /= dist
	var yaw = _yaw_to(dir) + deg2rad(walk_yaw_offset)
	_turn(yaw, turn_rate * delta)
	# Gros virage : il pivote d'abord ; petit virage : il ralentit un peu
	var error = abs(wrapf(yaw - rotation.y, -PI, PI))
	var align = clamp(1.0 - error / deg2rad(30.0), 0.0, 1.0)
	var s = min(speed * align, dist / delta)
	velocity.x = dir.x * s
	velocity.z = dir.z * s

# Angle pour regarder vers dir (sans la correction de marche)
func _yaw_to(dir):
	return atan2(-dir.x, -dir.z)

# La correction ne s'applique que pendant les animations de déplacement
func _anim_offset():
	if current_anim == anim_walk or current_anim == anim_chase:
		return deg2rad(walk_yaw_offset)
	return 0.0

# Direction vers laquelle le modèle regarde réellement
func _forward():
	return Basis(Vector3.UP, rotation.y - _anim_offset()).xform(Vector3.FORWARD)

# Réglage en direct : F9 / F10 tournent le modèle de 15 degrés
func _input(event):
	if not calibration_keys or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var step = 0.0
	if event.scancode == KEY_F10:
		step = -15.0
	elif event.scancode == KEY_F11:
		step = 15.0
	if step != 0.0:
		walk_yaw_offset = wrapf(walk_yaw_offset + step, -180.0, 180.0)
		if _anim_offset() != 0.0 or current_anim == anim_walk or current_anim == anim_chase:
			rotation.y += deg2rad(step)
		print("[BONNIE] Walk Yaw Offset = ", walk_yaw_offset)

# Rotation à vitesse constante, par le chemin le plus court
func _turn(yaw, max_step):
	var diff = wrapf(yaw - rotation.y, -PI, PI)
	rotation.y = wrapf(rotation.y + clamp(diff, -max_step, max_step), -PI, PI)

# ---------- Attente et patrouille ----------
func _enter_dwell():
	state = State.DWELL
	timer = rand_range(dwell_min, dwell_max)
	# Si tu as tourné le Position3D, il regarde dans sa direction (flèche -Z),
	# sinon il garde la direction dans laquelle il est arrivé
	look_yaw = rotation.y - _anim_offset()
	if current_spot:
		var spot_yaw = current_spot.global_transform.basis.get_euler().y
		if abs(spot_yaw) > 0.01:
			look_yaw = spot_yaw
	_update_steps_audio()
	_play(_random_glimpse(anim_idle))

func _process_wait(delta):
	timer -= delta
	_turn(look_yaw, 4.0 * delta)
	if timer <= 0.0:
		_pick_spot()

# Sac mélangé : tous les points sont visités avant d'en revoir un
func _pick_spot():
	state = State.WANDER
	_update_steps_audio()
	for _attempt in range(spots.size() * 2):
		if spot_bag.empty():
			spot_bag = spots.duplicate()
			spot_bag.shuffle()
		var spot = spot_bag.pop_back()
		if spot == current_spot and spots.size() > 1:
			continue
		# On écarte les points dont le chemin passe par une porte fermée
		if _go_to(spot.global_transform.origin) and not _path_has_closed_door() and not _path_is_blocked():
			current_spot = spot
			return
	path.clear()
	current_spot = null
	_enter_dwell()

func _check_stuck(delta):
	if state == State.DWELL or state == State.SEARCH:
		stuck_timer = 0.0
		return
	stuck_timer += delta
	if stuck_timer < 0.8:
		return
	stuck_timer = 0.0
	if global_transform.origin.distance_to(stuck_pos) < 0.2:
		stuck_count += 1
		if stuck_count >= 3:
			stuck_count = 0
			_pick_spot()
		else:
			# Recalcule en repassant par la case la plus proche
			path = _grid_path(global_transform.origin, path.back() if not path.empty() else last_seen_pos)
			path_index = 0
	else:
		stuck_count = 0
	stuck_pos = global_transform.origin

# ---------- Animations et jumpscare ----------
# Une des poses Glimpse au hasard, jamais deux fois la même de suite
func _random_glimpse(fallback):
	if glimpses.empty():
		return fallback
	var choices = glimpses.duplicate()
	if choices.size() > 1:
		choices.erase(last_glimpse)
	last_glimpse = choices[randi() % choices.size()]
	return last_glimpse

func _play(anim_name):
	if not anim or not anim.has_animation(anim_name):
		return
	var target_speed = wander_anim_speed if state == State.WANDER else 1.0
	anim.playback_speed = target_speed
	if current_anim == anim_name:
		return
	if current_anim in glimpses and transform_bn:
		transform_bn.transform = bn_base
	current_anim = anim_name
	anim.play(anim_name)

func _on_JumpscareArea_body_entered(body):
	if body != player or state == State.JUMPSCARED:
		_update_player_raycast_immersion(false)
		return
	# Pas de jumpscare à travers un mur
	var from = global_transform.origin + Vector3.UP * 0.6
	if _view_is_clear(from, player.global_transform.origin + Vector3.UP * 0.3):
		trigger_jumpscare()

func trigger_jumpscare():
	state = State.JUMPSCARED
	velocity = Vector3.ZERO
	_heartbeat_from_bonnie = false
	_update_steps_audio()
	_update_player_raycast_immersion(false)
	_play(anim_jumpscare)

	var scream = get_node_or_null("Jumpscared!")
	if not scream:
		scream = get_node_or_null("Jumpscare")
	if scream:
		scream.play()
	var bus = AudioServer.get_bus_index("MUSIC")
	if bus != -1:
		AudioServer.set_bus_volume_db(bus, -80.0)

	var pt = player.global_transform
	var pos = pt.origin - pt.basis.z.normalized() * 1.5
	pos.y = global_transform.origin.y
	global_transform.origin = pos
	if Vector2(pos.x - pt.origin.x, pos.z - pt.origin.z).length() > 0.1:
		rotation.y = _yaw_to(pt.origin - pos)

	yield(get_tree().create_timer(0.6), "timeout")
	get_tree().reload_current_scene()

func _update_player_raycast_immersion(sees):
	if sees == _raycast_seeing_player:
		return
	_raycast_seeing_player = sees
	if not is_instance_valid(player):
		return
	if sees:
		if player.has_method("on_bonnie_raycast_entered"):
			player.on_bonnie_raycast_entered()
	else:
		if player.has_method("on_bonnie_raycast_exited"):
			player.on_bonnie_raycast_exited()
