using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace LanBridge;

// The portable format deliberately contains no local identifiers or secrets.
public sealed record Profile(string Name, string Host, string Port, string Hub, string User,
    string Pin, string Gateway, string Dns, string? InsideNetworks = null, string? InsideDomains = null)
{
    public static Profile Blank => new("", "", "", "", "", "", "", "");
    [JsonIgnore] public string Title => string.IsNullOrWhiteSpace(Name) ? Host : Name;
    [JsonIgnore] public string Server => (Host.Contains(':') && !Host.StartsWith('[') ? $"[{Host}]" : Host) + ":" + Port;
    [JsonIgnore] public string Summary => $"{Server}   ·   {Hub}   ·   {User}";
    [JsonIgnore] public string Identity => Convert.ToHexString(SHA256.HashData(
        JsonSerializer.SerializeToUtf8Bytes(new[] { Server.ToLowerInvariant(), Hub, User, Pin })));
    public static string[] Parts(string? s) => Regex.Split(s ?? "", @"[\s,，;；、]+")
        .Where(t => t.Length > 0).ToArray();
    public static string Fingerprint(string s) => Regex.Replace(s, @"[:\s]", "").ToLowerInvariant();
    // Local field feedback only. Both editors and both privileged services
    // use the Go validator for network, certificate and routing policy.
    public Profile Checked()
    {
        if (new[] { Name, Host, Port, Hub, User, Pin, Gateway, Dns, InsideNetworks ?? "", InsideDomains ?? "" }.Any(s => s == null || s.Length > 4096)
            || new[] { Name, Host, Port, Hub, User, Pin, Gateway }.Any(s => s.Any(char.IsControl)))
            throw new InvalidDataException("配置字段缺失或内容无效。");
        string host = Host.Trim();
        if (host.StartsWith('[') && host.EndsWith(']')) host = host[1..^1];
        if (host.Length == 0 || host.Length > 253 || !(IPAddress.TryParse(host, out _) ||
            Regex.IsMatch(host, @"^[a-zA-Z0-9]([a-zA-Z0-9.\-]*[a-zA-Z0-9])?$")))
            throw new InvalidDataException("请填写服务器 IP 或主机名，不含协议和路径。");
        if (!ushort.TryParse(Port.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var port) || port == 0)
            throw new InvalidDataException("请填写 1 到 65535 之间的端口。");
        if (Hub.Trim() == "" || User.Trim() == "" || Encoding.UTF8.GetByteCount(Hub) > 1024 || Encoding.UTF8.GetByteCount(User) > 1024)
            throw new InvalidDataException("请填写有效的虚拟 HUB 和用户名。");
        string pin = Fingerprint(Pin);
        return this with { Name = Name.Trim(), Host = host, Port = Port.Trim(), User = User.Trim(), Hub = Hub.Trim(),
            Pin = pin, Gateway = Gateway.Trim(), Dns = Dns.Trim(), InsideNetworks = InsideNetworks?.Trim(), InsideDomains = InsideDomains?.Trim() };
    }
    public byte[] Request(string password)
    {
        if (password.Length == 0 || Encoding.UTF8.GetByteCount(password) > 8192) throw new InvalidDataException("请输入有效的 VPN 密码。");
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new { server = Server, hub = Hub, user = User, password,
            cert_sha256 = Pin, gateway = Gateway, dns = Parts(Dns), intranet_networks = Parts(InsideNetworks), intranet_domains = Parts(InsideDomains) });
        if (bytes.Length > 32768)
        {
            CryptographicOperations.ZeroMemory(bytes);
            throw new InvalidDataException("连接信息过长，请减少配置项。");
        }
        return bytes;
    }
}
public sealed record Entry(Guid Id, Profile Profile, bool Remember, bool SystemTrust = false)
{
    [JsonIgnore] public string Target => $"LanBridgeVPN/{Id:N}/{Profile.Identity}";
    public bool NeedsPassword(Entry? previous) => previous == null || (Remember && (!previous.Remember || previous.Target != Target));
    public Entry Edit(Profile draft, bool remember)
    {
        bool sameServer = Profile.Server.Equals(draft.Server, StringComparison.OrdinalIgnoreCase);
        return new Entry(Id, draft with { Pin = sameServer ? Profile.Pin : "" }, remember, sameServer && SystemTrust);
    }
}
