extends Spatial

export(NodePath) var viewport_path = NodePath("Viewport")
export(NodePath) var screen_mesh_path = NodePath("Sketchfab_model/b6ae7925e5a14d53ae3b84c44e19c313objcleanermaterialmergergles/Object_3")
export(NodePath) var proxy_cam_path = NodePath("Viewport/Camera")
export(NodePath) var hud_label_path = NodePath("Viewport/Hud/CamLabel")
export(NodePath) var prev_btn_path = NodePath("Viewport/Hud/PrevButton")
export(NodePath) var next_btn_path = NodePath("Viewport/Hud/NextButton")

export(Array, NodePath) var source_cams = [
	NodePath("../Cameras/Camera1/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera2/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera3/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera4/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera5/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera6/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera7/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
	NodePath("../Cameras/Camera8/Sketchfab_model/Camerafbx/Object_2/RootNode/Object_4/Skeleton/BoneAttachment/Camera"),
]
export(PoolStringArray) var camera_labels = ["CAM 01", "CAM 02", "CAM 03", "CAM 04", "CAM 05", "CAM 06", "CAM 07", "CAM 08"]
export var current_cam_index = 0

export var active = true
export var viewport_size = Vector2(800, 600)
export var fov_override = 0.0
export(int, "0", "90", "180", "270") var rotation_image = 0
export var mirror_x = false
export var mirror_y = false
export var interact_distance = 6.0     # distance max pour cliquer sur l'écran

# Grésillement
export var static_duration = 0.45      # durée au changement de caméra (secondes)
export var static_strength = 1.0       # force au changement (0 = aucun)
export var idle_grain = 0.03           # léger grain permanent (0 = image propre)

onready var _viewport = get_node_or_null(viewport_path)
onready var _screen = get_node_or_null(screen_mesh_path)
onready var _proxy_cam = get_node_or_null(proxy_cam_path)
onready var passCameraAudio = get_node_or_null("PassCameraAudio")

var _cams = []
var _mat : ShaderMaterial
var _tris = []
var _static = 0.0
var _hud_label : Label
var _prev_btn : Button
var _next_btn : Button

const SCREEN_SHADER = """
shader_type spatial;
render_mode unshaded;
uniform sampler2D screen_tex : hint_albedo;
uniform vec2 uv_min;
uniform vec2 uv_size;
uniform int turn;
uniform bool mirror_x;
uniform bool mirror_y;
uniform float static_amount = 0.0;
uniform float grain = 0.05;

float rand(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 uv = (UV - uv_min) / max(uv_size, vec2(0.001));
	if (turn == 1) uv = vec2(uv.y, 1.0 - uv.x);
	else if (turn == 2) uv = vec2(1.0) - uv;
	else if (turn == 3) uv = vec2(1.0 - uv.y, uv.x);
	if (mirror_x) uv.x = 1.0 - uv.x;
	if (mirror_y) uv.y = 1.0 - uv.y;
	float t = floor(TIME * 30.0);          // 30 images de parasites par seconde
	float line = floor(uv.y * 90.0);

	// Lignes qui se décalent + image qui saute
	uv.x += (rand(vec2(line, t)) - 0.5) * 0.12 * static_amount * step(0.6, rand(vec2(t, line)));
	uv.y = fract(uv.y + (rand(vec2(t, 3.0)) - 0.5) * 0.08 * static_amount);
	uv = clamp(uv, 0.0, 1.0);

	// Couleurs légèrement séparées
	float shift = 0.012 * static_amount;
	vec3 col;
	col.r = texture(screen_tex, clamp(uv + vec2(shift, 0.0), 0.0, 1.0)).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, clamp(uv - vec2(shift, 0.0), 0.0, 1.0)).b;

	// Neige, bande sombre qui descend et lignes de balayage
	float snow = rand(floor(uv * vec2(320.0, 240.0)) + vec2(t));
	col = mix(col, vec3(snow * 0.7), clamp(static_amount * 0.75, 0.0, 0.9));
	col += (snow - 0.5) * grain;
	col *= 1.0 - 0.25 * static_amount * step(0.85, fract(uv.y * 2.0 - TIME * 3.0));
	col *= 0.92 + 0.08 * sin(uv.y * 600.0);
	ALBEDO = clamp(col, 0.0, 1.0);
}
"""

func _ready():
	if not _screen:
		_screen = find_node("Object_3", true, false)

	if not (_viewport and _screen):
		push_error("Terminal : Viewport ou Object_3 introuvable")
		set_process(false)
		return

	_viewport.size = viewport_size
	_viewport.usage = Viewport.USAGE_3D
	_viewport.render_target_v_flip = true
	_viewport.world = get_world()
	set_active(active)

	_setup_hud()
	_reload_cameras()

	if _proxy_cam:
		_proxy_cam.current = true
		_proxy_cam.keep_aspect = Camera.KEEP_HEIGHT

	var rect = _uv_rect(_screen.mesh)
	var shader = Shader.new()
	shader.code = SCREEN_SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = shader
	_mat.set_shader_param("screen_tex", _viewport.get_texture())
	_mat.set_shader_param("uv_min", rect.position)
	_mat.set_shader_param("uv_size", rect.size)
	_mat.set_shader_param("turn", rotation_image)
	_mat.set_shader_param("mirror_x", mirror_x)
	_mat.set_shader_param("mirror_y", mirror_y)
	_screen.material_override = _mat
	_cache_triangles(_screen.mesh, rect)

	if _cams.empty():
		push_warning("Terminal : aucune caméra source valide, HUD actif quand même")
		_update_hud_text()
	else:
		switch_camera(current_cam_index)

# Le script ne déplace RIEN : positions, tailles et polices viennent de ta scène Hud
func _setup_hud():
	_hud_label = get_node_or_null(hud_label_path) as Label
	_prev_btn = get_node_or_null(prev_btn_path) as Button
	_next_btn = get_node_or_null(next_btn_path) as Button
	if not (_hud_label and _prev_btn and _next_btn):
		push_warning("Terminal : CamLabel, PrevButton ou NextButton introuvable sous Viewport/Hud")
	_update_hud_text()

func _reload_cameras():
	_cams.clear()
	for p in source_cams:
		var cam = get_node_or_null(p) as Camera
		if cam:
			_cams.append(cam)

func _get_camera_label(idx : int) -> String:
	if idx >= 0 and idx < camera_labels.size() and camera_labels[idx] != "":
		return camera_labels[idx]
	return "CAM %02d" % (idx + 1)

func _update_hud_text():
	if _hud_label:
		_hud_label.text = _get_camera_label(current_cam_index)

func switch_camera(index):
	if _cams.empty():
		_update_hud_text()
		return
	current_cam_index = wrapi(index, 0, _cams.size())
	var src = _cams[current_cam_index] as Camera
	if _proxy_cam:
		_proxy_cam.cull_mask = src.cull_mask
		_proxy_cam.environment = src.environment
	_update_hud_text()

func prev_camera():
	switch_camera(current_cam_index - 1)
	_play_switch_effect()

func next_camera():
	switch_camera(current_cam_index + 1)
	_play_switch_effect()

func _play_switch_effect():
	_static = static_strength
	if passCameraAudio:
		passCameraAudio.play()

# ---------- Clic sur l'écran 3D ----------
func _input(event):
	if event is InputEventKey and event.pressed and not event.echo:
		if event.scancode == KEY_LEFT:
			prev_camera()
		elif event.scancode == KEY_RIGHT:
			next_camera()
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		var button = _aimed_button()
		if button == _prev_btn and button:
			prev_camera()
		elif button == _next_btn and button:
			next_camera()

func _aimed_button():
	var point = _aimed_point()
	if point == null:
		return null
	for button in [_prev_btn, _next_btn]:
		if button and button.get_global_rect().has_point(point):
			return button
	return null

# Pixel du Viewport visé par le centre de l'écran du joueur (ou null)
func _aimed_point():
	var cam = get_viewport().get_camera()
	if not cam:
		return null
	var center = get_viewport().get_visible_rect().size * 0.5
	var origin = cam.project_ray_origin(center)
	var inv = _screen.global_transform.affine_inverse()
	var from = inv.xform(origin)
	var dir = inv.xform(origin + cam.project_ray_normal(center)) - from

	var best = interact_distance
	var best_uv = null
	for t in _tris:
		var hit = Geometry.ray_intersects_triangle(from, dir, t[0], t[1], t[2])
		if hit == null:
			continue
		var dist = (hit - from).length() / dir.length()
		if dist < best:
			best = dist
			best_uv = _uv_at(hit, t)
	if best_uv == null:
		return null

	# Mêmes transformations que dans le shader
	var uv = best_uv
	if rotation_image == 1:
		uv = Vector2(uv.y, 1.0 - uv.x)
	elif rotation_image == 2:
		uv = Vector2.ONE - uv
	elif rotation_image == 3:
		uv = Vector2(1.0 - uv.y, uv.x)
	if mirror_x:
		uv.x = 1.0 - uv.x
	if mirror_y:
		uv.y = 1.0 - uv.y
	return uv * _viewport.size

func _uv_at(p, t):
	var v0 = t[1] - t[0]
	var v1 = t[2] - t[0]
	var v2 = p - t[0]
	var d00 = v0.dot(v0)
	var d01 = v0.dot(v1)
	var d11 = v1.dot(v1)
	var d20 = v2.dot(v0)
	var d21 = v2.dot(v1)
	var den = d00 * d11 - d01 * d01
	if den == 0.0:
		return t[3]
	var b = (d11 * d20 - d01 * d21) / den
	var c = (d00 * d21 - d01 * d20) / den
	return t[3] * (1.0 - b - c) + t[4] * b + t[5] * c

func _cache_triangles(mesh, rect):
	_tris.clear()
	for s in range(mesh.get_surface_count()):
		var arrays = mesh.surface_get_arrays(s)
		var verts = arrays[Mesh.ARRAY_VERTEX]
		var uvs = arrays[Mesh.ARRAY_TEX_UV]
		if uvs == null:
			continue
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx == null or idx.size() == 0:
			idx = range(verts.size())
		for i in range(0, idx.size() - 2, 3):
			var t = [verts[idx[i]], verts[idx[i + 1]], verts[idx[i + 2]]]
			for k in range(3):
				t.append((uvs[idx[i + k]] - rect.position) / rect.size)
			_tris.append(t)

func _uv_rect(mesh):
	if not mesh:
		return Rect2(0, 0, 1, 1)
	var lo = Vector2(INF, INF)
	var hi = Vector2(-INF, -INF)
	for s in range(mesh.get_surface_count()):
		var arrays = mesh.surface_get_arrays(s)
		if arrays.size() <= Mesh.ARRAY_TEX_UV or arrays[Mesh.ARRAY_TEX_UV] == null:
			continue
		for uv in arrays[Mesh.ARRAY_TEX_UV]:
			lo = Vector2(min(lo.x, uv.x), min(lo.y, uv.y))
			hi = Vector2(max(hi.x, uv.x), max(hi.y, uv.y))
	if hi.x - lo.x <= 0.001 or hi.y - lo.y <= 0.001:
		return Rect2(0, 0, 1, 1)
	return Rect2(lo, hi - lo)

func _process(delta):
	if _mat:
		_static = max(0.0, _static - delta * static_strength / max(static_duration, 0.01))
		_mat.set_shader_param("static_amount", _static)
		_mat.set_shader_param("grain", idle_grain)

	if active:
		var aimed = _aimed_button()
		for button in [_prev_btn, _next_btn]:
			if button:
				button.modulate = Color(1.8, 1.8, 0.6) if button == aimed else Color.white

	if not active or not _proxy_cam or _cams.empty():
		return
	var src = _cams[current_cam_index] as Camera
	var gt = src.global_transform
	_proxy_cam.global_transform = Transform(gt.basis.orthonormalized(), gt.origin)
	_proxy_cam.fov = fov_override if fov_override > 0.0 else src.fov
	_proxy_cam.near = max(src.near, 0.05)
	_proxy_cam.far = src.far

	if _mat:
		_mat.set_shader_param("turn", rotation_image)
		_mat.set_shader_param("mirror_x", mirror_x)
		_mat.set_shader_param("mirror_y", mirror_y)

func set_active(enabled):
	active = enabled
	if _viewport:
		_viewport.render_target_update_mode = Viewport.UPDATE_ALWAYS if enabled else Viewport.UPDATE_DISABLED
