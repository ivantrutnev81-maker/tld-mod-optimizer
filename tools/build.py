"""Build the standalone TLD FrameTime 3.1 installer using the Windows .NET Framework compiler.
Embeds both boot.gd and mod.pck (pure res://mods/tld_frame/ pack). No admin rights, network access or Python deps needed."""
import os
import subprocess
from pathlib import Path

src = Path(__file__).resolve().parents[1]


def build():
    csc = Path(os.environ['WINDIR']) / 'Microsoft.NET' / 'Framework64' / 'v4.0.30319' / 'csc.exe'
    out = src / 'dist' / 'TLD_FrameTime_3.1_Setup.exe'
    out.parent.mkdir(exist_ok=True)
    boot_p = src / 'addons' / 'tld_optimizer' / 'boot.gd'
    pck_p = src / 'addons' / 'tld_optimizer' / 'mod.pck'
    assert boot_p.exists(), f'Missing {boot_p}'
    assert pck_p.exists(), f'Missing {pck_p}'
    subprocess.run([
        str(csc), '/nologo', '/codepage:65001', '/target:winexe', '/optimize+',
        '/warn:4', '/warnaserror+',
        '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll',
        '/resource:' + str(boot_p) + ',boot.gd',
        '/resource:' + str(pck_p) + ',mod.pck',
        '/out:' + str(out),
        str(src / 'tools' / 'Setup.cs'),
    ], check=True)
    print(out, out.stat().st_size)


if __name__ == '__main__':
    build()
