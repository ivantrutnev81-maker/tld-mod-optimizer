"""Build pure res://mods/tld_frame/ mod.pck directly from boot.gd and deep_src/.

No .gd.remap files, no res://addons/ overrides, and no extracted game files.
Compatible with both TLD Library (replace_files=false, strict res://mods/tld_frame/ check)
and the standalone Windows installer.
"""
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BOOT_GD = ROOT / "addons" / "tld_optimizer" / "boot.gd"
DEEP_SRC = ROOT / "addons" / "tld_optimizer" / "deep_src"
PACK_STAGE = ROOT / "tools" / "_pck_stage"
OUT_PCK = ROOT / "addons" / "tld_optimizer" / "mod.pck"
LEGACY_PCK = ROOT / "addons" / "tld_optimizer" / "tld_deep_opt.pck"
GODOT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(r"C:\Games\Godot_4.8\Godot_v4.8-stable_win64_console.exe")

SCRIPTS = [
    "deep_opt_hook.gd",
    "tld_cacti_opt.gd",
    "tld_billboards_opt.gd",
    "tld_buildings_opt.gd",
    "tld_villages_opt.gd",
    "tld_mountains_opt.gd",
]


def main() -> None:
    assert BOOT_GD.is_file(), f"Missing {BOOT_GD}"
    assert DEEP_SRC.is_dir(), f"Missing {DEEP_SRC}"
    if PACK_STAGE.exists():
        shutil.rmtree(PACK_STAGE)
    PACK_STAGE.mkdir(parents=True)

    entries = [("res://mods/tld_frame/boot.gd", BOOT_GD)]
    for name in SCRIPTS:
        src_p = DEEP_SRC / name
        assert src_p.is_file(), f"Missing {src_p}"
        entries.append((f"res://mods/tld_frame/opt/{name}", src_p))

    if OUT_PCK.exists():
        OUT_PCK.unlink()
    if LEGACY_PCK.exists():
        LEGACY_PCK.unlink()

    packer = PACK_STAGE / "pack.gd"
    lines = [
        "extends SceneTree",
        "func _initialize():",
        "\tvar p := PCKPacker.new()",
        f'\tassert(p.pck_start("{OUT_PCK.as_posix()}") == OK)',
    ]
    for rp, fp in entries:
        lines.append(f'\tassert(p.add_file("{rp}", "{fp.as_posix()}") == OK)')
    lines += ["\tassert(p.flush() == OK)", f'\tprint("[PACK_V3] OK entries={len(entries)}")', "\tquit(0)"]
    packer.write_text("\n".join(lines), encoding="utf-8", newline="\n")

    try:
        r = subprocess.run([str(GODOT), "--headless", "--script", str(packer)], capture_output=True, text=True)
        print(r.stdout.strip())
        if r.returncode != 0:
            print(r.stderr)
            sys.exit(r.returncode)
    finally:
        if PACK_STAGE.exists():
            shutil.rmtree(PACK_STAGE)

    print(f"Built {OUT_PCK} ({OUT_PCK.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
