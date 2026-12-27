extends "res://addons/tld_items/tld_villages.gd"
const _HK := preload("res://mods/tld_frame/opt/deep_opt_hook.gd")

var _opt_taken: Dictionary = {}
var _opt_saves: Node = null

func _opt_blocking_load() -> bool:
	if not is_instance_valid(_opt_saves):
		_opt_saves = get_node_or_null("/root/Saves")
	return is_instance_valid(_opt_saves) and _opt_saves.has_method("is_loading") and bool(_opt_saves.call("is_loading"))

func _exit_tree() -> void:
	_opt_taken.clear()
	super._exit_tree()

func _warm_tunnels() -> void:
	if not _HK.enabled:
		super._warm_tunnels()
		return
	if _twarm.is_empty():
		return
	if not _opt_blocking_load() and (Engine.get_process_frames() % 6) != 0:
		return
	super._warm_tunnels()

func _process(dt: float) -> void:
	if not _HK.enabled:
		super._process(dt)
		return
	_reach_ahead()
	_warm_tunnels()
	if _prep:
		if not _prep.is_alive():
			var v: Node3D = _prep.wait_to_finish()
			_prep = null
			if v:
				_build_village(_prep_j, v)
		return
	if not _steps.is_empty():
		(_steps.pop_front() as Callable).call()
		return
	_t -= dt
	if _t > 0.0 or road == null or not is_instance_valid(road) or not road.get("_started"):
		return
	_t = 0.5
	VIEW.only_seen(_villages.values(), 300.0)
	if _take_down():
		return
	var blocking: bool = _opt_blocking_load() or BG.covered
	var v_near: float = VIEW.m(VILLAGE_NEAR)
	var s_near: float = v_near + (SIDE_NEAR - VILLAGE_NEAR)
	var seen_pos: Array[Vector2] = []
	for v in _viewers():
		var w: Vector3 = FloatingOrigin.to_world_of(self, (v as Node3D).global_position)
		var wp: Vector2 = Vector2(w.x, w.z)
		var dup: bool = false
		for prev_p: Vector2 in seen_pos:
			if prev_p.distance_squared_to(wp) < 40000.0:
				dup = true
				break
		if dup:
			continue
		seen_pos.append(wp)
		var k: int = road.call("_nearest", (v as Node).get_instance_id() + 13, w)
		var j0: int = roundi(float(k) / EVERY)
		_ahead.clear()
		for j in range(j0 - SLOTS, j0 + SLOTS + 1):
			if j == 0:
				continue
			if not _reached(j * EVERY):
				_ahead.append(j * EVERY)
				continue
			if not junction_ready(j):
				continue
			if not _reached(junction_segment(j)):
				_ahead.append(junction_segment(j))
				continue
			var jn: Dictionary = junction(j)
			if Vector2((jn.at as Vector3).x - w.x, (jn.at as Vector3).z - w.z).length() < s_near and not _roads.has(j):
				_build_road(j, jn)
				return
			var end: Vector3 = village_at(j).origin
			var d: float = Vector2(end.x - w.x, end.z - w.z).length()
			if d < v_near * 1.5 and not _loading.has(j) and not _villages.has(j):
				var paths: Array = _scenes(j)
				for path: String in paths:
					BG.ask(path)
				_loading[j] = paths
			if d < v_near and _loading.has(j) and not _villages.has(j):
				var all_ready: bool = true
				var plist: Array = _loading[j]
				for path: String in plist:
					if BG.state(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
						all_ready = false
						break
				if not all_ready:
					continue
				if blocking:
					var scenes_cov: Dictionary = {}
					for path: String in plist:
						if BG.state(path) == ResourceLoader.THREAD_LOAD_LOADED:
							scenes_cov[path] = BG.take(path)
					_villages[j] = null
					_opt_taken.erase(j)
					_build_village(j, _make(_kind(j), absi(hash([world_seed, j, "plan"])), _gravel(j), scenes_cov))
					return
				# Incremental BG.take() across frames with 1800 us budget.
				var taken: Dictionary = _opt_taken.get(j, {})
				if not _opt_taken.has(j):
					_opt_taken[j] = taken
				var t0: int = Time.get_ticks_usec()
				var pending: bool = false
				for path: String in plist:
					if taken.has(path):
						continue
					if Time.get_ticks_usec() - t0 >= 1800:
						pending = true
						break
					var st: int = BG.state(path)
					if st == ResourceLoader.THREAD_LOAD_LOADED:
						taken[path] = BG.take(path)
					else:
						taken[path] = null
				if pending:
					_t = 0.0
					return
				var scenes: Dictionary = {}
				for pk: String in taken:
					if taken[pk] != null:
						scenes[pk] = taken[pk]
				_opt_taken.erase(j)
				_villages[j] = null
				_prep_j = j
				_prep = Thread.new()
				_prep.start(_make.bind(_kind(j), absi(hash([world_seed, j, "plan"])), _gravel(j), scenes))
				return

func _house_step(j: int, v: Node3D) -> void:
	if not _HK.enabled or _opt_blocking_load() or BG.covered:
		super._house_step(j, v)
		return
	if not is_instance_valid(v) or not v.is_inside_tree():
		_free_houses()
		return
	var t0: int = Time.get_ticks_usec()
	while not _houses.is_empty() and Time.get_ticks_usec() - t0 < 1800:
		var h: Node = _houses.pop_front()
		v.add_child(h)
		Saves.as_made(h)
		_detail(h, v.global_position.y)
	if _houses.is_empty():
		_houses_in(j, v)
	else:
		_steps.push_front(_house_step.bind(j, v))

func _collide_step(v: Node3D) -> void:
	if not _HK.enabled:
		super._collide_step(v)
		return
	if not is_instance_valid(v):
		_todo.clear()
		return
	var budget: int = COLLIDE_BUDGET_US if (_opt_blocking_load() or BG.covered) else 1800
	var t0: int = Time.get_ticks_usec()
	while not _todo.is_empty() and Time.get_ticks_usec() - t0 < budget:
		var x: Variant = _todo.pop_back()
		if x is Array:
			_solid(x[0], x[1], x[2])
		elif is_instance_valid(x):
			_collide_one(x, v)
	if not _todo.is_empty():
		_steps.push_front(_collide_step.bind(v))
