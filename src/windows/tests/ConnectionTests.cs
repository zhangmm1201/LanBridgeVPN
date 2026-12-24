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
    int saved, prompts;
    bool accept = true;
    ConnectionCoordinator coordinator = null!;

    public async Task Verify(Entry sample)
    {
        coordinator = new(this, this, _ => null, (entry, password) => {
            if (!entry.Remember || entry.Profile.Pin.Length != 64 || password != "example") throw new Exception("wrong credential binding");
            saved++;
        });
        var unpinned = sample with { Profile = sample.Profile with { Pin = "" } };
        await coordinator.Connect(unpinned, "");
        if (saved != 1 || prompts != 1 || coordinator.Busy || !phases.SequenceEqual(new[] {
            Phase.Checking, Phase.Connecting, Phase.Online, Phase.Reconnecting, Phase.Online, Phase.Stopping, Phase.Idle }))
            throw new Exception("unexpected reconnect sequence: " + string.Join(", ", phases));
        accept = false;
        await coordinator.Connect(unpinned, "");
        if (saved != 1 || prompts != 1 || coordinator.Busy) throw new Exception("rejected certificate reached login");
        Console.WriteLine("PASS: Windows reconnect, stop, single credential commit and certificate refusal.");
    }
    public Task<string?> CheckCertificate(Profile profile, CancellationToken token) => Task.FromResult<string?>(new string('a',64));
    public bool ConfirmCertificate(Profile profile, string pin) => accept;
    public (Entry Item, string Password)? PromptPassword(Entry item)
    {
        prompts++;
        return (item with { Remember = true }, "example");
    }
    public void UpdateConnection(Phase phase, string message, bool error = false)
    {
        if (error) throw new Exception(message);
        phases.Add(phase);
    }
    public Task Run(Profile profile, string password, Action<Link> connected, Action reconnecting, CancellationToken token)
    {
        connected(new Link("dev1", "10.2.0.5/24", "", ""));
        reconnecting();
        connected(new Link("dev2", "10.2.0.6/24", "", ""));
        coordinator.Stop();
        reconnecting(); // Events queued during cancellation must not change state.
        return Task.CompletedTask;
    }
}
