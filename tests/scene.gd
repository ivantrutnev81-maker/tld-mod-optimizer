extends SceneTree

class World extends Node3D:
	var player = Node3D.new()
	var menu_mode = false

class NetMock extends Node:
	var active = false
	func is_online(): return active

class SettingsMock extends Node:
	var vals := {"video/tld_tyre_marks": true}
	var saved_count := 0
	func get_value(k: String, default_v = null):
		return vals.get(k, default_v)
	func set_value(k: String, v):
		vals[k] = v
	func save_now():
		saved_count += 1

func _initialize():
	call_deferred("test")

func key(mod, code):
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	mod._input(e)

func test():
	assert(OS.get_user_data_dir().contains("FrameTest"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://tld_frame"))
	var net := NetMock.new()
	net.name = "Net"
	root.add_child(net)
	var settings := SettingsMock.new()
	settings.name = "Settings"
	root.add_child(settings)

	var w := World.new()
	w.name = "TldWorld"
	w.add_child(w.player)
	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.shadow_enabled = true
	light.directional_shadow_max_distance = 200.0
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	w.add_child(light)
	var body := RigidBody3D.new()
	body.name = "Car"
	body.freeze = true
	w.add_child(body)
	var f = load("res://addons/tld_items/tld_perf.gd").new()
	f.name = "Perf"
	w.add_child(f)
	var j = load("res://addons/tld_items/tld_jerk_meter.gd").new()
	j.name = "JerkMeter"
	w.add_child(j)
	var bb = load("res://addons/tld_items/tld_billboards.gd").new()
	bb.name = "Billboards"
	w.add_child(bb)
	var m0 = load("res://addons/tld_items/tld_mountains.gd").new()
	m0.name = "Rocks"
	w.add_child(m0)
	var m1 = load("res://addons/tld_items/tld_mountains.gd").new()
	m1.name = "BigRocks"
	w.add_child(m1)
	var c0 = load("res://addons/tld_items/tld_cacti.gd").new()
	c0.name = "Cacti"
	w.add_child(c0)
	var c1 = load("res://addons/tld_items/tld_cacti.gd").new()
	c1.name = "Bushes"
	w.add_child(c1)
	var weather := WorldEnvironment.new()
	var env := Environment.new()
	env.ssao_enabled = true
	env.glow_enabled = true
	weather.environment = env
	w.add_child(weather)
	root.add_child(w)
	current_scene = w

	# Seed a 2.1-format config.json (missing deep_opt, with pacing=true) to verify migration compatibility
	var old_cfg := FileAccess.open("user://tld_frame/config.json", FileAccess.WRITE)
	old_cfg.store_string('{"enabled":true,"badge":false,"shadows":2,"effects":false,"lod":false,"tyre_marks":true,"pacing":true}')
	old_cfg.close()

	var source = load("res://addons/tld_optimizer/boot.gd")
	var mod = source.new()
	mod.name = "TldFrame"
	root.add_child(mod)
	await process_frame

	var orig_lod := root.mesh_lod_threshold
	var orig_rate := Engine.physics_ticks_per_second
	mod._check_scene()
	assert(mod.supported and mod.active and not mod.online)
	assert(mod.options.tyre_marks and mod.options.deep_opt and mod.options.pacing)
	assert(mod.snapshot().version == "3.1")
	assert(f.is_processing() and j.is_physics_processing())
	assert(light.directional_shadow_max_distance == mod.CLOSE_DISTANCE)
	assert(light.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL)
	assert(env.glow_enabled and env.ssao_enabled)
	assert(settings.vals["video/tld_tyre_marks"] == false and mod.tyre_saved)

	# Verify deep_opt_hook attaches all 5 scripts and disengages fallback pacing automatically
	assert(mod.pck_loaded and mod.hook_attached and mod.deep_scripts_loaded == 5)
	var hook_stub = load("res://mods/tld_frame/opt/deep_opt_hook.gd")
	assert(mod._is_deep_opt_active() and hook_stub.enabled == true and not mod.pacing_init)

	# Toggle deep_opt OFF via F7 -> hook disabled immediately, fallback pacing re-engages because options.pacing==true
	mod._flip(mod.keys.find("deep_opt"))
	assert(not mod.options.deep_opt and not mod._is_deep_opt_active() and hook_stub.enabled == false and mod.pacing_init)
	assert(is_equal_approx(m0._t, 0.7) and is_equal_approx(m1._t, 1.7))

	# Toggle deep_opt back ON
	mod._flip(mod.keys.find("deep_opt"))
	assert(mod.options.deep_opt and mod._is_deep_opt_active() and hook_stub.enabled == true and not mod.pacing_init)

	# Cycle presets via F7 UI
	assert(not mod.ui.visible)
	key(mod, KEY_F7)
	assert(mod.ui.visible)
	mod.idx = 0
	key(mod, KEY_DOWN)
	key(mod, KEY_ENTER)  # Баланс (pacing becomes false)
	assert(mod._preset_index() == 0 and not mod.options.pacing and mod.options.deep_opt)
	key(mod, KEY_ENTER)  # Экономный
	assert(mod._preset_index() == 1 and not env.glow_enabled and root.mesh_lod_threshold == 2.5)
	key(mod, KEY_ENTER)  # Максимум FPS
	assert(mod._preset_index() == 2 and not light.shadow_enabled and not env.ssao_enabled)
	key(mod, KEY_ENTER)  # Back to Баланс
	assert(mod._preset_index() == 0 and light.shadow_enabled and env.ssao_enabled and root.mesh_lod_threshold == orig_lod)

	# Disable master switch -> restores graphics, tyre_marks, deep_opt hook
	net.active = true
	mod._check_scene()
	assert(mod.online and body.freeze and Engine.physics_ticks_per_second == orig_rate)
	mod._flip(0)
	assert(settings.vals["video/tld_tyre_marks"] == true and not mod.tyre_saved)
	assert(hook_stub.enabled == false and not mod._is_deep_opt_active())
	assert(light.directional_shadow_max_distance == 200.0 and light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	assert(f.is_processing() and j.is_physics_processing())

	# Re-enable and verify exit_tree restores settings & disables hook
	mod._flip(0)
	assert(settings.vals["video/tld_tyre_marks"] == false and hook_stub.enabled == true)
	var before_saves := settings.saved_count
	mod.free()
	assert(settings.vals["video/tld_tyre_marks"] == true and settings.saved_count > before_saves)
	assert(hook_stub.enabled == false and light.directional_shadow_max_distance == 200.0)

	# Verify TldOpt conflict lock
	var next = source.new()
	root.add_child(next)
	next._check_scene()
	assert(next.active)
	var other := Node.new()
	other.name = "TldOpt"
	root.add_child(other)
	next._check_scene()
	assert(not next.supported and not next.active and settings.vals["video/tld_tyre_marks"] == true)
	next.free()
	other.free()

	# Verify corrupt JSON stays read-only
	var c := FileAccess.open("user://tld_frame/config.json", FileAccess.WRITE)
	c.store_string("invalid json")
	c.close()
	var broken = source.new()
	root.add_child(broken)
	assert(broken.read_only)
	broken._flip(0)
	broken.free()
	assert(FileAccess.get_file_as_string("user://tld_frame/config.json") == "invalid json")

	w.free()
	settings.free()
	net.free()
	print("FRAMETIME_TEST_OK")
	quit()
