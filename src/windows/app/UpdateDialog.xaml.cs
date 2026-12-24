using System.Windows;

namespace LanBridge;

public partial class UpdateDialog : Window
{
    internal UpdateDialog(UpdateInfo update, string current)
    {
        InitializeComponent();
        Heading.Text = "发现新版本 " + update.Version;
        Current.Text = "当前版本：" + current;
        Notes.Text = update.Notes;
    }

    void Download(object sender, RoutedEventArgs e) => DialogResult = true;
}
