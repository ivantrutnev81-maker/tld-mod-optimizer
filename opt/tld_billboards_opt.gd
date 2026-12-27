extends "res://addons/tld_items/tld_billboards.gd"
const _HK := preload("res://mods/tld_frame/opt/deep_opt_hook.gd")

var _opt_base_ready: bool = false
var _opt_base_asked: bool = false
var _opt_base_paths: Array[String] = []
var _opt_loot_asked: Dictionary = {}
var _opt_place_cache: Dictionary = {}
var _opt_seed_seen: int = -1

func _preloaded() -> bool:
	if not _HK.enabled:
		return super._preloaded()
	if _opt_base_ready:
		return true
	if not _opt_base_asked:
		_opt_base_asked = true
		var candidates: Array[String] = []
		for f: String in POSTERS:
			candidates.append(DIR + f)
		candidates.append(STEEL)
		for sv in STEEL_TEX.values():
			candidates.append(str(sv))
		for p: String in candidates:
			if ResourceLoader.exists(p) and not _held.has(p):
				_held[p] = null
				_opt_base_paths.append(p)
				BG.ask(p)
	if not _pool_asked:
		_make_pool()
		if not _pool.is_empty():
			_pool_asked = true

	var t0: int = Time.get_ticks_usec()
	var ready: bool = true
	for p: String in _opt_base_paths:
		if _held.get(p) != null:
			continue
		if Time.get_ticks_usec() - t0 >= 1500:
			ready = false
			break
		var st: int = BG.state(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			ready = false
		elif st == ResourceLoader.THREAD_LOAD_LOADED:
			_held[p] = BG.take(p)
		else:
			_held[p] = false
	if ready:
		_opt_base_ready = true
	return ready

func _opt_loot_ready(k: int) -> bool:
	if _pool.is_empty():
		_make_pool()
	if _pool.is_empty():
		return true
	var paths: Array = []
	var n: int = LOOT_MIN + int(_rand(k, 2) * float(LOOT_MAX - LOOT_MIN + 1)) % (LOOT_MAX - LOOT_MIN + 1)
	for i in n:
		var p: String = str(_pool[int(_rand(k, 10 + i) * float(_pool.size())) % _pool.size()])
		if not paths.has(p) and ResourceLoader.exists(p):
			paths.append(p)
	if not _opt_loot_asked.has(k):
		_opt_loot_asked[k] = true
		for p_v in paths:
			var p: String = str(p_v)
			if not _held.has(p):
				_held[p] = null
				BG.ask(p)
	var t0: int = Time.get_ticks_usec()
	var all_ok: bool = true
	for p_v in paths:
		var p: String = str(p_v)
		if _held.get(p) != null:
			continue
		if Time.get_ticks_usec() - t0 >= 1500:
			all_ok = false
			break
		var st: int = BG.state(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			all_ok = false
		elif st == ResourceLoader.THREAD_LOAD_LOADED:
			_held[p] = BG.take(p)
		else:
			_held[p] = false
	return all_ok

func place_of(k: int) -> Variant:
	if not _HK.enabled:
		return super.place_of(k)
	if _opt_seed_seen != world_seed:
		_opt_seed_seen = world_seed
		_opt_place_cache.clear()
		_opt_loot_asked.clear()
	if _opt_place_cache.has(k):
		return _opt_place_cache[k]
	var res: Variant = super.place_of(k)
	_opt_place_cache[k] = res
	return res

func _process(dt: float) -> void:
	if not _HK.enabled:
		super._process(dt)
		return
	if not _steps.is_empty():
		(_steps.pop_front() as Callable).call()
		return
	_t -= dt
	if _t > 0.0 or road == null or not is_instance_valid(road) or not road.get("_started"):
		return
	_t = 1.0
	if _scene == null:
		if BG.state(MODEL) != ResourceLoader.THREAD_LOAD_LOADED:
			_t = 0.05
			return
		_scene = BG.take(MODEL) as PackedScene
	if not _preloaded():
		_t = 0.05
		return
	var want: Dictionary = {}
	var near_d: float = VIEW.m(NEAR)
	var far_d: float = near_d + (FAR - NEAR)
	var span: int = ceili(far_d / (float(EVERY) * 100.0)) + 1
	for v in _viewers():
		var w: Vector3 = FloatingOrigin.to_world_of(self, (v as Node3D).global_position)
		var k0: int = roundi(float(road.call("_nearest", (v as Node).get_instance_id() + 11, w)) / float(EVERY))
		for k in range(k0 - span, k0 + span + 1):
			var at: Variant = place_of(k)
			if at == null:
				continue
			var xf: Transform3D = at as Transform3D
			var d: float = Vector2(xf.origin.x - w.x, xf.origin.z - w.z).length()
			if d < near_d or (d < far_d and _built.has(k)):
				want[k] = xf
	VIEW.only_seen(_built.values(), 0.0)
	for k in _built.keys():
		if not want.has(k):
			if is_instance_valid(_built[k]):
				(_built[k] as Node).queue_free()
			_built.erase(k)
			_opt_loot_asked.erase(k)
	for k in want:
		if not _built.has(k):
			if not _opt_loot_ready(int(k)):
				_t = 0.05
				return
			_build(int(k), want[k])
			return
