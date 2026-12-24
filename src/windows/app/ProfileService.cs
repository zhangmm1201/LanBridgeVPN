using System;
using System.Collections.Generic;
using System.Linq;

namespace LanBridge;

// Persist the new list before forgetting any old credential. Roll back a new
// credential if the atomic profile-file write fails.
internal sealed class ProfileService
{
    public IReadOnlyList<Entry> Entries { get; private set; } = Store.Load();

    public void Commit(Entry next, string password)
    {
        var old = Entries.FirstOrDefault(x => x.Id == next.Id);
        var list = new List<Entry>(Entries);
        if (old == null) list.Add(next); else list[list.IndexOf(old)] = next;
        bool write = next.Remember && password.Length != 0;
        var previous = write && old?.Target == next.Target ? Credentials.Get(old) : null;
        if (write) Credentials.Put(next, password);
        try { Store.Save(list); }
        catch
        {
            if (write) { if (previous != null) Credentials.Put(next, previous); else Credentials.Forget(next); }
            throw;
        }
        Entries = list;
        if (old != null && (!next.Remember || old.Target != next.Target)) Credentials.Forget(old);
    }

    public void Delete(Entry entry)
    {
        var remaining = Entries.Where(x => x.Id != entry.Id).ToList();
        Store.Save(remaining);
        Entries = remaining;
        Credentials.Forget(entry);
    }

    public List<Entry> PreviewImport(string[] paths) => Store.Import(paths, Entries, ProfileValidator.Bundled);

    public void Import(IEnumerable<Entry> additions)
    {
        var next = Entries.Concat(additions).ToList();
        Store.Save(next);
        Entries = next;
    }
}
