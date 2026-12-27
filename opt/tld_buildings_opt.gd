extends "res://addons/tld_items/tld_buildings.gd"
const _HK := preload("res://mods/tld_frame/opt/deep_opt_hook.gd")

var _opt_inited: bool = false
var _opt_phase: int = 0
var _opt_saves: Node = null
var _opt_scan_jobs: Array = []
var _opt_scan_pts: Array = []
var _opt_all_pts: Array = []
var _opt_scan_active: bool = false

func _opt_ensure_init() -> void:
	if _opt_inited:
		return
	_opt_inited = true
	_opt_phase = absi(get_instance_id()) % 6
	_t = float(_opt_phase) * 0.08
	_opt_saves = get_node_or_null("/root/Saves")

func _opt_blocking_load() -> bool:
	if not is_instance_valid(_opt_saves):
		_opt_saves = get_node_or_null("/root/Saves")
	return is_instance_valid(_opt_saves) and _opt_saves.has_method("is_loading") and bool(_opt_saves.call("is_loading"))

func _warm_tunnels() -> void:
	if not _HK.enabled:
		super._warm_tunnels()
		return
	if _twarm.is_empty():
		return
	if not _opt_blocking_load() and (Engine.get_process_frames() + _opt_phase) % 6 != 0:
		return
	super._warm_tunnels()

func _loot_step(b: Node3D, plan: Array) -> void:
	if not _HK.enabled or _opt_blocking_load() or BG.covered:
		super._loot_step(b, plan)
		return
	_opt_loot_chunk(b, plan, 0)

func _opt_loot_chunk(b: Node3D, plan: Array, from: int) -> void:
	if not (is_instance_valid(b) and b.is_inside_tree()) or _give == null:
		return
	var budget: int = LOOT_BUDGET_US if _opt_blocking_load() or BG.covered else 1200
	var t0: int = Time.get_ticks_usec()
	var i: int = from
	while i < plan.size():
		var e: Array = plan[i]
		_put(b, e[0], e[1], e[2], e[3] if e.size() > 3 else {})
		i += 1
		if Time.get_ticks_usec() - t0 > budget:
			break
	if i < plan.size():
		_steps.push_front(_opt_loot_chunk.bind(b, plan, i))

func _process(dt: float) -> void:
	if not _HK.enabled:
		_opt_scan_active = false
		_opt_scan_jobs.clear()
		_opt_all_pts.clear()
		super._process(dt)
		return
	_opt_ensure_init()
	_update_markers(dt)
	_reach_ahead()
	_warm_tunnels()
	if _prep and not _prep.is_alive():
		var r: Array = _prep.wait_to_finish()
		_prep = null
		_opt_scan_active = false
		_opt_scan_jobs.clear()
		_opt_all_pts.clear()
		_place(int(_prep_for[0]), _prep_for[1], r[0], r[1])
		return
	if not _steps.is_empty():
		(_steps.pop_front() as Callable).call()
		return
	if _prep:
		return
	if road == null or not is_instance_valid(road) or not road.get("_started"):
		return

	var blocking: bool = _opt_blocking_load() or BG.covered
	if not _opt_scan_active:
		_t -= dt
		if _t > 0.0:
			return
		_t = 0.0 if blocking else 0.6
		_ahead.clear()
		_warm.clear()
		_twarm.clear()
		_waiting = false
		_opt_all_pts.clear()
		_opt_scan_pts.clear()
		_opt_scan_jobs.clear()
		var seen_pos: Array[Vector2] = []
		for v in _viewers():
			var vid: int = (v as Node).get_instance_id() + 7
			var w: Vector3 = FloatingOrigin.to_world_of(self, (v as Node3D).global_position)
			_opt_all_pts.append([vid, w])
			var wp: Vector2 = Vector2(w.x, w.z)
			var dup: bool = false
			for prev_p: Vector2 in seen_pos:
				if prev_p.distance_squared_to(wp) < 22500.0:
					dup = true
					break
			if dup:
				continue
			seen_pos.append(wp)
			_opt_scan_pts.append([vid, w])
		var seen_j: Dictionary = {}
		var sp: float = _spacing()
		for pt: Array in _opt_scan_pts:
			var w: Vector3 = pt[1]
			var k: int = road.call("_nearest", int(pt[0]), w)
			var j0: int = roundi(float(k) / sp)
			for j in range(j0 - MARK_SLOTS, j0 + MARK_SLOTS + 1):
				if j == 0 or _built.has(j) or seen_j.has(j):
					continue
				seen_j[j] = true
				_opt_scan_jobs.append([j, w, k])
		_opt_scan_active = true

	var scan_t0: int = Time.get_ticks_usec()
	while not _opt_scan_jobs.is_empty():
		if not blocking and Time.get_ticks_usec() - scan_t0 >= 2000:
			return
		var job: Array = _opt_scan_jobs.pop_front()
		var j: int = int(job[0])
		if _built.has(j):
			continue
		var w: Vector3 = job[1]
		var k: int = int(job[2])
		if absf(float(_seg_first(j) - k)) * ROAD_SEG < VIEW.m(NEAR):
			_waiting = true
		if _want(j, w):
			_opt_scan_active = false
			_opt_scan_jobs.clear()
			_opt_all_pts.clear()
			return

	_opt_scan_active = false
	_take_down(_opt_all_pts)
	VIEW.only_seen(_built.values(), 40.0)
