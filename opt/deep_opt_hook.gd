extends RefCounted
## Swaps the 5 world-streaming subsystem scripts on SceneTree.node_added
## (after TldWorld configures node properties and before _ready() runs).
## Lives strictly inside res://mods/tld_frame/opt/ — no .gd.remap or res://addons/ overrides.
static var enabled: bool = true
static var _connected_trees: Dictionary = {}
static var _scripts: Dictionary = {}
static var swaps: int = 0
static var swapped_types: Dictionary = {}

const _MAP := {
	"res://addons/tld_items/tld_cacti.gd": "res://mods/tld_frame/opt/tld_cacti_opt.gd",
	"res://addons/tld_items/tld_billboards.gd": "res://mods/tld_frame/opt/tld_billboards_opt.gd",
	"res://addons/tld_items/tld_buildings.gd": "res://mods/tld_frame/opt/tld_buildings_opt.gd",
	"res://addons/tld_items/tld_villages.gd": "res://mods/tld_frame/opt/tld_villages_opt.gd",
	"res://addons/tld_items/tld_mountains.gd": "res://mods/tld_frame/opt/tld_mountains_opt.gd",
}

static func attach(tree: SceneTree) -> int:
	if tree == null:
		return 0
	if _scripts.is_empty():
		for orig_path: String in _MAP:
			var opt_path: String = _MAP[orig_path]
			if ResourceLoader.exists(opt_path):
				var sc: GDScript = load(opt_path) as GDScript
				if sc != null:
					_scripts[orig_path] = sc
	var tid: int = tree.get_instance_id()
	if not _connected_trees.has(tid):
		_connected_trees[tid] = true
		if not tree.node_added.is_connected(_on_node_added):
			tree.node_added.connect(_on_node_added)
	return _scripts.size()

static func detach(tree: SceneTree) -> void:
	enabled = false
	if tree == null:
		return
	var tid: int = tree.get_instance_id()
	_connected_trees.erase(tid)
	if tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)

static func loaded_count() -> int:
	return _scripts.size()

static func _on_node_added(n: Node) -> void:
	if not is_instance_valid(n) or _scripts.is_empty():
		return
	var sc: Script = n.get_script()
	if sc == null:
		return
	var orig_path: String = sc.resource_path
	if not _scripts.has(orig_path):
		return
	var opt_sc: GDScript = _scripts[orig_path] as GDScript
	if opt_sc == null:
		return
	var saved_props: Dictionary = {}
	for prop: Dictionary in sc.get_script_property_list():
		if (int(prop.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
			var pname: StringName = StringName(prop.get("name", ""))
			if pname != &"":
				saved_props[pname] = n.get(pname)
	n.set_script(opt_sc)
	for pname: StringName in saved_props:
		n.set(pname, saved_props[pname])
	swaps += 1
	swapped_types[orig_path.get_file()] = int(swapped_types.get(orig_path.get_file(), 0)) + 1
