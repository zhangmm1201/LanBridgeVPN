using System;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Threading;

namespace LanBridge;

public partial class MainWindow
{
    static readonly string currentVersion = typeof(MainWindow).Assembly.GetName().Version!.ToString(3);
    readonly DispatcherTimer updateTimer = new() { Interval = TimeSpan.FromHours(12) };
    bool checkingUpdates, manualUpdate;
    string lastPresented = "";
    UpdateInfo? pendingUpdate;

    void StartUpdates()
    {
        ContentRendered += FirstDisplay;
        Activated += (_, _) => Dispatcher.BeginInvoke(PresentUpdate);
        updateTimer.Tick += (_, _) => CheckUpdates(false);
        updateTimer.Start();
    }

    void FirstDisplay(object? sender, EventArgs e)
    {
        ContentRendered -= FirstDisplay;
        CheckUpdates(false);
    }

    async void CheckUpdates(bool manual)
    {
        if (exiting) return;
        if (manual) { Reveal(); manualUpdate = true; }
        if (checkingUpdates) return;
        checkingUpdates = true;
        UpdateInfo? result = null;
        try {
            result = await UpdateInfo.Check(Path.Combine(AppContext.BaseDirectory, "LanBridgeService.exe"), currentVersion);
        }
        catch (Exception) { /* Automatic checks never interrupt a VPN session on network errors. */ }
        finally { checkingUpdates = false; }
        manual = manualUpdate;
        manualUpdate = false;
        if (exiting) return;
        if (result == null || result.Version == "")
        {
            if (result != null) pendingUpdate = null;
            if (manual && IsEnabled && IsVisible)
                MessageBox.Show(this, result == null ? "暂时无法检查更新，请检查网络连接，稍后重试。" :
                    $"已是最新版本。当前版本：{currentVersion}", "检查更新", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        if (manual || result.Version != lastPresented) pendingUpdate = result;
        PresentUpdate();
    }

    void PresentUpdate()
    {
        if (pendingUpdate is not { } update || exiting || !IsVisible || !IsEnabled ||
            WindowState == WindowState.Minimized || (busy && !online) || !IsActive) return;
        pendingUpdate = null;
        lastPresented = update.Version;
        if (new UpdateDialog(update, currentVersion) { Owner = this }.ShowDialog() != true) return;
        try { Process.Start(new ProcessStartInfo(update.Download) { UseShellExecute = true }); }
        catch (Exception) { MessageBox.Show(this, "无法打开浏览器，请前往 GitHub Releases 下载。", "下载更新"); }
    }
}
