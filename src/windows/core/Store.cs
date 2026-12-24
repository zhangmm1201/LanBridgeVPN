using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace LanBridge;

public sealed record Archive(string Format, int Version, Profile[] Profiles);
public static class Store
{
    const int MaxSize = 4 * 1024 * 1024;
    static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = true, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull };
    static readonly string Local = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "LanBridgeVPN", "profiles.json");
    public static List<Entry> Load()
    {
        if (!File.Exists(Local)) return new();
        var items = JsonSerializer.Deserialize<List<Entry>>(File.ReadAllBytes(Local), Json);
        if (items == null || items.Any(x => x?.Profile == null || x.Id == Guid.Empty) || items.Select(x => x.Id).Distinct().Count() != items.Count)
            throw new InvalidDataException("本地配置文件无效，请先备份并检查 profiles.json。");
        return items.Select(x => x with { Profile = x.Profile.Checked() }).ToList();
    }
    static void AtomicWrite(string path, byte[] bytes)
    {
        var tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try { File.WriteAllBytes(tmp, bytes); File.Move(tmp, path, true); }
        finally { if (File.Exists(tmp)) File.Delete(tmp); }
    }
    public static void Save(List<Entry> items)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Local)!);
        AtomicWrite(Local, JsonSerializer.SerializeToUtf8Bytes(items, Json));
    }
    public static byte[] Export(IEnumerable<Entry> selected)
    {
        var items = selected.Select(x => x.Profile).ToArray();
        if (items.Length is < 1 or > 1000) throw new InvalidDataException("每次请选择 1 至 1000 个配置。");
        var data = JsonSerializer.SerializeToUtf8Bytes(new Archive("LanBridgeVPN", 3, items), Json);
        if (data.Length > MaxSize) throw new InvalidDataException("超过 4 MB，请分批导出。");
        return data;
    }
    public static void Export(string path, IEnumerable<Entry> selected)
    {
        if (string.Equals(Path.GetFullPath(path),Local,StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("不能覆盖本机配置库。");
        AtomicWrite(path, Export(selected));
    }
    public static List<Entry> Import(IEnumerable<string> files, IEnumerable<Entry> existing, ProfileValidator validator)
    {
        var known = existing.Select(x => x.Profile).ToHashSet();
        var titles = known.Select(p => p.Title).ToHashSet(StringComparer.OrdinalIgnoreCase);
        int remaining = MaxSize, count = 0;
        var result = new List<Entry>();
        foreach (var file in files)
        {
            using var stream = File.OpenRead(file);
            if (stream.Length > remaining) throw new InvalidDataException("一次最多导入 4 MB 的配置文件。");
            remaining -= (int)stream.Length;
            var bundle = JsonSerializer.Deserialize<Archive>(stream, Json);
            if (bundle?.Format != "LanBridgeVPN" || bundle.Version is < 1 or > 3 || bundle.Profiles is not { Length: > 0 })
                throw new InvalidDataException("请选择岚桥 VPN 导出的配置文件（版本 1 至 3）。");
            if ((count += bundle.Profiles.Length) > 1000) throw new InvalidDataException("一次最多导入 1000 个配置。");
            foreach (var source in bundle.Profiles)
            {
                if (source == null) throw new InvalidDataException("配置项不能为空。");
                var p = (bundle.Version < 3 ? source with { InsideNetworks = null, InsideDomains = null } : source).Checked();
                var title = p.Title;
                for (int i = 2; titles.Contains(p.Title) && !known.Contains(p); i++) p = p with { Name = $"{title}（{i}）" };
                if (!known.Add(p)) continue;
                titles.Add(p.Title); result.Add(new Entry(Guid.NewGuid(), p, false));
            }
        }
        validator.Validate(result.Select(x => x.Profile));
        return result;
    }
}
