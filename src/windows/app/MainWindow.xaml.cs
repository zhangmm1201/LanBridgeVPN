using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace LanBridge;

public partial class MainWindow : Window, IConnectionView
{
    readonly ProfileService profiles = new();
    IReadOnlyList<Entry> entries => profiles.Entries;
    readonly Forms.NotifyIcon tray;
    Entry? Selected => Profiles.SelectedItem as Entry;
    readonly ConnectionCoordinator connection;
    readonly DispatcherTimer durationTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly Stopwatch duration = new();
    bool busy => connection.Busy;
    bool online => connection.State is Phase.Online or Phase.GatewaySilent;
    bool exiting;
    string once = "";
    public MainWindow()
    {
        connection = new ConnectionCoordinator(new Tunnel(), this, Credentials.Get, profiles.Commit);
        InitializeComponent();
        tray = new Forms.NotifyIcon { Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!), Visible = true };
        tray.DoubleClick += (_, _) => Reveal();
        durationTimer.Tick += (_, _) => ShowDuration();
        IsVisibleChanged += (_, _) => UpdateTimer();
        Closing += OnClose;
        Refresh(null);
        StartUpdates();
    }
    public void Reveal() { Show(); WindowState = WindowState.Normal; Activate(); }
    void OnClose(object? sender, CancelEventArgs e)
    {
        if (exiting) return;
        e.Cancel = true; Hide();
    }
    void Exit()
    {
        if (!IsEnabled) return;
        exiting = true;
        download?.Cancel();
        if (busy) { Stop(); return; }
        tray.Visible = false; tray.Dispose(); Application.Current.Shutdown();
    }
    void Message(string text, bool error = false)
    {
        Hint.SetResourceReference(ForegroundProperty, error ? "Warn" : "Hint"); Hint.Text = text; Hint.ToolTip = text;
    }
    void Refresh(Entry? select)
    {
        Profiles.ItemsSource = entries;
        Profiles.SelectedItem = select;
        if (select != null) Profiles.ScrollIntoView(select);
        Empty.Visibility = entries.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        ExportButton.IsEnabled = entries.Count > 0;
        State("未连接");
        Message(select == null ? "选择一个配置后点击连接。" : "仅内网走 VPN，其他流量使用本地网络。");
    }
    void State(string value)
    {
        Status.Text = value; Profiles.IsEnabled = Tools.IsEnabled = !busy;
        var details = connection.Details;
        ProfileHeader.Visibility = ProfileList.Visibility = details == null ? Visibility.Visible : Visibility.Collapsed;
        Connected.DataContext = details;
        Connected.Visibility = details == null ? Visibility.Collapsed : Visibility.Visible;
        Dot.SetResourceReference(ShapeFill, connection.State == Phase.Online ? "Online" : busy ? "Pending" : "Hint");
        if (online && !duration.IsRunning)
        {
            duration.Restart();
            Connected.ScrollToTop();
        }
        if (!online) duration.Reset();
        StatusDetail.Text = busy ? "" : "·  SoftEther";
        UpdateTimer();
        ConnectButton.Content = busy ? online ? "断开连接" : "取消" : "连接";
        ConnectButton.IsEnabled = connection.State != Phase.Stopping && Selected != null;
        tray.Text = "岚桥 VPN · " + value;
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("打开岚桥 VPN", null, (_, _) => Reveal());
        if (!busy) foreach (var p in entries)
        {
            menu.Items.Add("连接 · " + p.Profile.Title.Replace("&", "&&"), null, (_, _) => {
                if (!IsEnabled || busy) return;
                Profiles.SelectedItem = p; Connect(this, new RoutedEventArgs());
            });
        }
        else menu.Items.Add(online ? "断开连接" : "取消连接", null, (_, _) => Stop());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("检查更新…", null, (_, _) => CheckUpdates(true));
        menu.Items.Add("退出", null, (_, _) => Exit());
        var previous = tray.ContextMenuStrip; tray.ContextMenuStrip = menu;
        if (previous != null) Dispatcher.BeginInvoke(previous.Dispose);
    }
    void UpdateTimer()
    {
        durationTimer.IsEnabled = online && IsVisible;
        if (durationTimer.IsEnabled) ShowDuration();
    }
    void ShowDuration()
    {
        var elapsed = duration.Elapsed;
        StatusDetail.Text = elapsed.TotalHours >= 1
            ? $"{(int)elapsed.TotalHours}:{elapsed.Minutes:00}:{elapsed.Seconds:00}"
            : $"{elapsed.Minutes}:{elapsed.Seconds:00}";
    }
    static readonly DependencyProperty ShapeFill = System.Windows.Shapes.Shape.FillProperty;
    void Selection(object sender, SelectionChangedEventArgs e)
    {
        once = ""; ConnectButton.IsEnabled = Selected != null;
        if (!busy) Message("仅内网走 VPN，其他流量使用本地网络。");
    }
    void Guard(Action work)
    {
        if (busy) return;
        try { work(); } catch (Exception ex) { Message(ex.Message, true); }
    }
    void Change(Entry? entry, bool copy = false) => Guard(() => {
        var editor = new Editor(entry, copy) { Owner = this };
        if (editor.ShowDialog() != true) return;
        profiles.Commit(editor.Result, editor.Password); Refresh(editor.Result);
        once = editor.Result.Remember ? "" : editor.Password;
        Message("配置已保存。点「连接」即可使用。");
    });
    void Add(object sender, RoutedEventArgs e) => Change(null);
    void Edit(object sender, RoutedEventArgs e) => Change((Entry)((Button)sender).DataContext);
    void EditSelection(object sender, MouseButtonEventArgs e)
    {
        if (Selected != null && e.OriginalSource is DependencyObject target && ItemsControl.ContainerFromElement(Profiles, target) is ListBoxItem)
            Change(Selected);
    }
    void More(object sender, RoutedEventArgs e)
    {
        var button = (Button)sender; var entry = (Entry)button.DataContext;
        var menu = new ContextMenu { PlacementTarget = button };
        void Item(string title, Action action) { var m = new MenuItem { Header = title }; m.Click += (_, _) => Guard(action); menu.Items.Add(m); }
        Item("复制配置", () => Change(entry, true)); Item("导出此配置", () => Write(new[] { entry }));
        Item("删除配置", () => {
            if (MessageBox.Show(this, $"删除「{entry.Profile.Title}」及其保存的密码？", "删除配置", MessageBoxButton.YesNo,
                MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            try { profiles.Delete(entry); } finally { Refresh(null); }
        });
        menu.IsOpen = true;
    }
    void Import(object sender, RoutedEventArgs e) => Guard(() => {
        var dialog = new OpenFileDialog { Filter = "岚桥 VPN 配置|*.json", Multiselect = true };
        if (dialog.ShowDialog(this) != true) return;
        var add = profiles.PreviewImport(dialog.FileNames);
        if (add.Count == 0) { Message("这些配置已存在。"); return; }
        string preview = string.Join("\n", add.Take(8).Select(x => x.Profile.Title + "  ·  " + x.Profile.Server + "  ·  " + x.Profile.User));
        if (MessageBox.Show(this, $"请核对来自可信来源的 {add.Count} 个配置：\n\n{preview}" + (add.Count > 8 ? "\n…" : "") + "\n\n导入后需在连接时输入密码。", "确认导入", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        profiles.Import(add);
        Refresh(add.Count == 1 ? add[0] : null); Message($"已导入 {add.Count} 个配置，重复项已跳过。");
    });
    void Export(object sender, RoutedEventArgs e) => Guard(() => Write(entries));
    void Write(IEnumerable<Entry> selected)
    {
        var dialog = new SaveFileDialog { FileName = "LanBridgeVPN.json", Filter = "无密码的配置文件|*.json", Title = "导出配置（不含密码）" };
        if (dialog.ShowDialog(this) != true) return;
        Store.Export(dialog.FileName, selected); Message("配置已导出，文件中不含密码。");
    }
    void Stop() => connection.Stop();

    async void Connect(object sender, RoutedEventArgs e)
    {
        if (busy) { Stop(); return; }
        if (Selected is not Entry item) return;
        var password = once; once = "";
        var running = connection.Connect(item, password);
        password = "";
        await running;
        if (exiting) Exit();
    }

    (Entry Item, string Password)? IConnectionView.PromptPassword(Entry item)
    {
        Reveal();
        var prompt = new Editor(item, prompt: true) { Owner = this };
        return prompt.ShowDialog() == true ? (prompt.Result, prompt.Password) : null;
    }

    void IConnectionView.UpdateConnection(Phase phase, string message, bool error)
    {
        if (phase == Phase.Idle)
        {
            var id = Selected?.Id;
            Refresh(entries.FirstOrDefault(x => x.Id == id));
        }
        else State(phase switch {
            Phase.Checking => "正在准备连接", Phase.Connecting => "正在连接", Phase.Online => "已连接",
            Phase.GatewaySilent => "内网网关无响应",
            Phase.Reconnecting => "正在重连", Phase.Stopping => "正在断开", _ => "未连接"
        });
        if (error && !exiting) Reveal();
        Message(message, error);
        if (phase is Phase.Idle or Phase.Online) Dispatcher.BeginInvoke(PresentUpdate);
    }
}
