using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using LanBridge;

// A second CONNECTED must refresh the address, not rebind the user's secret.
internal sealed class ConnectionTests : ITunnel, IConnectionView
{
    readonly List<Phase> phases = new();
    readonly List<ConnectionDetails?> details = new();
    int saved, prompts, probes;
    string? discovered = new string('a', 64);
    Entry? committed;
    bool cancelLogin;
    ConnectionCoordinator coordinator = null!;

    public async Task Verify(Entry sample)
    {
        coordinator = new(this, this, _ => null, (entry, password) => {
            if (!entry.Remember || password != "example") throw new Exception("wrong credential binding");
            committed = entry;
            saved++;
        });
        var unpinned = sample with { Profile = sample.Profile with { Pin = "" } };
        await coordinator.Connect(unpinned, "");
        if (saved != 1 || prompts != 1 || coordinator.Busy || !phases.SequenceEqual(new[] {
            Phase.Checking, Phase.Connecting, Phase.Online, Phase.GatewaySilent, Phase.Online,
            Phase.Reconnecting, Phase.Online, Phase.Stopping, Phase.Idle }))
            throw new Exception("unexpected reconnect sequence: " + string.Join(", ", phases));
        if (committed?.Profile.Pin != discovered || probes != 1) throw new Exception("first-use identity was not saved");
        var first = new ConnectionDetails(sample.Profile.Title, sample.Profile.Server, "10.2.0.5/24  ·  dev1", "10.2.0.1", "10.2.0.53");
        var second = new ConnectionDetails(sample.Profile.Title, sample.Profile.Server, "10.2.0.6/24  ·  dev2", "—", "使用本地解析");
        if (!details.SequenceEqual(new ConnectionDetails?[] { null, null, first, first, first, null, second, second, null }))
            throw new Exception("missing or stale connection details during connect, reconnect or disconnect");
        cancelLogin = true;
        await coordinator.Connect(unpinned, "");
        if (saved != 1 || prompts != 2 || coordinator.Busy) throw new Exception("cancel saved a new identity");
        cancelLogin = false;
        await coordinator.Connect(sample, "example");
        if (probes != 2 || saved != 1) throw new Exception("imported identity replaced");
        discovered = null;
        await coordinator.Connect(unpinned, "");
        if (committed is not { SystemTrust: true, Profile.Pin: "" } known) throw new Exception("missing system trust");
        discovered = new string('b', 64);
        await coordinator.Connect(known, "example");
        if (probes != 3 || saved != 2) throw new Exception("downgraded system trust");
        Console.WriteLine("PASS: Windows automatic first use, cancellation, reconnect and retained server identity.");
    }
    public Task<string?> CheckCertificate(Profile profile, CancellationToken token)
    {
        probes++;
        return Task.FromResult(discovered);
    }
    public (Entry Item, string Password)? PromptPassword(Entry item)
    {
        prompts++;
        if (cancelLogin) return null;
        return (item with { Remember = true }, "example");
    }
    public void UpdateConnection(Phase phase, string message, bool error = false)
    {
        if (error) throw new Exception(message);
        phases.Add(phase);
        details.Add(coordinator.Details);
    }
    public Task Run(Profile profile, string password, Action<Link> connected, Action reconnecting,
        Action<bool> gatewayReachable, CancellationToken token)
    {
        connected(new Link("dev1", "10.2.0.5/24", "10.2.0.1", "10.2.0.53"));
        gatewayReachable(false);
        gatewayReachable(true);
        reconnecting();
        gatewayReachable(true);
        connected(new Link("dev2", "10.2.0.6/24", "", ""));
        coordinator.Stop();
        gatewayReachable(false);
        reconnecting(); // Events queued during cancellation must not change state.
        return Task.CompletedTask;
    }
}
