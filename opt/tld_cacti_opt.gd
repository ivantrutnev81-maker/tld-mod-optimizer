extends "res://addons/tld_items/tld_cacti.gd"
const _HK := preload("res://mods/tld_frame/opt/deep_opt_hook.gd")

const _OPT_RANGE_SQ: float = RANGE * RANGE
const _OPT_SOLID_SQ: float = (SOLID + CELL) * (SOLID + CELL)
const _OPT_NEAR_FRAME_US: int = 1000
const _OPT_NEAR_DEDUP_SQ: float = 225.0
const _OPT_FAR_DEDUP_SQ: float = 62500.0

static var _opt_tree_id: int = 0
static var _opt_near_us: int = -1000000
static var _opt_want_ver: int = 0
static var _opt_shared_want: Dictionary = {}
static var _opt_shared_solid: Dictionary = {}
static var _opt_shared_near: Array[Vector2] = []
static var _opt_shared_avoid: Array = []

static var _opt_far_us: int = -1000000
static var _opt_far_ver: int = 0
static var _opt_shared_far_want: Dictionary = {}
static var _opt_shared_far_near: Array[Vector2] = []
static var _opt_shared_far_range: float = -1.0

static var _opt_q_frame: int = -1
static var _opt_q_used_us: int = 0
static var _opt_q_rr: int = 0

static var _opt_far_last_frame: int = -10
static var _opt_far_rr: int = 0

static var _opt_inst_seq: int = 0
var _opt_inited: bool = false
var _opt_slot: int = 0
var _opt_seen_ver: int = -1
var _opt_my_near_ver: int = -1
var _opt_my_far_ver: int = -1
var _opt_saves: Node = null

func _opt_ensure_init() -> void:
	if _opt_inited:
		return
	_opt_inited = true
	_opt_slot = _opt_inst_seq % 10
	_opt_inst_seq += 1
	_t = float(_opt_slot) * 0.05
	_far_t = float((_opt_slot + 5) % 10) * 0.1
	_opt_saves = get_node_or_null("/root/Saves")

func _opt_blocking_load() -> bool:
	if not is_instance_valid(_opt_saves):
		_opt_saves = get_node_or_null("/root/Saves")
	return is_instance_valid(_opt_saves) and _opt_saves.has_method("is_loading") and bool(_opt_saves.call("is_loading"))

func _opt_check_tree_reset() -> void:
	var tid: int = get_tree().get_instance_id() if get_tree() != null else 0
	if tid != _opt_tree_id:
		_opt_tree_id = tid
		_opt_near_us = -1000000
		_opt_far_us = -1000000
		_opt_shared_want = {}
		_opt_shared_solid = {}
		_opt_shared_near = []
		_opt_shared_avoid = []
		_opt_shared_far_want = {}
		_opt_shared_far_near = []
		_opt_shared_far_range = -1.0
		_opt_want_ver += 1
		_opt_far_ver += 1
		_opt_q_frame = -1
		_opt_q_used_us = 0
		_opt_far_last_frame = -10

func _process(dt: float) -> void:
	if not _HK.enabled:
		super._process(dt)
		return
	_opt_ensure_init()
	if _opt_blocking_load():
		super._process(dt)
		return
	if _mesh == null:
		return
	_opt_check_tree_reset()
	if _forest_seen != Forest.version:
		_forest_seen = Forest.version
		if FOREST_PER_HA >= 0.0:
			for k: Vector2i in _cells.keys():
				_drop(k)
			for fk: Vector2i in _far.keys():
				_far.erase(fk)
				_far_dirty[_far_block_of(fk)] = true
	_draw_blocks()
	_draw_far_blocks()
	_far_tick(dt)
	_pressing_tick()

	var f: int = Engine.get_process_frames()
	if _opt_q_frame != f:
		_opt_q_frame = f
		_opt_q_used_us = 0
		_opt_q_rr = (_opt_q_rr + 1) % 10

	if not _queue.is_empty():
		var gen = _generator()
		if gen != null:
			# 1) Never throttle solid-range cells (0..SOLID+CELL).
			var s0_budget: int = _share(0, BUDGET_US)
			var st_q0: int = Time.get_ticks_usec()
			while not _queue.is_empty() and _solid_want.has(_queue.back()) and Time.get_ticks_usec() - st_q0 < s0_budget:
				var sk0: Vector2i = _queue.pop_back()
				if _cells.has(sk0) or not _want.has(sk0):
					continue
				_cells[sk0] = {"list": _place(sk0, gen)}
				_show(sk0)
				_solid(sk0, true)
			# 2) Shared frame budget for non-solid visual cells (90m..450m).
			if not _queue.is_empty() and _opt_q_used_us < _OPT_NEAR_FRAME_US:
				var allow: int = maxi(_OPT_NEAR_FRAME_US - _opt_q_used_us, 0)
				if _opt_slot != _opt_q_rr:
					allow = mini(allow, 250)
				var t0: int = Time.get_ticks_usec()
				while not _queue.is_empty() and Time.get_ticks_usec() - t0 < allow:
					var k: Vector2i = _queue.pop_back()
					if _cells.has(k) or not _want.has(k):
						continue
					_cells[k] = {"list": _place(k, gen)}
					_show(k)
					_solid(k, _solid_want.has(k))
				_opt_q_used_us += Time.get_ticks_usec() - t0

	# Full priority for near collision creation so gameplay physics stay intact.
	if not _solid_queue.is_empty():
		var s_budget: int = _share(1, SOLID_BUDGET_US)
		var st0: int = Time.get_ticks_usec()
		while not _solid_queue.is_empty() and Time.get_ticks_usec() - st0 < s_budget:
			var sk: Vector2i = _solid_queue.pop_back()
			if _cells.has(sk) and _solid_want.has(sk):
				_solid(sk, true)

	_t -= dt
	if _t > 0.0:
		return
	_t = 0.5

	var now_us: int = Time.get_ticks_usec()
	if _opt_near_us < 0 or now_us - _opt_near_us >= 500000:
		var want: Dictionary = {}
		var solid: Dictionary = {}
		var near: Array[Vector2] = []
		var r: int = ceili(RANGE / CELL)
		for v in _viewers():
			var w: Vector3 = FloatingOrigin.to_world_of(self, (v as Node3D).global_position)
			var wp: Vector2 = Vector2(w.x, w.z)
			var dup: bool = false
			for prev_p: Vector2 in near:
				if prev_p.distance_squared_to(wp) < _OPT_NEAR_DEDUP_SQ:
					dup = true
					break
			if dup:
				continue
			near.append(wp)
			var c: Vector2i = Vector2i(floori(w.x / CELL), floori(w.z / CELL))
			for dz in range(-r, r + 1):
				var cz: float = (float(c.y + dz) + 0.5) * CELL - w.z
				var cz2: float = cz * cz
				if cz2 >= _OPT_RANGE_SQ:
					continue
				for dx in range(-r, r + 1):
					var cx: float = (float(c.x + dx) + 0.5) * CELL - w.x
					var d2: float = cx * cx + cz2
					if d2 < _OPT_RANGE_SQ:
						var k2: Vector2i = Vector2i(c.x + dx, c.y + dz)
						want[k2] = true
						if d2 < _OPT_SOLID_SQ:
							solid[k2] = true
		var same_want: bool = want.size() == _opt_shared_want.size() and _opt_shared_want.has_all(want.keys()) and solid.size() == _opt_shared_solid.size() and _opt_shared_solid.has_all(solid.keys())
		_opt_shared_want = want
		_opt_shared_solid = solid
		_opt_shared_near = near
		_opt_shared_avoid = _avoid_points()
		_opt_near_us = now_us
		if not same_want or _opt_want_ver == 0:
			_opt_want_ver += 1

	if _opt_my_near_ver == _opt_want_ver and _queue.is_empty() and _solid_queue.is_empty():
		return
	_opt_my_near_ver = _opt_want_ver

	_want = _opt_shared_want
	_solid_want = _opt_shared_solid
	_avoid = _opt_shared_avoid
	var near_pts: Array[Vector2] = _opt_shared_near

	_queue.clear()
	for k: Vector2i in _want:
		if not _cells.has(k):
			_queue.append(k)
	if _queue.size() > 1:
		_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return _near_d(a, near_pts) > _near_d(b, near_pts))

	_solid_queue.clear()
	for k: Vector2i in _cells.keys():
		if not _want.has(k):
			_drop(k)
		elif not _solid_want.has(k):
			if (_cells[k] as Dictionary).get("body") != null:
				_solid(k, false)
		elif (_cells[k] as Dictionary).get("body") == null:
			_solid_queue.append(k)
	if _solid_queue.size() > 1:
		_solid_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return _near_d(a, near_pts) > _near_d(b, near_pts))

func _far_tick(dt: float) -> void:
	if not _HK.enabled:
		super._far_tick(dt)
		return
	if _opt_blocking_load():
		super._far_tick(dt)
		return
	var gen = _generator()
	if gen == null:
		return
	# Throttle far-queue across all 10 instances to at most 1 sub-cell every 2 frames.
	var f: int = Engine.get_process_frames()
	var delta_f: int = f - _opt_far_last_frame
	if not _far_queue.is_empty() and delta_f >= 2 and (_opt_slot == _opt_far_rr or delta_f >= 4):
		_opt_far_last_frame = f
		_opt_far_rr = (_opt_slot + 1) % 10
		var n: int = int(FAR_CELL / CELL)
		while not _far_queue.is_empty():
			var fk: Vector2i = _far_queue.back()
			if not _far_want.has(fk):
				_far_queue.pop_back()
				continue
			var fd: Dictionary = _far.get(fk, {})
			if fd.is_empty():
				fd = {"list": [], "sub": 0, "done": false}
				_far[fk] = fd
			var sub: int = int(fd.sub)
			var k: Vector2i = Vector2i(fk.x * n + sub % n, fk.y * n + sub / n)
			for e in _place(k, gen, true):
				if e.size() > 2 or _r(k, 900, (fd.list as Array).size()) < FAR_KEEP:
					(fd.list as Array).append([k, e[0], e[1]])
			fd.sub = sub + 1
			if int(fd.sub) >= n * n:
				fd.done = true
				_far_queue.pop_back()
				_far_show(fk)
			break

	_far_t -= dt
	if _far_t > 0.0:
		return
	_far_t = 1.0

	var now_us: int = Time.get_ticks_usec()
	var far_r: float = VIEW.pieces(FAR_RANGE, FAR_CELL * 0.5)
	var far_r_sq: float = far_r * far_r
	if _opt_far_us < 0 or now_us - _opt_far_us >= 1000000 or not is_equal_approx(far_r, _opt_shared_far_range):
		var want: Dictionary = {}
		var near: Array[Vector2] = []
		var r: int = ceili(far_r / FAR_CELL)
		for v in _viewers():
			var w: Vector3 = FloatingOrigin.to_world_of(self, (v as Node3D).global_position)
			var wp: Vector2 = Vector2(w.x, w.z)
			var dup: bool = false
			for prev_p: Vector2 in near:
				if prev_p.distance_squared_to(wp) < _OPT_FAR_DEDUP_SQ:
					dup = true
					break
			if dup:
				continue
			near.append(wp)
			var c: Vector2i = Vector2i(floori(w.x / FAR_CELL), floori(w.z / FAR_CELL))
			for dz in range(-r, r + 1):
				for dx in range(-r, r + 1):
					var fk2: Vector2i = c + Vector2i(dx, dz)
					var m: Vector2 = (Vector2(fk2) + Vector2(0.5, 0.5)) * FAR_CELL
					if m.distance_squared_to(wp) < far_r_sq:
						want[fk2] = true
		var same_far: bool = want.size() == _opt_shared_far_want.size() and _opt_shared_far_want.has_all(want.keys())
		_opt_shared_far_want = want
		_opt_shared_far_near = near
		_opt_shared_far_range = far_r
		_opt_far_us = now_us
		if not same_far or _opt_far_ver == 0:
			_opt_far_ver += 1

	if _opt_my_far_ver != _opt_far_ver:
		_opt_my_far_ver = _opt_far_ver
		_far_want = _opt_shared_far_want
		var fnear: Array[Vector2] = _opt_shared_far_near
		for fk: Vector2i in _far.keys():
			if not _far_want.has(fk):
				_far.erase(fk)
				_far_dirty[_far_block_of(fk)] = true

		_far_queue.clear()
		for fk: Vector2i in _far_want:
			if not _far.has(fk) or not bool((_far[fk] as Dictionary).done):
				_far_queue.append(fk)
		if _far_queue.size() > 1:
			_far_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				var ma: Vector2 = (Vector2(a) + Vector2(0.5, 0.5)) * FAR_CELL
				var mb: Vector2 = (Vector2(b) + Vector2(0.5, 0.5)) * FAR_CELL
				var da: float = INF
				var db: float = INF
				for p in fnear:
					da = minf(da, ma.distance_squared_to(p))
					db = minf(db, mb.distance_squared_to(p))
				return da > db)

	if _opt_seen_ver != _opt_want_ver:
		_opt_seen_ver = _opt_want_ver
		var n2: int = int(FAR_CELL / CELL)
		var touched: Dictionary = {}
		for k: Vector2i in _want:
			touched[Vector2i(floori(float(k.x) / n2), floori(float(k.y) / n2))] = true
		for fk: Vector2i in _far:
			var fd2: Dictionary = _far[fk]
			if bool(fd2.done) and (touched.has(fk) or bool(fd2.get("had_near", false))):
				fd2.had_near = touched.has(fk)
				_far_show(fk)
