using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;

namespace LanBridge;

internal sealed class Tunnel : ITunnel
{
    [DllImport("kernel32.dll")] static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint id);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern IntPtr OpenSCManagerW(string? machine, string? database, uint access);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern IntPtr OpenServiceW(IntPtr manager, string name, uint access);
    [DllImport("advapi32.dll")] static extern bool QueryServiceStatusEx(IntPtr service, int level, [Out] uint[] status, uint length, out uint required);
    [DllImport("advapi32.dll")] static extern bool CloseServiceHandle(IntPtr handle);
    static void Authenticate(NamedPipeClientStream pipe)
    {
        IntPtr scm = OpenSCManagerW(null, null, 1), svc = IntPtr.Zero;
        try
        {
            var state = new uint[9];
            if (scm == IntPtr.Zero || (svc = OpenServiceW(scm, "LanBridgeVPN", 4)) == IntPtr.Zero ||
                !QueryServiceStatusEx(svc, 0, state, 36, out _) || state[1] != 4 || state[7] == 0 ||
                !GetNamedPipeServerProcessId(pipe.SafePipeHandle, out uint pid) || pid != state[7])
                throw new IOException("无法确认本机岚桥网络服务身份，请重新启动服务。");
        }
        finally { if (svc != IntPtr.Zero) CloseServiceHandle(svc); if (scm != IntPtr.Zero) CloseServiceHandle(scm); }
    }
    public async Task<string?> CheckCertificate(Profile p, CancellationToken token)
    {
        using var probe = Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "LanBridgeService.exe"), "check-cert")
            { CreateNoWindow = true, UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true,
              RedirectStandardError = true, StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8,
              StandardErrorEncoding = Encoding.UTF8 }) ?? throw new IOException("无法启动连接，请重试。");
        using var stop = token.Register(() => { try { if (!probe.HasExited) probe.Kill(); } catch (Exception) { } });
        await probe.StandardInput.WriteLineAsync(p.Server);
        probe.StandardInput.Close();
        var output = probe.StandardOutput.ReadToEndAsync(); var error = probe.StandardError.ReadToEndAsync();
        await probe.WaitForExitAsync(token);
        token.ThrowIfCancellationRequested();
        string response = (await output).Trim();
        if (probe.ExitCode != 0) throw new IOException((await error).Trim());
        if (response == "SYSTEM") return null;
        if (response.StartsWith("PIN ", StringComparison.Ordinal) && response.Length == 68 &&
            response.AsSpan(4).IndexOfAnyExcept("0123456789abcdefABCDEF") < 0) return response[4..];
        throw new IOException("无法验证服务器身份，请联系管理员。");
    }
    public async Task Run(Profile profile, string secret, Action<Link> online, Action reconnecting,
        Action<bool> gatewayReachable, CancellationToken token)
    {
        using var pipe = new NamedPipeClientStream(".", "LanBridgeVPN.v1", PipeDirection.InOut,
            PipeOptions.Asynchronous, TokenImpersonationLevel.Identification);
        try { await pipe.ConnectAsync(6000, token); }
        catch (TimeoutException) { throw new IOException("服务正在使用或尚未启动。请检查岚桥 VPN 服务及其他登录用户的连接。"); }
        Authenticate(pipe);
        byte[] data = profile.Request(secret); secret = "";
        try { await pipe.WriteAsync(data, token); await pipe.WriteAsync(new byte[]{10}, token); }
        finally { CryptographicOperations.ZeroMemory(data); }
        using var reader = new StreamReader(pipe, new UTF8Encoding(false), false, 4096, true);
        using var wait = new CancellationTokenSource(TimeSpan.FromSeconds(115));
        using var stop = token.Register(() => { wait.CancelAfter(TimeSpan.FromSeconds(45)); _ = RequestStop(pipe); });
        try
        {
            while (await reader.ReadLineAsync(wait.Token) is { } line)
            {
                if (line.StartsWith("ERROR ")) throw new IOException(ServiceFailure.MessageFrom(line[6..]));
                if (line is "GATEWAY_UNRESPONSIVE" or "GATEWAY_RESTORED")
                    gatewayReachable(line == "GATEWAY_RESTORED");
                if (line == "RECONNECTING" && !token.IsCancellationRequested)
                {
                    wait.CancelAfter(TimeSpan.FromSeconds(115));
                    reconnecting();
                }
                if (line == "STOPPED" && token.IsCancellationRequested) return;
                if (line.StartsWith("CONNECTED ") && !token.IsCancellationRequested)
                {
                    wait.CancelAfter(Timeout.Infinite);
                    online(JsonSerializer.Deserialize<Link>(line[10..], JsonSerializerOptions.Web) ?? throw new IOException("服务响应错误。"));
                }
            }
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { throw new IOException("等待连接超时，请检查服务器和网络服务。"); }
        throw new IOException("本机网络服务已断开，请检查网络设置是否已恢复。");
    }
    static async Task RequestStop(NamedPipeClientStream pipe)
    {
        try { await pipe.WriteAsync("STOP\n"u8.ToArray()); }
        catch (Exception e) when (e is IOException or InvalidOperationException) { }
    }
}
