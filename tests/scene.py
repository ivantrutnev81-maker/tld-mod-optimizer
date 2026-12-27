"""Runs Godot 4.8 headless checks against mock nodes for FrameTime 3.1."""
import tempfile
import sys
import os
import subprocess
import shutil
from pathlib import Path

src = Path(__file__).resolve().parents[1]
editor = sys.argv[1] if len(sys.argv) > 1 else os.environ.get('GODOT_PATH', r'C:\Games\Godot_4.8\Godot_v4.8-stable_win64_console.exe')
with tempfile.TemporaryDirectory(prefix='FrameTest-') as temp:
    d = Path(temp)
    game = d / 'game'
    fixtures = game / 'addons' / 'tld_items'
    mod_opt = game / 'mods' / 'tld_frame' / 'opt'
    fixtures.mkdir(parents=True)
    mod_opt.mkdir(parents=True)
    shutil.copytree(src / 'addons' / 'tld_optimizer', game / 'addons' / 'tld_optimizer')
    (game / 'project.godot').write_text(
        'config_version=5\n[application]\nconfig/name="FrameTest"\n[rendering]\nrenderer/rendering_method="forward_plus"\n',
        encoding='utf-8',
    )
    (fixtures / 'tld_perf.gd').write_text('extends Node\nvar _probe_on=false\nvar _label:Label\nfunc _process(_d):pass\n', encoding='utf-8')
    (fixtures / 'tld_jerk_meter.gd').write_text('extends Node\nfunc _process(_d):pass\nfunc _physics_process(_d):pass\n', encoding='utf-8')
    (fixtures / 'tld_billboards.gd').write_text('extends Node3D\nvar _t := 0.5\nvar _steps := []\n', encoding='utf-8')
    (fixtures / 'tld_mountains.gd').write_text('extends Node3D\nvar _t := 1.0\n', encoding='utf-8')
    (fixtures / 'tld_cacti.gd').write_text('extends Node3D\nvar _t := 0.25\nvar _far_t := 0.25\n', encoding='utf-8')
    (mod_opt / 'deep_opt_hook.gd').write_text(
        'extends RefCounted\nstatic var enabled: bool = true\nstatic var swapped_types := {}\nstatic func attach(_t) -> int: return 5\nstatic func detach(_t) -> void: enabled = false\n',
        encoding='utf-8',
    )
    shutil.copy2(src / 'tests' / 'scene.gd', game / 'test.gd')
    for args in [['--check-only', '--script', 'res://addons/tld_optimizer/boot.gd'], ['--quit-after', '45', '--script', 'res://test.gd']]:
        p = subprocess.run(
            [editor, '--headless', '--path', str(game)] + args,
            env=dict(os.environ, APPDATA=str(d), LOCALAPPDATA=str(d)),
            cwd=game, timeout=15, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding='utf-8', errors='replace',
        )
        print(p.stdout)
        assert p.returncode == 0 and 'SCRIPT ERROR' not in p.stdout and 'ERROR:' not in p.stdout
        if '--quit-after' in args:
            assert 'FRAMETIME_TEST_OK' in p.stdout
