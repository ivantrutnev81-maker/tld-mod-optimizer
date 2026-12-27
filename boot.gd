extends CanvasLayer
## TLD FrameTime 2.1. Reversible render, tyre-marks, and idle-scan pacing tweaks.
const VERSION := "2.1"
const CFG := "user://tld_frame/config.json"
const DEFAULTS := {
	"enabled": true,
	"badge": false,
	"shadows": 2,
	"effects": false,
	"lod": false,
	"tyre_marks": true,
	"pacing": true,
}
const SUN_DISTANCE := 60.0
const CLOSE_DISTANCE := 40.0
const LOD_THRESHOLD := 2.5
const BILLBOARD_INTERVAL := 2.0
const MOUNTAIN_INTERVAL := 2.0
const SHADOW_TITLES := ["Штатно", "До 60 м", "До 40 м, один каскад", "Выкл."]
const CHECK_PERIOD_US := 250000
const PRESETS := [
	{"name": "Баланс", "shadows": 2, "effects": false, "lod": false, "tyre_marks": true, "pacing": true},
	{"name": "Экономный", "shadows": 2, "effects": true, "lod": true, "tyre_marks": true, "pacing": true},
	{"name": "Максимум FPS", "shadows": 3, "effects": true, "lod": true, "tyre_marks": true, "pacing": true},
]

var options := DEFAULTS.duplicate()
var world: Node
var ui: PanelContainer
var badge: Label
var status: Label
var controls: Array[Button] = []
var keys: Array[String] = ["enabled", "preset", "shadows", "effects", "lod", "tyre_marks", "pacing", "badge"]
var captions := ["Оптимизация", "Профиль", "Солнечные тени", "SSAO и свечение", "Детали вдали", "Следы шин", "Пейсинг мира", "Счётчик FPS"]
var idx := 0
var active := false
var renderer := ""
var sun: DirectionalLight3D
var last_us := 0
var last_display := 0
var next_check := 0
var last_ms := 0.0
var measured := PackedFloat32Array()
var frames := 0
var dt_sum := 0.0
var p95 := 0.0
var fps := 0.0
var saved: Dictionary = {}
var last_view: Environment
var online := false
var read_only := false
var net: Node
var settings_node: Node
var pending_write := false
var supported := false
var last_focus := true

# Reversible tyre-marks state (via official /root/Settings)
var tyre_saved := false
var tyre_orig := true

# Reversible idle-scan pacing state (tld_billboards, tld_mountains, tld_cacti phase stagger)
var bb_node: Node
var bb_prev_t := 0.0
var mnt_nodes: Array = []
var mnt_prev_t: Array = []
var cacti_nodes: Array = []
var pacing_init := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 50
	layer = 115
	var e := Engine.get_version_info()
	supported = e.major == 4 and e.minor == 8 and not is_instance_valid(get_node_or_null("/root/TldOpt"))
	renderer = RenderingServer.get_current_rendering_driver_name().to_upper()
	net = get_node_or_null("/root/Net")
	settings_node = get_node_or_null("/root/Settings")
	if FileAccess.file_exists(CFG):
		var parser := JSON.new()
		var obj: Variant = parser.data if parser.parse(FileAccess.get_file_as_string(CFG)) == OK else null
		if obj is Dictionary:
			for k in options:
				if not obj.has(k):
					continue
				var v: Variant = obj.get(k)
				if k == "shadows":
					if (v is float or v is int) and v >= 0 and v < SHADOW_TITLES.size() and v == int(v):
						options[k] = int(v)
				elif v is bool:
					options[k] = v
		else:
			read_only = true
	_build()
	_paint()
	print("[TLD FrameTime] ", VERSION, " active=", supported, " renderer=", RenderingServer.get_current_rendering_method(), " driver=", renderer)
	get_tree().scene_changed.connect(_reset_scene)
	_reset_scene()

func _reset_scene() -> void:
	_restore_all(false)
	world = null
	sun = null
	bb_node = null
	mnt_nodes.clear()
	cacti_nodes.clear()
	active = false
	online = false
	next_check = 0
	last_us = 0
	_clear_stats()

func _exit_tree() -> void:
	_restore_all(true)
	if pending_write:
		_store()

func _restore_all(flush_settings: bool) -> void:
	_restore_graphics()
	_restore_pacing()
	_restore_tyre_marks(flush_settings)

func _clear_stats() -> void:
	frames = 0
	dt_sum = 0.0
	measured.clear()

func _store() -> void:
	if read_only:
		pending_write = false
		return
	var tmp := CFG + ".tmp"
	pending_write = false
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		read_only = true
		return
	var wrote := f.store_string(JSON.stringify(options, "\t") + "\n")
	f.flush()
	var ok := wrote and f.get_error() == OK
	f.close()
	if not ok or DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(CFG)) != OK:
		read_only = true
		push_warning("[TLD FrameTime] Cannot replace config.json")

func _find_pacing_nodes(scene: Node) -> void:
	bb_node = null
	mnt_nodes.clear()
	cacti_nodes.clear()
	if not is_instance_valid(scene):
		return
	var maybe_bb := scene.get_node_or_null("Billboards")
	if is_instance_valid(maybe_bb):
		var bsc: Script = maybe_bb.get_script()
		if bsc != null and bsc.resource_path.ends_with("/tld_billboards.gd"):
			bb_node = maybe_bb
	for ch in scene.get_children():
		if not is_instance_valid(ch):
			continue
		var sc: Script = ch.get_script()
		if sc == null:
			continue
		var sp: String = sc.resource_path
		if bb_node == null and sp.ends_with("/tld_billboards.gd"):
			bb_node = ch
		elif sp.ends_with("/tld_mountains.gd"):
			mnt_nodes.append(ch)
		elif sp.ends_with("/tld_cacti.gd"):
			cacti_nodes.append(ch)

func _check_scene() -> void:
	if not supported:
		return
	if is_instance_valid(get_node_or_null("/root/TldOpt")):
		_reset_scene()
		supported = false
		_paint()
		return
	if not is_instance_valid(settings_node):
		settings_node = get_node_or_null("/root/Settings")
	var scene := get_tree().current_scene
	var ok: bool = is_instance_valid(scene) and scene.name == &"TldWorld" and "player" in scene and is_instance_valid(scene.get("player")) and "menu_mode" in scene and scene.get("menu_mode") == false
	if not ok:
		if active:
			_reset_scene()
		return
	if not active or not is_instance_valid(world) or world != scene:
		_reset_scene()
		active = true
		world = scene
		sun = scene.get_node_or_null("Sun") as DirectionalLight3D
		if not is_instance_valid(sun):
			var g := scene.get_node_or_null("Graphics")
			if is_instance_valid(g) and "sun" in g:
				sun = g.get("sun") as DirectionalLight3D
		_find_pacing_nodes(scene)
	online = is_instance_valid(net) and net.has_method("is_online") and bool(net.call("is_online"))
	if not options.enabled:
		_restore_all(false)
		return
	if options.tyre_marks:
		_apply_tyre_marks()
	elif tyre_saved:
		_restore_tyre_marks(false)
	_graphics_tick()
	if options.pacing:
		if not pacing_init:
			_init_pacing()
	elif pacing_init:
		_restore_pacing()

func _apply_tyre_marks() -> void:
	if tyre_saved or not is_instance_valid(settings_node):
		return
	if not settings_node.has_method("get_value") or not settings_node.has_method("set_value"):
		return
	var cur: Variant = settings_node.call("get_value", "video/tld_tyre_marks", true)
	if cur is bool and cur == true:
		tyre_saved = true
		tyre_orig = true
		settings_node.call("set_value", "video/tld_tyre_marks", false)

func _restore_tyre_marks(flush_settings: bool) -> void:
	if not tyre_saved:
		return
	if is_instance_valid(settings_node) and settings_node.has_method("get_value") and settings_node.has_method("set_value"):
		var cur: Variant = settings_node.call("get_value", "video/tld_tyre_marks", true)
		if cur is bool and cur == false:
			settings_node.call("set_value", "video/tld_tyre_marks", tyre_orig)
			if flush_settings and settings_node.has_method("save_now"):
				settings_node.call("save_now")
	tyre_saved = false

func _init_pacing() -> void:
	if is_instance_valid(world) and (not is_instance_valid(bb_node) or mnt_nodes.is_empty() or cacti_nodes.is_empty()):
		_find_pacing_nodes(world)
	for i in cacti_nodes.size():
		var c: Node = cacti_nodes[i]
		if not is_instance_valid(c):
			continue
		if "_t" in c:
			c.set("_t", 0.05 * float(i + 1))
		if "_far_t" in c:
			c.set("_far_t", 0.05 * float(((i + 5) % 10) + 1))
	mnt_prev_t.clear()
	for i in mnt_nodes.size():
		var mn: Node = mnt_nodes[i]
		if is_instance_valid(mn) and "_t" in mn:
			var st: float = 0.7 + float(i) * 1.0
			mn.set("_t", st)
			mnt_prev_t.append(st)
		else:
			mnt_prev_t.append(0.0)
	if is_instance_valid(bb_node) and "_t" in bb_node:
		bb_prev_t = float(bb_node.get("_t"))
	else:
		bb_prev_t = 0.0
	pacing_init = true

func _pacing_tick() -> void:
	if not active or not options.enabled or not options.pacing or not pacing_init:
		return
	if is_instance_valid(bb_node) and "_t" in bb_node:
		var cur_t: float = float(bb_node.get("_t"))
		if cur_t > bb_prev_t + 0.1:
			var steps: Variant = bb_node.get("_steps") if "_steps" in bb_node else null
			if steps is Array and steps.is_empty():
				bb_node.set("_t", BILLBOARD_INTERVAL)
				cur_t = BILLBOARD_INTERVAL
		bb_prev_t = cur_t
	for i in mnt_nodes.size():
		var mn: Node = mnt_nodes[i]
		if not is_instance_valid(mn) or not ("_t" in mn):
			continue
		var mt: float = float(mn.get("_t"))
		if i < mnt_prev_t.size() and mt > float(mnt_prev_t[i]) + 0.2:
			mn.set("_t", MOUNTAIN_INTERVAL)
			mt = MOUNTAIN_INTERVAL
		if i < mnt_prev_t.size():
			mnt_prev_t[i] = mt

func _restore_pacing() -> void:
	if is_instance_valid(bb_node) and "_t" in bb_node:
		if float(bb_node.get("_t")) > 0.5:
			bb_node.set("_t", 0.5)
	for mn in mnt_nodes:
		if is_instance_valid(mn) and "_t" in mn:
			if float(mn.get("_t")) > 1.0:
				mn.set("_t", 1.0)
	pacing_init = false
	bb_prev_t = 0.0
	mnt_prev_t.clear()

func _set_visual(obj: Object, key: StringName, value: Variant) -> void:
	if not is_instance_valid(obj) or not (key in obj):
		return
	var id := obj.get_instance_id()
	if saved.has(id) and saved[id].has(key):
		return
	var old: Variant = obj.get(key)
	if old == value:
		return
	if not saved.has(id):
		saved[id] = {"ref": weakref(obj)}
	saved[id][key] = [old, value]
	obj.set(key, value)

func _restore_graphics() -> void:
	for item in saved.values():
		var obj: Variant = item.ref.get_ref()
		if not is_instance_valid(obj):
			continue
		for key in item:
			if key == "ref":
				continue
			if obj.get(key) == item[key][1]:
				obj.set(key, item[key][0])
	saved.clear()
	last_view = null

func _graphics_tick() -> void:
	if options.shadows == 0 and not options.effects and not options.lod:
		return
	var vp := get_viewport()
	if not is_instance_valid(vp) or not vp.world_3d:
		return
	var camera := vp.get_camera_3d()
	var env: Environment = vp.world_3d.environment
	if is_instance_valid(camera) and camera.environment:
		env = camera.environment
	if env != last_view:
		_restore_graphics()
		last_view = env
	if options.effects and is_instance_valid(env):
		_set_visual(env, &"ssao_enabled", false)
		_set_visual(env, &"glow_enabled", false)
	if options.shadows > 0 and is_instance_valid(sun) and sun.shadow_enabled:
		if options.shadows == 3:
			_set_visual(sun, &"shadow_enabled", false)
		else:
			var dist := SUN_DISTANCE if options.shadows == 1 else CLOSE_DISTANCE
			if sun.directional_shadow_max_distance > dist:
				_set_visual(sun, &"directional_shadow_max_distance", dist)
			if options.shadows == 2:
				_set_visual(sun, &"directional_shadow_mode", DirectionalLight3D.SHADOW_ORTHOGONAL)
			elif sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS:
				_set_visual(sun, &"directional_shadow_mode", DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS)
	if options.lod and vp.mesh_lod_threshold < LOD_THRESHOLD:
		_set_visual(vp, &"mesh_lod_threshold", LOD_THRESHOLD)

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if now >= next_check:
		_check_scene()
		next_check = now + CHECK_PERIOD_US
		if pending_write:
			_store()
	_pacing_tick()
	if not ui.visible and not badge.visible:
		return
	var focus := DisplayServer.window_is_focused()
	if last_us > 0 and focus == last_focus and now - last_us < 2000000:
		last_ms = (now - last_us) * 0.001
		dt_sum += last_ms
		frames += 1
		if ui.visible:
			measured.append(last_ms)
	else:
		_clear_stats()
	last_focus = focus
	last_us = now
	if now - last_display < 750000 or frames == 0:
		return
	fps = 1000.0 * frames / maxf(dt_sum, 0.01)
	if not measured.is_empty():
		measured.sort()
		p95 = measured[mini(measured.size() - 1, int(measured.size() * 0.95))]
	last_display = now
	_clear_stats()
	_refresh_telemetry()

func snapshot() -> Dictionary:
	return {
		"version": VERSION,
		"active": active,
		"online": online,
		"driver": renderer,
		"adjusted": saved.size(),
		"tyre_saved": tyre_saved,
		"pacing_init": pacing_init,
		"options": options.duplicate(),
		"supported": supported,
	}

func _build() -> void:
	ui = PanelContainer.new()
	ui.position = Vector2(18, 18)
	ui.custom_minimum_size = Vector2(415, 0)
	var s := StyleBoxFlat.new()
	s.bg_color = Color("111a20f5")
	s.border_color = Color("516069")
	s.set_border_width_all(1)
	s.set_corner_radius_all(8)
	s.set_content_margin_all(15)
	ui.add_theme_stylebox_override("panel", s)
	add_child(ui)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 7)
	ui.add_child(v)
	_line(v, "TLD  /  FRAMETIME     " + VERSION, 17, "f4c264")
	status = _line(v, "", 14, "e9eff3")
	v.add_child(HSeparator.new())
	for i in keys.size():
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.add_theme_font_size_override("font_size", 14)
		b.pressed.connect(_flip.bind(i))
		v.add_child(b)
		controls.append(b)
	_line(v, "↑ ↓   Выбрать     Enter   Изменить     F7   Закрыть", 12, "abbac5")
	badge = _line(self, "", 15, "f3f5ef")
	badge.position = Vector2(14, 11)
	badge.add_theme_constant_override("outline_size", 4)
	badge.add_theme_color_override("font_outline_color", Color("101820df"))
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.hide()
	_refresh_telemetry()

func _line(p: Node, txt: String, sz: int, col: String) -> Label:
	var lbl := Label.new()
	lbl.text = txt
	lbl.add_theme_font_size_override("font_size", sz)
	lbl.add_theme_color_override("font_color", Color(col))
	p.add_child(lbl)
	return lbl

func _refresh_telemetry() -> void:
	if not supported:
		status.text = "Режим наблюдения • проверьте сборку и моды"
	else:
		var state := "Сеть" if online else "Одиночная игра"
		if not active:
			state = "Меню"
		var mode := "Вкл." if options.enabled else "Выкл."
		var c := "  •  фон" if not last_focus else ""
		status.text = "%s  •  %s  •  %s%s\n%.0f FPS     Кадр %.1f мс     P95 %.1f мс" % [state, renderer, mode, c, fps, 1000.0 / maxf(fps, 1.0) if fps > 0.0 else 0.0, p95]
		if read_only:
			status.text += "\nНастройки действуют до выхода"
	if badge.visible:
		badge.text = "%.0f FPS    %.1f мс" % [fps, 1000.0 / maxf(1.0, fps) if fps > 0.0 else 0.0]

func _preset_index() -> int:
	for i in PRESETS.size():
		var p: Dictionary = PRESETS[i]
		if options.shadows == p.shadows and options.effects == p.effects and options.lod == p.lod and options.tyre_marks == p.tyre_marks and options.pacing == p.pacing:
			return i
	return -1

func _paint() -> void:
	badge.visible = options.badge and not ui.visible
	for i in controls.size():
		var v: Variant = options.get(keys[i], false)
		var state := "Вкл." if v else "Выкл."
		match keys[i]:
			"preset":
				var profile := _preset_index()
				state = PRESETS[profile].name if profile >= 0 else "Вручную"
			"shadows":
				state = SHADOW_TITLES[int(v)]
			"effects":
				state = "Выкл." if v else "Штатно"
			"lod":
				state = "Упрощены" if v else "Штатно"
			"tyre_marks":
				state = "Выкл." if v else "Штатно"
			"pacing":
				state = "Вкл." if v else "Штатно"
		if (not options.enabled or not supported) and i > 0 and i < keys.size() - 1:
			state = "Штатно"
		if not supported and i == 0:
			state = "Недоступна"
		controls[i].text = ("›  " if i == idx else "   ") + captions[i] + "    " + state
		controls[i].add_theme_color_override("font_color", Color("f4c264" if i == idx else "e3ecef"))
	_refresh_telemetry()

func _flip(i: int) -> void:
	if not supported and keys[i] != "badge":
		return
	if not options.enabled and keys[i] not in ["enabled", "badge"]:
		return
	idx = i
	if keys[i] == "preset":
		var profile: Dictionary = PRESETS[(_preset_index() + 1) % PRESETS.size()]
		for key in ["shadows", "effects", "lod", "tyre_marks", "pacing"]:
			options[key] = profile[key]
	elif keys[i] == "shadows":
		options.shadows = (int(options.shadows) + 1) % SHADOW_TITLES.size()
	else:
		options[keys[i]] = not options[keys[i]]
	if keys[i] != "badge":
		_restore_all(false)
		_clear_stats()
		last_us = 0
		fps = 0.0
		p95 = 0.0
	if keys[i] == "badge":
		last_us = 0
	pending_write = true
	_check_scene()
	_paint()

func _input(e: InputEvent) -> void:
	if not e is InputEventKey or not e.pressed or e.echo:
		return
	var fo := get_viewport().gui_get_focus_owner()
	if fo is LineEdit or fo is TextEdit or e.alt_pressed or e.ctrl_pressed or e.meta_pressed:
		return
	var code: int = e.keycode if e.keycode != KEY_NONE else e.physical_keycode
	if code == KEY_F7 or (code == KEY_ESCAPE and ui.visible):
		if not supported and is_instance_valid(get_node_or_null("/root/TldOpt")):
			return
		ui.visible = not ui.visible
		last_us = 0
		_clear_stats()
		_paint()
	elif not ui.visible:
		return
	elif code == KEY_UP or code == KEY_DOWN:
		idx = posmod(idx + (1 if code == KEY_DOWN else -1), keys.size())
		_paint()
	elif code == KEY_ENTER or code == KEY_KP_ENTER:
		_flip(idx)
	else:
		return
	get_viewport().set_input_as_handled()
