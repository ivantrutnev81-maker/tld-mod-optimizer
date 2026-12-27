using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

internal sealed class FrameTimeSetup : Form {
    const string NameOfMod = "TLD FrameTime 3.1";
    const string DefaultGame = @"C:\Program Files (x86)\Steam\steamapps\common\The Long Drive";
    const string Hook = "\"*user://tld_frame/boot.gd\"";
    const string OldHook = "\"*user://tld_opt/boot.gd\"";
    const string Stamp = "TLD FrameTime 3.1 / 4.8";
    static readonly string[] PrevStamps = { "TLD FrameTime 2.0 / 4.8", "TLD FrameTime 2.1 / 4.8", "TLD FrameTime 3.0 / 4.8" };
    const string PckName = "mod.pck";
    const string LegacyPckName = "tld_deep_opt.pck";
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    static string Home { get { return Path.GetFullPath(Path.Combine(Environment.GetEnvironmentVariable("APPDATA"), "TLD")); } }
    static string Mod { get { return Path.Combine(Home, "tld_frame"); } }
    static string Cfg { get { return Path.Combine(Home, "override.cfg"); } }
    static string Marker { get { return Path.Combine(Mod, ".installed"); } }
    static string Prior { get { return Path.Combine(Mod, "override.before"); } }
    static string Installed { get { return Path.Combine(Mod, "override.after"); } }
    static string History { get { return Path.Combine(Home, "FrameTime-backups"); } }
    static string Unique(string prefix) {
        return prefix + "-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + "-" + Guid.NewGuid().ToString("N").Substring(0, 8);
    }
    static void CheckLink(string p) {
        if ((Directory.Exists(p) || File.Exists(p)) && (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Операция отменена. Найдена ссылка " + p);
    }
    static void CheckGame(string dir) {
        string p = Path.Combine(dir, "TheLongDrive.exe");
        if (!File.Exists(p)) throw new IOException("В папке нет TheLongDrive.exe.");
        using (var stream = File.Open(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (var r = new BinaryReader(stream)) {
            if (stream.Length < 100 || r.ReadUInt16() != 0x5a4d) throw new IOException("Неверный формат EXE.");
            stream.Position = stream.Length - 12;
            long pack = r.ReadInt64();
            if (pack < 64 || pack > stream.Length - 12 || r.ReadUInt32() != 0x43504447) throw new IOException("В EXE нет встроенного пакета Godot.");
            stream.Position = stream.Length - 12 - pack;
            if (r.ReadUInt32() != 0x43504447 || r.ReadUInt32() != 4 || r.ReadUInt32() != 4 || r.ReadUInt32() != 8)
                throw new IOException("Требуется сборка игры на Godot 4.8.");
        }
    }
    static byte[] Read(string p) { return File.Exists(p) ? File.ReadAllBytes(p) : new byte[0]; }
    static void ReplaceFile(string path, byte[] bytes) {
        CheckLink(path);
        string tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            File.WriteAllBytes(tmp, bytes);
            if (File.Exists(path)) File.Replace(tmp, path, null);
            else File.Move(tmp, path);
        } finally { if (File.Exists(tmp)) File.Delete(tmp); }
    }
    static string Digest(byte[] bytes) {
        using (var h = SHA256.Create()) return Convert.ToBase64String(h.ComputeHash(bytes));
    }
    static string StampText() { return File.Exists(Marker) ? File.ReadAllText(Marker) : ""; }
    static bool IsCurrentInstalled() { return StampText().StartsWith(Stamp + "\n", StringComparison.Ordinal); }
    static string DetectedPrevVersion() {
        string t = StampText();
        foreach (string s in PrevStamps) {
            if (t.StartsWith(s + "\n", StringComparison.Ordinal))
                return s.Replace("TLD FrameTime ", "").Replace(" / 4.8", "");
        }
        return null;
    }
    static bool IsAnyInstalled() { return IsCurrentInstalled() || DetectedPrevVersion() != null; }
    static void RequireGameClosed() {
        string userHome = Path.GetFullPath(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "TLD"));
        if (String.Equals(userHome, Home, StringComparison.OrdinalIgnoreCase) && Process.GetProcessesByName("TheLongDrive").Length > 0)
            throw new InvalidOperationException("Сначала выйдите из The Long Drive. Игра сама перезаписывает настройки при выходе.");
    }
    sealed class Ini {
        readonly string newline;
        readonly bool bom;
        readonly List<string> lines;
        static readonly Regex section = new Regex(@"^\s*\[([^\]]+)\]\s*(?:[;#].*)?$");
        public Ini(byte[] src) {
            var text = Utf8.GetString(src);
            bom = text.StartsWith("\ufeff", StringComparison.Ordinal);
            if (bom) text = text.Substring(1);
            newline = text.Contains("\r\n") ? "\r\n" : "\n";
            lines = new List<string>(text.Replace("\r\n", "\n").Split('\n'));
            if (lines.Count > 0 && lines.Last() == "") lines.RemoveAt(lines.Count - 1);
        }
        int FindSection(string s) {
            int found = -1;
            for (int i = 0; i < lines.Count; i++) {
                Match m = section.Match(lines[i]);
                if (!m.Success || m.Groups[1].Value != s) continue;
                if (found >= 0) throw new IOException("Две секции [" + s + "] в override.cfg. Изменения отменены.");
                found = i;
            }
            return found;
        }
        int End(int start) {
            for (int i = start + 1; i < lines.Count; i++) if (section.IsMatch(lines[i])) return i;
            return lines.Count;
        }
        int Index(string s, string k) {
            int a = FindSection(s);
            if (a < 0) return -1;
            int b = End(a), found = -1;
            var re = new Regex(@"^\s*" + Regex.Escape(k) + @"\s*=");
            for (int i = a + 1; i < b; i++) {
                if (!re.IsMatch(lines[i])) continue;
                if (found >= 0) throw new IOException("Дубликат " + k + " в override.cfg.");
                found = i;
            }
            return found;
        }
        public string Original(string s, string k) {
            int i = Index(s, k);
            return i < 0 ? null : lines[i];
        }
        public string Get(string s, string k) {
            string l = Original(s, k);
            return l == null ? null : l.Substring(l.IndexOf('=') + 1).Trim();
        }
        public void Set(string s, string k, string raw) {
            int i = Index(s, k);
            if (i >= 0) {
                if (raw == null) lines.RemoveAt(i); else lines[i] = raw;
                return;
            }
            if (raw == null) return;
            int a = FindSection(s);
            if (a < 0) {
                if (lines.Count > 0 && lines.Last().Trim().Length > 0) lines.Add("");
                a = lines.Count;
                lines.Add("[" + s + "]");
            }
            int b = End(a);
            while (b > a + 1 && lines[b - 1].Trim() == "") b--;
            lines.Insert(b, raw);
        }
        public byte[] GodotLayout() {
            var dst = new List<string>();
            string heading = null;
            foreach (string l in lines) {
                if (l == "") continue;
                if (section.IsMatch(l)) { heading = l; continue; }
                if (heading != null) {
                    if (dst.Count > 0) dst.Add("");
                    dst.Add(heading); dst.Add("");
                    heading = null;
                }
                dst.Add(l);
            }
            return Utf8.GetBytes(String.Join("\n", dst) + (dst.Count == 0 ? "" : "\n"));
        }
        public byte[] Bytes() { return Utf8.GetBytes((bom ? "\ufeff" : "") + String.Join(newline, lines) + (lines.Count == 0 ? "" : newline)); }
    }
    static readonly string[][] Pairs = {
        new[]{"autoload", "TldFrame"}, new[]{"autoload", "TldOpt"},
        new[]{"physics", "common/max_physics_steps_per_frame"},
        new[]{"xr", "shaders/enabled"}
    };
    static byte[] Merge(byte[] src) {
        var ini = new Ini(src);
        if (ini.Get("autoload", "TldFrame") != null) throw new IOException("В профиле уже есть TldFrame. Изменения отменены.");
        string old = ini.Get("autoload", "TldOpt");
        if (old != null) {
            if (old != OldHook) throw new IOException("Обнаружена другая запись TldOpt. Изменения отменены.");
            ini.Set("autoload", "TldOpt", null);
            string oldDir = Path.Combine(Home, "tld_opt");
            string meta = Path.Combine(oldDir, ".override-meta");
            CheckLink(oldDir); CheckLink(meta); CheckLink(Path.Combine(oldDir, ".installed-tld-opt"));
            if (File.Exists(meta) && File.Exists(Path.Combine(oldDir, ".installed-tld-opt"))) {
                string[] info = File.ReadAllLines(meta);
                foreach (var e in new[]{new[]{"physics", "common/max_physics_steps_per_frame", "4"}, new[]{"xr", "shaders/enabled", "false"}}) {
                    string k = e[0] + "|" + e[1] + "|";
                    if (ini.Get(e[0], e[1]) == e[2] && (info.Contains(k + "SECTION_NEW|") || info.Contains(k + "KEY_NEW|"))) ini.Set(e[0], e[1], null);
                }
            }
        }
        ini.Set("autoload", "TldFrame", "TldFrame=" + Hook);
        return ini.Bytes();
    }
    static byte[] Unmerge(byte[] now, byte[] before, byte[] after) {
        if (now.SequenceEqual(after)) return before;
        var cur = new Ini(now); var original = new Ini(before); var installed = new Ini(after);
        if (now.SequenceEqual(installed.GodotLayout())) return before;
        foreach (var p in Pairs) {
            var a = original.Get(p[0], p[1]); var b = installed.Get(p[0], p[1]);
            if (a == b) continue;
            var c = cur.Get(p[0], p[1]);
            if (c == b) cur.Set(p[0], p[1], original.Original(p[0], p[1]));
            else if (p[1] == "TldFrame" && c != null) throw new IOException("Путь TldFrame был изменён вручную. Файлы сохранены.");
        }
        return cur.Bytes();
    }
    static byte[] Bundle(string name) {
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
            if (s == null) throw new IOException("В установщике нет " + name);
            using (var dst = new MemoryStream()) { s.CopyTo(dst); return dst.ToArray(); }
        }
    }
    static void ValidateStamp(out byte[] orig, out byte[] added, out string hadFlag) {
        CheckLink(Marker); CheckLink(Prior); CheckLink(Installed);
        if (!IsAnyInstalled() || !File.Exists(Prior) || !File.Exists(Installed))
            throw new IOException("Не найдена резервная копия FrameTime.");
        orig = Read(Prior);
        added = Read(Installed);
        string[] stamp = StampText().TrimEnd().Split('\n');
        if (stamp.Length != 4 || stamp[1] != Digest(orig) || stamp[2] != Digest(added) || (stamp[3] != "new" && stamp[3] != "existing"))
            throw new IOException("Резервная копия изменилась. Операция отменена, текущая конфигурация сохранена.");
        hadFlag = stamp[3];
    }
    static void CopyDirectoryFiles(string srcDir, string dstDir) {
        Directory.CreateDirectory(dstDir);
        foreach (string file in Directory.GetFiles(srcDir)) {
            CheckLink(file);
            File.Copy(file, Path.Combine(dstDir, Path.GetFileName(file)), false);
        }
    }
    static string UpgradeFromPrevious(string game, string prevVer) {
        CheckGame(game); RequireGameClosed(); CheckLink(Home); CheckLink(Cfg); CheckLink(Mod); CheckLink(History);
        byte[] orig, added;
        string hadFlag;
        ValidateStamp(out orig, out added, out hadFlag);
        if (!File.Exists(Cfg)) throw new IOException("Файл override.cfg отсутствует. Обновление отменено.");
        var cur = new Ini(Read(Cfg));
        string curHook = cur.Get("autoload", "TldFrame");
        if (curHook != Hook) throw new IOException("Путь TldFrame был изменён вручную. Обновление отменено.");
        Directory.CreateDirectory(History);
        string backup = Path.Combine(History, Unique("upgrade-prev"));
        CopyDirectoryFiles(Mod, backup);
        byte[] newBoot = Bundle("boot.gd");
        byte[] newPck = Bundle(PckName);
        string newMarker = Stamp + "\n" + Digest(orig) + "\n" + Digest(added) + "\n" + hadFlag;
        RequireGameClosed();
        ReplaceFile(Path.Combine(Mod, PckName), newPck);
        ReplaceFile(Path.Combine(Mod, "boot.gd"), newBoot);
        string legacyPck = Path.Combine(Mod, LegacyPckName);
        if (File.Exists(legacyPck)) { CheckLink(legacyPck); File.Delete(legacyPck); }
        ReplaceFile(Marker, Utf8.GetBytes(newMarker));
        return "Обновлено с " + prevVer + " до 3.1. Ваши настройки и откат сохранены. Копия: " + backup;
    }
    static string Install(string game) {
        CheckGame(game); RequireGameClosed(); CheckLink(Home); CheckLink(Cfg); CheckLink(Mod);
        string prev = DetectedPrevVersion();
        if (prev != null) return UpgradeFromPrevious(game, prev);
        if (Directory.Exists(Mod) || File.Exists(Mod)) throw new IOException("Папка tld_frame уже существует. Текущие файлы сохранены.");
        Directory.CreateDirectory(Home);
        if (Directory.Exists(Cfg)) throw new IOException("Ожидался файл override.cfg, найдена папка.");
        bool had = File.Exists(Cfg);
        byte[] before = Read(Cfg), merged = Merge(before);
        var stage = Path.Combine(Home, Unique(".frametime-install"));
        Directory.CreateDirectory(stage);
        try {
            File.WriteAllBytes(Path.Combine(stage, "boot.gd"), Bundle("boot.gd"));
            File.WriteAllBytes(Path.Combine(stage, PckName), Bundle(PckName));
            File.WriteAllBytes(Path.Combine(stage, "override.before"), before);
            File.WriteAllBytes(Path.Combine(stage, "override.after"), merged);
            File.WriteAllText(Path.Combine(stage, ".installed"), Stamp + "\n" + Digest(before) + "\n" + Digest(merged) + "\n" + (had ? "existing" : "new"), Utf8);
            if (had != File.Exists(Cfg) || !Read(Cfg).SequenceEqual(before)) throw new IOException("Игра изменила профиль. Повторите после её закрытия.");
            RequireGameClosed();
            Directory.Move(stage, Mod);
            try { ReplaceFile(Cfg, merged); } catch { Directory.Move(Mod, stage); throw; }
        } finally {
            if (Directory.Exists(stage)) {
                foreach (string n in new[]{"boot.gd", PckName, "override.before", "override.after", ".installed"}) {
                    string f = Path.Combine(stage, n); if (File.Exists(f)) File.Delete(f);
                }
                if (Directory.GetFileSystemEntries(stage).Length == 0) Directory.Delete(stage);
            }
        }
        return "Готово. Запустите игру через Steam. F7 открывает панель FrameTime 3.1.";
    }
    static string Restore() {
        RequireGameClosed(); CheckLink(Home); CheckLink(Cfg); CheckLink(Mod); CheckLink(History);
        byte[] orig, added;
        string hadFlag;
        ValidateStamp(out orig, out added, out hadFlag);
        bool created = hadFlag == "new";
        if (!File.Exists(Cfg)) throw new IOException("Файл override.cfg отсутствует. Копии сохранены в tld_frame.");
        byte[] now = Read(Cfg);
        byte[] result = Unmerge(now, orig, added);
        Directory.CreateDirectory(History);
        string backup = Path.Combine(History, Unique("rollback"));
        Directory.CreateDirectory(backup);
        File.WriteAllBytes(Path.Combine(backup, "override.at-rollback"), now);
        if (!File.Exists(Cfg) || !Read(Cfg).SequenceEqual(now)) throw new IOException("Во время отката настройки изменились.");
        bool erase = created && result.Length == 0;
        RequireGameClosed();
        if (erase) File.Delete(Cfg); else ReplaceFile(Cfg, result);
        try { Directory.Move(Mod, Path.Combine(backup, "tld_frame")); }
        catch { ReplaceFile(Cfg, now); throw; }
        return "FrameTime отключён. Прежняя конфигурация восстановлена. Копия хранится в " + backup;
    }
    readonly TextBox pathBox = new TextBox();
    readonly Button apply = new Button(), restore = new Button();
    readonly Label state = new Label();
    static readonly Color Ink = Color.FromArgb(229, 236, 237), Dim = Color.FromArgb(182, 197, 204), Gold = Color.FromArgb(251, 197, 103);
    Label LabelAt(string text, int x, int y, int width, int height, float size, Color color, FontStyle style = FontStyle.Regular) {
        var l = new Label { Text = text, ForeColor = color, Font = new Font("Segoe UI", size, style), AutoSize = false, UseMnemonic = false };
        l.SetBounds(x, y, width, height); Controls.Add(l); return l;
    }
    void ButtonAt(Button b, string title, int x, int y, int width, Color fg, Color bg, EventHandler click) {
        b.Text = title; b.Cursor = Cursors.Hand; b.ForeColor = fg; b.BackColor = bg;
        b.FlatStyle = FlatStyle.Flat; b.FlatAppearance.BorderSize = 0;
        b.Font = new Font("Segoe UI", 10, FontStyle.Bold);
        b.SetBounds(x, y, width, 40); b.Click += click; Controls.Add(b);
    }
    void ShowState() {
        bool current = IsCurrentInstalled();
        string prev = DetectedPrevVersion();
        var cfg = new Ini(Read(Cfg));
        bool oldOpt = cfg.Get("autoload", "TldOpt") == OldHook;
        if (current) {
            state.Text = "Установлен 3.1   •   F7 открывает настройки в игре";
            state.ForeColor = Color.FromArgb(152, 226, 183);
            apply.Text = "Установлен";
            apply.Enabled = false;
            restore.Enabled = true;
        } else if (prev != null) {
            state.Text = "Найдена версия " + prev + "   •   доступно обновление до 3.1 (настройки сохранятся)";
            state.ForeColor = Gold;
            apply.Text = "Обновить до 3.1";
            apply.Enabled = true;
            restore.Enabled = true;
        } else {
            state.Text = oldOpt ? "Найден TldOpt   •   при установке его загрузка отключится" : "Готов к установке   •   профиль текущего пользователя";
            state.ForeColor = Gold;
            apply.Text = "Установить";
            apply.Enabled = true;
            restore.Enabled = false;
        }
    }
    void Execute(bool remove) {
        try {
            string msg = remove ? Restore() : Install(pathBox.Text.Trim());
            ShowState(); MessageBox.Show(this, msg, NameOfMod, MessageBoxButtons.OK, MessageBoxIcon.Information);
        } catch (Exception e) { MessageBox.Show(this, e.Message, NameOfMod, MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }
    FrameTimeSetup(string game) {
        Text = NameOfMod;
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        Font = new Font("Segoe UI", 10);
        FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(650, 396);
        ForeColor = Ink; BackColor = Color.FromArgb(20, 29, 35);
        LabelAt("THE LONG DRIVE    /    GODOT 4.8", 24, 18, 500, 24, 9, Gold, FontStyle.Bold);
        LabelAt("FrameTime  3.1", 23, 41, 590, 44, 21, Ink, FontStyle.Bold);
        state.SetBounds(25, 92, 606, 28); state.Font = new Font("Segoe UI", 10, FontStyle.Bold); Controls.Add(state);
        LabelAt("Папка игры в Steam", 25, 130, 570, 23, 10, Dim);
        pathBox.Text = game; pathBox.BorderStyle = BorderStyle.FixedSingle;
        pathBox.SetBounds(27, 162, 486, 30); pathBox.BackColor = Color.FromArgb(237, 242, 242); Controls.Add(pathBox);
        Color minor = Color.FromArgb(49, 65, 75);
        ButtonAt(new Button(), "Обзор…", 524, 154, 99, Ink, minor, delegate {
            using (var dlg = new FolderBrowserDialog { SelectedPath = pathBox.Text, ShowNewFolderButton = false }) {
                if (dlg.ShowDialog(this) == DialogResult.OK) pathBox.Text = dlg.SelectedPath;
            }
        });
        LabelAt("Сначала выйдите из игры. EXE и сохранения не затрагиваются.\nНовое в 3.1: совместимость с обновлённой сборкой Godot 4.8\n(здания, озёра, билборды, деревни, кактусы, лут и мультиплеер).\nОбновление с 2.0/2.1/3.0, переключение в F7 и полный откат.", 25, 208, 602, 100, 10, Dim);
        ButtonAt(apply, "Установить", 27, 326, 194, BackColor, Gold, delegate { Execute(false); });
        ButtonAt(restore, "Вернуть как было", 232, 326, 194, Ink, minor, delegate {
            if (MessageBox.Show(this, "Вернуть прежнюю конфигурацию? Если раньше загружался TldOpt, его загрузка возобновится.", NameOfMod, MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes) Execute(true);
        });
        ButtonAt(new Button(), "Закрыть", 503, 326, 120, Ink, minor, delegate { Close(); });
        ShowState();
    }
    [STAThread] static int Main(string[] args) {
        try {
            string game = DefaultGame;
            var adjacent = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\..\.."));
            if (File.Exists(Path.Combine(adjacent, "TheLongDrive.exe"))) game = adjacent;
            if (args.Length > 1) game = args[1];
            if (args.Length == 0) {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new FrameTimeSetup(game)); return 0;
            }
            switch (args[0]) {
                case "--verify": CheckGame(game); return 0;
                case "--install": Console.WriteLine(Install(game)); return 0;
                case "--rollback": case "--uninstall": Console.WriteLine(Restore()); return 0;
                default: throw new ArgumentException("Ожидалось --install, --verify или --rollback.");
            }
        } catch (Exception e) {
            if (args.Length == 0) MessageBox.Show(e.Message, NameOfMod, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            else Console.Error.WriteLine(e.Message);
            return 2;
        }
    }
}
