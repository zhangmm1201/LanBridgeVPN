using System;
using System.Threading;
using System.Threading.Tasks;

namespace LanBridge;

internal sealed record Link(string Device, string Address, string Gateway, string Dns);
internal sealed record ConnectionDetails(string Title, string Server, string Address, string Gateway, string Dns);
internal enum Phase { Idle, Checking, Connecting, Online, GatewaySilent, Reconnecting, Stopping }

internal interface ITunnel
{
    Task<string?> CheckCertificate(Profile profile, CancellationToken token);
    Task Run(Profile profile, string password, Action<Link> connected, Action reconnecting,
        Action<bool> gatewayReachable, CancellationToken token);
}

internal interface IConnectionView
{
    (Entry Item, string Password)? PromptPassword(Entry item);
    void UpdateConnection(Phase phase, string message, bool error = false);
}

// One user action owns one cancellation token. The helper may send several
// CONNECTED events, but a first-use pin or password is committed only once.
internal sealed class ConnectionCoordinator(ITunnel tunnel, IConnectionView view,
    Func<Entry,string?> readPassword, Action<Entry,string> commit)
{
    const string OnlineHint = "关闭窗口后，VPN 会在系统托盘继续运行。";
    CancellationTokenSource? active;
    public Phase State { get; private set; }
    public ConnectionDetails? Details { get; private set; }
    public bool Busy => active != null;

    void Report(Phase state, string message, bool error = false)
    {
        if (state is Phase.Idle or Phase.Reconnecting) Details = null;
        State = state;
        view.UpdateConnection(state, message, error);
    }

    public void Stop()
    {
        if (active == null || active.IsCancellationRequested) return;
        Report(Phase.Stopping, "正在恢复本地网络设置…");
        active.Cancel();
    }

    public async Task Connect(Entry original, string password)
    {
        if (Busy) return;
        using var cancel = active = new CancellationTokenSource();
        var token = cancel.Token;
        string result = "已取消连接。";
        bool failed = false;
        try
        {
            Report(Phase.Checking, "正在连接服务器…");
            var current = original;
            // Only an unknown server can acquire a first-use pin. Never replace
            // an existing pin or downgrade a server that passed system trust.
            if (!original.SystemTrust && original.Profile.Pin.Length == 0)
            {
                string? pin = await tunnel.CheckCertificate(original.Profile, token);
                current = pin == null ? original with { SystemTrust = true } :
                    original with { Profile = original.Profile with { Pin = pin } };
            }
            token.ThrowIfCancellationRequested();
            if (password == "") password = readPassword(original) ?? "";
            bool prompted = password == "";
            if (prompted)
            {
                if (view.PromptPassword(current) is not { } input) return;
                (current, password) = input;
            }
            token.ThrowIfCancellationRequested();
            Report(Phase.Connecting, "正在登录并配置内网…");
            bool pending = original != current || (prompted && current.Remember);
            string toSave = pending && current.Remember ? password : "";
            var running = tunnel.Run(current.Profile, password, link => {
                if (token.IsCancellationRequested) return;
                Details = new ConnectionDetails(current.Profile.Title, current.Profile.Server,
                    string.IsNullOrEmpty(link.Device) ? link.Address : $"{link.Address}  ·  {link.Device}",
                    string.IsNullOrEmpty(link.Gateway) ? "—" : link.Gateway,
                    string.IsNullOrEmpty(link.Dns) ? "使用本地解析" : link.Dns);
                Report(Phase.Online, OnlineHint);
                if (!pending) return;
                pending = false;
                try { commit(current, toSave); }
                catch (Exception ex) { Report(Phase.Online, "已连接，但未能保存配置：" + ex.Message, true); }
                finally { toSave = ""; }
            }, () => {
                if (!token.IsCancellationRequested) Report(Phase.Reconnecting, "网络中断，正在尝试恢复内网连接…");
            }, reachable => {
                if (token.IsCancellationRequested || State is not (Phase.Online or Phase.GatewaySilent)) return;
                if (reachable) Report(Phase.Online, OnlineHint);
                else Report(Phase.GatewaySilent, "VPN 已连接，正在等待内网恢复。");
            }, token);
            password = "";
            await running;
            result = "VPN 已断开。";
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { result = "已停止连接。"; }
        catch (Exception ex) { result = ex.Message; failed = true; }
        finally
        {
            active = null;
            Report(Phase.Idle, result, failed);
        }
    }
}
