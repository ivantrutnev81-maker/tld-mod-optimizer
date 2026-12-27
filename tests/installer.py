"""Installer acceptance tests for FrameTime 3.1 (28 cases, disposable profiles only)."""
from pathlib import Path
import hashlib
import base64
import tempfile
import subprocess
import os
import sys

src = Path(__file__).resolve().parents[1]
exe = src / 'dist' / 'TLD_FrameTime_3.1_Setup.exe'
boot_bytes = (src / 'addons' / 'tld_optimizer' / 'boot.gd').read_bytes()
pck_bytes = (src / 'addons' / 'tld_optimizer' / 'mod.pck').read_bytes()
game = Path(sys.argv[1]) if len(sys.argv) > 1 else src.parents[1]


def digest(b: bytes) -> str:
    return base64.b64encode(hashlib.sha256(b).digest()).decode('ascii')


def call(mode, path=game, ok=True):
    env = dict(os.environ, APPDATA=str(test), LOCALAPPDATA=str(test / 'Local'))
    proc = subprocess.run([str(exe), mode, str(path)], env=env, timeout=10, capture_output=True)
    assert proc.returncode == (0 if ok else 2), (mode, proc.returncode, proc.stdout, proc.stderr)


def new_temp():
    return tempfile.TemporaryDirectory(prefix='FrameTime31_')


def check():
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == boot_bytes
    assert (home / 'tld_frame' / 'mod.pck').read_bytes() == pck_bytes
    assert not (home / 'tld_frame' / 'tld_deep_opt.pck').exists()
    text = cfg.read_text(encoding='utf-8-sig')
    assert text.count('TldFrame="*user://tld_frame/boot.gd"') == 1
    assert text.count('[autoload]') == 1
    assert 'TldOpt=' not in text
    assert 'thread_model' not in text
    assert not (home / 'settings.cfg').exists()
    assert not (home / 'saves').exists()
    return text


def seed_prev(home_dir: Path, ver: str, before_bytes: bytes, config_text: str = '{"enabled": true, "shadows": 1, "badge": true}'):
    cfg_path = home_dir / 'override.cfg'
    if before_bytes is not None:
        text = before_bytes.decode('utf-8-sig')
        nl = '\r\n' if '\r\n' in text else '\n'
        bom = '\ufeff' if before_bytes.startswith(b'\xef\xbb\xbf') else ''
        if '[autoload]' in text:
            after_text = text.replace('[autoload]' + nl, '[autoload]' + nl + 'TldFrame="*user://tld_frame/boot.gd"' + nl, 1)
        else:
            after_text = text + nl + '[autoload]' + nl + 'TldFrame="*user://tld_frame/boot.gd"' + nl
        after_bytes = (bom + after_text.lstrip('\ufeff')).encode('utf-8')
        had = 'existing'
        cfg_path.write_bytes(after_bytes)
    else:
        before_bytes = b''
        after_bytes = b'[autoload]\r\nTldFrame="*user://tld_frame/boot.gd"\r\n'
        had = 'new'
        cfg_path.write_bytes(after_bytes)
    folder = home_dir / 'tld_frame'
    folder.mkdir(exist_ok=True)
    (folder / 'boot.gd').write_bytes(f'-- old {ver} boot.gd --'.encode('utf-8'))
    (folder / 'config.json').write_text(config_text, encoding='utf-8')
    (folder / 'override.before').write_bytes(before_bytes)
    (folder / 'override.after').write_bytes(after_bytes)
    marker = f'TLD FrameTime {ver} / 4.8\n{digest(before_bytes)}\n{digest(after_bytes)}\n{had}'
    (folder / '.installed').write_bytes(marker.encode('utf-8'))
    return before_bytes, after_bytes


original = (
    b'\xef\xbb\xbf[internationalization]\r\nlocale/fallback="ru"\r\n'
    b'locale/translations=PackedStringArray("user://ru.translation")\r\n\r\n'
    b'[autoload]\r\nOther="*user://foo.gd"\r\nTldOpt="*user://tld_opt/boot.gd"\r\n\r\n'
    b'[xr]\r\nshaders/enabled=false\r\n\r\n[physics]\r\ncommon/max_physics_steps_per_frame=4\r\n'
)

for i, pattern in enumerate([None, b'', b'[internationalization]\nlocale/fallback="ru"\n', original, original, original, original, original, original]):
    with new_temp() as tmp:
        test = Path(tmp)
        home = test / 'TLD'
        home.mkdir()
        cfg = home / 'override.cfg'
        if pattern is not None:
            cfg.write_bytes(pattern)
        old = home / 'tld_opt'
        if i >= 3:
            old.mkdir()
            (old / 'config.json').write_text('{"enabled":false}')
            (old / '.installed-tld-opt').write_text('boot.gd')
            (old / '.override-meta').write_text('physics|common/max_physics_steps_per_frame|SECTION_NEW|\nxr|shaders/enabled|SECTION_NEW|\n')
        if i == 0:
            call('--verify')
            call('--verify', src, False)
            call('--rollback', ok=False)
        if i == 5:
            cfg.write_bytes(original.replace(b'boot.gd', b'special.gd'))
            unchanged = cfg.read_bytes()
            call('--install', ok=False)
            assert cfg.read_bytes() == unchanged and not (home / 'tld_frame').exists()
            continue
        if i == 6:
            cfg.write_bytes(original + b'\r\n[autoload]\r\n')
            unchanged = cfg.read_bytes()
            call('--install', ok=False)
            assert cfg.read_bytes() == unchanged
            continue
        if i == 7:
            (home / 'tld_frame').mkdir()
            (home / 'tld_frame' / 'mine').write_bytes(b'123')
            call('--install', ok=False)
            assert cfg.read_bytes() == pattern and (home / 'tld_frame' / 'mine').read_bytes() == b'123'
            continue
        if i == 8:
            cfg.write_bytes(original.replace(b'frame=4', b'frame=6'))
            pattern = cfg.read_bytes()
        call('--install')
        merged = check()
        if i >= 3:
            assert 'Other="*user://foo.gd"' in merged and 'user://ru.translation' in merged
            assert ('steps_per_frame=6' in merged if i == 8 else 'steps_per_frame' not in merged)
        call('--install', ok=False)
        assert merged == check()
        if i == 4:
            cfg.write_text(merged.replace('[autoload]', '[autoload]\nAdded="*user://new/boot.gd"') + '\n[other]\nsome_key=65\n', encoding='utf-8')
        call('--rollback')
        if i == 4:
            final = cfg.read_text(encoding='utf-8-sig')
            for fragment in ('Added=', 'Other=', 'TldOpt=', 'some_key=65', 'ru.translation', 'steps_per_frame=4'):
                assert fragment in final, fragment
            assert 'TldFrame=' not in final
        elif pattern is None:
            assert not cfg.exists()
        else:
            assert cfg.read_bytes() == pattern
        assert not (home / 'tld_frame').exists()
        if old.exists():
            assert (old / 'config.json').read_text() == '{"enabled":false}'
        call('--rollback', ok=False)

for how in ['before', 'after', 'cfg', 'marker', 'custom', 'meta', 'changed', 'invalid']:
    with new_temp() as tmp:
        test = Path(tmp)
        home = test / 'TLD'
        home.mkdir()
        cfg = home / 'override.cfg'
        cfg.write_bytes(original)
        if how == 'invalid':
            cfg.write_bytes(b'\xfe\xff\x00\x01')
            call('--install', ok=False)
            assert cfg.read_bytes() == b'\xfe\xff\x00\x01'
            continue
        if how == 'custom':
            cfg.write_bytes(original.replace(b'[autoload]', b'[autoload]\r\nTldFrame="*user://other.gd"'))
            call('--install', ok=False)
            assert not (home / 'tld_frame').exists()
            continue
        call('--install')
        folder = home / 'tld_frame'
        current = cfg.read_bytes()
        if how == 'meta':
            text = cfg.read_text(encoding='utf-8-sig')
            assert 'shaders/enabled=false' in text and 'steps_per_frame=4' in text
            call('--rollback')
            assert cfg.read_bytes() == original
            continue
        if how == 'changed':
            cfg.write_bytes(current.replace(b'tld_frame/boot.gd', b'other/boot.gd'))
        if how in ('before', 'after'):
            (folder / ('override.' + how)).write_bytes(b'edited')
        if how == 'marker':
            (folder / '.installed').write_bytes(b'malformed')
        if how == 'cfg':
            cfg.unlink()
        was = cfg.read_bytes() if cfg.exists() else None
        call('--rollback', ok=False)
        assert folder.exists()
        assert (cfg.read_bytes() if cfg.exists() else None) == was

# Godot rewrites CRLF to LF and omits empty [xr]/[physics] headers.
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    cfg.write_bytes(original)
    old = home / 'tld_opt'
    old.mkdir()
    (old / '.installed-tld-opt').write_text('boot.gd')
    (old / '.override-meta').write_text('physics|common/max_physics_steps_per_frame|SECTION_NEW|\nxr|shaders/enabled|SECTION_NEW|\n')
    call('--install')
    lines = cfg.read_text(encoding='utf-8-sig').splitlines()
    lines = [x for x in lines if x and x not in ('[xr]', '[physics]')]
    canonical = '\n'.join((('\n' if i else '') + l + '\n') if l.startswith('[') else l for i, l in enumerate(lines)) + '\n'
    cfg.write_bytes(canonical.encode('utf-8'))
    call('--rollback')
    assert cfg.read_bytes() == original

# Case 19: Upgrade 2.0 -> 3.0 preserves config.json, installs pck, backs up, rolls back byte-for-byte
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    pre = b'[internationalization]\r\nlocale/fallback="ru"\r\n\r\n[autoload]\r\nOther="*user://foo.gd"\r\n'
    user_cfg = '{"enabled": true, "shadows": 1, "badge": true}'
    seed_prev(home, '2.0', pre, user_cfg)
    call('--install')
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == boot_bytes
    assert (home / 'tld_frame' / 'mod.pck').read_bytes() == pck_bytes
    assert not (home / 'tld_frame' / 'tld_deep_opt.pck').exists()
    assert (home / 'tld_frame' / 'config.json').read_text(encoding='utf-8') == user_cfg
    assert (home / 'tld_frame' / '.installed').read_text(encoding='utf-8').startswith('TLD FrameTime 3.1 / 4.8\n')
    backups = list((home / 'FrameTime-backups').glob('upgrade-prev-*'))
    assert len(backups) == 1 and (backups[0] / 'boot.gd').read_bytes() == b'-- old 2.0 boot.gd --'
    call('--install', ok=False)
    call('--rollback')
    assert cfg.read_bytes() == pre and not (home / 'tld_frame').exists()

# Case 20: Refuse 2.0 upgrade if backup digest tampered
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    seed_prev(home, '2.0', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    (home / 'tld_frame' / 'override.before').write_bytes(b'corrupted')
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 2.0 boot.gd --'

# Case 21: Refuse 2.0 upgrade if TldFrame path edited
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    _, after_b = seed_prev(home, '2.0', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    cfg.write_bytes(after_b.replace(b'tld_frame/boot.gd', b'custom/boot.gd'))
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 2.0 boot.gd --'

# Case 22: Upgrade 2.1 -> 3.0 preserves config.json, installs pck, backs up, rolls back byte-for-byte
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    pre = b'[internationalization]\r\nlocale/fallback="ru"\r\nlocale/translations=PackedStringArray("user://ru.translation")\r\n'
    user_cfg = '{"enabled": true, "shadows": 2, "tyre_marks": true, "pacing": true, "badge": true}'
    seed_prev(home, '2.1', pre, user_cfg)
    call('--install')
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == boot_bytes
    assert (home / 'tld_frame' / 'mod.pck').read_bytes() == pck_bytes
    assert not (home / 'tld_frame' / 'tld_deep_opt.pck').exists()
    assert (home / 'tld_frame' / 'config.json').read_text(encoding='utf-8') == user_cfg
    assert (home / 'tld_frame' / '.installed').read_text(encoding='utf-8').startswith('TLD FrameTime 3.1 / 4.8\n')
    backups = list((home / 'FrameTime-backups').glob('upgrade-prev-*'))
    assert len(backups) == 1 and (backups[0] / 'boot.gd').read_bytes() == b'-- old 2.1 boot.gd --'
    call('--install', ok=False)
    call('--rollback')
    assert cfg.read_bytes() == pre and not (home / 'tld_frame').exists()

# Case 23: Refuse 2.1 upgrade if backup digest tampered
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    seed_prev(home, '2.1', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    (home / 'tld_frame' / 'override.after').write_bytes(b'corrupted')
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 2.1 boot.gd --'

# Case 24: Refuse 2.1 upgrade if TldFrame path edited
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    _, after_b = seed_prev(home, '2.1', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    cfg.write_bytes(after_b.replace(b'tld_frame/boot.gd', b'custom/boot.gd'))
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 2.1 boot.gd --'

# Case 25: Upgrade 3.0 -> 3.1 preserves config.json, replaces pck & boot.gd, backs up, rolls back byte-for-byte
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    pre = b'[internationalization]\r\nlocale/fallback="ru"\r\nlocale/translations=PackedStringArray("user://ru.translation")\r\n'
    user_cfg = '{"enabled": true, "shadows": 2, "tyre_marks": true, "deep_opt": true, "pacing": false, "badge": true}'
    seed_prev(home, '3.0', pre, user_cfg)
    (home / 'tld_frame' / 'tld_deep_opt.pck').write_bytes(b'old-3.0-pck')
    call('--install')
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == boot_bytes
    assert (home / 'tld_frame' / 'mod.pck').read_bytes() == pck_bytes
    assert not (home / 'tld_frame' / 'tld_deep_opt.pck').exists()
    assert (home / 'tld_frame' / 'config.json').read_text(encoding='utf-8') == user_cfg
    assert (home / 'tld_frame' / '.installed').read_text(encoding='utf-8').startswith('TLD FrameTime 3.1 / 4.8\n')
    backups = list((home / 'FrameTime-backups').glob('upgrade-prev-*'))
    assert len(backups) == 1 and (backups[0] / 'boot.gd').read_bytes() == b'-- old 3.0 boot.gd --'
    assert (backups[0] / 'tld_deep_opt.pck').read_bytes() == b'old-3.0-pck'
    call('--install', ok=False)
    call('--rollback')
    assert cfg.read_bytes() == pre and not (home / 'tld_frame').exists()

# Case 26: Refuse 3.0 upgrade if backup digest tampered
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    seed_prev(home, '3.0', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    (home / 'tld_frame' / 'override.after').write_bytes(b'corrupted')
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 3.0 boot.gd --'

# Case 27: Refuse 3.0 upgrade if TldFrame path edited
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    _, after_b = seed_prev(home, '3.0', b'[autoload]\r\nOther="*user://foo.gd"\r\n')
    cfg.write_bytes(after_b.replace(b'tld_frame/boot.gd', b'custom/boot.gd'))
    call('--install', ok=False)
    assert (home / 'tld_frame' / 'boot.gd').read_bytes() == b'-- old 3.0 boot.gd --'

# Case 28: Coexistence with CsShopMod and [internationalization] across install and rollback
with new_temp() as tmp:
    test = Path(tmp)
    home = test / 'TLD'
    home.mkdir()
    cfg = home / 'override.cfg'
    pre = (
        b'[internationalization]\r\nlocale/fallback="ru"\r\n'
        b'locale/translations=PackedStringArray("user://ru.translation")\r\n\r\n'
        b'[autoload]\r\nCsShopMod="*user://cs_shop_mod/boot.gd"\r\n'
    )
    cfg.write_bytes(pre)
    call('--install')
    merged = check()
    assert 'CsShopMod="*user://cs_shop_mod/boot.gd"' in merged
    assert 'user://ru.translation' in merged
    call('--rollback')
    assert cfg.read_bytes() == pre and not (home / 'tld_frame').exists()

print('28 installer cases passed')
