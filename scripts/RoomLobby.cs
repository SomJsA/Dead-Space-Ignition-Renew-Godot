using System;
using System.Diagnostics;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;

internal sealed class RoomLobby : Form
{
    private readonly RoomLobbyClient client;
    private readonly Func<Action<ProcessStartInfo>, Task<bool>> launch;
    private readonly bool chinese;
    private readonly Timer poll = new Timer { Interval = 900 };
    private readonly Label host = new Label { AutoSize = true };
    private readonly Label guest = new Label { AutoSize = true };
    private readonly Label status = new Label { AutoSize = true, MaximumSize = new Size(460, 0) };
    private readonly TextBox invite = new TextBox { Width = 180, MaxLength = 12, CharacterCasing = CharacterCasing.Upper };
    private readonly ComboBox mode = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 135 };
    private readonly NumericUpDown level = new NumericUpDown { Minimum = 1, Maximum = RoomLobbyClient.LevelCount, Value = 1 };
    private readonly Button create = new Button { AutoSize = true }, join = new Button { AutoSize = true },
        copy = new Button { AutoSize = true }, configure = new Button { AutoSize = true },
        ready = new Button { AutoSize = true }, start = new Button { AutoSize = true },
        reset = new Button { AutoSize = true }, leave = new Button { AutoSize = true };
    private RoomSnapshot room;
    private bool busy, inGame;
    private int launchedRound;

    internal RoomLobby(RoomLobbyClient client, bool chinese, Func<Action<ProcessStartInfo>, Task<bool>> launch)
    {
        this.client = client;
        this.chinese = chinese;
        this.launch = launch;
        Text = T("异屏联机", "Online multiplayer");
        Font = SystemFonts.MessageBoxFont;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(500, 283);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterParent;
        var layout = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown,
            Padding = new Padding(16), WrapContents = false };
        layout.Controls.Add(new Label { Text = client.Server, AutoSize = true });
        mode.Items.AddRange(new object[] { T("路径追踪", "Trace Route"), T("系统接管", "System Override"),
                                          T("硬件破解", "Hardware Crack") });
        mode.SelectedIndex = 0;
        layout.Controls.Add(Row(mode, new Label { Text = T("关卡", "Level"), AutoSize = true },
                                level, create, configure));
        layout.Controls.Add(Row(new Label { Text = T("邀请码", "Invite code"), AutoSize = true }, invite, join, copy));
        layout.Controls.Add(host);
        layout.Controls.Add(guest);
        layout.Controls.Add(Row(ready, start, reset, leave));
        layout.Controls.Add(status);
        Controls.Add(layout);

        create.Text = T("建房", "Create room");
        join.Text = T("加入", "Join");
        copy.Text = T("复制", "Copy");
        start.Text = T("开始比赛", "Start match");
        reset.Text = T("准备下一局", "Set up rematch");
        leave.Text = T("离开房间", "Leave room");
        create.Click += async delegate
        {
            int selected = (int)level.Value;
            string selectedMode = SelectedMode;
            await UpdateRoom(() => client.Create(selectedMode, selected));
        };
        join.Click += async delegate { string code = invite.Text; await UpdateRoom(() => client.Join(code)); };
        invite.TextChanged += delegate { Display(); };
        copy.Click += delegate
        {
            if (room == null || String.IsNullOrEmpty(room.invite)) return;
            try { Clipboard.SetText(room.invite); }
            catch (System.Runtime.InteropServices.ExternalException) { invite.SelectAll(); invite.Focus(); }
        };
        configure.Click += async delegate { await Act("configure", (int)level.Value, SelectedMode); };
        ready.Click += async delegate { if (room != null) await Act("ready", !room.Local.ready); };
        start.Click += async delegate { await Act("start"); };
        reset.Click += async delegate { await Act("reset"); };
        leave.Click += async delegate { await Act("leave"); };
        poll.Tick += async delegate
        {
            var current = room;
            if (current != null) await UpdateRoom(() => client.Refresh(current));
        };
        FormClosing += async delegate(object sender, FormClosingEventArgs args)
        {
            if (room == null || args.CloseReason != CloseReason.UserClosing) return;
            args.Cancel = true;
            if (busy || inGame) return;
            await Act("leave");
            if (room == null && !IsDisposed) Close();
        };
        FormClosed += delegate { poll.Dispose(); };
        poll.Start();
        status.Text = client.CanHost ? T("建房或输入邀请码加入。", "Create a room or enter an invite.") :
            T("房主需先在排行榜设置绑定识别码。房客使用邀请码加入。",
              "Hosts bind an identification code in Leaderboard settings. Guests join with an invite.");
        Display();
    }

    private string T(string zh, string en) { return chinese ? zh : en; }
    private string SelectedMode
    {
        get { return RoomLobbyClient.Modes[mode.SelectedIndex]; }
    }

    private static FlowLayoutPanel Row(params Control[] controls)
    {
        var panel = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 5, 0, 3) };
        panel.Controls.AddRange(controls);
        return panel;
    }

    private async Task Act(string action, object value = null, string selectedMode = null)
    {
        var current = room;
        if (current == null) return;
        await UpdateRoom(() =>
        {
            var result = action == "ready" ? client.Ready(current, (bool)value) :
                client.Act(current, action, value, selectedMode);
            return action == "leave" ? null : result;
        });
    }

    private async Task UpdateRoom(Func<RoomSnapshot> request)
    {
        if (inGame || busy || IsDisposed) return;
        busy = true;
        Display();
        try
        {
            var next = await Task.Run(request);
            if (IsDisposed) return;
            if (next == null || next.phase == "closed") launchedRound = 0;
            if (next != null && (room == null || room.level != next.level) &&
                next.level >= level.Minimum && next.level <= level.Maximum) level.Value = next.level;
            if (next != null && (room == null || room.mode != next.mode))
                mode.SelectedIndex = Math.Max(0, Array.IndexOf(RoomLobbyClient.Modes, next.mode));
            room = next != null && next.phase != "closed" ? next : null;
            if (next != null && next.phase == "closed")
                status.Text = next.end != null && next.end.reason == "timeout"
                    ? T("房主连接超时，房间已关闭。", "The host timed out and the room closed.")
                    : T("房主已离开，房间已关闭。", "The host left and the room closed.");
            else status.Text = PhaseText();
            if (room != null && client.Compatible(room) && room.phase == "loading" &&
                room.round > launchedRound && !room.Local.loaded)
            {
                var ticket = room;
                launchedRound = ticket.round;
                Hide();
                inGame = await launch(process => client.ConfigureGame(process, ticket));
                if (!inGame && !IsDisposed)
                {
                    Show();
                    await Task.Run(() => client.Act(ticket, "leave"));
                    room = null;
                    launchedRound = 0;
                    status.Text = T("游戏启动失败，已离开本局。", "Game launch failed. You left the match.");
                }
            }
        }
        catch (RoomServerError error)
        {
            if (error.Code == "room_unavailable" || error.Code == "room_closed")
            {
                room = null;
                launchedRound = 0;
            }
            if (!IsDisposed) status.Text = ErrorText(error.Code);
        }
        catch (Exception)
        {
            if (!IsDisposed) status.Text = room == null ? T("无法连接房间服务器。", "Could not reach the room server.") :
                T("连接中断，正在重新连接。", "Connection interrupted. Reconnecting.");
        }
        finally
        {
            busy = false;
            if (!IsDisposed) Display();
        }
    }

    internal bool Engaged { get { return room != null || busy; } }

    internal async void GameExited(IWin32Window owner)
    {
        if (IsDisposed || !inGame) return;
        inGame = false;
        Show(owner);
        var current = room;
        if (current != null) await UpdateRoom(() => client.Refresh(current));
    }

    private void Display()
    {
        bool available = !busy && !inGame;
        bool hosting = room != null && room.slot == 1;
        bool waiting = room != null && room.phase == "waiting";
        bool matching = room != null && client.Compatible(room);
        if (room != null)
        {
            string code = room.invite ?? "";
            if (invite.Text != code) invite.Text = code;
        }
        invite.ReadOnly = room != null;
        invite.Enabled = available;
        level.Enabled = available && (room == null || (hosting && waiting && matching));
        mode.Enabled = level.Enabled;
        create.Enabled = available && room == null && client.CanHost;
        join.Enabled = available && room == null && invite.Text.Length == invite.MaxLength;
        copy.Visible = room != null && !String.IsNullOrEmpty(room.invite);
        configure.Visible = hosting && waiting;
        configure.Enabled = available && matching;
        configure.Text = T("应用选择", "Apply selection");
        ready.Visible = waiting;
        ready.Enabled = available && matching;
        ready.Text = room != null && room.Local.ready ? T("取消准备", "Cancel ready") : T("准备", "Ready");
        start.Visible = hosting && waiting;
        start.Enabled = available && start.Visible && matching && Array.TrueForAll(room.players, p => p.connected && p.ready);
        reset.Visible = hosting && room.phase == "ended";
        reset.Enabled = available && matching;
        leave.Visible = room != null;
        leave.Enabled = available;
        host.Text = T("房主 · 槽 1", "Host · Slot 1") + "  " + PlayerText(0);
        guest.Text = T("房客 · 槽 2", "Guest · Slot 2") + "  " + PlayerText(1);
    }

    private string PlayerText(int index)
    {
        if (room == null || !room.players[index].joined) return T("空位", "Open");
        var player = room.players[index];
        if (!player.connected) return T("连接中断", "Disconnected");
        if (player.loaded) return T("已进场", "Loaded");
        return player.ready ? T("已准备", "Ready") : T("已连接", "Connected");
    }

    private string PhaseText()
    {
        if (room == null) return T("当前没有加入房间。", "You are out of the room.");
        if (!client.Compatible(room)) return T("游戏版本不同，请离开后使用相同版本建房。", "Game versions differ. Leave and use the same version.");
        switch (room.phase)
        {
            case "waiting": return room.players[1].joined ? T("双方准备后，房主开始比赛。", "The host can start when both players are ready.") :
                T("把邀请码发给房客。", "Share the invite code with your guest.");
            case "loading": return T("正在同步加载关卡。", "Waiting for both games to load.");
            case "ended":
                if (room.end != null && room.end.reason == "finished")
                    return room.end.winner == 0 ? T("本局平局。", "The round ended in a tie.") :
                        T("本局胜者为槽位 ", "Round winner: slot ") + room.end.winner;
                if (room.end != null && room.end.reason == "left")
                    return T("房客已离开。准备下一局后可重新邀请。", "The guest left. Set up a new round to invite someone.");
                if (room.end != null && room.end.reason == "timeout")
                    return T("房客连接超时。准备下一局后可重新邀请。", "The guest timed out. Set up a new round to invite someone.");
                if (room.end != null && room.end.reason == "load_timeout")
                    return T("进场超时。可准备下一局。", "Loading timed out. You can prepare another round.");
                return T("本局已结束，可以重新准备。", "The match ended. You can prepare another round.");
            default: return T("比赛进行中。", "Match in progress.");
        }
    }

    private string ErrorText(string code)
    {
        switch (code)
        {
            case "invalid_invite": case "invite_unavailable": return T("邀请码无效、已使用或已过期。", "The invite is invalid, used or expired.");
            case "incompatible_build": return T("房主和房客需要相同的游戏版本。", "Host and guest need the same game version.");
            case "device_not_bound": return T("房主设备需先绑定识别码。", "Bind an identification code on the host device first.");
            case "room_changed": return T("房间状态已变化，正在刷新。", "The room changed. Refreshing.");
            case "room_unavailable": case "room_closed": return T("房间已关闭或当前席位已失效。", "The room closed or your seat expired.");
            case "players_not_ready": return T("双方需要在线并准备。", "Both players must be connected and ready.");
            default: return T("房间服务器未接受操作。", "The room server did not accept the action.");
        }
    }
}
