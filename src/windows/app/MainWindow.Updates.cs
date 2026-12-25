using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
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
    UpdateInfo? activeUpdate;
    CancellationTokenSource? download;
    string? installer;
    bool installing;
    static string UpdateHelper => Path.Combine(AppContext.BaseDirectory, "LanBridgeService.exe");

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
        if (manual) Reveal();
        if (activeUpdate != null) return;
        if (manual) manualUpdate = true;
        if (checkingUpdates) return;
        checkingUpdates = true;
        UpdateInfo? result = null;
        try {
            result = await UpdateInfo.Check(UpdateHelper, currentVersion);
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
                MessageBox.Show(this, result == null ? "未能从 GitHub 获取版本信息，请稍后重试。" :
                    $"已是最新版本。当前版本：{currentVersion}", "检查更新", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        if (manual || result.Version != lastPresented) pendingUpdate = result;
        PresentUpdate();
    }

    void PresentUpdate()
    {
        if (activeUpdate != null || pendingUpdate is not { } update || exiting || !IsVisible || !IsEnabled ||
            WindowState == WindowState.Minimized || (busy && !online) || !IsActive) return;
        pendingUpdate = null;
        lastPresented = update.Version;
        if (new UpdateDialog(update, currentVersion) { Owner = this }.ShowDialog() == true) DownloadUpdate(update);
    }

    void Badge(string text, string action, int? percent = null)
    {
        UpdateBadge.Visibility = Visibility.Visible;
        UpdateLabel.Text = text;
        UpdateAction.Content = action;
        UpdateBar.Visibility = percent.HasValue ? Visibility.Visible : Visibility.Collapsed;
        UpdateBar.Value = percent ?? 0;
    }

    async void DownloadUpdate(UpdateInfo update)
    {
        activeUpdate = update;
        using var source = download = new CancellationTokenSource();
        Badge("下载中 0%", "取消", 0);
        string? folder = null;
        try {
            folder = Directory.CreateTempSubdirectory("LanBridgeUpdate-").FullName;
            var progress = new Progress<int>(p => {
                if (download == source && !source.IsCancellationRequested) Badge($"下载中 {p}%", "取消", p);
            });
            await update.Fetch(UpdateHelper, folder, progress, source.Token);
            installer = Path.Combine(folder, "Setup.exe");
            Badge(update.Version, "立即更新");
        }
        catch (Exception) {
            if (folder != null) { try { Directory.Delete(folder, true); } catch (IOException) { } }
            if (source.IsCancellationRequested) { activeUpdate = null; UpdateBadge.Visibility = Visibility.Collapsed; }
            else Badge("下载或校验失败", "重试");
        }
        finally { download = null; }
    }

    async void UpdateClick(object sender, RoutedEventArgs e)
    {
        if (activeUpdate == null || installing || exiting) return;
        if (download != null) { download.Cancel(); return; }
        if (installer == null) { DownloadUpdate(activeUpdate); return; }
        if (busy) { Message("请先断开 VPN，再点「立即更新」。"); return; }
        installing = true;
        IsEnabled = false;
        try {
            using var file = await activeUpdate.VerifiedInstaller(installer);
            using var setup = Process.Start(new ProcessStartInfo(installer, "/UPDATE") {
                UseShellExecute = true, Verb = "runas"
            }) ?? throw new IOException();
            IsEnabled = true;
            Exit();
        }
        catch (System.ComponentModel.Win32Exception ex) when (ex.NativeErrorCode == 1223) {
            Message("已取消安装，可稍后更新。");
        }
        catch (Exception) {
            installer = null;
            Badge("安装失败", "重新下载");
        }
        finally { installing = false; IsEnabled = true; }
    }
}
