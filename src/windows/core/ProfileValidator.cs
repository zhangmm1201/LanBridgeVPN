using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

namespace LanBridge;

// The bundled helper validates a whole import offline, without starting the VPN
// service or sending credentials. Tests inject the host build of the same helper.
public sealed class ProfileValidator(string executable)
{
    public static ProfileValidator Bundled { get; } = new(Path.Combine(AppContext.BaseDirectory, "LanBridgeService.exe"));

    public void Validate(IEnumerable<Profile> profiles)
    {
        var rows = profiles.ToArray();
        if (rows.Length == 0) return;
        using var helper = Process.Start(new ProcessStartInfo(executable, "validate") {
            CreateNoWindow = true, UseShellExecute = false,
            RedirectStandardInput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardErrorEncoding = Encoding.UTF8
        }) ?? throw new IOException("无法启动配置校验。");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var stop = timeout.Token.Register(() => {
            try { if (!helper.HasExited) helper.Kill(); } catch (InvalidOperationException) { }
        });
        var error = helper.StandardError.ReadToEndAsync();
        using (var input = helper.StandardInput)
        {
            foreach (var p in rows)
            {
                input.BaseStream.Write(p.Request("validation"));
                input.BaseStream.WriteByte(10);
            }
        }
        helper.WaitForExit();
        if (timeout.IsCancellationRequested) throw new IOException("校验配置超时。");
        if (helper.ExitCode != 0) throw new InvalidDataException(error.GetAwaiter().GetResult().Trim());
    }
}
