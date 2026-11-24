using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Text;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;

internal sealed class PreviewLauncher : Form
{
    private readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    private readonly CheckBox captions = new CheckBox { Checked = true, AutoSize = true };
    private readonly ComboBox interfaceLanguage = Choice();
    private readonly ComboBox captionLanguage = Choice();
    private readonly Button play = new Button { Height = 40, Dock = DockStyle.Fill };
#if HLEIG_REMOTE_LEADERBOARD
    private readonly Button leaderboard = new Button { Dock = DockStyle.Fill };
    private readonly Button multiplayer = new Button { Dock = DockStyle.Fill };
    private RoomLobby roomLobby;
#endif
    private readonly Label title = new Label { AutoSize = true, UseCompatibleTextRendering = true };
    private readonly Label interfaceLabel = new Label { AutoSize = true };
    private readonly Label captionLabel = new Label { AutoSize = true };
    private readonly Label status = new Label { AutoSize = true };
    private readonly Timer timer = new Timer { Interval = 35 };
    private readonly PrivateFontCollection fonts = new PrivateFontCollection();
    private readonly object clock = new object();
    private string movie;
    private int milliseconds = -1;
    private Process game;
    private bool starting;
    private CaptionWindow overlay;
    private List<Cue> track = new List<Cue>();
    private string trackMovie;

    [STAThread]
    private static void Main()
    {
        SetProcessDPIAware();
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new PreviewLauncher());
    }

    private PreviewLauncher()
    {
        ClientSize = new Size(465, 246);
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        Font = SystemFonts.MessageBoxFont;
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2,
                                           Padding = new Padding(20), RowCount = 6 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 53));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 47));
        foreach (int height in new[] { 43, 32, 32, 28, 28, 42 })
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, height));
        layout.Controls.Add(title, 0, 0); layout.SetColumnSpan(title, 2);
        layout.Controls.Add(interfaceLabel, 0, 1); layout.Controls.Add(interfaceLanguage, 1, 1);
        layout.Controls.Add(captionLabel, 0, 2); layout.Controls.Add(captionLanguage, 1, 2);
        layout.Controls.Add(captions, 0, 3); layout.SetColumnSpan(captions, 2);
        layout.Controls.Add(status, 0, 4); layout.SetColumnSpan(status, 2);
        layout.Controls.Add(play, 0, 5); layout.SetColumnSpan(play, 2);
#if HLEIG_REMOTE_LEADERBOARD
        ClientSize = new Size(465, 314);
        layout.RowCount += 2;
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 32));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 32));
        layout.Controls.Add(leaderboard, 0, 6);
        layout.SetColumnSpan(leaderboard, 2);
        leaderboard.Click += delegate { LeaderboardLauncher.Show(this, root, Chinese); };
        layout.Controls.Add(multiplayer, 0, 7);
        layout.SetColumnSpan(multiplayer, 2);
        multiplayer.Click += async delegate { await OpenRoomLobby(); };
#endif
        Controls.Add(layout);
        ReadSettings();
        ApplyLanguage();
        ApplyTitleFont();
        interfaceLanguage.SelectedIndexChanged += delegate { ApplyLanguage(); SaveSettings(); };
        captionLanguage.SelectedIndexChanged += delegate { SaveSettings(); };
        captions.CheckedChanged += delegate { captionLanguage.Enabled = captions.Checked; SaveSettings(); };
        captionLanguage.Enabled = captions.Checked;
        play.Click += async delegate { await StartGame(); };
        timer.Tick += delegate { PollGame(); };
        FormClosed += delegate { if (overlay != null) overlay.Dispose(); fonts.Dispose(); };
    }

    private static ComboBox Choice()
    {
        var box = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Dock = DockStyle.Top };
        box.Items.AddRange(new object[] { "简体中文", "English" });
        box.SelectedIndex = 0;
        return box;
    }

    private bool Chinese { get { return interfaceLanguage.SelectedIndex == 0; } }
    private string SettingsPath { get { return Path.Combine(root, "launcher-settings.txt"); } }
    private string DataPath { get { return Path.Combine(root, "xbox360-preview-data-zh-cn-v3"); } }
    private string TitleRoot { get { return Path.Combine(DataPath, "x360rs_verified", "58410A7B"); } }

    private void ReadSettings()
    {
        if (!File.Exists(SettingsPath)) return;
        try
        {
            var fields = File.ReadAllLines(SettingsPath);
            if (fields.Length != 3) return;
            interfaceLanguage.SelectedIndex = fields[0] == "en" ? 1 : 0;
            captionLanguage.SelectedIndex = fields[1] == "en" ? 1 : 0;
            captions.Checked = fields[2] != "off";
        }
        catch (IOException) { }
    }

    private void SaveSettings()
    {
        try
        {
            File.WriteAllLines(SettingsPath, new[] { Chinese ? "zh-CN" : "en",
                captionLanguage.SelectedIndex == 0 ? "zh-CN" : "en", captions.Checked ? "on" : "off" });
        }
        catch (IOException) { status.Text = Chinese ? "无法保存设置" : "Could not save settings"; }
        catch (UnauthorizedAccessException) { status.Text = Chinese ? "无法保存设置" : "Could not save settings"; }
    }

    private void ApplyLanguage()
    {
        title.Text = Text = Chinese ? "死亡空间：导火索" : "Dead Space: Ignition";
        interfaceLabel.Text = Chinese ? "启动器语言" : "Launcher language";
        captionLabel.Text = Chinese ? "剧情字幕语言" : "Subtitle language";
        captions.Text = Chinese ? "显示剧情字幕" : "Show story subtitles";
        play.Text = Chinese ? "开始游戏" : "Start game";
#if HLEIG_REMOTE_LEADERBOARD
        leaderboard.Text = Chinese ? "排行榜服务器" : "Leaderboard server";
        multiplayer.Text = Chinese ? "异屏联机" : "Online multiplayer";
#endif
    }

    private Font LoadFont(string name, float size)
    {
        var path = Path.Combine(DataPath, "fonts", name);
        if (File.Exists(path))
        {
            try
            {
                using (var collection = new PrivateFontCollection())
                {
                    collection.AddFontFile(path);
                    string family = collection.Families[0].Name;
                    foreach (FontFamily known in fonts.Families)
                        if (known.Name == family) return new Font(known, size);
                    fonts.AddFontFile(path);
                    foreach (FontFamily known in fonts.Families)
                        if (known.Name == family) return new Font(known, size);
                }
            }
            catch (ArgumentException) { }
        }
        return new Font("Microsoft YaHei UI", size);
    }

    private void ApplyTitleFont() { title.Font = LoadFont("mstiffhei-title.ttf", 19); }

    private void PrepareGameData()
    {
        var prepare = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File " +
            Quote(Path.Combine(root, "Start-Ignition.ps1")) + " -PrepareOnly")
            { UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true };
        using (var unpack = Process.Start(prepare))
        {
            string error = unpack.StandardError.ReadToEnd();
            unpack.WaitForExit();
            if (unpack.ExitCode != 0) throw new IOException(error.Trim());
        }
    }

    private void EnableLaunchControls(bool enabled)
    {
        play.Enabled = enabled;
#if HLEIG_REMOTE_LEADERBOARD
        multiplayer.Enabled = enabled;
        leaderboard.Enabled = enabled;
#endif
    }

#if HLEIG_REMOTE_LEADERBOARD
    private async Task OpenRoomLobby()
    {
        if (game != null || starting) return;
        if (roomLobby != null)
        {
            roomLobby.Activate();
            return;
        }
        starting = true;
        EnableLaunchControls(false);
        status.Text = Chinese ? "正在准备联机数据…" : "Preparing online play…";
        try
        {
            var client = await Task.Run(delegate
            {
                PrepareGameData();
                return LeaderboardLauncher.LoadRoomClient(root, TitleRoot);
            });
            if (IsDisposed) return;
            roomLobby = new RoomLobby(client, Chinese, StartGame);
            roomLobby.FormClosed += delegate { roomLobby = null; };
            roomLobby.Show(this);
            status.Text = "";
        }
        catch (Exception)
        {
            if (!IsDisposed) status.Text = Chinese ? "无法打开联机房间。请检查排行榜服务器设置及游戏数据。" :
                "Could not open online play. Check the server settings and game data.";
        }
        finally
        {
            starting = false;
            if (!IsDisposed) EnableLaunchControls(true);
        }
    }
#endif

    private async Task<bool> StartGame(Action<ProcessStartInfo> configure = null)
    {
        if (game != null || starting) return false;
#if HLEIG_REMOTE_LEADERBOARD
        if (configure == null && roomLobby != null && roomLobby.Engaged)
        {
            status.Text = Chinese ? "请先离开联机房间。" : "Leave your online room first.";
            return false;
        }
#endif
        starting = true;
        EnableLaunchControls(false);
        status.Text = Chinese ? "正在准备游戏数据…" : "Preparing game data…";
        string language = captionLanguage.SelectedIndex == 0 ? "zh-CN" : "en";
        try
        {
            if (configure == null) await Task.Run((Action)PrepareGameData);
            if (IsDisposed) return false;
            ApplyTitleFont();
            var runtime = Path.Combine(root, "runtime");
            var info = new ProcessStartInfo(Path.Combine(runtime, "ds_ignition.exe"),
                Quote("--title.game_root=" + TitleRoot) + " " + Quote("--app.user_root=" + Path.Combine(root, "userdata")) +
                " " + Quote("--lan.chinese_font=" + Path.Combine(DataPath, "fonts", "SweiShearSansCJKsc-Regular-story.ttf")) +
                " --kernel.license_mask=1 --hid.mnk_mode=true --ui.fullscreen=false --ui.window_width=1280" +
                " --ui.window_height=720 --ui.aspect_ratio=16:9 --gpu.frame_limit=60 --gpu.resolution_scale_x=1" +
                " --gpu.resolution_scale_y=1 --gpu.xenos.swap_post_effect=none")
                { UseShellExecute = false, WorkingDirectory = runtime, RedirectStandardOutput = true };
            info.EnvironmentVariables["HLEIG_PC_SUBTITLE_CLOCK"] = captions.Checked ? "1" : "0";
#if HLEIG_REMOTE_LEADERBOARD
            try { LeaderboardLauncher.ConfigureGame(info, root); }
            catch (Exception)
            {
                MessageBox.Show(this, Chinese ? "排行榜设置无法读取，将离线启动。"
                    : "Leaderboard settings could not be loaded. Starting offline.", Text);
            }
#endif
            if (configure != null) configure(info);
            if (overlay != null) overlay.Dispose();
            overlay = new CaptionWindow(LoadFont("SweiShearSansCJKsc-Regular-story.ttf", 18), language);
            lock (clock) { movie = null; milliseconds = -1; }
            trackMovie = null;
            game = new Process { StartInfo = info };
            game.OutputDataReceived += ReadClock;
            game.Start();
            game.BeginOutputReadLine();
            timer.Start();
            Hide();
            return true;
        }
        catch (Exception error)
        {
            if (game != null) { game.Dispose(); game = null; }
            status.Text = Chinese ? "无法启动游戏" : "Could not start the game";
            MessageBox.Show(this, error.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return false;
        }
        finally
        {
            starting = false;
            if (game == null && !IsDisposed) EnableLaunchControls(true);
        }
    }

    private static string Quote(string value) { return "\"" + value + "\""; }

    private void ReadClock(object sender, DataReceivedEventArgs args)
    {
        string line = args.Data;
        if (line == null || !line.StartsWith("HLEIG_CAPTION ", StringComparison.Ordinal)) return;
        lock (clock)
        {
            if (line.StartsWith("HLEIG_CAPTION start ", StringComparison.Ordinal))
            {
                movie = Path.GetFileNameWithoutExtension(line.Substring(20));
                milliseconds = -1;
            }
            else if (line.StartsWith("HLEIG_CAPTION time ", StringComparison.Ordinal))
            {
                int value;
                if (int.TryParse(line.Substring(19), out value)) milliseconds = value;
            }
            else if (line == "HLEIG_CAPTION end") { movie = null; milliseconds = -1; }
        }
    }

    private void PollGame()
    {
        if (game.HasExited)
        {
            overlay.Hide();
            timer.Stop();
            game.Dispose();
            game = null;
            status.Text = "";
            EnableLaunchControls(true);
            Show();
#if HLEIG_REMOTE_LEADERBOARD
            if (roomLobby != null) roomLobby.GameExited(this);
#endif
            return;
        }
        string name;
        int position;
        lock (clock) { name = movie; position = milliseconds; }
        if (name == null) { overlay.Hide(); trackMovie = null; return; }
        if (trackMovie != name)
        {
            trackMovie = name;
            track = Cue.Load(Path.Combine(DataPath, "host_movies",
                name + "." + overlay.Language + ".srt"));
        }
        var cue = track.Find(item => item.Start <= position && position < item.End);
        IntPtr hwnd = GetForegroundWindow();
        uint pid;
        GetWindowThreadProcessId(hwnd, out pid);
        if (cue == null || pid != game.Id) { overlay.Hide(); return; }
        Rect client;
        var origin = new Point(0, 0);
        if (GetClientRect(hwnd, out client) && ClientToScreen(hwnd, ref origin))
            overlay.Render(cue.Text, new Rectangle(origin, new Size(client.Right, client.Bottom)));
    }

    private sealed class Cue
    {
        public int Start, End;
        public string Text;

        public static List<Cue> Load(string path)
        {
            var result = new List<Cue>();
            if (!File.Exists(path)) return result;
            foreach (string block in Regex.Split(File.ReadAllText(path).Replace("\r", "").Trim(), "\n\n+"))
            {
                string[] lines = block.Split(new[] { '\n' }, 3);
                if (lines.Length != 3) continue;
                string[] times = lines[1].Split(new[] { " --> " }, StringSplitOptions.None);
                TimeSpan start, end;
                if (times.Length == 2 && ParseTime(times[0], out start) && ParseTime(times[1], out end))
                    result.Add(new Cue { Start = (int)start.TotalMilliseconds, End = (int)end.TotalMilliseconds,
                                         Text = lines[2] });
            }
            return result;
        }

        private static bool ParseTime(string text, out TimeSpan time)
        {
            return TimeSpan.TryParseExact(text, @"hh\:mm\:ss\,fff", CultureInfo.InvariantCulture, out time);
        }
    }

    private sealed class CaptionWindow : Form
    {
        public readonly string Language;
        private readonly Label label;
        public CaptionWindow(Font font, string language)
        {
            Language = language;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.Black;
            TopMost = true;
            Opacity = 0.87;
            label = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter,
                ForeColor = Color.White, Font = font, UseCompatibleTextRendering = true, Padding = new Padding(10) };
            Controls.Add(label);
        }
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams
        {
            get { var p = base.CreateParams; p.ExStyle |= 0x080000a0; return p; }
        }
        public void Render(string text, Rectangle gameBounds)
        {
            int width = Math.Max(120, (int)(gameBounds.Width * 0.82));
            if (label.Text != text) label.Text = text;
            int height = Math.Max(40, label.GetPreferredSize(new Size(width, 0)).Height);
            var next = new Rectangle(gameBounds.Left + (gameBounds.Width - width) / 2,
                gameBounds.Bottom - Math.Max(16, gameBounds.Height / 18) - height, width, height);
            if (Bounds != next) Bounds = next;
            if (!Visible) Show();
        }
    }

    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
}
