extends "res://addons/tld_items/tld_mountains.gd"
const _HK := preload("res://mods/tld_frame/opt/deep_opt_hook.gd")

var _opt_inited: bool = false

func _process(dt: float) -> void:
	if not _HK.enabled:
		super._process(dt)
		return
	if not _opt_inited:
		_opt_inited = true
		_t = 0.6 if small else 1.3
	super._process(dt)
	if _t > 0.9:
		_t = 1.6
