using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace LanBridge;

internal sealed record UpdateInfo(string Version, string Notes, string Download)
{
    public static async Task<UpdateInfo> Check(string helperPath, string current)
    {
        using var worker = Process.Start(new ProcessStartInfo(helperPath, "check-update") {
            CreateNoWindow = true, UseShellExecute = false, RedirectStandardInput = true,
            RedirectStandardOutput = true, StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8
        }) ?? throw new IOException("无法启动更新检查。");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var stop = timeout.Token.Register(() => {
            try { if (!worker.HasExited) worker.Kill(); } catch (InvalidOperationException) { }
        });
        await worker.StandardInput.WriteLineAsync(current);
        worker.StandardInput.Close();
        var text = await worker.StandardOutput.ReadToEndAsync(timeout.Token);
        await worker.WaitForExitAsync(timeout.Token);
        if (worker.ExitCode != 0) throw new IOException("暂时无法检查更新。");
        var info = JsonSerializer.Deserialize<UpdateInfo>(text, JsonSerializerOptions.Web)
            ?? throw new InvalidDataException();
        if (info.Version != "" && (!Uri.TryCreate(info.Download, UriKind.Absolute, out var url) ||
            url.Scheme != Uri.UriSchemeHttps || url.Host != "github.com"))
            throw new InvalidDataException();
        return info;
    }
}
