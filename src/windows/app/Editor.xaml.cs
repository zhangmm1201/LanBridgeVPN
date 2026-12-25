using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;

namespace LanBridge;

public partial class Editor : Window
{
    readonly Entry? original;
    readonly bool prompt;
    bool loaded;
    public Entry Result { get; private set; }
    public string Password => Secret.Password;
    public Editor(Entry? source, bool copy = false, bool prompt = false)
    {
        InitializeComponent(); this.prompt = prompt; original = copy ? null : source;
        var p = source?.Profile ?? Profile.Blank;
        Result = original ?? new Entry(Guid.NewGuid(), p, false, source?.SystemTrust == true);
        Title = Heading.Text = prompt ? "输入 VPN 密码" : original == null ? "新增配置" : "编辑配置";
        Caption.Text = prompt ? p.Title + "  ·  " + p.User : copy ? "已复制账号和网络设置，请重新输入密码。" : "请按管理员提供的信息填写。";
        Label.Text = copy ? "" : p.Name; Host.Text = p.Host; Port.Text = p.Port; Hub.Text = p.Hub; User.Text = p.User;
        Networks.Text = p.InsideNetworks ?? ""; Domains.Text = p.InsideDomains ?? "";
        Gateway.Text = p.Gateway; Dns.Text = p.Dns;
        Remember.IsChecked = original?.Remember == true;
        if (prompt)
        {
            Fields.Visibility = Advanced.Visibility = Visibility.Collapsed;
            Height = 320; SaveButton.Content = "连接";
        }
        MaxHeight = SystemParameters.WorkArea.Height;
        loaded = true; UpdateHints(); Deactivated += (_, _) => HideSecret();
        Loaded += (_, _) => { if (prompt) Secret.Focus(); else Host.Focus(); };
    }
    Entry Draft()
    {
        var p = new Profile(Label.Text.Trim(), Host.Text.Trim(), Port.Text.Trim(), Hub.Text.Trim(),
            User.Text.Trim(), Result.Profile.Pin, Gateway.Text.Trim(), Dns.Text.Trim(),
            Networks.Text.Trim() == "" ? null : Networks.Text.Trim(), Domains.Text.Trim() == "" ? null : Domains.Text.Trim());
        return Result.Edit(p, Remember.IsChecked == true);
    }
    bool Reusable => !prompt && original?.Remember == true && Remember.IsChecked == true && original.Target == Draft().Target;
    void ShowAdvanced(object sender, RoutedEventArgs e) => Dispatcher.BeginInvoke(() => Advanced.BringIntoView());
    void ServerChanged(object sender, TextChangedEventArgs e)
    {
        if (!loaded) return;
        if (sender == Host)
        {
            string s = Host.Text.Trim(); int i = s.LastIndexOf(':');
            if (i > 0 && (s.IndexOf(':') == i || s[i - 1] == ']') && (Port.Text == "" || Port.Text == s[(i + 1)..]) && ushort.TryParse(s[(i + 1)..], out _))
            { Port.Text = s[(i + 1)..]; Host.Text = s[..i]; }
        }
        IdentityChanged(sender, e);
    }
    void IdentityChanged(object sender, TextChangedEventArgs e)
    {
        if (!loaded) return;
        HideSecret(); Secret.Clear(); UpdateHints();
    }
    void PasswordChanged(object sender, RoutedEventArgs e) { if (loaded) UpdateHints(); }
    void VisiblePasswordChanged(object sender, TextChangedEventArgs e)
    {
        // Only a typed password is editable. A saved preview never becomes a replacement.
        if (VisiblePassword.Visibility != Visibility.Visible || VisiblePassword.IsReadOnly) return;
        Secret.Password = VisiblePassword.Text;
        if (VisiblePassword.Text.Length == 0) { HideSecret(); Secret.Focus(); }
    }
    void RememberChanged(object sender, RoutedEventArgs e) { if (loaded) { HideSecret(); UpdateHints(); } }
    void UpdateHints()
    {
        bool kept = Reusable && Secret.Password.Length == 0;
        Saved.Visibility = kept ? Visibility.Visible : Visibility.Collapsed;
        Eye.IsEnabled = kept || Secret.Password.Length > 0;
        Feedback.SetResourceReference(ForegroundProperty, "Hint");
        Feedback.Text = kept ? "保留已保存的密码，或直接输入新密码。" :
            Remember.IsChecked == true ? "密码将保存到本机的 Windows 凭据管理器。" :
            original?.Remember == true && !prompt ? "保存配置后，将删除此配置已记住的密码。" :
            (original == null || prompt ? "密码必填。" : "") + "未勾选「记住密码」时，密码仅用于下一次连接。";
    }
    void Fail(string reason) { Feedback.SetResourceReference(ForegroundProperty, "Warn"); Feedback.Text = reason; }
    void HideSecret()
    {
        VisiblePassword.Visibility = Visibility.Collapsed;
        VisiblePassword.Clear();
        MaskedPassword.Visibility = Visibility.Visible;
        Eye.Content = "\uE890"; Eye.ToolTip = "显示密码";
    }
    void ToggleEye(object sender, RoutedEventArgs e)
    {
        if (VisiblePassword.Visibility == Visibility.Visible) { HideSecret(); Secret.Focus(); return; }
        try
        {
            var draft = Secret.Password;
            bool saved = draft.Length == 0 && Reusable;
            var value = saved ? Credentials.Get(original!) : draft;
            if (string.IsNullOrEmpty(value)) { Fail("密码已被移除，请重新输入。"); return; }
            VisiblePassword.IsReadOnly = saved;
            VisiblePassword.Text = value;
            MaskedPassword.Visibility = Visibility.Collapsed;
            VisiblePassword.Visibility = Visibility.Visible;
            Eye.Content = "\uED1A"; Eye.ToolTip = "隐藏密码";
            VisiblePassword.Focus();
            if (!saved) VisiblePassword.CaretIndex = value.Length;
        }
        catch (Exception ex) { HideSecret(); Fail(ex.Message); }
    }
    void Save(object sender, RoutedEventArgs e)
    {
        HideSecret();
        try
        {
            var entry = Draft(); entry = entry with { Profile = entry.Profile.Checked() };
            if ((prompt || entry.NeedsPassword(original)) && Password.Length == 0)
            { Secret.Focus(); Secret.BringIntoView(); throw new InvalidDataException("请输入 VPN 密码。"); }
            if (entry.Remember && Password.Length > 1280) throw new InvalidDataException("密码过长，无法保存到 Windows 凭据管理器。");
            if (Password.Length > 0) System.Security.Cryptography.CryptographicOperations.ZeroMemory(entry.Profile.Request(Password));
            ProfileValidator.Bundled.Validate([entry.Profile]);
            Result = entry; DialogResult = true;
        }
        catch (Exception ex) { Fail(ex.Message); }
    }
}
