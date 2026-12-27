"""Isolated live verification of FrameTime 3.1 against TheLongDrive.exe.
Verifies BOTH:
  1) Clean TLD Library load (replace_files=false, NO standalone TldFrame installed),
     confirming all 5 world-streaming scripts swap from res://mods/tld_frame/opt/,
     F7 toggle/restore works, and zero SCRIPT ERROR occur.
  2) Standalone EXE upgrade (3.0 -> 3.1, cleaning stale tld_deep_opt.pck) and rollback.
"""
import base64
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

SRC = Path(__file__).resolve().parents[1]
GAME_DIR = Path(sys.argv[1]) if len(sys.argv) > 1 else SRC.parents[1]
EXE = GAME_DIR / "TheLongDrive.exe"
SETUP = SRC / "dist" / "TLD_FrameTime_3.1_Setup.exe"
LIB_BOOT = SRC.parent / "TldLibrary" / "addons" / "tld_library" / "boot.gd"
PCK_FILE = SRC / "addons" / "tld_optimizer" / "mod.pck"
MOD_JSON = SRC / "dist" / "mod.json"


def is_game_running() -> bool:
    out = subprocess.check_output(
        ["tasklist.exe", "/FI", "IMAGENAME eq TheLongDrive.exe", "/FO", "CSV", "/NH"],
        creationflags=subprocess.CREATE_NO_WINDOW,
    ).decode("utf-8", errors="replace").lower()
    return "thelongdrive.exe" in out


def digest_b64(b: bytes) -> str:
    return base64.b64encode(hashlib.sha256(b).digest()).decode("ascii")


def run_game(appdata: Path, local: Path, log_p: Path, out_p: Path, timeout: int = 120) -> int:
    env = dict(os.environ, APPDATA=str(appdata), LOCALAPPDATA=str(local))
    args = [
        str(EXE), "--headless", "--audio-driver", "Dummy",
        "--log-file", str(log_p), "--max-fps", "60",
    ]
    with out_p.open("wb") as f:
        p = subprocess.Popen(args, cwd=str(GAME_DIR), env=env, stdout=f, stderr=subprocess.STDOUT)
        try:
            return p.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait(timeout=5)
            return -999


def test_library_clean_profile() -> None:
    print("=== TEST 1: Clean profile via TLD Library (no standalone FrameTime) ===")
    assert LIB_BOOT.is_file() and PCK_FILE.is_file() and MOD_JSON.is_file()
    pck_bytes = PCK_FILE.read_bytes()
    pck_sha = hashlib.sha256(pck_bytes).hexdigest()
    mod_info = json.loads(MOD_JSON.read_text(encoding="utf-8"))
    assert mod_info["sha256"] == pck_sha

    with tempfile.TemporaryDirectory(prefix="tld_ft31_lib_") as tmp:
        root = Path(tmp)
        appdata = root / "appdata"
        local = root / "local"
        tld = appdata / "TLD"
        (tld / "tld_library").mkdir(parents=True)
        local.mkdir(parents=True)
        shutil.copy2(LIB_BOOT, tld / "tld_library" / "boot.gd")

        # Install mod package into TLD Library's strict mods/tld_frame/<sha>/ layout
        pkg_dir = tld / "mods" / "tld_frame" / pck_sha
        pkg_dir.mkdir(parents=True)
        (pkg_dir / "mod.pck").write_bytes(pck_bytes)
        (pkg_dir / "mod.json").write_text(json.dumps(mod_info, indent=2), encoding="utf-8")

        # Plant a broken decoy user://tld_frame/tld_deep_opt.pck to prove Library mode NEVER touches it!
        (tld / "tld_frame").mkdir(parents=True)
        (tld / "tld_frame" / "tld_deep_opt.pck").write_bytes(b"CORRUPT_LEGACY_DECOY")

        state = {
            "sources": ["https://raw.githubusercontent.com/ivantrutnev81-maker/tld-mods-catalog/main/catalog.json"],
            "installed": {
                "tld_frame": {
                    "version": "3.1.0",
                    "sha": pck_sha,
                    "enabled": True,
                    "repo": "ivantrutnev81-maker/tld-mod-optimizer",
                    "dependencies": [],
                    "info": {
                        "id": "tld_frame",
                        "name": "TLD FrameTime",
                        "author": "ivantrutnev81-maker",
                        "repo": "ivantrutnev81-maker/tld-mod-optimizer",
                        "short_description": "Test",
                        "description": "Test",
                        "tags": ["FPS"],
                        "icon_url": "https://raw.githubusercontent.com/ivantrutnev81-maker/tld-mod-optimizer/main/screenshots/icon.png",
                        "screenshots": [],
                        "game_branch": "new-test",
                        "version": "3.1.0",
                        "sha256": pck_sha,
                    },
                }
            },
        }
        (tld / "mods_state.json").write_text(json.dumps(state, indent=2), encoding="utf-8")
        (tld / "settings.cfg").write_text("[network]\nsteam_used=false\n[video]\ntld_tyre_marks=true\n", encoding="utf-8")

        verifier_gd = """extends Node
func _ready() -> void:
\tif not ("tld_ft31_lib_" in OS.get_user_data_dir().replace("\\\\", "/").to_lower()):
\t\tget_tree().quit(99); return
\tcall_deferred("_run")
func _wait_f(n: int) -> void:
\tfor _i in n: await get_tree().process_frame
func _run() -> void:
\tawait _wait_f(20)
\tvar lib := get_node_or_null("/root/TldLibrary")
\tvar ft: Node = lib.active.get("tld_frame") if is_instance_valid(lib) else null
\tif not is_instance_valid(ft):
\t\tpush_error("Mod_tld_frame not loaded by TldLibrary! faults=" + str(lib.faults if is_instance_valid(lib) else {}))
\t\tget_tree().quit(11); return
\t# Start a real new game world from main menu
\tvar menu := get_node_or_null("/root/Menu")
\tvar t0 := Time.get_ticks_msec()
\twhile Time.get_ticks_msec() - t0 < 25000:
\t\tif is_instance_valid(menu) and menu.has_method("is_main_menu") and menu.is_main_menu():
\t\t\tvar cs := get_tree().current_scene
\t\t\tif is_instance_valid(cs) and (not ("_up" in cs) or cs.get("_up") == true):
\t\t\t\tbreak
\t\tawait get_tree().process_frame
\tawait _wait_f(10)
\tprint("[VERIFY31_LIB] calling Menu.start_game()")
\tif is_instance_valid(menu) and menu.has_method("start_game"):
\t\tmenu.call("start_game")
\tvar w: Node = null
\tt0 = Time.get_ticks_msec()
\twhile Time.get_ticks_msec() - t0 < 60000:
\t\tawait get_tree().process_frame
\t\tvar cur := get_tree().current_scene
\t\tif is_instance_valid(cur) and cur.name == &"TldWorld" and "player" in cur and is_instance_valid(cur.get("player")) and cur.get("menu_mode") == false:
\t\t\tw = cur
\t\t\tbreak
\tawait _wait_f(40)
\tft.call("_check_scene")
\tvar snap_on: Dictionary = ft.call("snapshot")
\tvar att := {}
\tif is_instance_valid(w):
\t\tfor nm: String in ["Billboards", "Villages", "Buildings", "Towers", "WaterTowers", "Shacks", "Cacti", "Mountains", "Rocks"]:
\t\t\tvar nd := w.get_node_or_null(nm)
\t\t\tif is_instance_valid(nd) and nd.get_script() != null:
\t\t\t\tvar sc: Script = nd.get_script()
\t\t\t\tvar bsc: Script = sc.get_base_script()
\t\t\t\tatt[nm] = {
\t\t\t\t\t"path": sc.resource_path,
\t\t\t\t\t"base": bsc.resource_path if bsc != null else "",
\t\t\t\t\t"road_ok": is_instance_valid(nd.get("road")),
\t\t\t\t\t"seed": nd.get("world_seed"),
\t\t\t\t}
\t\t\t\tif nm == "WaterTowers":
\t\t\t\t\tatt[nm]["only"] = nd.get("only")
\t\t\t\t\tatt[nm]["towers"] = nd.get("towers")
\t\t\t\tif nm == "Rocks":
\t\t\t\t\tatt[nm]["small"] = nd.get("small")
\t\t\t\tif nm == "Shacks":
\t\t\t\t\tatt[nm]["shacks"] = nd.get("shacks")
\t\tfor ch in w.get_children():
\t\t\tif str(ch.name).begins_with("Bushes_") or str(ch.name).begins_with("DeadTrees_"):
\t\t\t\tvar bsc2: Script = ch.get_script()
\t\t\t\tatt[str(ch.name)] = {"path": bsc2.resource_path if bsc2 != null else "", "mesh": ch.get("MESH"), "tag": ch.get("TAG")}
\t\t\t\tbreak
\tvar lp := load("res://addons/tld_items/tld_lake_places.gd") as GDScript
\tvar rsc := load("res://addons/tld_items/tld_rail.gd") as GDScript
\tvar hk := load("res://mods/tld_frame/opt/deep_opt_hook.gd") as GDScript
\tvar hk_on: bool = bool(hk.get("enabled"))
\tvar sn := get_node_or_null("/root/Settings")
\tvar tyre_on: Variant = sn.call("get_value", "video/tld_tyre_marks", null) if is_instance_valid(sn) else null
\tft.call("_flip", 0)
\tawait _wait_f(10)
\tvar snap_off: Dictionary = ft.call("snapshot")
\tvar hk_off: bool = bool(hk.get("enabled"))
\tvar tyre_off: Variant = sn.call("get_value", "video/tld_tyre_marks", null) if is_instance_valid(sn) else null
\tvar out := {
\t\t"world_found": is_instance_valid(w),
\t\t"menu_mode": w.get("menu_mode") if is_instance_valid(w) else null,
\t\t"snap_on": snap_on, "hk_on": hk_on, "tyre_on": tyre_on,
\t\t"snap_off": snap_off, "hk_off": hk_off, "tyre_off": tyre_off,
\t\t"attached": att,
\t\t"lake_places_base": lp.get_base_script().resource_path if (lp != null and lp.get_base_script() != null) else "",
\t\t"rail_loaded": rsc != null,
\t\t"faults": lib.faults,
\t}
\tvar f := FileAccess.open("user://verify31_lib.json", FileAccess.WRITE)
\tf.store_string(JSON.stringify(out, "\\t")); f.flush(); f.close()
\tprint("[VERIFY31_LIB] DONE")
\tget_tree().quit(0)
"""
        (tld / "verify31_lib.gd").write_text(verifier_gd, encoding="utf-8")
        (tld / "override.cfg").write_text(
            '[autoload]\nTldLibrary="*user://tld_library/boot.gd"\nVerify31="*user://verify31_lib.gd"\n',
            encoding="utf-8",
        )

        log_p = root / "lib.log"
        out_p = root / "lib.stdout"
        rc = run_game(appdata, local, log_p, out_p, timeout=90)
        txt = out_p.read_text(encoding="utf-8", errors="replace")
        log_txt = log_p.read_text(encoding="utf-8", errors="replace") if log_p.exists() else ""
        for line in (txt + "\n" + log_txt).splitlines():
            if any(k in line for k in ("[Library]", "[TLD FrameTime]", "[VERIFY31_LIB]", "ERROR", "SCRIPT ERROR")):
                print("  " + line)
        errs = [
            l for l in (txt + "\n" + log_txt).splitlines()
            if any(tok in l for tok in ("SCRIPT ERROR", "Parse Error", "Failed to load script", "Could not resolve"))
        ]
        assert rc == 0, f"Library test exited {rc}"
        assert not errs, f"Script errors: {errs[:10]}"
        data = json.loads((tld / "verify31_lib.json").read_text(encoding="utf-8"))
        print(json.dumps(data, indent=2, ensure_ascii=False))
        assert data["faults"] == {}
        assert data["snap_on"]["version"] == "3.1"
        assert data["snap_on"]["from_library"] is True
        assert data["snap_on"]["pck_loaded"] is True
        assert data["snap_on"]["hook_attached"] is True
        assert data["snap_on"]["deep_scripts"] == 5
        assert data["snap_on"]["deep_opt_active"] is True
        assert data["hk_on"] is True
        assert data["world_found"] is True
        att = data["attached"]
        assert att["Billboards"]["path"] == "res://mods/tld_frame/opt/tld_billboards_opt.gd" and att["Billboards"]["road_ok"]
        assert att["Villages"]["path"] == "res://mods/tld_frame/opt/tld_villages_opt.gd" and att["Villages"]["road_ok"]
        assert att["Buildings"]["path"] == "res://mods/tld_frame/opt/tld_buildings_opt.gd" and att["Buildings"]["road_ok"]
        assert att["WaterTowers"]["path"] == "res://mods/tld_frame/opt/tld_buildings_opt.gd" and att["WaterTowers"]["towers"] is True and len(att["WaterTowers"]["only"]) == 3
        assert att["Shacks"]["path"] == "res://mods/tld_frame/opt/tld_buildings_opt.gd" and att["Shacks"]["shacks"] is True
        assert att["Cacti"]["path"] == "res://mods/tld_frame/opt/tld_cacti_opt.gd" and att["Cacti"]["road_ok"]
        assert att["Mountains"]["path"] == "res://mods/tld_frame/opt/tld_mountains_opt.gd" and att["Mountains"]["road_ok"]
        assert att["Rocks"]["path"] == "res://mods/tld_frame/opt/tld_mountains_opt.gd" and att["Rocks"]["small"] is True
        assert data["lake_places_base"] == "res://addons/tld_items/tld_buildings.gd"
        assert data["rail_loaded"] is True
        assert data["snap_off"]["deep_opt_active"] is False
        assert data["hk_off"] is False
        print("TEST 1 (TLD Library clean profile + all 5 subsystems) PASSED!")


def test_standalone_upgrade_rollback() -> None:
    print("=== TEST 2: Standalone EXE 3.0 -> 3.1 upgrade & rollback ===")
    with tempfile.TemporaryDirectory(prefix="tld_ft31_exe_") as tmp:
        root = Path(tmp)
        appdata = root / "appdata"
        local = root / "local"
        tld = appdata / "TLD"
        tld.mkdir(parents=True)
        local.mkdir(parents=True)

        pre_cfg = b'[internationalization]\r\nlocale/fallback="ru"\r\n'
        after_cfg = pre_cfg + b'\r\n[autoload]\r\nTldFrame="*user://tld_frame/boot.gd"\r\n'
        (tld / "override.cfg").write_bytes(after_cfg)
        mod_dir = tld / "tld_frame"
        mod_dir.mkdir()
        (mod_dir / "boot.gd").write_bytes(b"-- old 3.0 boot.gd --")
        (mod_dir / "tld_deep_opt.pck").write_bytes(b"-- old 3.0 pck --")
        (mod_dir / "config.json").write_text(json.dumps({"enabled": True, "shadows": 2, "deep_opt": True}), encoding="utf-8")
        (mod_dir / "override.before").write_bytes(pre_cfg)
        (mod_dir / "override.after").write_bytes(after_cfg)
        marker = f"TLD FrameTime 3.0 / 4.8\n{digest_b64(pre_cfg)}\n{digest_b64(after_cfg)}\nexisting"
        (mod_dir / ".installed").write_bytes(marker.encode("utf-8"))

        env = dict(os.environ, APPDATA=str(appdata), LOCALAPPDATA=str(local))
        r_up = subprocess.run([str(SETUP), "--install", str(GAME_DIR)], env=env, capture_output=True, text=True, encoding="utf-8", errors="replace")
        print("[UPGRADE]", r_up.returncode, r_up.stdout.strip(), r_up.stderr.strip())
        assert r_up.returncode == 0
        assert (mod_dir / "mod.pck").is_file()
        assert not (mod_dir / "tld_deep_opt.pck").exists()

        r_rb = subprocess.run([str(SETUP), "--rollback", str(GAME_DIR)], env=env, capture_output=True, text=True, encoding="utf-8", errors="replace")
        print("[ROLLBACK]", r_rb.returncode, r_rb.stdout.strip(), r_rb.stderr.strip())
        assert r_rb.returncode == 0
        assert (tld / "override.cfg").read_bytes() == pre_cfg
        assert not mod_dir.exists()
        print("TEST 2 (Standalone upgrade + rollback) PASSED!")


def main():
    if is_game_running():
        raise RuntimeError("ABORT: TheLongDrive.exe is running!")
    test_library_clean_profile()
    test_standalone_upgrade_rollback()
    print("LIVE_SMOKE_3_1_OK")


if __name__ == "__main__":
    main()
