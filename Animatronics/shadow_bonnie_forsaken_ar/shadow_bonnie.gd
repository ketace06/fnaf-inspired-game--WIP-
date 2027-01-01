extends Spatial
# A coller directement sur le Spatial "Shadow" (Shadow Bonnie lui-meme).
# Les spots sont les Position3D enfants de Navigation/ShadowBonnieTP.
# Il apparait dans ton champ de vision si tu restes immobile (a partir de 2 h).

export(NodePath) var spots_path = NodePath("../Navigation/ShadowBonnieTP")
export(NodePath) var player_path = NodePath("../Player")

export var anim_filter = "Glimpse"        # toutes les animations dont le nom contient ce mot

# ---------- Lampe sur Shadow : Bonnie apprend ou tu es ----------
export var light_alert_min = 2.0      # secondes de lampe sur lui (tirage entre min et max)
export var light_alert_max = 5.0
export var light_decay = 0.5          # secondes "oubliees" par seconde sans lampe
export var light_beam_degrees = 30.0  # demi-angle du faisceau qui compte
export var light_warning = 0.3        # leger glitch qui monte pendant l'exposition (0 = aucun)

# ---------- Stress quand tu es pres de lui ----------
export var stress_distance = 2
export var stress_rise = 2.0          # vitesse de montee du stress
export var stress_fall = 0.7          # vitesse de redescente
export var glitch_strength = 1.0
export var shake_strength = 0.035

# ---------- Depart apres t'avoir denonce (meme si tu le regardes) ----------
export var leave_delay = 1.2          # montee de stress avant le gresillement
export var static_duration = 0.6      # gresillement, comme un changement de camera
export var after_alert_min = 20.0     # absence apres une denonciation
export var after_alert_max = 35.0
export var static_sound_name = "PassCameraAudio"  # ton sfx de camera

# ---------- Quand il apparait ----------
export var require_conditions = true  # decoche pour tester sans conditions
export var idle_min = 6.0             # immobile pendant X secondes (tirage)
export var idle_max = 10.0
export var idle_tolerance = 0.25      # deplacement (m) qui compte comme "bouger"
export var start_hour = 2             # jamais avant cette heure
export var late_hour = 4              # ensuite il vient bien plus souvent
export var chance_early = 0.15        # chance par seconde une fois immobile
export var chance_late = 0.45
export var late_cooldown = 0.6        # multiplie l'absence apres late_hour
export var appear_in_view = true      # il apparait la ou tu regardes

# ---------- S'en debarrasser / le subir ----------
export var calm_leave_delay = 3.0     # lampe eteinte + regard ailleurs : il part
export var near_alert_delay = 2.0     # trop pres : il previent Bonnie
export var jam_distance = 3.0         # porte et cameras buguent seulement s'il est a cette distance d'une porte

export var present_min = 6.0          # temps visible sur un spot
export var present_max = 12.0
export var hidden_min = 2.0           # temps absent entre deux apparitions (0 = TP direct)
export var hidden_max = 5.0

export var only_when_unseen = true    # jamais de TP sous les yeux du joueur
export var min_player_distance = 2.5  # n'apparait pas colle au joueur
export var keep_shadow_height = true  # garde la hauteur Y actuelle de Shadow
export var face_player = true         # se tourne vers le joueur en apparaissant
export var yaw_offset_degrees = 0.0   # 90 / 180 / -90 s'il montre le dos ou le cote
export var body_height = 1.8          # pour savoir si le joueur le voit
export var body_radius = 0.4
export var debug_keys = true          # F8 = TP immediat

var spots_root = null
var player = null
var hum = null
var anim_player = null
var _poses = []
var _last_pose = ""
var present = false
var current_spot = null
var _timer = 0.0
var _base_basis = Basis()
var _base_y = 0.0

var idle_time = 0.0
var calm_time = 0.0
var near_time = 0.0
var _idle_needed = 8.0
var _idle_anchor = Vector3()
var _roll_timer = 0.0
var _clock_node = null
var light_time = 0.0
var light_limit = 10.0
var stress = 0.0
var _leaving = 0.0
var _static = 0.0
var _static_audio = null
var _clock = 0.0
var _glitch_rect = null
var _glitch_mat = null
var _heart = null
var _heart_pitch = 1.0
var _heart_mine = false

const GLITCH_SHADER = """
shader_type canvas_item;
uniform float amount = 0.0;
uniform float static_amount = 0.0;

float rnd(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	float t = floor(TIME * 14.0);
	float line = floor(uv.y * 28.0);
	float jump = step(1.0 - 0.35 * amount, rnd(vec2(line, t)));
	uv.x += (rnd(vec2(t, line)) - 0.5) * 0.12 * amount * jump;
	float split = 0.012 * amount;
	vec3 col;
	col.r = texture(SCREEN_TEXTURE, uv + vec2(split, 0.0)).r;
	col.g = texture(SCREEN_TEXTURE, uv).g;
	col.b = texture(SCREEN_TEXTURE, uv - vec2(split, 0.0)).b;
	col += vec3((rnd(floor(SCREEN_UV * vec2(640.0, 360.0)) + vec2(t)) - 0.5) * 0.35 * amount);
	float edge = distance(SCREEN_UV, vec2(0.5));
	col *= 1.0 - amount * 0.8 * smoothstep(0.25, 0.75, edge);

	// gresillement : meme rendu que le changement de camera du terminal
	if (static_amount > 0.0) {
		float ts = floor(TIME * 30.0);
		vec2 s = SCREEN_UV;
		float l = floor(s.y * 90.0);
		s.x += (rnd(vec2(l, ts)) - 0.5) * 0.12 * static_amount * step(0.6, rnd(vec2(ts, l)));
		s.y = fract(s.y + (rnd(vec2(ts, 3.0)) - 0.5) * 0.08 * static_amount);
		float snow = rnd(floor(s * vec2(320.0, 240.0)) + vec2(ts));
		vec3 noisy = mix(texture(SCREEN_TEXTURE, s).rgb, vec3(snow * 0.7), 0.9);
		noisy *= 1.0 - 0.25 * step(0.85, fract(s.y * 2.0 - TIME * 3.0));
		noisy *= 0.92 + 0.08 * sin(s.y * 600.0);
		col = mix(col, noisy, clamp(static_amount * 1.5, 0.0, 1.0));
	}
	COLOR = vec4(col, 1.0);
}
"""


func _ready():
	randomize()
	spots_root = _find(spots_path, "ShadowBonnieTP")
	player = _find(player_path, "Player")
	if spots_root == null or _spots().empty():
		push_warning("ShadowBonnie : ShadowBonnieTP introuvable ou sans Position3D")
		set_process(false)
		set_process_input(false)
		return
	hum = get_node_or_null("Hum")
	light_limit = rand_range(light_alert_min, light_alert_max)
	_build_glitch()
	_build_static_sound()
	if player:
		_heart = player.get_node_or_null("Heartbeat")
		if _heart:
			_heart_pitch = _heart.pitch_scale
	anim_player = _find_anim_player(self)
	if anim_player:
		for anim_name in anim_player.get_animation_list():
			if anim_filter in anim_name:
				_poses.append(anim_name)
	if _poses.empty():
		push_warning("ShadowBonnie : aucune animation contenant '" + anim_filter + "'")
	_base_basis = global_transform.basis
	_base_y = global_transform.origin.y
	_vanish()
	_timer = rand_range(hidden_min, hidden_max)
	_idle_needed = rand_range(idle_min, idle_max)
	call_deferred("_find_clock")


# ---------- Heure (Clock.gd) et immobilite ----------
func _find_clock():
	_clock_node = _search_clock(get_tree().current_scene)
	if _clock_node == null:
		push_warning("ShadowBonnie : horloge (game_hour) introuvable, condition d'heure ignoree")


func _search_clock(node):
	if node == null:
		return null
	if node.get("game_hour") != null:
		return node
	for child in node.get_children():
		var found = _search_clock(child)
		if found:
			return found
	return null


func _hour():
	return _clock_node.game_hour if is_instance_valid(_clock_node) else float(start_hour)


func _update_idle(delta):
	if player == null:
		return
	var pos = player.global_transform.origin
	if _flat_distance(pos, _idle_anchor) > idle_tolerance:
		_idle_anchor = pos
		idle_time = 0.0
	else:
		idle_time += delta


func _conditions_met(delta):
	if player == null or player.get("isDead"):
		return false
	if _hour() < start_hour or idle_time < _idle_needed:
		return false
	# un tirage par seconde : jamais au meme moment exact
	_roll_timer -= delta
	if _roll_timer > 0.0:
		return false
	_roll_timer = 1.0
	return randf() < (chance_late if _hour() >= late_hour else chance_early)


func _hidden_delay():
	var factor = late_cooldown if _hour() >= late_hour else 1.0
	return rand_range(hidden_min, hidden_max) * factor


# Lampe eteinte et regard ailleurs : il s'en va sans bruit
func _update_calm(delta):
	var light = player.get("flashlightLight") if player else null
	var lamp_on = light != null and light.is_visible_in_tree()
	if lamp_on or _is_seen(global_transform.origin):
		calm_time = 0.0
	else:
		calm_time += delta


# chemin de l'inspecteur, sinon recherche par nom dans la scene
func _find(path, node_name):
	var node = get_node_or_null(path)
	if node == null and get_tree().current_scene:
		node = get_tree().current_scene.find_node(node_name, true, false)
	return node


func _process(delta):
	_update_idle(delta)
	_update_near(delta)
	_update_light(delta)
	_update_stress(delta)
	if _leaving > 0.0:
		_update_leaving(delta)
		return

	_timer -= delta

	if present:
		_update_calm(delta)
		# il part si tu l'ignores, ou a la fin de son temps (jamais sous tes yeux)
		var over = _timer <= 0.0 and not (only_when_unseen and _is_seen(global_transform.origin))
		if calm_time >= calm_leave_delay or over:
			_vanish()
			_timer = _hidden_delay()
		return

	if _timer > 0.0:
		return
	if require_conditions and not _conditions_met(delta):
		return
	if not teleport():
		_timer = 0.3   # aucun spot libre, on reessaie bientot


func _input(event):
	if debug_keys and _leaving <= 0.0 and event is InputEventKey and event.pressed and not event.echo:
		if event.scancode == KEY_F9 and not teleport(true):
			print("[SHADOW] aucun spot disponible")


func _find_anim_player(node):
	for child in node.get_children():
		if child is AnimationPlayer:
			return child
		var found = _find_anim_player(child)
		if found:
			return found
	return null


# une pose au hasard, jamais deux fois la meme de suite
func _play_random_pose():
	if _poses.empty():
		return
	var choices = _poses.duplicate()
	if choices.size() > 1:
		choices.erase(_last_pose)
	_last_pose = choices[randi() % choices.size()]
	anim_player.stop(true)
	anim_player.play(_last_pose)
	anim_player.advance(0)  # pose appliquee tout de suite, pas d'ancienne pose visible


# ---------- Lampe ----------
func _update_light(delta):
	if present and _leaving <= 0.0 and _is_lit():
		light_time += delta
	else:
		light_time = max(0.0, light_time - light_decay * delta)
	if light_time >= light_limit:
		light_limit = rand_range(light_alert_min, light_alert_max)
		_denounce("lampe")


# Trop pres de lui trop longtemps
func _update_near(delta):
	var close = present and _leaving <= 0.0 and player != null and not player.get("isDead")
	if close:
		close = _flat_distance(global_transform.origin, player.global_transform.origin) <= stress_distance
	near_time = near_time + delta if close else 0.0
	if near_time >= near_alert_delay:
		_denounce("trop pres")


func _denounce(reason):
	light_time = 0.0
	near_time = 0.0
	_leaving = leave_delay
	get_tree().call_group("bonnie", "alert_player")
	if debug_keys:
		print("[SHADOW] Bonnie sait ou tu es (", reason, ")")


func _is_lit():
	if player == null or player.get("isDead"):
		return false
	var light = player.get("flashlightLight")
	if light == null or not light.is_visible_in_tree():
		return false
	var from = light.global_transform.origin
	var forward = -light.global_transform.basis.z.normalized()
	var reach = light.spot_range if light is SpotLight else 15.0
	var space = get_world().direct_space_state
	var exclude = [player] if player is CollisionObject else []
	for h in [0.1, body_height * 0.5, body_height]:
		var point = global_transform.origin + Vector3.UP * h
		var to = point - from
		if to.length() > reach or forward.dot(to.normalized()) < cos(deg2rad(light_beam_degrees)):
			continue
		var hit = space.intersect_ray(from, point, exclude)
		if hit.empty() or hit.collider == self or is_a_parent_of(hit.collider):
			return true
	return false


# ---------- Il t'a denonce : stress, gresillement, il disparait ----------
func _update_leaving(delta):
	_leaving -= delta
	if _leaving > 0.0:
		return
	_static = static_duration
	if _static_audio:
		_static_audio.play()
	_vanish()          # cache sous le gresillement, regarde ou non
	stress = 0.0
	_timer = rand_range(after_alert_min, after_alert_max)
	idle_time = 0.0


func _build_static_sound():
	var scene = get_tree().current_scene
	var source = scene.find_node(static_sound_name, true, false) if scene else null
	if source and source.get("stream"):
		# copie non spatialisee : on l'entend ou que soit le joueur
		_static_audio = AudioStreamPlayer.new()
		_static_audio.stream = source.stream
		_static_audio.bus = source.bus
		add_child(_static_audio)


# ---------- Stress et glitch ----------
func _build_glitch():
	var shader = Shader.new()
	shader.code = GLITCH_SHADER
	_glitch_mat = ShaderMaterial.new()
	_glitch_mat.shader = shader
	var layer = CanvasLayer.new()
	layer.layer = 5
	_glitch_rect = ColorRect.new()
	_glitch_rect.material = _glitch_mat
	_glitch_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glitch_rect.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	_glitch_rect.visible = false
	layer.add_child(_glitch_rect)
	add_child(layer)


func _update_stress(delta):
	_clock += delta
	var dead = player == null or player.get("isDead")
	var close = present and not dead and _flat_distance(global_transform.origin, player.global_transform.origin) <= stress_distance
	var rising = close or _leaving > 0.0
	stress = clamp(stress + (stress_rise if rising else -stress_fall) * delta, 0.0, 1.0)
	_static = max(0.0, _static - delta)
	if dead:
		stress = 0.0
		_static = 0.0
		_leaving = 0.0

	var warning = 0.0 if dead else light_warning * light_time / max(light_limit, 0.1)
	var amount = max(stress, warning) * glitch_strength
	var static_amount = _static / max(static_duration, 0.01)
	_glitch_rect.visible = amount > 0.01 or static_amount > 0.0
	_glitch_mat.set_shader_param("static_amount", static_amount)
	_glitch_mat.set_shader_param("amount", amount)

	# h_offset / v_offset : Player.gd ne les touche pas, pas de conflit
	var cam = get_viewport().get_camera()
	if cam:
		var shake = 0.0 if player and player.get("isZooming") else stress * shake_strength
		cam.h_offset = rand_range(-shake, shake)
		cam.v_offset = rand_range(-shake, shake) + sin(_clock * 9.0) * shake * 0.5

	if _heart:
		if stress > 0.05:
			if not _heart.playing:
				_heart.play()
				_heart_mine = true
			_heart.pitch_scale = _heart_pitch * (1.0 + 0.5 * stress)
		else:
			_heart.pitch_scale = _heart_pitch
			if _heart_mine and not player.get("camShaking"):
				_heart.stop()
			_heart_mine = false


# force = true : ignore la vue et la distance (test)
func teleport(force = false):
	var candidates = []
	for spot in _spots():
		var pos = _spot_position(spot)
		if not force:
			# jamais deja dans la zone de stress
			var min_dist = max(min_player_distance, stress_distance + 0.5)
			if player and _flat_distance(pos, player.global_transform.origin) < min_dist:
				continue
			if appear_in_view:
				if not _is_seen(pos, -0.1):
					continue
			elif only_when_unseen and _is_seen(pos):
				continue
		candidates.append(spot)
	# pas deux fois de suite le meme, sauf s'il n'y a que lui de possible
	if candidates.size() > 1:
		candidates.erase(current_spot)
	if candidates.empty():
		return false
	_appear(candidates[randi() % candidates.size()])
	return true


func _appear(spot):
	current_spot = spot
	var pos = _spot_position(spot)
	var yaw = spot.global_transform.basis.get_euler().y
	if face_player and player:
		var to = player.global_transform.origin - pos
		if Vector2(to.x, to.z).length() > 0.01:
			yaw = atan2(to.x, to.z)
	# on tourne la base d'origine : l'echelle du modele est conservee
	var basis = Basis(Vector3.UP, yaw + deg2rad(yaw_offset_degrees)) * _base_basis
	global_transform = Transform(basis, pos)
	_play_random_pose()
	visible = true
	present = true
	_timer = rand_range(present_min, present_max)
	calm_time = 0.0
	idle_time = 0.0
	_idle_needed = rand_range(idle_min, idle_max)
	_jam_nearby()
	if hum and not hum.playing:
		hum.play()
	if debug_keys:
		print("[SHADOW] TP sur ", spot.name, " / pose ", _last_pose)


func _vanish():
	present = false
	calm_time = 0.0
	near_time = 0.0
	get_tree().call_group("shadow_jammable", "set_shadow_jam", false)
	visible = false
	if hum and hum.playing:
		hum.stop()


# Seule une porte proche de Shadow se bloque ; les cameras buguent
# uniquement s'il est pres d'au moins une porte
func _jam_nearby():
	var near_a_door = false
	var others = []
	for node in get_tree().get_nodes_in_group("shadow_jammable"):
		if not node.has_method("toggle_door"):
			others.append(node)
			continue
		var dist = _flat_distance(global_transform.origin, _door_center(node))
		var close = dist <= jam_distance
		node.set_shadow_jam(close)
		near_a_door = near_a_door or close
		if debug_keys:
			print("[SHADOW] porte ", node.name, " a ", stepify(dist, 0.1), " m", " -> bloquee" if close else "")
	for node in others:
		node.set_shadow_jam(near_a_door)


# centre visible du panneau (l'origine du noeud Door peut etre ailleurs)
func _door_center(door):
	var mesh = door.get_node_or_null("MeshInstance")
	if mesh == null:
		return door.global_transform.origin
	var box = mesh.get_aabb()
	return mesh.global_transform.xform(box.position + box.size * 0.5)


func _spots():
	var list = []
	for child in spots_root.get_children():
		if child is Spatial:
			list.append(child)
	return list


func _spot_position(spot):
	var pos = spot.global_transform.origin
	if keep_shadow_height:
		pos.y = _base_y
	return pos


func _flat_distance(a, b):
	return Vector2(a.x - b.x, a.z - b.z).length()


# Vrai si le corps place en 'pos' est dans l'ecran et pas cache par un mur
func _is_seen(pos, margin = 0.05):
	var cam = get_viewport().get_camera()
	if cam == null:
		return false
	var screen = get_viewport().get_visible_rect()
	screen = screen.grow(screen.size.x * margin)
	var side = cam.global_transform.basis.x.normalized() * body_radius
	var space = get_world().direct_space_state
	var exclude = [player] if player is CollisionObject else []
	for h in [0.1, body_height * 0.5, body_height]:
		for offset in [-side, Vector3.ZERO, side]:
			var point = pos + Vector3.UP * h + offset
			if cam.is_position_behind(point):
				continue
			if not screen.has_point(cam.unproject_position(point)):
				continue
			var hit = space.intersect_ray(cam.global_transform.origin, point, exclude)
			if hit.empty() or hit.collider == self or is_a_parent_of(hit.collider):
				return true
	return false
