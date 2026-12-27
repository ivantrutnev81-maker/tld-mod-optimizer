"""Package the verified FrameTime 3.1.0 library ZIP (mod.json + mod.pck) and SHA256SUMS.txt."""
from pathlib import Path
import hashlib
import json
import zipfile

base = Path(__file__).resolve().parents[1]
dist = base / 'dist'
pck = base / 'addons' / 'tld_optimizer' / 'mod.pck'
exe = dist / 'TLD_FrameTime_3.1_Setup.exe'
assert pck.is_file(), f'Missing {pck}'
assert exe.is_file(), f'Missing {exe}'

pck_bytes = pck.read_bytes()
manifest = {
    'id': 'tld_frame',
    'name': 'TLD FrameTime',
    'version': '3.1.0',
    'min_game_version': '2026/12/25',
    'entry_pck': 'mod.pck',
    'entry_script': 'res://mods/tld_frame/boot.gd',
    'dependencies': [],
    'sha256': hashlib.sha256(pck_bytes).hexdigest(),
}
manifest_bytes = (json.dumps(manifest, indent=2, ensure_ascii=False) + '\n').encode('utf-8')
(dist / 'mod.json').write_bytes(manifest_bytes)

# Library ZIP: strictly 2 files in root (mod.json + mod.pck), no subfolders, no ZIP comment.
archive = dist / 'tld_frame-3.1.0.zip'
with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_STORED) as z:
    z.writestr(zipfile.ZipInfo('mod.json'), manifest_bytes)
    z.writestr(zipfile.ZipInfo('mod.pck'), pck_bytes)

legacy_zip = dist / 'TLD_FrameTime_3.1.zip'
if legacy_zip.exists():
    legacy_zip.unlink()

with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None and z.namelist() == ['mod.json', 'mod.pck'] and z.comment == b''
    assert z.read('mod.json') == manifest_bytes
    assert z.read('mod.pck') == pck_bytes

digests = ''.join(
    hashlib.sha256(f.read_bytes()).hexdigest() + '  ' + f.name + '\n'
    for f in [archive, exe, pck]
)
(dist / 'SHA256SUMS.txt').write_text(digests, encoding='ascii')
print('Verified library ZIP:', archive.name, archive.stat().st_size, 'bytes')
print(digests)
