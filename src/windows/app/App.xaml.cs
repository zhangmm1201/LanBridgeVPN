using System;
using System.Threading;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace LanBridge;

public partial class App : Application
{
    Mutex? instance;
    EventWaitHandle? show;
    RegisteredWaitHandle? listener;
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        instance = new Mutex(false, @"Local\LanBridgeVPN.Window", out bool first);
        show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\LanBridgeVPN.Show");
        if (!first) { show.Set(); Shutdown(); return; }
        try
        {
            Theme(); SystemEvents.UserPreferenceChanged += PreferenceChanged;
            MainWindow = new MainWindow();
            listener = ThreadPool.RegisterWaitForSingleObject(show, (_, _) => Dispatcher.BeginInvoke(() => ((MainWindow)MainWindow).Reveal()), null, -1, false);
            MainWindow.Show();
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "无法打开岚桥 VPN", MessageBoxButton.OK, MessageBoxImage.Error); Shutdown(1); }
    }
    void PreferenceChanged(object sender, UserPreferenceChangedEventArgs e) => Dispatcher.BeginInvoke(Theme);
    void Theme()
    {
        bool dark = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
        void Paint(string key, string day, string night) => Resources[key] = new SolidColorBrush((Color)ColorConverter.ConvertFromString(dark ? night : day));
        Paint("CanvasBrush", "#F4F8F8", "#172022"); Paint("Ink", "#132F34", "#EFF7F8");
        Paint("Card", "#FFFFFF", "#212D30"); Paint("Hint", "#536B70", "#B4C9CC");
        Paint("Edge", "#D6E1E1", "#39474B"); Paint("Accent", "#096D69", "#79DDD1");
        Paint("AccentInk", "#FFFFFF", "#102C2E"); Paint("Selected", "#E3F3EF", "#223E3D");
        Paint("Warn", "#AD3326", "#FF9B88");
        Paint("Online", "#21A452", "#46D782"); Paint("Pending", "#C87416", "#FFB95E");
        Resources["Sky"] = new BitmapImage(new Uri("pack://application:,,,/" + (dark ? "Dusk" : "Dawn") + ".png"));
    }
    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= PreferenceChanged;
        listener?.Unregister(null); show?.Dispose(); instance?.Dispose(); base.OnExit(e);
    }
}
