using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

internal sealed class LeaderboardLauncher
{
    private const string DefaultOrigin = "http://47.100.249.26:8787";
    private static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "HLEIG-Ignition", "leaderboard");
    private static readonly string SettingsPath = Path.Combine(Folder, "settings.json");
    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer();

    public int Mode { get; set; }
    public string Address { get; set; }
    public string Token { get; set; }
    public string Mask { get; set; }

    private bool Bound { get { return !String.IsNullOrEmpty(Mask); } }
    private string Origin { get { return Mode == 0 ? DefaultOrigin : NormalizeOrigin(Address); } }

    private static LeaderboardLauncher Load()
    {
        return File.Exists(SettingsPath)
            ? Json.Deserialize<LeaderboardLauncher>(File.ReadAllText(SettingsPath))
            : new LeaderboardLauncher();
    }

    private void Save()
    {
        Directory.CreateDirectory(Folder);
        string stage = Path.Combine(Folder, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            File.WriteAllText(stage, Json.Serialize(this), Encoding.UTF8);
            if (File.Exists(SettingsPath)) File.Replace(stage, SettingsPath, null);
            else File.Move(stage, SettingsPath);
        }
        finally
        {
            if (File.Exists(stage)) File.Delete(stage);
        }
    }

    private static string NormalizeOrigin(string address)
    {
        Uri uri;
        if (!Uri.TryCreate(address.Trim(), UriKind.Absolute, out uri)
            || (uri.Scheme != "http" && uri.Scheme != "https") || String.IsNullOrEmpty(uri.Host)
            || uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0
            || uri.AbsolutePath != "/" || uri.Port == 0 || address.Contains("\\"))
            throw new FormatException();
        return uri.GetLeftPart(UriPartial.Authority).ToLowerInvariant();
    }

    private static string NormalizeDigits(string input)
    {
        var digits = new StringBuilder(input.Length);
        for (int i = 0; i < input.Length; i++)
        {
            int digit = CharUnicodeInfo.GetDecimalDigitValue(input, i);
            if (digit < 0) throw new FormatException();
            digits.Append((char)('0' + digit));
            if (Char.IsSurrogatePair(input, i)) i++;
        }
        return digits.ToString();
    }

    private static bool ValidToken(string token)
    {
        if (token.Length > 512) return false;
        foreach (char value in token)
            if (value < 33 || value > 126) return false;
        return true;
    }

    private static string Hex(byte[] data)
    {
        return BitConverter.ToString(data).Replace("-", "").ToLowerInvariant();
    }

    private static byte[] DeviceSecret()
    {
        try
        {
            using (var registry = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
            using (var key = registry.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography"))
            {
                Guid id;
                if (key != null && Guid.TryParse(key.GetValue("MachineGuid") as string, out id))
                {
                    using (var digest = SHA256.Create())
                        return digest.ComputeHash(Encoding.UTF8.GetBytes("hleig-windows-device-v2\0" + id.ToString("D")));
                }
            }
        }
        catch (System.Security.SecurityException) { }
        catch (UnauthorizedAccessException) { }
        return InstallationSecret();
    }

    private static byte[] InstallationSecret()
    {
        Directory.CreateDirectory(Folder);
        var path = Path.Combine(Folder, "device-key");
        if (!File.Exists(path))
        {
            var secret = new byte[32];
            using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(secret);
            var stage = Path.Combine(Folder, Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                File.WriteAllBytes(stage, secret);
                try { File.Move(stage, path); }
                catch (IOException) { if (!File.Exists(path)) throw; }
            }
            finally
            {
                if (File.Exists(stage)) File.Delete(stage);
            }
        }
        byte[] key = File.ReadAllBytes(path);
        if (key.Length != 32) throw new IOException("Invalid leaderboard installation key.");
        return key;
    }

    private string Device()
    {
        using (var hmac = new HMACSHA256(DeviceSecret()))
            return Hex(hmac.ComputeHash(Encoding.ASCII.GetBytes(Origin)));
    }

    private string Credential(string root)
    {
        string token = Mode == 0 ? File.ReadAllText(Path.Combine(root, "runtime", "leaderboard-preset.txt")).Trim()
                                 : Token ?? String.Empty;
        if (!ValidToken(token)) throw new FormatException();
        return token;
    }

    internal static void ConfigureGame(ProcessStartInfo game, string root)
    {
        game.EnvironmentVariables["HLEIG_LB_MODE"] = "off";
        var saved = Load();
        if (!saved.Bound || (saved.Mode != 0 && saved.Mode != 1)) return;
        game.EnvironmentVariables["HLEIG_LB_ORIGIN"] = saved.Origin;
        game.EnvironmentVariables["HLEIG_LB_DEVICE"] = saved.Device();
        game.EnvironmentVariables["HLEIG_LB_TOKEN"] = saved.Credential(root);
        game.EnvironmentVariables["HLEIG_LB_MODE"] = "active";
    }

    internal static RoomLobbyClient LoadRoomClient(string root, string data)
    {
        var saved = Load();
        if (saved.Mode != 0 && saved.Mode != 1) throw new RoomServerError("server_disabled");
        return new RoomLobbyClient(saved.Origin, saved.Credential(root),
            saved.Bound ? saved.Device() : null, RoomLobbyClient.Fingerprint(data));
    }

    private Dictionary<string, object> Post(string operation, string payload, string root)
    {
        var request = (HttpWebRequest)WebRequest.Create(Origin + "/v2/xam/" + operation);
        request.Proxy = null;
        request.AllowAutoRedirect = false;
        request.KeepAlive = false;
        request.Timeout = 4000;
        request.ReadWriteTimeout = 2000;
        request.Method = "POST";
        request.ContentType = "application/json";
        request.Headers.Add("X-HLEIG-Platform", "windows");
        request.Headers.Add("X-HLEIG-Device", Device());
        string token = Credential(root);
        if (token.Length != 0) request.Headers[HttpRequestHeader.Authorization] = "Bearer " + token;
        var bytes = Encoding.UTF8.GetBytes(payload);
        request.ContentLength = bytes.Length;
        using (var output = request.GetRequestStream()) output.Write(bytes, 0, bytes.Length);
        using (var response = (HttpWebResponse)request.GetResponse())
        using (var stream = response.GetResponseStream())
        using (var reader = new StreamReader(stream, Encoding.UTF8))
        {
            var buffer = new char[4097];
            int count = reader.ReadBlock(buffer, 0, buffer.Length);
            if (response.StatusCode != HttpStatusCode.OK || count == buffer.Length) throw new IOException();
            return Json.Deserialize<Dictionary<string, object>>(new string(buffer, 0, count));
        }
    }

    private static bool HasStatus(Dictionary<string, object> reply, string expected)
    {
        object status;
        return reply != null && reply.TryGetValue("status", out status) && expected.Equals(status);
    }

    private void Unbind(string root)
    {
        if (!HasStatus(Post("unbind", "{}", root), "unbound")) throw new IOException();
    }

    private sealed class ReplacementRequired : IOException
    {
        public readonly string Ticket;
        public ReplacementRequired(string ticket) { Ticket = ticket; }
    }

    private void Bind(string digits, string root, string ticket)
    {
        string masked = digits.Length <= 6 ? "***"
            : digits.Substring(0, 3) + "***" + digits.Substring(digits.Length - 3);
        string code;
        using (var digest = SHA256.Create())
            code = Hex(digest.ComputeHash(Encoding.ASCII.GetBytes("hleig-code-v2\0" + Origin + "\0" + digits)));
        var payload = new Dictionary<string, string> { { "code_key", code }, { "masked_code", masked } };
        if (ticket != null) payload["replacement_ticket"] = ticket;
        var reply = Post("bind", Json.Serialize(payload), root);
        object value;
        if (HasStatus(reply, "replace_required") && reply.TryGetValue("replacement_ticket", out value))
        {
            var replacement = value as string;
            if (replacement != null && System.Text.RegularExpressions.Regex.IsMatch(replacement, "^[0-9a-f]{64}$"))
                throw new ReplacementRequired(replacement);
        }
        if (!HasStatus(reply, "bound")) throw new IOException();
        Mask = masked;
    }

    internal static void Show(Form parent, string root, bool chinese)
    {
        var saved = Load();
        using (var dialog = new Form {
            Text = chinese ? "排行榜服务器" : "Leaderboard server", ClientSize = new Size(500, 230),
            StartPosition = FormStartPosition.CenterParent, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false
        })
        {
            bool bound = saved.Bound;
            var fields = new TableLayoutPanel { ColumnCount = 2, RowCount = 6, Dock = DockStyle.Fill,
                Padding = new Padding(14) };
            fields.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33));
            fields.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 67));
            var mode = new ComboBox { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList };
            mode.Items.AddRange(chinese ? new object[] { "国服（内测）", "自定义服务器", "关闭在线排行榜" }
                : new object[] { "China server (internal test)", "Custom server", "Disable online leaderboard" });
            mode.SelectedIndex = saved.Mode < 0 || saved.Mode > 2 ? 0 : saved.Mode;
            var origin = new TextBox { Dock = DockStyle.Fill, Text = saved.Address };
            var token = new TextBox { Dock = DockStyle.Fill, Text = saved.Token, UseSystemPasswordChar = true };
            var code = new TextBox { Dock = DockStyle.Fill, Text = saved.Mask };
            var status = new Label { AutoSize = true, Dock = DockStyle.Fill };
            var action = new Button { AutoSize = true, Dock = DockStyle.Right,
                Text = bound ? (chinese ? "注销本设备" : "Unbind this device")
                    : (chinese ? "保存／绑定" : "Save / bind") };
            AddRow(fields, 0, chinese ? "服务器" : "Server", mode);
            AddRow(fields, 1, chinese ? "自定义地址" : "Custom URL", origin);
            AddRow(fields, 2, chinese ? "自定义令牌" : "Custom token", token);
            AddRow(fields, 3, chinese ? "数字识别码" : "Numeric code", code);
            fields.Controls.Add(status, 0, 4);
            fields.SetColumnSpan(status, 2);
            fields.Controls.Add(action, 1, 5);
            Action update = delegate {
                mode.Enabled = !bound;
                origin.Enabled = token.Enabled = !bound && mode.SelectedIndex == 1;
                code.Enabled = !bound && mode.SelectedIndex != 2;
            };
            update();
            mode.SelectedIndexChanged += delegate { update(); };
            action.Click += async delegate
            {
                action.Enabled = false;
                dialog.ControlBox = false;
                try
                {
                    if (bound)
                    {
                        await Task.Run(delegate { saved.Unbind(root); });
                        saved.Mask = "";
                    }
                    else
                    {
                        saved.Mode = mode.SelectedIndex;
                        saved.Address = origin.Text.Trim();
                        saved.Token = token.Text.Trim();
                        string digits = saved.Mode == 2 ? "" : NormalizeDigits(code.Text);
                        if (saved.Mode == 1) saved.Address = NormalizeOrigin(saved.Address);
                        if (!ValidToken(saved.Token)) throw new FormatException();
                        if (digits.Length != 0)
                        {
                            string ticket = null;
                            for (;;)
                            {
                                try
                                {
                                    await Task.Run(delegate { saved.Bind(digits, root, ticket); });
                                    break;
                                }
                                catch (ReplacementRequired warning)
                                {
                                    var choice = MessageBox.Show(dialog,
                                        chinese ? "识别码已绑定 5 台设备。继续将移除最久未登录的设备，并清空该设备的排行榜成绩。"
                                            : "This code has five devices. Continuing removes the least recently signed-in device and erases its leaderboard scores.",
                                        chinese ? "替换已绑定设备？" : "Replace a bound device?",
                                        MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
                                    if (choice != DialogResult.Yes) return;
                                    ticket = warning.Ticket;
                                }
                            }
                        }
                    }
                    saved.Save();
                    dialog.Close();
                }
                catch (FormatException)
                {
                    status.Text = chinese ? "请检查地址、令牌及纯数字识别码。" : "Check the URL, token and digits-only code.";
                }
                catch (WebException error)
                {
                    using (var reply = error.Response as HttpWebResponse)
                        status.Text = reply != null && reply.StatusCode == HttpStatusCode.Conflict
                            ? (chinese ? "已达到设备上限，或本设备已绑定其他识别码。"
                                       : "Device limit reached, or this device is already bound.")
                            : (chinese ? "连接失败。请检查服务器及版本。" : "Check the connection and server version.");
                }
                catch (Exception)
                {
                    status.Text = chinese ? "无法保存排行榜设置。" : "Could not save leaderboard settings.";
                }
                finally
                {
                    if (!dialog.IsDisposed) { action.Enabled = true; dialog.ControlBox = true; }
                }
            };
            dialog.AcceptButton = action;
            dialog.Controls.Add(fields);
            dialog.ShowDialog(parent);
        }
    }

    private static void AddRow(TableLayoutPanel fields, int row, string label, Control control)
    {
        fields.RowStyles.Add(new RowStyle(SizeType.Absolute, 29));
        fields.Controls.Add(new Label { Text = label, AutoSize = true, Anchor = AnchorStyles.Left }, 0, row);
        fields.Controls.Add(control, 1, row);
    }
}
